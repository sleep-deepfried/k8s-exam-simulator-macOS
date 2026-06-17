//
//  VMConfiguration.swift
//  k8s-exam-simulator
//
//  Builds the lean VM configuration: EFI boot (the guest's own GRUB/kernel — so
//  netfilter works and nothing is bundled), a writable virtio-blk disk, an optional
//  read-only cloud-init seed, NAT networking, a virtio console serial port, and a
//  virtio socket device for the grading agent. No GPU/USB/virtiofs — terminal-only.
//

import Foundation
import Virtualization

nonisolated enum VMConfiguration {

    /// Port the guest grading agent listens on (matches guest-agent/agent.py).
    static let agentVsockPort: UInt32 = 5252

    static let cpuCount = 2
    static let memoryBytes: UInt64 = 6 * 1024 * 1024 * 1024  // 6 GiB (XFCE + browser + k3s)

    // virtio-GPU scanout size for the in-guest XFCE desktop.
    static let scanoutWidth = 1440
    static let scanoutHeight = 900

    /// - Parameter interactiveDisplay: when true, adds a virtio GPU + USB keyboard/pointer so
    ///   `VZVirtualMachineView` can show the in-guest XFCE desktop. When false, serial-only
    ///   (fallback for hosts that reject the GPU/USB stack).
    static func make(
        resources: VMResources,
        serialPort: VZVirtioConsoleDeviceSerialPortConfiguration,
        interactiveDisplay: Bool = true
    ) throws -> VZVirtualMachineConfiguration {
        let config = VZVirtualMachineConfiguration()

        // EFI boot: load GRUB from the guest image's ESP. The variable store (NVRAM)
        // persists boot entries between runs.
        let bootLoader = VZEFIBootLoader()
        let nvram = resources.efiVariableStoreURL
        if FileManager.default.fileExists(atPath: nvram.path) {
            bootLoader.variableStore = VZEFIVariableStore(url: nvram)
        } else {
            bootLoader.variableStore = try VZEFIVariableStore(creatingVariableStoreAt: nvram)
        }
        config.bootLoader = bootLoader

        config.cpuCount = cpuCount
        config.memorySize = memoryBytes
        config.platform = VZGenericPlatformConfiguration()

        // Storage: writable root disk + optional read-only cloud-init seed.
        let diskAttachment = try VZDiskImageStorageDeviceAttachment(url: resources.diskImageURL, readOnly: false)
        var storage: [VZStorageDeviceConfiguration] = [VZVirtioBlockDeviceConfiguration(attachment: diskAttachment)]
        if let seedURL = resources.seedImageURL, FileManager.default.fileExists(atPath: seedURL.path) {
            let seedAttachment = try VZDiskImageStorageDeviceAttachment(url: seedURL, readOnly: true)
            storage.append(VZVirtioBlockDeviceConfiguration(attachment: seedAttachment))
        }
        config.storageDevices = storage

        // NAT networking.
        let network = VZVirtioNetworkDeviceConfiguration()
        network.attachment = VZNATNetworkDeviceAttachment()
        config.networkDevices = [network]

        // Serial console (hvc0) for the in-app terminal.
        config.serialPorts = [serialPort]

        // vsock for the deterministic grading channel.
        config.socketDevices = [VZVirtioSocketDeviceConfiguration()]

        // Entropy + memory balloon are cheap and help the guest behave.
        config.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        config.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]

        // In-guest XFCE desktop: virtio GPU framebuffer + USB keyboard/pointer.
        if interactiveDisplay {
            let scanout = VZVirtioGraphicsScanoutConfiguration(
                widthInPixels: scanoutWidth, heightInPixels: scanoutHeight
            )
            let graphics = VZVirtioGraphicsDeviceConfiguration()
            graphics.scanouts = [scanout]
            config.graphicsDevices = [graphics]
            config.usbControllers = [VZXHCIControllerConfiguration()]
            config.keyboards = [VZUSBKeyboardConfiguration()]
            config.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        }

        do {
            try config.validate()
        } catch {
            throw LabError.configurationValidationFailed(error.localizedDescription)
        }
        return config
    }
}
