//
//  NoCloudSeed.swift
//  k8s-exam-simulator
//
//  Optional cloud-init NoCloud seed disk (`seed.img`) beside Application Support for the app.
//

import Foundation

nonisolated enum NoCloudSeed {

    /// Filename expected in the app’s Application Support directory (same folder as `writable-disk.raw`).
    static let fileName = "seed.img"

    /// Second virtio disk (read-only) if this file exists.
    static func diskURLIfPresent(fileManager: FileManager = .default) -> URL? {
        let url = LabVMResources.defaultBaseDirectory(fileManager: fileManager)
            .appendingPathComponent(fileName, isDirectory: false)
        guard fileManager.isReadableFile(atPath: url.path) else { return nil }
        return url
    }

    /// Returns `true` when seed.img is present — indicates a first-run provisioning is pending.
    static func hasActiveSeed(fileManager: FileManager = .default) -> Bool {
        diskURLIfPresent(fileManager: fileManager) != nil
    }

    /// Deletes seed.img after successful provisioning so cloud-init never re-runs.
    @discardableResult
    static func remove(fileManager: FileManager = .default) -> Bool {
        guard let url = diskURLIfPresent(fileManager: fileManager) else { return true }
        do {
            try fileManager.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }
}
