//
//  LabManager.swift
//  k8s-exam-simulator
//
//  Lean single-VM lifecycle: acquires the k3s base image on first run, EFI-boots it
//  (the guest's own kernel — no bundled vmlinuz/initrd), streams the serial console,
//  and exposes a vsock grading channel. Keeps the public API the exam/terminal UI
//  uses; the engine underneath is EFI + vsock + downloaded image.
//

import Foundation
import Observation
import Virtualization

@MainActor
@Observable
final class LabManager {

    enum Phase: String, Sendable {
        case idle
        case starting
        case running
        case pausing
        case paused
        case resuming
        case stopping
        case failed
    }

    private static let maxConsoleCharacters = 400_000

    var phase: Phase = .idle
    var lastErrorDescription: String?
    var consoleOutput = ""
    /// Human-readable progress while acquiring/decompressing the image (shown during `.starting`).
    var imageStatus: String?
    /// True while the grading runner is using the vsock channel (mirrors old serial flag name).
    var isSerialGradingBusy = false
    /// True when the VM started with the virtio-GPU framebuffer (XFCE desktop). False if it
    /// fell back to serial-only because the host rejected the GPU/USB stack.
    private(set) var hasVirtioFramebuffer = false

    private(set) var resources: VMResources
    private var imageStore: ImageStore

    /// Set when the VM is running.
    private(set) var virtualMachine: VZVirtualMachine?
    private var toGuestPipe: Pipe?
    private var fromGuestPipe: Pipe?
    private var guestOutputHandle: FileHandle?

    var isVirtualizationSupported: Bool { VZVirtualMachine.isSupported }

    init(resources: VMResources = .default()) {
        self.resources = resources
        self.imageStore = ImageStore(resources: resources)
    }

    /// No-op retained for call-site compatibility (resources resolve from Application Support).
    func applyBundledDefaultsIfNeeded() {}

    func appendConsole(_ text: String) {
        consoleOutput.append(text)
        if consoleOutput.count > Self.maxConsoleCharacters {
            consoleOutput = String(consoleOutput.suffix(Self.maxConsoleCharacters))
        }
    }

    func clearConsole() { consoleOutput = "" }

    // MARK: - Lifecycle

    func start() async {
        lastErrorDescription = nil
        guard VZVirtualMachine.isSupported else {
            fail(.virtualizationUnsupported)
            return
        }
        guard phase == .idle || phase == .failed else { return }
        phase = .starting

        // Acquire the disk image on first run (download + gunzip + place).
        do {
            try await imageStore.ensureDiskReady { [weak self] status in
                self?.imageStatus = status
            }
        } catch {
            imageStatus = nil
            fail(.virtualMachineOperationFailed(error.localizedDescription))
            return
        }
        imageStatus = nil

        ensureBaseDirectory()
        clearXattr(resources.diskImageURL)
        clearXattr(resources.seedImageURL)

        guard FileManager.default.fileExists(atPath: resources.diskImageURL.path) else {
            fail(.missingFile(resources.diskImageURL))
            return
        }

        // Try with the XFCE framebuffer first; if the host rejects the GPU/USB stack, fall
        // back to serial-only so the cluster + grading still work.
        var lastStartError: Error?
        for interactiveDisplay in [true, false] {
            let toGuest = Pipe()
            let fromGuest = Pipe()
            toGuestPipe = toGuest
            fromGuestPipe = fromGuest

            let attachment = VZFileHandleSerialPortAttachment(
                fileHandleForReading: toGuest.fileHandleForReading,
                fileHandleForWriting: fromGuest.fileHandleForWriting
            )
            let serialConfig = VZVirtioConsoleDeviceSerialPortConfiguration()
            serialConfig.attachment = attachment

            let vzConfig: VZVirtualMachineConfiguration
            do {
                vzConfig = try VMConfiguration.make(
                    resources: resources,
                    serialPort: serialConfig,
                    interactiveDisplay: interactiveDisplay
                )
            } catch {
                lastStartError = error
                teardownPipes()
                continue
            }

            let vm = VZVirtualMachine(configuration: vzConfig)
            virtualMachine = vm

            let readHandle = fromGuest.fileHandleForReading
            guestOutputHandle = readHandle
            readHandle.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                let chunk = String(decoding: data, as: UTF8.self)
                Task { @MainActor in self?.appendConsole(chunk) }
            }

            do {
                try await vm.start()
                phase = .running
                hasVirtioFramebuffer = interactiveDisplay
                lastErrorDescription = nil
                if !interactiveDisplay {
                    appendConsole("[k8s-exam] Started in serial-only mode (host rejected the virtio GPU/USB stack).\n")
                }
                return
            } catch {
                lastStartError = error
                teardownSerialRead()
                teardownPipes()
                virtualMachine = nil
            }
        }

