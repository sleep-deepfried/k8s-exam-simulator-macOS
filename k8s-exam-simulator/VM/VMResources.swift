//
//  VMResources.swift
//  k8s-exam-simulator
//
//  Paths for the lean EFI VM: a writable disk + EFI NVRAM store under Application
//  Support, and the bundled cloud-init seed. No bundled kernel/initrd — EFI boot
//  uses the guest image's own GRUB/kernel.
//

import Foundation

struct VMResources: Sendable {
    /// Writable RAW disk (decompressed from the downloaded base) in Application Support.
    var diskImageURL: URL
    /// EFI variable store (NVRAM) persisted alongside the disk.
    var efiVariableStoreURL: URL
    /// Bundled cloud-init NoCloud seed (read-only); nil until built via `build-k3s-image.sh --install-seed`.
    var seedImageURL: URL?

    nonisolated static let writableDiskFileName = "writable-disk.raw"
    nonisolated static let efiVariableStoreFileName = "efi-vars.fd"

    nonisolated static func baseDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let bundleId = Bundle.main.bundleIdentifier ?? "k8s-exam-simulator"
        return appSupport.appendingPathComponent(bundleId, isDirectory: true)
    }

    nonisolated static func `default`(fileManager: FileManager = .default) -> VMResources {
        let base = baseDirectory(fileManager: fileManager)
        return VMResources(
            diskImageURL: base.appendingPathComponent(writableDiskFileName, isDirectory: false),
            efiVariableStoreURL: base.appendingPathComponent(efiVariableStoreFileName, isDirectory: false),
            seedImageURL: Bundle.main.url(forResource: "seed", withExtension: "img")
        )
    }
}
