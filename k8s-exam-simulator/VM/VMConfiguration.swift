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
    static let memoryBytes: UInt64 = 4 * 1024 * 1024 * 1024  // 4 GiB (lean: no desktop)

    static func make(
        resources: VMResources,
        serialPort: VZVirtioConsoleDeviceSerialPortConfiguration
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

        do {
            try config.validate()
        } catch {
            throw LabError.configurationValidationFailed(error.localizedDescription)
        }
        return config
    }
}
