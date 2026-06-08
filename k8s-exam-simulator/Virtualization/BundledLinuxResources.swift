 //
//  BundledLinuxResources.swift
//  k8s-exam-simulator
//
//  Shared `Bundle.main` lookups and writable disk copy for Lab + Bundle VM flows.
//

import Foundation

nonisolated enum BundledLinuxResources {

    /// Writable copy under Application Support (bundle .raw is read-only).
    static let writableDiskFileName = "writable-disk.raw"

    static func kernelURL() -> URL? {
        bundleURL(name: "vmlinuz", extensions: [nil, ""])
    }

    static func initrdURL() -> URL? {
        bundleURL(name: "initrd", extensions: ["img", nil])
            ?? Bundle.main.url(forResource: "initrd.img", withExtension: nil)
    }

    static func diskTemplateURL() -> URL? {
        if let url = Bundle.main.url(forResource: "disk", withExtension: "raw") { return url }
        if let url = Bundle.main.url(forResource: "disk", withExtension: "img") { return url }
        if let url = Bundle.main.url(forResource: "disk", withExtension: nil) { return url }
        return nil
    }

    /// Copies bundle disk template into Application Support when missing; returns the writable image URL.
    static func prepareWritableDiskIfNeeded(fileManager: FileManager = .default) throws -> URL {
        let base = LabVMResources.defaultBaseDirectory(fileManager: fileManager)
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)

        let destination = base.appendingPathComponent(writableDiskFileName, isDirectory: false)
        if fileManager.fileExists(atPath: destination.path) {
            clearExtendedAttributes(at: destination, fileManager: fileManager)
            return destination
        }

        guard let source = diskTemplateURL() else {
            throw BundledLinuxResourcesError.missingDiskTemplate
        }

        try fileManager.copyItem(at: source, to: destination)
        clearExtendedAttributes(at: destination)
        return destination
    }

    /// Clears APFS extended attributes so Disk Images does not treat virtio backing files as UDIF-like images (avoids `DIError` / err 45 "user data" spam and attach failures on some macOS versions).
    nonisolated static func clearExtendedAttributes(at url: URL, fileManager: FileManager = .default) {
        guard fileManager.isReadableFile(atPath: url.path) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        p.arguments = ["-c", "--", url.path]
        do {
            try p.run()
            p.waitUntilExit()
        } catch {}
    }

    /// Strips xattrs from paths Virtualization opens as files (disk, optional NoCloud seed, kernel, initrd).
    nonisolated static func clearExtendedAttributesForLinuxVMFiles(
        disk: URL,
        seed: URL?,
        kernel: URL,
        initrd: URL,
        fileManager: FileManager = .default
    ) {
        clearExtendedAttributes(at: disk, fileManager: fileManager)
        if let seed {
            clearExtendedAttributes(at: seed, fileManager: fileManager)
        }
        clearExtendedAttributes(at: kernel, fileManager: fileManager)
        clearExtendedAttributes(at: initrd, fileManager: fileManager)
    }

    private static func bundleURL(name: String, extensions: [String?]) -> URL? {
        for ext in extensions {
            if let url = Bundle.main.url(forResource: name, withExtension: ext ?? "") {
                return url
            }
        }
        return nil
    }
}

enum BundledLinuxResourcesError: LocalizedError {
    case missingDiskTemplate

    var errorDescription: String? {
        switch self {
        case .missingDiskTemplate:
            return "No disk template in the app bundle (disk.raw, disk.img, or disk)."
        }
    }
}
