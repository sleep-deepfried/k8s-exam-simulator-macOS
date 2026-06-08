//
//  HomeView.swift
//  k8s-exam-simulator
//

import SwiftUI

struct HomeView: View {
    let onSelect: (AppMode) -> Void

    var body: some View {
        VStack(spacing: 48) {
            Spacer()

            VStack(spacing: 8) {
                Text("k8s Exam Simulator")
                    .font(.largeTitle.weight(.bold))
                Text("What would you like to do?")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 24) {
                ModeCard(
                    icon: "terminal",
                    title: "Kubernetes Playground",
                    description: "Practice kubectl commands against a live single-node Kubernetes cluster. Start, stop, and break the cluster whenever you like.",
                    action: "Open Playground",
                    color: .blue
                ) {
                    onSelect(.playground)
                }

                ModeCard(
                    icon: "doc.text.below.ecg",
                    title: "CKAD Exam Simulator",
                    description: "Timed CKAD practice sets (Swift + JSON banks), optional serial auto-checks, and a domain-weighted practice score from questions you mark complete.",
                    action: "Go to Exam",
                    color: .purple
                ) {
                    onSelect(.ckadExam)
                }
            }

            Spacer()
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Mode card

private struct ModeCard: View {
    let icon: String
    let title: String
    let description: String
    let action: String
    let color: Color
    let onTap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(color)

            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.title2.weight(.semibold))
                Text(description)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Button(action: onTap) {
                Text(action)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(color)
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 320)
        .frame(minHeight: 260)
        .background(.quaternary.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(.separator, lineWidth: 1)
        }
    }
}
