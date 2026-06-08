//
//  LabVMResources.swift
//  k8s-exam-simulator
//

import Foundation

/// Paths and defaults for building a Linux guest. `VZVirtioDirectoryShareConfiguration` is not in the
/// public SDK; host folder sharing uses `VZVirtioFileSystemDeviceConfiguration` with the same virtiofs tag.
struct LabVMResources: Sendable {
    var kernelURL: URL
    var initialRamdiskURL: URL
    var diskImageURL: URL
    var labScenariosDirectoryURL: URL

    nonisolated static let virtioFileSystemTag = "labscenarios"

    nonisolated static func defaultBaseDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let bundleId = Bundle.main.bundleIdentifier ?? "k8s-exam-simulator"
        return appSupport.appendingPathComponent(bundleId, isDirectory: true)
    }

    nonisolated static func `default`(fileManager: FileManager = .default) -> LabVMResources {
        let base = defaultBaseDirectory(fileManager: fileManager)
        let labs = base.appendingPathComponent("LabScenarios", isDirectory: true)

        let kernel = BundledLinuxResources.kernelURL()
            ?? URL(fileURLWithPath: "/path/to/vmlinuz")
        let initrd = BundledLinuxResources.initrdURL()
            ?? URL(fileURLWithPath: "/path/to/initrd.img")

        let disk: URL
        if BundledLinuxResources.diskTemplateURL() != nil {
            disk = base.appendingPathComponent(BundledLinuxResources.writableDiskFileName)
        } else {
            disk = base.appendingPathComponent("disk.raw")
        }

        return LabVMResources(
            kernelURL: kernel,
            initialRamdiskURL: initrd,
            diskImageURL: disk,
            labScenariosDirectoryURL: labs
        )
    }
}
