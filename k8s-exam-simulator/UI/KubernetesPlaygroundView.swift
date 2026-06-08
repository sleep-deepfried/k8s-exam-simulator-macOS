//
//  KubernetesPlaygroundView.swift
//  k8s-exam-simulator
//

import SwiftUI

struct KubernetesPlaygroundView: View {
    var labManager: LabManager

    @State private var showGuestSetup = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VSplitView {
                labGuestDisplayPane
                VStack(spacing: 0) {
                    HStack {
                        Text("Serial console (hvc0)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    Divider()
                    SerialTerminalView(
                        consoleOutput: labManager.consoleOutput,
                        onSendKey: { labManager.sendKeyEvent(characters: $0) }
                    )
                }
                .frame(minHeight: 160)
            }
            .navigationTitle("Lab VM")
        }
        .sheet(isPresented: $showGuestSetup) {
            GuestSetupSheet()
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        Form {
            Section("Status") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(phaseColor)
                        .frame(width: 8, height: 8)
                    Text(labManager.phase.rawValue)
                        .foregroundStyle(.secondary)
                }

                if let err = labManager.lastErrorDescription {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("VM") {
                Button("Start") {
                    Task { await labManager.start() }
                }
                .disabled(!canStart)

                Button("Stop") {
                    Task { await labManager.stop() }
                }
                .disabled(!canStop)

                Button("Pause") {
                    Task { await labManager.pause() }
                }
                .disabled(!canPause)

                Button("Resume") {
                    Task { await labManager.resume() }
                }
                .disabled(!canResume)
            }

            Section("Lab") {
                Button("Break Lab") {
                    labManager.breakLab()
                }
                .disabled(!canBreakLab)

                Button("Clear Console") {
                    labManager.clearConsole()
                }
            }

            Section {
                Button("Guest Setup…") {
                    showGuestSetup = true
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Kubernetes Playground")
    }

    // MARK: - Computed state

    private var phaseColor: Color {
        switch labManager.phase {
        case .running:                                   return .green
        case .starting, .stopping, .pausing, .resuming: return .yellow
        case .paused:                                    return .orange
        case .failed:                                    return .red
        case .idle:                                      return .gray
        }
    }

    private var canStart: Bool {
        labManager.phase == .idle || labManager.phase == .failed
    }

    private var canStop: Bool {
        labManager.phase == .running || labManager.phase == .paused
            || labManager.phase == .pausing || labManager.phase == .resuming
    }

    private var canPause: Bool {
        labManager.phase == .running
    }

    private var canResume: Bool {
        labManager.phase == .paused
    }

    private var canBreakLab: Bool {
        labManager.phase == .running
    }

    private var labGuestDisplayPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Guest display (virtio GPU)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            Divider()
            Group {
                if labManager.phase == .running, labManager.hasVirtioFramebuffer {
                    VirtualMachineDisplayView(virtualMachine: labManager.virtualMachine)
                } else if labManager.phase == .running, !labManager.hasVirtioFramebuffer {
                    ContentUnavailableView(
                        "Serial-only mode",
                        systemImage: "cable.connector",
                        description: Text(
                            "The hypervisor did not attach a virtual GPU. Use the serial console below; rebuild or try another Mac for framebuffer + XFCE."
                        )
                    )
                } else {
                    ContentUnavailableView(
                        "VM not running",
                        systemImage: "display.trianglebadge.exclamationmark",
                        description: Text("Press Start in the sidebar.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minHeight: 200)
    }
}
