//
//  CKADGradingRunner.swift
//  k8s-exam-simulator
//
//  Runs a question's grading checks in the guest over the vsock agent channel and
//  records outcomes on the session. Deterministic exit codes — no serial scraping.
//

import Foundation

enum CKADGradingRunner {

    /// Runs every ``CKADGradingCheck`` for one question over vsock. Returns nil if there are no checks.
    @MainActor
    static func runChecks(question: CKADQuestion, labManager: LabManager) async -> CKADAutoGradeOutcome? {
        guard let checks = question.gradingChecks, !checks.isEmpty else { return nil }
        guard labManager.phase == .running else { return nil }

        labManager.isSerialGradingBusy = true
        defer { labManager.isSerialGradingBusy = false }

        var results: [CKADGradingCheckResult] = []
        for check in checks {
            if Task.isCancelled { break }
            let outcome = await labManager.runCommand(check.command, timeoutSeconds: check.timeoutSeconds)

            let passed: Bool
            let observed: Int?
            let message: String
            if let outcome {
                observed = outcome.exitCode
                passed = !outcome.timedOut && outcome.exitCode == check.expectExitCode
                if outcome.timedOut {
                    message = "Timed out after \(Int(check.timeoutSeconds))s."
                } else if passed {
                    message = "Exit code \(outcome.exitCode) matches expected \(check.expectExitCode)."
                } else {
                    message = "Exit code \(outcome.exitCode) does not match expected \(check.expectExitCode)."
                }
            } else {
                observed = nil
                passed = false
                message = "Grading agent unreachable — is the cluster running?"
            }

            results.append(CKADGradingCheckResult(
                checkId: check.id,
                command: check.command,
                passed: passed,
                observedExitCode: observed,
                message: message
            ))
        }
        return CKADAutoGradeOutcome(checkResults: results, finishedAt: Date())
    }

    /// Runs ``runChecks(question:labManager:)`` for every question that defines checks, in deck order.
    @MainActor
    static func runAllChecks(questions: [CKADQuestion], session: CKADExamSession, labManager: LabManager) async {
        guard labManager.phase == .running else { return }
        for question in questions {
            guard let checks = question.gradingChecks, !checks.isEmpty else { continue }
            session.beginGrading(for: question.id)
            defer { session.endGrading() }
            if let outcome = await runChecks(question: question, labManager: labManager) {
                session.recordAutoGrade(questionId: question.id, outcome: outcome)
            }
        }
    }
}
