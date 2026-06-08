//
//  VMManager.swift
//  k8s-exam-simulator
//
//  Boots a Linux VM from bundle resources (vmlinuz, initrd.img, disk) with a writable disk copy in Application Support.
//

import Combine
import Foundation
import Virtualization

@MainActor
final class VMManager: ObservableObject {

    enum Phase: String, Sendable {
        case idle
        case starting
        case running
        case stopping
        case failed
    }

    private static let maxConsoleCharacters = 400_000

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lastErrorDescription: String?
    @Published private(set) var consoleOutput = ""
    /// Exposed for `VZVirtualMachineView`; nil when stopped.
    @Published private(set) var virtualMachine: VZVirtualMachine?

    private var toGuestPipe: Pipe?
    private var fromGuestPipe: Pipe?
    private var guestOutputHandle: FileHandle?

    var isVirtualizationSupported: Bool {
        VZVirtualMachine.isSupported
    }

    func clearConsole() {
        consoleOutput = ""
    }

    func appendConsole(_ text: String) {
        consoleOutput.append(text)
        if consoleOutput.count > Self.maxConsoleCharacters {
            consoleOutput = String(consoleOutput.suffix(Self.maxConsoleCharacters))
        }
    }

    func start() async {
        lastErrorDescription = nil
        guard VZVirtualMachine.isSupported else {
            fail("Virtualization is not supported on this Mac.")
            return
        }
        guard phase == .idle || phase == .failed else { return }

        phase = .starting

        guard let kernelURL = BundledLinuxResources.kernelURL() else {
            fail("Missing bundle resource: vmlinuz")
            return
        }
        guard let initrdURL = BundledLinuxResources.initrdURL() else {
            fail("Missing bundle resource: initrd.img (or initrd with extension)")
            return
        }

        let diskURL: URL
        do {
            diskURL = try BundledLinuxResources.prepareWritableDiskIfNeeded()
        } catch {
            fail(error.localizedDescription)
            return
        }

        if let hint = Self.bootAssetValidationHint(kernelURL: kernelURL, initrdURL: initrdURL, diskURL: diskURL) {
            fail(hint)
            return
        }

        let labScenariosURL = LabVMResources.defaultBaseDirectory().appendingPathComponent("LabScenarios", isDirectory: true)
        try? FileManager.default.createDirectory(at: labScenariosURL, withIntermediateDirectories: true)

        let resources = LabVMResources(
            kernelURL: kernelURL,
            initialRamdiskURL: initrdURL,
            diskImageURL: diskURL,
            labScenariosDirectoryURL: labScenariosURL
        )
        BundledLinuxResources.clearExtendedAttributesForLinuxVMFiles(
            disk: resources.diskImageURL,
            seed: NoCloudSeed.diskURLIfPresent(),
            kernel: resources.kernelURL,
            initrd: resources.initialRamdiskURL
        )

        struct Attempt: Sendable {
            let interactiveDisplay: Bool
            let includeVirtioFileSystem: Bool
            let successPreamble: String?
        }

        let attempts: [Attempt] = [
            Attempt(interactiveDisplay: true, includeVirtioFileSystem: true, successPreamble: nil),
            Attempt(interactiveDisplay: false, includeVirtioFileSystem: true, successPreamble:
                "[k8s-exam-simulator] Started in serial-only mode (same devices as Lab VM). "
                    + "The hypervisor rejected the virtio GPU + USB stack on the first attempt.\n\n"),
            Attempt(interactiveDisplay: false, includeVirtioFileSystem: false, successPreamble:
                "[k8s-exam-simulator] Started without virtiofs (no Lab Scenarios mount). "
                    + "Earlier attempts failed—often virtiofs or display triggers a generic hypervisor error on some hosts.\n\n"),
        ]

        let primarySeed = NoCloudSeed.diskURLIfPresent()
        let seedPasses: [URL?] = primarySeed != nil ? [primarySeed, nil] : [nil]

        var lastError: Error?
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

                let serialAttachment = VZFileHandleSerialPortAttachment(
                    fileHandleForReading: toGuest.fileHandleForReading,
                    fileHandleForWriting: fromGuest.fileHandleForWriting
                )
                let serialPort = VZVirtioConsoleDeviceSerialPortConfiguration()
                serialPort.attachment = serialAttachment

                let vzConfig: VZVirtualMachineConfiguration
                do {
                    vzConfig = try LabVMConfigurationFactory.makeConfiguration(
                        resources: resources,
                        serialPortConfiguration: serialPort,
                        interactiveDisplay: attempt.interactiveDisplay,
                        includeVirtioFileSystem: attempt.includeVirtioFileSystem,
                        nocloudSeedDiskURL: seedURL
                    )
                } catch let error as LabError {
                    teardownPipes()
                    fail(error.localizedDescription)
                    return
                } catch {
                    teardownPipes()
                    fail(error.localizedDescription)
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
                    if let preamble = attempt.successPreamble {
                        appendConsole(preamble)
                    }
                    return
                } catch {
                    lastError = error
                    teardownSerialRead()
                    teardownPipes()
                    virtualMachine = nil
                }
            }
        }

        if let lastError {
            let hints = """

            Tried: with seed.img (if present): (1) display + virtiofs, (2) serial + virtiofs, (3) serial only; then the same three without seed.
            If all fail: delete stale `seed.img` under Application Support, run `file` on bundled `vmlinuz` (expect **ARM aarch64**), and confirm `writable-disk.raw` is valid RAW. If Lab VM fails here, fix images before the bundle VM.
            """
            fail(VirtualizationStartDiagnostics.formatVirtualMachineStartError(lastError) + hints)
        }
    }

    func stop() async {
        lastErrorDescription = nil
        guard let vm = virtualMachine else {
            phase = .idle
            teardownSerialRead()
            teardownPipes()
            return
        }
        guard phase == .running else {
            virtualMachine = nil
            teardownSerialRead()
            teardownPipes()
            phase = .idle
            return
        }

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

    func sendKeyEvent(characters: String?) {
        guard let characters, !characters.isEmpty else { return }
        guard let data = characters.data(using: .utf8) else { return }
        guard let pipe = toGuestPipe else { return }
        try? pipe.fileHandleForWriting.write(contentsOf: data)
    }

    private func fail(_ message: String) {
        phase = .failed
        lastErrorDescription = message
    }

    private static func bootAssetValidationHint(kernelURL: URL, initrdURL: URL, diskURL: URL) -> String? {
        let fm = FileManager.default
        func nonEmptyFile(at url: URL, label: String) -> String? {
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? NSNumber else {
                return "Cannot read \(label) at \(url.path)."
            }
            if size.int64Value < 1 {
                return "\(label) is empty (0 bytes): \(url.path). Replace with a real kernel/initrd/disk template."
            }
            return nil
        }
        if let m = nonEmptyFile(at: kernelURL, label: "Kernel") { return m }
        if let m = nonEmptyFile(at: initrdURL, label: "initrd") { return m }
        if let m = nonEmptyFile(at: diskURL, label: "Disk image") { return m }
        return nil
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
