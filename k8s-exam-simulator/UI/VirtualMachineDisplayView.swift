//
//  VirtualMachineDisplayView.swift
//  k8s-exam-simulator
//
//  Hosts the in-guest XFCE desktop via the virtio-GPU framebuffer. Shown when the VM
//  started with an interactive display (see LabManager.hasVirtioFramebuffer).
//

import SwiftUI
import Virtualization

struct VirtualMachineDisplayView: NSViewRepresentable {
    var virtualMachine: VZVirtualMachine?

    func makeNSView(context: Context) -> VZVirtualMachineView {
        let view = VZVirtualMachineView()
        view.capturesSystemKeys = true
        view.virtualMachine = virtualMachine
        return view
    }

    func updateNSView(_ nsView: VZVirtualMachineView, context: Context) {
        if nsView.virtualMachine !== virtualMachine {
            nsView.virtualMachine = virtualMachine
        }
    }
}
