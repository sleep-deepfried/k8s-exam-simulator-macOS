//
//  VirtualMachineDisplayView.swift
//  k8s-exam-simulator
//

import AppKit
import SwiftUI
import Virtualization

/// Hosts `VZVirtualMachineView` and scales it to **fit** the host frame (aspect fit, centered, clipped). Scale is capped at **1×** so a large pane does not upscale the guest (avoids an oversized / “zoomed” desktop).
final class AutofitVZDisplayContainer: NSView {
    let vmView: VZVirtualMachineView = {
        let view = VZVirtualMachineView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.capturesSystemKeys = false
        if #available(macOS 14.0, *) {
            view.automaticallyReconfiguresDisplay = true
        }
        return view
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(vmView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let guest = GuestDisplayMetrics.scanoutSize
        let bw = bounds.width
        let bh = bounds.height
        guard guest.width > 0, guest.height > 0, bw > 0, bh > 0 else { return }

        let fitScale = min(bw / guest.width, bh / guest.height)
        let scale = min(fitScale, 1.0)
        let vw = guest.width * scale
        let vh = guest.height * scale
        let x = (bw - vw) / 2
        let y = (bh - vh) / 2
        vmView.frame = NSRect(x: x, y: y, width: vw, height: vh)
    }
}

/// Wraps `VZVirtualMachineView` for SwiftUI (Linux framebuffer + USB keyboard/pointer from VM config).
struct VirtualMachineDisplayView: NSViewRepresentable {
    var virtualMachine: VZVirtualMachine?

    func makeNSView(context: Context) -> NSView {
        AutofitVZDisplayContainer()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let container = nsView as? AutofitVZDisplayContainer else { return }
        container.vmView.virtualMachine = virtualMachine
    }
}
