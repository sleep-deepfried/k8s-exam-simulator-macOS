//
//  LabManager.swift
//  k8s-exam-simulator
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
    /// True while ``CKADSerialGradingRunner`` is sending commands over the virtio console (avoid concurrent use).
    var isSerialGradingBusy = false

    var resources: LabVMResources

    /// Set when the VM is running; used by `VirtualMachineDisplayView`.
    private(set) var virtualMachine: VZVirtualMachine?
    /// True when the last successful `start()` used virtio GPU + USB (attempt 1). False for serial-only fallbacks.
    private(set) var hasVirtioFramebuffer = false
    private var toGuestPipe: Pipe?
    private var fromGuestPipe: Pipe?
    private var guestOutputHandle: FileHandle?

    var isVirtualizationSupported: Bool {
        VZVirtualMachine.isSupported
    }

    init(resources: LabVMResources = .default()) {
        self.resources = resources
        ensureLabScenariosDirectoryExists()
    }

    /// Picks up `vmlinuz` / `initrd.img` / writable disk path from the app bundle when paths are still placeholders or legacy `disk.raw`.
    func applyBundledDefaultsIfNeeded() {
        var r = resources
        if let bk = BundledLinuxResources.kernelURL(), r.kernelURL.path.contains("/path/to/") {
            r.kernelURL = bk
        }
        if let bi = BundledLinuxResources.initrdURL(), r.initialRamdiskURL.path.contains("/path/to/") {
            r.initialRamdiskURL = bi
        }
        if BundledLinuxResources.diskTemplateURL() != nil {
            let base = LabVMResources.defaultBaseDirectory()
            let writable = base.appendingPathComponent(BundledLinuxResources.writableDiskFileName)
            let path = r.diskImageURL.path
            if path.contains("/path/to/") || path.hasSuffix("/disk.raw") {
                r.diskImageURL = writable
            }
        }
        resources = r
    }

    func ensureLabScenariosDirectoryExists() {
        try? FileManager.default.createDirectory(
            at: resources.labScenariosDirectoryURL,
            withIntermediateDirectories: true
        )
    }

    func appendConsole(_ text: String) {
        consoleOutput.append(text)
        if consoleOutput.count > Self.maxConsoleCharacters {
            consoleOutput = String(consoleOutput.suffix(Self.maxConsoleCharacters))
        }
    }

    func clearConsole() {
        consoleOutput = ""
    }

    private func validatePaths() throws {
        guard FileManager.default.fileExists(atPath: resources.kernelURL.path) else {
            throw LabError.missingFile(resources.kernelURL)
        }
        guard FileManager.default.fileExists(atPath: resources.initialRamdiskURL.path) else {
            throw LabError.missingFile(resources.initialRamdiskURL)
        }
        guard FileManager.default.fileExists(atPath: resources.diskImageURL.path) else {
            throw LabError.missingFile(resources.diskImageURL)
        }
        var isDir: ObjCBool = false
        let labPath = resources.labScenariosDirectoryURL.path
        guard FileManager.default.fileExists(atPath: labPath, isDirectory: &isDir), isDir.boolValue else {
            throw LabError.labScenariosDirectoryMissing(resources.labScenariosDirectoryURL)
        }
    }

    func start() async {
        lastErrorDescription = nil
        guard VZVirtualMachine.isSupported else {
            fail(LabError.virtualizationUnsupported)
            return
        }
        guard phase == .idle || phase == .failed else { return }

        phase = .starting
        hasVirtioFramebuffer = false
        virtualMachine = nil
        applyBundledDefaultsIfNeeded()
        if BundledLinuxResources.diskTemplateURL() != nil,
           resources.diskImageURL.lastPathComponent == BundledLinuxResources.writableDiskFileName {
            do {
                let writableURL = try BundledLinuxResources.prepareWritableDiskIfNeeded()
                var r = resources
                r.diskImageURL = writableURL
                resources = r
            } catch {
                fail(LabError.virtualMachineOperationFailed(error.localizedDescription))
                return
            }
        }
        BundledLinuxResources.clearExtendedAttributesForLinuxVMFiles(
            disk: resources.diskImageURL,
            seed: NoCloudSeed.diskURLIfPresent(),
            kernel: resources.kernelURL,
            initrd: resources.initialRamdiskURL
        )
        do {
            try validatePaths()
        } catch let error as LabError {
            fail(error)
            return
        } catch {
            fail(LabError.virtualMachineOperationFailed(error.localizedDescription))
            return
        }

        struct Attempt: Sendable {
            let interactiveDisplay: Bool
            let includeVirtioFileSystem: Bool
            let successPreamble: String?
        }

        let attempts: [Attempt] = [
            Attempt(interactiveDisplay: true, includeVirtioFileSystem: true, successPreamble: nil),
            Attempt(
                interactiveDisplay: false,
                includeVirtioFileSystem: true,
                successPreamble:
                    "[k8s-exam-simulator] Started in serial-only mode (same devices as before GPU support). "
                    + "The hypervisor rejected the virtio GPU + USB stack on the first attempt.\n\n"
            ),
            Attempt(
                interactiveDisplay: false,
                includeVirtioFileSystem: false,
                successPreamble:
                    "[k8s-exam-simulator] Started without virtiofs (no Lab Scenarios mount). "
                    + "Earlier attempts failed—often virtiofs or display triggers a generic hypervisor error on some hosts.\n\n"
            ),
        ]

        let primarySeed = NoCloudSeed.diskURLIfPresent()
        let seedPasses: [URL?] = primarySeed != nil ? [primarySeed, nil] : [nil]

        var lastStartError: Error?
        for (passIndex, seedURL) in seedPasses.enumerated() {
            if passIndex == 1 {
                appendConsole(
                    "[k8s-exam-simulator] Retrying without seed.img (NoCloud). "
                        + "Remove Application Support/…/seed.img if you no longer need first-boot cloud-init.\n\n"
                )
            }
            for attempt in attempts {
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
                    vzConfig = try LabVMConfigurationFactory.makeConfiguration(
                        resources: resources,
                        serialPortConfiguration: serialConfig,
                        interactiveDisplay: attempt.interactiveDisplay,
                        includeVirtioFileSystem: attempt.includeVirtioFileSystem,
                        nocloudSeedDiskURL: seedURL
                    )
                } catch let error as LabError {
                    teardownPipes()
                    fail(error)
                    return
                } catch {
                    teardownPipes()
                    fail(LabError.configurationValidationFailed(error.localizedDescription))
                    return
                }

                let vm = VZVirtualMachine(configuration: vzConfig)
                virtualMachine = vm

                let readHandle = fromGuest.fileHandleForReading
                guestOutputHandle = readHandle
                readHandle.readabilityHandler = { [weak self] handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    let chunk = String(decoding: data, as: UTF8.self)
                    Task { @MainActor in
                        self?.appendConsole(chunk)
                    }
                }

                do {
                    try await vm.start()
                    phase = .running
                    lastErrorDescription = nil
                    hasVirtioFramebuffer = attempt.interactiveDisplay
                    if let preamble = attempt.successPreamble {
                        appendConsole(preamble)
                    }
                    return
                } catch {
                    lastStartError = error
                    teardownSerialRead()
                    teardownPipes()
                    virtualMachine = nil
                }
            }
        }

        if let lastStartError {
            let hints = """

            Tried: with seed.img (if present): (1) display + virtiofs, (2) serial + virtiofs, (3) serial only; then the same three without seed.
            If all fail: delete stale `seed.img` under Application Support, run `file` on bundled `vmlinuz` (expect **ARM aarch64**), and confirm `writable-disk.raw` is a valid RAW cloud image. See README for golden-disk build.
            """
            fail(
                LabError.virtualMachineOperationFailed(
                    VirtualizationStartDiagnostics.formatVirtualMachineStartError(lastStartError) + hints
                )
            )
        }
    }

    func stop() async {
        lastErrorDescription = nil
        guard let vm = virtualMachine else {
            phase = .idle
            hasVirtioFramebuffer = false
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
        hasVirtioFramebuffer = false
        teardownPipes()
        phase = .idle
    }

    func pause() async {
        lastErrorDescription = nil
        guard let vm = virtualMachine, vm.canPause else { return }
        guard phase == .running else { return }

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
        guard let vm = virtualMachine, vm.canResume else { return }
        guard phase == .paused else { return }

        phase = .resuming
        do {
            try await vm.resume()
            phase = .running
        } catch {
            phase = .paused
            lastErrorDescription = error.localizedDescription
        }
    }

    /// Sends a shell line over the virtio console (Killer.sh-style break).
    func breakLab() {
        guard let pipe = toGuestPipe else { return }
        let line = "systemctl stop kubelet\n"
        if let data = line.data(using: .utf8) {
            try? pipe.fileHandleForWriting.write(contentsOf: data)
        }
    }

    func sendKeyEvent(characters: String?) {
        guard let characters, !characters.isEmpty else { return }
        guard let data = characters.data(using: .utf8) else { return }
        guard let pipe = toGuestPipe else { return }
        try? pipe.fileHandleForWriting.write(contentsOf: data)
    }

    /// Writes a full line to the guest serial (UTF-8), appending `\n` if missing. Used by auto-grader MVP.
    func sendSerialLine(_ line: String) {
        guard let pipe = toGuestPipe else { return }
        var payload = line
        if !payload.hasSuffix("\n") {
            payload.append("\n")
        }
        guard let data = payload.data(using: .utf8) else { return }
        try? pipe.fileHandleForWriting.write(contentsOf: data)
    }

    private func fail(_ error: LabError) {
        phase = .failed
        lastErrorDescription = error.localizedDescription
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
