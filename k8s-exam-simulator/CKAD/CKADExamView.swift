//
//  CKADExamView.swift
//  k8s-exam-simulator
//

import SwiftUI

struct CKADExamView: View {
    var session: CKADExamSession
    var labManager: LabManager

    var body: some View {
        Group {
            switch session.status {
            case .notStarted:
                CKADPreStartView(session: session, labManager: labManager)
            case .running:
                CKADRunningView(session: session, labManager: labManager)
            case .finished:
                CKADResultsView(session: session, labManager: labManager)
            }
        }
        .onChange(of: session.status) { oldStatus, newStatus in
            if oldStatus == .running, newStatus == .finished {
                Task { @MainActor in
                    await labManager.stop()
                }
            }
        }
    }
}

// MARK: - Pre-start screen

private struct CKADPreStartView: View {
    var session: CKADExamSession
    var labManager: LabManager

    @State private var selectedPaper: CKADExamPaper = .practiceSetA

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            VStack(spacing: 8) {
                Text("CKAD Exam Simulator")
                    .font(.largeTitle.weight(.bold))
                Text("\(CKADQuestionBank.questionCount(for: selectedPaper)) questions · \(Self.formatExamDuration(CKADQuestionBank.examDurationSeconds(for: selectedPaper))) · self-graded")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Practice set")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("Practice set", selection: $selectedPaper) {
                    ForEach(CKADExamPaper.allCases) { paper in
                        Text("\(paper.shortTitle) — \(CKADQuestionBank.questionCount(for: paper)) questions")
                            .tag(paper)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 380, alignment: .leading)
                Text(selectedPaper.blurb)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 380, alignment: .leading)

            domainTable

            vmStatusRow

            Text("Run `kubectl create namespace ckad` in the console before starting.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("Start Exam") {
                session.startExam(paper: selectedPaper)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(labManager.phase != .running)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private static func formatExamDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        if h > 0, m > 0 { return "\(h) hr \(m) min" }
        if h > 0 { return "\(h) hr" }
        return "\(m) min"
    }