        fail(.virtualMachineOperationFailed(
            "VM failed to start: \(lastStartError?.localizedDescription ?? "unknown error")\n\n"
            + "Tried interactive display then serial-only. EFI boot expects an EFI-bootable guest "
            + "image — rebuild with scripts/build-k3s-image.sh, or delete writable-disk.raw under "
            + "Application Support and retry."
        ))
    }

    func stop() async {
        lastErrorDescription = nil
        guard let vm = virtualMachine else {
            phase = .idle
            teardownSerialRead()
            teardownPipes()
            return
        }
        guard phase == .running || phase == .paused else { return }

        phase = .stopping
        teardownSerialRead()
        do {
            try await vm.stop()
        } catch {
            lastErrorDescription = error.localizedDescription
        }
        virtualMachine = nil
        teardownPipes()
        phase = .idle
    }

    func pause() async {
        lastErrorDescription = nil
        guard let vm = virtualMachine, vm.canPause, phase == .running else { return }
        phase = .pausing
        do {
            try await vm.pause()
            phase = .paused
        } catch {
            phase = .running
            lastErrorDescription = error.localizedDescription
        }
    }

    func resume() async {
        lastErrorDescription = nil
        guard let vm = virtualMachine, vm.canResume, phase == .paused else { return }
        phase = .resuming
        do {
            try await vm.resume()
            phase = .running
        } catch {
            phase = .paused
            lastErrorDescription = error.localizedDescription
        }
    }

    /// Reset to a clean cluster: stop, drop the writable disk + NVRAM so the next start re-acquires.
    func resetCluster() async {
        if phase == .running || phase == .paused { await stop() }
        do {
            try imageStore.resetDisk()
            clearConsole()
        } catch {
            lastErrorDescription = error.localizedDescription
        }
    }

    // MARK: - Guest I/O

    /// Runs a command in the guest over vsock and returns its result (nil if the agent is unreachable).
    func runCommand(_ command: String, timeoutSeconds: TimeInterval) async -> GuestCommandResult? {
        guard phase == .running, let vm = virtualMachine,
              let socket = vm.socketDevices.first as? VZVirtioSocketDevice else { return nil }
        return await GuestAgentClient.run(command: command, timeoutSeconds: timeoutSeconds, socketDevice: socket)
    }

    /// Killer.sh-style break: stop k3s in the guest over the serial console.
    func breakLab() {
        sendSerialLine("sudo systemctl stop k3s")
    }

    func sendKeyEvent(characters: String?) {
        guard let characters, !characters.isEmpty, let data = characters.data(using: .utf8),
              let pipe = toGuestPipe else { return }
        try? pipe.fileHandleForWriting.write(contentsOf: data)
    }

    /// Writes a line to the guest serial (UTF-8), appending newline if missing.
    func sendSerialLine(_ line: String) {
        guard let pipe = toGuestPipe else { return }
        var payload = line
        if !payload.hasSuffix("\n") { payload.append("\n") }
        guard let data = payload.data(using: .utf8) else { return }
        try? pipe.fileHandleForWriting.write(contentsOf: data)
    }

    // MARK: - Internals

    private func fail(_ error: LabError) {
        phase = .failed
        lastErrorDescription = error.errorDescription
    }

    private func ensureBaseDirectory() {
        try? FileManager.default.createDirectory(at: VMResources.baseDirectory(), withIntermediateDirectories: true)
    }

    /// Strips xattrs so Disk Images doesn't treat virtio backing files as UDIF images.
    private func clearXattr(_ url: URL?) {
        guard let url, FileManager.default.isReadableFile(atPath: url.path) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        p.arguments = ["-c", "--", url.path]
        try? p.run()
        p.waitUntilExit()
    }

    private func teardownSerialRead() {
        guestOutputHandle?.readabilityHandler = nil
        guestOutputHandle = nil
    }

    private func teardownPipes() {
        try? toGuestPipe?.fileHandleForReading.close()
        try? toGuestPipe?.fileHandleForWriting.close()
        try? fromGuestPipe?.fileHandleForReading.close()
        try? fromGuestPipe?.fileHandleForWriting.close()
        toGuestPipe = nil
        fromGuestPipe = nil
    }
}
