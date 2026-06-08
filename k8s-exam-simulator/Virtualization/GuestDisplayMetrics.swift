//
//  GuestDisplayMetrics.swift
//  k8s-exam-simulator
//

import CoreGraphics

/// Virtio-GPU scanout size (must stay in sync with `VZVirtioGraphicsScanoutConfiguration` in `LabVMConfigurationFactory`).
nonisolated enum GuestDisplayMetrics {
    static let scanoutWidthPixels = 1280
    static let scanoutHeightPixels = 720

    static var scanoutSize: CGSize {
        CGSize(width: scanoutWidthPixels, height: scanoutHeightPixels)
    }
}
