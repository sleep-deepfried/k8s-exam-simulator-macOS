//
//  LabVMConfigurationFactory.swift
//  k8s-exam-simulator
//

import Foundation
import Virtualization

/// Builds a validated `VZVirtualMachineConfiguration` for Linux on Apple Silicon.
/// Directory sharing uses `VZVirtioFileSystemDeviceConfiguration` (Virtio FS / “directory share” device).
nonisolated enum LabVMConfigurationFactory {

    /// - Parameter interactiveDisplay: Adds virtio GPU + XHCI + USB keyboard/pointer for `VZVirtualMachineView`. When `false`, matches the minimal Lab VM device set (serial, NAT, disk, and optionally virtiofs).
    /// - Parameter includeVirtioFileSystem: When `false`, omits `VZVirtioFileSystemDeviceConfiguration` (no host folder mount). Used as a last-resort Bundle VM boot path if virtiofs triggers a hypervisor failure.
    /// - Parameter nocloudSeedDiskURL: Optional read-only disk (e.g. `seed.img` from `cloud-localds`) so cloud-init can set users/passwords on first boot.
    static func makeConfiguration(
        resources: LabVMResources,
        serialPortConfiguration: VZVirtioConsoleDeviceSerialPortConfiguration,
        interactiveDisplay: Bool = false,
        includeVirtioFileSystem: Bool = true,
        nocloudSeedDiskURL: URL? = nil
    ) throws -> VZVirtualMachineConfiguration {
        if includeVirtioFileSystem {
            do {
                try VZVirtioFileSystemDeviceConfiguration.validateTag(LabVMResources.virtioFileSystemTag)
            } catch {
                throw LabError.configurationValidationFailed(error.localizedDescription)
            }
        }

        let bootLoader = VZLinuxBootLoader(kernelURL: resources.kernelURL)
        bootLoader.initialRamdiskURL = resources.initialRamdiskURL
        // Ubuntu/cloud images expose root on the first partition (vda1), not the whole disk (vda).
        // Ubuntu cloud image layout: vda1 = root (ext4), vda15 = EFI (FAT32).
        // systemd.mask=boot-efi.mount suppresses the 90-second EFI-partition wait on each boot.
        bootLoader.commandLine = "root=/dev/vda1 rw console=hvc0 systemd.mask=boot-efi.mount"

        let network = VZVirtioNetworkDeviceConfiguration()
        network.attachment = VZNATNetworkDeviceAttachment()

        let diskAttachment = try VZDiskImageStorageDeviceAttachment(url: resources.diskImageURL, readOnly: false)
        let disk = VZVirtioBlockDeviceConfiguration(attachment: diskAttachment)

        var storageDevices: [VZVirtioBlockDeviceConfiguration] = [disk]
        if let seedURL = nocloudSeedDiskURL {
            let seedAttachment = try VZDiskImageStorageDeviceAttachment(url: seedURL, readOnly: true)
            storageDevices.append(VZVirtioBlockDeviceConfiguration(attachment: seedAttachment))
        }

        let config = VZVirtualMachineConfiguration()
        config.bootLoader = bootLoader
        config.cpuCount = 2
        // 8 GiB: XFCE + browser + single-node kubeadm (etcd, apiserver, kubelet, containerd).
        config.memorySize = 8 * 1024 * 1024 * 1024
        config.platform = VZGenericPlatformConfiguration()
        config.networkDevices = [network]
        config.storageDevices = storageDevices
        config.serialPorts = [serialPortConfiguration]

        if includeVirtioFileSystem {
            let sharedDir = VZSharedDirectory(url: resources.labScenariosDirectoryURL, readOnly: false)
            let directoryShare = VZSingleDirectoryShare(directory: sharedDir)
            let fsDevice = VZVirtioFileSystemDeviceConfiguration(tag: LabVMResources.virtioFileSystemTag)
            fsDevice.share = directoryShare
            config.directorySharingDevices = [fsDevice]
        }

        if interactiveDisplay {
            let scanout = VZVirtioGraphicsScanoutConfiguration(
                widthInPixels: GuestDisplayMetrics.scanoutWidthPixels,
                heightInPixels: GuestDisplayMetrics.scanoutHeightPixels
            )
            let graphics = VZVirtioGraphicsDeviceConfiguration()
            graphics.scanouts = [scanout]
            config.graphicsDevices = [graphics]
            config.usbControllers = [VZXHCIControllerConfiguration()]
            config.keyboards = [VZUSBKeyboardConfiguration()]
            config.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        }

        try config.validate()
        return config
    }
}
