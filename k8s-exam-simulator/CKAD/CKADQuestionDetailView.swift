//
//  CKADQuestionDetailView.swift
//  k8s-exam-simulator
//

import AppKit
import SwiftUI

struct CKADQuestionDetailView: View {
    let question: CKADQuestion
    let questionNumber: Int
    let totalQuestions: Int
    let canGoPrevious: Bool
    let canGoNext: Bool
    let status: CKADExamSession.QuestionStatus
    /// After the exam attempt ends (timer or Finish), show reference solutions and verification scripts; while `false`, hide them.
    let answersRevealed: Bool
    var labManager: LabManager
    var session: CKADExamSession
    let onPreviousQuestion: () -> Void
    let onNextQuestion: () -> Void
    let onToggleFlag: () -> Void
    let onMarkComplete: () -> Void

    @State private var showHint = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                taskSection
                if answersRevealed {
                    referenceSolutionSection
                    verificationSection
                } else {
                    examIntegrityNote
                }
                autoGradeSection
                actionRow
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            domainPill
                .layoutPriority(-1)
            Spacer(minLength: 8)
            questionNavCluster
                .layoutPriority(1)
            Button("Hint") {
                showHint = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .popover(isPresented: $showHint, arrowEdge: .top) {
                hintPopover
            }
        }
    }

    /// Prev / counter / next — kept at intrinsic width so “Question N of M” never letter-wraps when the domain pill is wide.
    private var questionNavCluster: some View {
        HStack(spacing: 4) {
            Button {
                onPreviousQuestion()
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!canGoPrevious)
            .accessibilityLabel("Previous question")

            Text("Question \(questionNumber) of \(totalQuestions)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Button {
                onNextQuestion()
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!canGoNext)
            .accessibilityLabel("Next question")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var domainPill: some View {
        Text(question.domain.rawValue)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(question.domain.color.opacity(0.15))
            .foregroundStyle(question.domain.color)
            .clipShape(Capsule())
            .frame(maxWidth: 280, alignment: .leading)
    }

    private var hintPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hint")
                .font(.headline)
            Text(question.hint)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
            if let url = question.docsURL {
                Link("Official docs ↗", destination: URL(string: url)!)
                    .font(.caption)
            }
        }
        .padding(16)
        .frame(maxWidth: 420)
    }

    // MARK: - Task

    private var taskSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question.title)
                .font(.title2.weight(.semibold))
            Text("Namespace: \(question.namespace)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            Text(question.task)
                .font(.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var examIntegrityNote: some View {
        Text("Reference solutions and verification commands are hidden until you finish the exam.")
            .font(.caption)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var referenceSolutionSection: some View {
        if let ref = question.referenceSolution, !ref.isEmpty {
            DisclosureGroup {
                Text(ref)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                Text("Practice solution")
                    .font(.subheadline.weight(.semibold))
            }
        }
    }

    // MARK: - Auto-grade (serial MVP)

    private var hasGradingChecks: Bool {
        guard let checks = question.gradingChecks else { return false }
        return !checks.isEmpty
    }

    private var autoGradeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Auto-checks")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if session.gradingInFlightQuestionId == question.id {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if hasGradingChecks {
                Text("Runs commands in the guest VM over the serial console. Start the VM; avoid typing in the console while checks run.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Run auto-checks") {
                    Task { @MainActor in
                        session.beginGrading(for: question.id)
                        defer { session.endGrading() }
                        if let outcome = await CKADSerialGradingRunner.runChecks(question: question, labManager: labManager) {
                            session.recordAutoGrade(questionId: question.id, outcome: outcome)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(
                    labManager.phase != .running
                        || labManager.isSerialGradingBusy
                        || session.gradingInFlightQuestionId != nil
                )
            } else {
                Text("No auto-checks for this question.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if let outcome = session.questionAutoGrades[question.id] {
                VStack(alignment: .leading, spacing: 6) {
                    Text(
                        outcome.allPassed
                            ? "All \(outcome.totalCount) check(s) passed."
                            : "\(outcome.passedCount) / \(outcome.totalCount) check(s) passed."
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(outcome.allPassed ? .green : .orange)

                    ForEach(outcome.checkResults, id: \.checkId) { row in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: row.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(row.passed ? .green : .red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.command)
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                                Text(row.message)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: - Action row

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                onToggleFlag()
            } label: {
                Label(status == .flagged ? "Unflag" : "Flag", systemImage: "flag")
            }
            .buttonStyle(.bordered)
            .tint(status == .flagged ? .orange : nil)
            .disabled(answersRevealed || status == .completed)

            Button {
                onMarkComplete()
            } label: {
                Label("Mark Complete", systemImage: "checkmark.circle")
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(answersRevealed || status == .completed)

            if status == .completed {
                Label("Completed", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline.weight(.medium))
            }
        }
    }

    // MARK: - Verification

    private var verificationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Verification")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(question.verificationScript, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text(question.verificationScript)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}
