//
//  CKADExamSession.swift
//  k8s-exam-simulator
//

import Foundation
import Observation

@MainActor
@Observable
final class CKADExamSession {

    enum ExamStatus {
        case notStarted, running, finished
    }

    enum QuestionStatus {
        case unattempted, flagged, completed
    }

    private static let defaultExamTotalSeconds = 7200

    private(set) var questions: [CKADQuestion] = []
    /// Paper the user chose on the pre-start screen; set when the exam starts.
    private(set) var activePaper: CKADExamPaper?
    /// True after `finishExam()` (timer end or manual finish), including while reviewing questions; cleared on `resetExam` / new `startExam`. Used to hide solutions until the attempt is over.
    private(set) var attemptHasEnded = false
    var status: ExamStatus = .notStarted
    var selectedQuestionID: UUID?
    var questionStatuses: [UUID: QuestionStatus] = [:]
    /// Total seconds for this attempt (from JSON metadata for JSON-backed papers, or default).
    private(set) var examTotalSeconds: Int = CKADExamSession.defaultExamTotalSeconds
    private(set) var remainingSeconds: Int = CKADExamSession.defaultExamTotalSeconds
    /// Auto-grader outcomes (serial MVP), keyed by question id.
    private(set) var questionAutoGrades: [UUID: CKADAutoGradeOutcome] = [:]
    /// Which question is currently running auto-checks (UI spinner).
    var gradingInFlightQuestionId: UUID?

    private var timerTask: Task<Void, Never>?

    init() {}

    // MARK: - Exam control

    func startExam(paper: CKADExamPaper) {
        guard status == .notStarted else { return }
        let deck = CKADQuestionBank.questions(for: paper).shuffled()
        guard !deck.isEmpty else { return }
        questions = deck
        activePaper = paper
        questionAutoGrades = [:]
        gradingInFlightQuestionId = nil
        attemptHasEnded = false
        examTotalSeconds = CKADQuestionBank.examDurationSeconds(for: paper)
        remainingSeconds = examTotalSeconds
        status = .running
        selectedQuestionID = questions.first?.id
        startTimer()
    }

    func finishExam() {
        guard status == .running else { return }
        stopTimer()
        attemptHasEnded = true
        status = .finished
    }

    func resetExam() {
        stopTimer()
        questions = []
        activePaper = nil
        status = .notStarted
        selectedQuestionID = nil
        questionStatuses = [:]
        questionAutoGrades = [:]
        gradingInFlightQuestionId = nil
        attemptHasEnded = false
        examTotalSeconds = Self.defaultExamTotalSeconds
        remainingSeconds = examTotalSeconds
    }

    func reviewExam() {
        guard status == .finished else { return }
        status = .running
        if selectedQuestionID == nil {
            selectedQuestionID = questions.first?.id
        }
    }

    // MARK: - Question interaction

    func selectQuestion(_ id: UUID) {
        selectedQuestionID = id
    }

    func selectPreviousQuestion() {
        guard let sid = selectedQuestionID,
              let idx = questions.firstIndex(where: { $0.id == sid }),
              idx > 0 else { return }
        selectedQuestionID = questions[idx - 1].id
    }

    func selectNextQuestion() {
        guard let sid = selectedQuestionID,
              let idx = questions.firstIndex(where: { $0.id == sid }),
              idx + 1 < questions.count else { return }
        selectedQuestionID = questions[idx + 1].id
    }

    var canSelectPreviousQuestion: Bool {
        guard let sid = selectedQuestionID,
              let idx = questions.firstIndex(where: { $0.id == sid }) else { return false }
        return idx > 0
    }

    var canSelectNextQuestion: Bool {
        guard let sid = selectedQuestionID,
              let idx = questions.firstIndex(where: { $0.id == sid }) else { return false }
        return idx + 1 < questions.count
    }

    func setStatus(_ newStatus: QuestionStatus, for id: UUID) {
        questionStatuses[id] = newStatus
    }

    func toggleFlag(for id: UUID) {
        switch questionStatuses[id] {
        case .flagged:
            questionStatuses[id] = .unattempted
        default:
            questionStatuses[id] = .flagged
        }
    }

    func markComplete(for id: UUID) {
        questionStatuses[id] = .completed
    }

    func beginGrading(for questionId: UUID) {
        gradingInFlightQuestionId = questionId
    }

    func endGrading() {
        gradingInFlightQuestionId = nil
    }

    func recordAutoGrade(questionId: UUID, outcome: CKADAutoGradeOutcome) {
        questionAutoGrades[questionId] = outcome
    }

    // MARK: - Computed stats

    var completedCount: Int {
        questionStatuses.values.filter { $0 == .completed }.count
    }

    var flaggedCount: Int {
        questionStatuses.values.filter { $0 == .flagged }.count
    }

    var unattemptedCount: Int {
        questions.count - questionStatuses.count
            + questionStatuses.values.filter { $0 == .unattempted }.count
    }

    /// Weighted score: per domain, (completedInDomain / totalInDomain) × domainWeight, summed.
    var selfReportedScorePercent: Int {
        var total = 0.0
        for domain in CKADDomain.allCases {
            let domainQuestions = questions.filter { $0.domain == domain }
            guard !domainQuestions.isEmpty else { continue }
            let completed = domainQuestions.filter { questionStatuses[$0.id] == .completed }.count
            total += (Double(completed) / Double(domainQuestions.count)) * Double(domain.weightPercent)
        }
        return Int(total.rounded())
    }

    var usedSeconds: Int {
        examTotalSeconds - remainingSeconds
    }

    /// Sum of passed checks / total checks across all questions that have been auto-graded at least once.
    var autoChecksPassedAggregate: Int {
        questionAutoGrades.values.reduce(0) { $0 + $1.passedCount }
    }

    var autoChecksTotalAggregate: Int {
        questionAutoGrades.values.reduce(0) { $0 + $1.totalCount }
    }

    /// Questions that have any auto-grade outcome stored.
    var autoGradedQuestionCount: Int {
        questionAutoGrades.count
    }

    /// How many questions in the current deck define at least one auto-check (from JSON / bank).
    var questionCountWithGradingChecks: Int {
        questions.filter { ($0.gradingChecks?.isEmpty == false) }.count
    }

    /// Overall pass rate across all recorded check rows, `nil` if no checks have been run yet.
    var autoCheckPassRatePercent: Int? {
        let total = autoChecksTotalAggregate
        guard total > 0 else { return nil }
        return Int((100.0 * Double(autoChecksPassedAggregate) / Double(total)).rounded())
    }

    // MARK: - Timer

    private func startTimer() {
        timerTask = Task { [weak self] in
            while let self, self.remainingSeconds > 0, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                self.remainingSeconds -= 1
            }
            if let self, self.remainingSeconds == 0, self.status == .running {
                self.finishExam()
            }
        }
    }

    private func stopTimer() {
        timerTask?.cancel()
        timerTask = nil
    }
}

// MARK: - Formatting helpers

extension CKADExamSession {
    var remainingTimeString: String {
        formatted(seconds: remainingSeconds)
    }

    var usedTimeString: String {
        formatted(seconds: usedSeconds)
    }

    private func formatted(seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        return String(format: "%d:%02d:%02d", h, m, s)
    }
}
