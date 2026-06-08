//
//  ImageStore.swift
//  k8s-exam-simulator
//
//  Acquires the lean k3s base image on first run: download the gzip asset, verify
//  its sha256, decompress with the system gunzip, and place it as the writable
//  disk under Application Support. Also resets the cluster to the golden state.
//

import CryptoKit
import Foundation

enum ImageError: LocalizedError {
    case notConfigured
    case downloadFailed(String)
    case checksumMismatch
    case decompressFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "No cluster image is configured yet. Publish the image-v1 Release (Build k3s image workflow) or build locally with scripts/build-k3s-image.sh, then set ImageManifest.current."
        case let .downloadFailed(message):
            return "Cluster image download failed: \(message)"
        case .checksumMismatch:
            return "Downloaded cluster image failed checksum verification."
        case let .decompressFailed(message):
            return "Could not decompress the cluster image: \(message)"
        }
    }
}

struct ImageStore: Sendable {
    var resources: VMResources
    var manifest: ImageManifest = .current

    var isDiskReady: Bool {
        FileManager.default.fileExists(atPath: resources.diskImageURL.path)
    }

    /// Ensures the writable disk exists, downloading + decompressing the base image
    /// if needed. `status` is called on the main actor with human-readable progress text.
    func ensureDiskReady(status: @escaping @MainActor (String) -> Void) async throws {
        if isDiskReady { return }

        let base = VMResources.baseDirectory()
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        // Download the compressed base to a temp file in the same directory.
        await status("Downloading cluster image…")
        let tmpGz = base.appendingPathComponent("k3s-base-download.raw.gz")
        try? FileManager.default.removeItem(at: tmpGz)
        do {
            let (downloaded, response) = try await URLSession.shared.download(from: manifest.downloadURL)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw ImageError.downloadFailed("HTTP \(http.statusCode) — has the image-\(manifest.version) Release been published?")
            }
            try? FileManager.default.removeItem(at: tmpGz)
            try FileManager.default.moveItem(at: downloaded, to: tmpGz)
        } catch let error as ImageError {
            throw error
        } catch {
            throw ImageError.downloadFailed(error.localizedDescription)
        }

        if let expected = manifest.sha256 {
            await status("Verifying image…")
            let actual = try Self.sha256Hex(of: tmpGz)
            guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
                try? FileManager.default.removeItem(at: tmpGz)
                throw ImageError.checksumMismatch
            }
        }

        // Decompress with the system gunzip (zstd isn't available on macOS; gzip is).
        await status("Decompressing image…")
        let tmpRaw = base.appendingPathComponent("k3s-base-download.raw")
        try? FileManager.default.removeItem(at: tmpRaw)
        try Self.gunzip(from: tmpGz, to: tmpRaw)
        try? FileManager.default.removeItem(at: tmpGz)

        // Atomically place as the writable disk.
        try? FileManager.default.removeItem(at: resources.diskImageURL)
        try FileManager.default.moveItem(at: tmpRaw, to: resources.diskImageURL)
        await status("Cluster image ready.")
    }

    /// Reset to the golden state: drop the writable disk + EFI NVRAM so the next start
    /// re-acquires/re-provisions a clean cluster.
    func resetDisk() throws {
        try? FileManager.default.removeItem(at: resources.diskImageURL)
        try? FileManager.default.removeItem(at: resources.efiVariableStoreURL)
    }

    // MARK: - Helpers

    private static func gunzip(from gz: URL, to out: URL) throws {
        guard FileManager.default.createFile(atPath: out.path, contents: nil) else {
            throw ImageError.decompressFailed("could not create \(out.lastPathComponent)")
        }
        let handle = try FileHandle(forWritingTo: out)
        defer { try? handle.close() }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        proc.arguments = ["-c", gz.path]
        proc.standardOutput = handle
        let errPipe = Pipe()
        proc.standardError = errPipe
        do {
            try proc.run()
        } catch {
            throw ImageError.decompressFailed(error.localizedDescription)
        }
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            throw ImageError.decompressFailed(String(decoding: errData, as: UTF8.self))
        }
    }

    private static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while case let chunk = handle.readData(ofLength: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