    private var domainTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(CKADDomain.allCases, id: \.self) { domain in
                HStack(spacing: 12) {
                    Circle()
                        .fill(domain.color)
                        .frame(width: 8, height: 8)
                    Text(domain.rawValue)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(domain.weightPercent) %")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 16)
                if domain != CKADDomain.allCases.last {
                    Divider()
                }
            }
        }
        .background(.quaternary.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: 380)
    }

    private var vmStatusRow: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(phaseColor)
                .frame(width: 8, height: 8)
            Text("VM: \(labManager.phase.rawValue)")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            if labManager.phase == .idle || labManager.phase == .failed {
                Button("Start VM") {
                    Task { await labManager.start() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if labManager.phase == .running {
                Button("Stop VM") {
                    Task { await labManager.stop() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: 380)
    }

    private var phaseColor: Color {
        switch labManager.phase {
        case .running:                                   return .green
        case .starting, .stopping, .pausing, .resuming: return .yellow
        case .paused:                                    return .orange
        case .failed:                                    return .red
        case .idle:                                      return .gray
        }
    }
}

// MARK: - Running exam chrome (single column + VM split)

private struct CKADExamStatsRow: View {
    let session: CKADExamSession

    var body: some View {
        HStack(spacing: 0) {
            statCell(label: "Done", value: session.completedCount, color: .green)
            Divider()
            statCell(label: "Flag", value: session.flaggedCount, color: .orange)
            Divider()
            statCell(label: "Left", value: session.unattemptedCount, color: .secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
    }

    private func statCell(label: String, value: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

#if DEBUG
/// Manual VM power controls for development; hidden in Release exam builds.
private struct CKADExamVMStrip: View {
    var labManager: LabManager

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("VM")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Circle()
                    .fill(phaseColor)
                    .frame(width: 7, height: 7)
                Text(labManager.phase.rawValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Start") {
                    Task { await labManager.start() }
                }
                .disabled(!canStartVM)

                Button("Stop") {
                    Task { await labManager.stop() }
                }
                .disabled(!canStopVM)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if let err = labManager.lastErrorDescription {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var phaseColor: Color {
        switch labManager.phase {
        case .running:                                   return .green
        case .starting, .stopping, .pausing, .resuming: return .yellow
        case .paused:                                    return .orange
        case .failed:                                    return .red
        case .idle:                                      return .gray
        }
    }

    private var canStartVM: Bool {
        labManager.phase == .idle || labManager.phase == .failed
    }

    private var canStopVM: Bool {
        labManager.phase == .running || labManager.phase == .paused
            || labManager.phase == .pausing || labManager.phase == .resuming
    }
}
#endif

// MARK: - Running screen

private struct CKADRunningView: View {
    /// Fixed exam column width (not user-resizable; guest pane gets the rest).
    private static let examSidebarWidth: CGFloat = 280

    var session: CKADExamSession
    var labManager: LabManager

    @State private var showFinishConfirm = false
    @State private var isSerialExpanded = false

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                examLeadingColumn
                    .frame(width: Self.examSidebarWidth)
                Divider()
                vmAndSerialColumn
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("CKAD Exam")
        .confirmationDialog(
            "Finish exam?",
            isPresented: $showFinishConfirm,
            titleVisibility: .visible
        ) {
            Button("Finish Exam", role: .destructive) { session.finishExam() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your answers will be locked. You can still review questions afterwards. The lab VM will stop to save resources.")
        }
    }

    private var examLeadingColumn: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                Text(session.remainingTimeString)
                    .font(.system(.title, design: .monospaced).weight(.semibold))
                    .foregroundStyle(runningTimerColor)
                Spacer(minLength: 8)
                Button("Finish Exam") {
                    showFinishConfirm = true
                }
                .buttonStyle(.bordered)
                .tint(.red)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()
            CKADExamStatsRow(session: session)
            Divider()
            #if DEBUG
            CKADExamVMStrip(labManager: labManager)
            Divider()
            #endif

            Group {
                if let id = session.selectedQuestionID,
                   let question = session.questions.first(where: { $0.id == id }),
                   let index = session.questions.firstIndex(where: { $0.id == id }) {
                    CKADQuestionDetailView(
                        question: question,
                        questionNumber: index + 1,
                        totalQuestions: session.questions.count,
                        canGoPrevious: session.canSelectPreviousQuestion,
                        canGoNext: session.canSelectNextQuestion,
                        status: session.questionStatuses[id] ?? .unattempted,
                        answersRevealed: session.attemptHasEnded,
                        labManager: labManager,
                        session: session,
                        onPreviousQuestion: { session.selectPreviousQuestion() },
                        onNextQuestion: { session.selectNextQuestion() },
                        onToggleFlag: { session.toggleFlag(for: id) },
                        onMarkComplete: { session.markComplete(for: id) }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    ContentUnavailableView(
                        "No question selected",
                        systemImage: "list.bullet.rectangle",
                        description: Text("Start the exam again if this persists.")
                    )
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var runningTimerColor: Color {
        if session.remainingSeconds <= 600 { return .red }
        if session.remainingSeconds <= 1800 { return .orange }
        return .primary
    }

    private var vmAndSerialColumn: some View {
        VStack(spacing: 0) {
            labGuestDisplayPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            DisclosureGroup(isExpanded: $isSerialExpanded) {
                SerialTerminalView(
                    consoleOutput: labManager.consoleOutput,
                    onSendKey: { labManager.sendKeyEvent(characters: $0) }
                )
                .frame(minHeight: 140, idealHeight: 220)
            } label: {
                Text("Serial console (hvc0)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                            "This Mac started the VM without a virtual GPU. Expand “Serial console (hvc0)” below for kubectl; use Firefox in the guest when the display path is available."
                        )
                    )
                } else {
                    ContentUnavailableView(
                        "VM not running",
                        systemImage: "display.trianglebadge.exclamationmark",
                        description: Text("Start the VM from the exam column (Start) before the exam.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minHeight: 200)
    }
}

// MARK: - Results screen

private struct CKADResultsView: View {
    var session: CKADExamSession
    var labManager: LabManager

    @State private var batchAutoChecking = false

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            VStack(spacing: 8) {
                Text("Exam Complete")
                    .font(.largeTitle.weight(.bold))
                if let paper = session.activePaper {
                    Text(paper.shortTitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text("Time used: \(session.usedTimeString)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            scoreBadge

            examOutcomeSummary

            batchAutoChecksRow

            domainBreakdown

            HStack(spacing: 16) {
                Button("Review Questions") { session.reviewExam() }
                    .buttonStyle(.bordered)
                Button("New Exam") { session.resetExam() }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var scoreBadge: some View {
        VStack(spacing: 8) {
            Text("\(session.selfReportedScorePercent) %")
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .foregroundStyle(scoreColor)
            Text("Practice score (domain-weighted)")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let autoPct = session.autoCheckPassRatePercent {
                Text("\(autoPct)% checks passed")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(autoCheckScoreColor(autoPct))
                Text("Across all auto-check commands that ran")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private var batchAutoChecksRow: some View {
        if session.questionCountWithGradingChecks > 0 {
            VStack(spacing: 8) {
                Button {
                    batchAutoChecking = true
                    Task { @MainActor in
                        await CKADSerialGradingRunner.runAllChecks(
                            questions: session.questions,
                            session: session,
                            labManager: labManager
                        )
                        batchAutoChecking = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        if batchAutoChecking {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(batchAutoChecking ? "Running auto-checks…" : "Run all auto-checks (\(session.questionCountWithGradingChecks) tasks)")
                    }
                    .frame(minWidth: 280)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(
                    batchAutoChecking
                        || labManager.phase != .running
                        || labManager.isSerialGradingBusy
                )
                if labManager.phase != .running {
                    Text("Start the lab VM (exam column) so checks run inside the guest cluster.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: 480)
        }
    }

    private var examOutcomeSummary: some View {
        VStack(spacing: 6) {
            HStack {
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Text("Questions completed: ")
                    Text("\(session.completedCount)").fontWeight(.semibold)
                    Text(" / ")
                    Text("\(session.questions.count)").fontWeight(.semibold)
                }
                .font(.subheadline)
                Spacer(minLength: 0)
            }
            if session.autoChecksTotalAggregate > 0 {
                HStack {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        Text("Auto-checks passed: ")
                        Text("\(session.autoChecksPassedAggregate)").fontWeight(.semibold)
                        Text(" / ")
                        Text("\(session.autoChecksTotalAggregate)").fontWeight(.semibold)
                        Text(" across ")
                        Text("\(session.autoGradedQuestionCount)").fontWeight(.semibold)
                        Text(" question(s).")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            } else if session.questionCountWithGradingChecks == 0 {
                Text("This paper has no bundled auto-checks yet.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            } else {
                Text("No auto-checks have run yet. Use Run all auto-checks above (VM running), or Run auto-checks on each question while reviewing.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: 480)
    }

    private var scoreColor: Color {
        let s = session.selfReportedScorePercent
        if s >= 66 { return .green }
        if s >= 50 { return .orange }
        return .red
    }

    private func autoCheckScoreColor(_ percent: Int) -> Color {
        if percent >= 80 { return .green }
        if percent >= 50 { return .orange }
        return .red
    }

    private var domainBreakdown: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("By domain")
                .font(.headline)
                .padding(.horizontal, 4)
            ForEach(CKADDomain.allCases, id: \.self) { domain in
                domainRow(domain)
            }
        }
        .frame(maxWidth: 480)
        .padding(16)
        .background(.quaternary.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func domainRow(_ domain: CKADDomain) -> some View {
        let domainQuestions = session.questions.filter { $0.domain == domain }
        return HStack(spacing: 12) {
            Text(domain.rawValue)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                ForEach(domainQuestions) { q in
                    questionDot(for: q.id)
                }
            }
        }
    }

    private func questionDot(for id: UUID) -> some View {
        let color: Color = {
            switch session.questionStatuses[id] {
            case .completed: return .green
            case .flagged:   return .orange
            default:         return .gray.opacity(0.4)
            }
        }()
        return Circle().fill(color).frame(width: 14, height: 14)
    }
}
