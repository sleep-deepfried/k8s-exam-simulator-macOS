//
//  ContentView.swift
//  k8s-exam-simulator
//

import SwiftUI

enum AppMode: Equatable {
    case home
    case playground
    case ckadExam
}

struct ContentView: View {
    @State private var labManager = LabManager()
    @State private var examSession = CKADExamSession()
    @State private var appMode: AppMode = .home

    var body: some View {
        Group {
            if !labManager.isVirtualizationSupported {
                ContentUnavailableView {
                    Label("Virtualization unavailable", systemImage: "xmark.octagon.fill")
                } description: {
                    Text(
                        "This app needs Apple Silicon and a macOS build that supports Virtualization.framework Linux guests."
                    )
                }
            } else {
                switch appMode {
                case .home:
                    HomeView(onSelect: { appMode = $0 })
                case .playground:
                    KubernetesPlaygroundView(labManager: labManager)
                case .ckadExam:
                    CKADExamView(session: examSession, labManager: labManager)
                }
            }
        }
        .frame(minWidth: 880, minHeight: 560)
        .toolbar {
            if appMode != .home {
                ToolbarItem(placement: .navigation) {
                    Button {
                        appMode = .home
                    } label: {
                        Label("Home", systemImage: "house")
                    }
                }
            }
        }
        .onAppear {
            labManager.applyBundledDefaultsIfNeeded()
        }
        .onChange(of: appMode) { _, newMode in
            guard newMode != .home else { return }
            Task { await labManager.start() }
        }
    }
}

#Preview {
    ContentView()
}
