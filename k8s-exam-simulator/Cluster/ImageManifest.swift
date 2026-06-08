//
//  ImageManifest.swift
//  k8s-exam-simulator
//
//  Describes the downloadable lean k3s base image (a zstd-compressed RAW disk
//  published as a GitHub Release asset by .github/workflows/build-image.yml).
//

import Foundation

struct ImageManifest: Sendable, Equatable {
    let version: String
    /// URL of the gzip-compressed `*.raw.gz` Release asset (gzip so macOS can
    /// decompress it natively via /usr/bin/gunzip — zstd isn't available there).
    let downloadURL: URL
    /// Expected sha256 of the compressed asset (hex), or nil to skip verification.
    let sha256: String?

    /// The current image the app expects. Fill `downloadURL`/`sha256` in after the first
    /// `image-v1` Release is published (see build-image.yml). Until then, first-run
    /// acquisition fails with a clear message and the user can build locally.
    static let current = ImageManifest(
        version: "v1",
        downloadURL: URL(string: "https://github.com/sleep-deepfried/k8s-exam-simulator-macOS/releases/download/image-v1/k3s-base-v1.raw.gz")!,
        sha256: nil
    )
}
