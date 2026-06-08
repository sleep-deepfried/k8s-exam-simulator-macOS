//
//  CKADSerialGradingRunner.swift
//  k8s-exam-simulator
//
//  **MVP:** runs `bash -lc` lines over the virtio console and parses `echo GRADER_DONE_<marker> $?`.
//  **Limits:** fragile if the user types concurrently, login prompts differ, or commands contain fragile quoting.
//  **Upgrade path:** run checks over SSH or an in-guest agent for clean stdout/stderr (see golden-disk / guest bootstrap docs).
//

import Foundation

enum CKADSerialGradingRunner {

    /// Wraps `command` in `bash -lc` and appends a unique sentinel line carrying `$?`.
    nonisolated static func wrapBashCommand(_ command: String, marker: String) -> String {
        let escaped = command.replacingOccurrences(of: "'", with: "'\\''")
        return "bash -lc '\(escaped); echo GRADER_DONE_\(marker) $?'"
    }

    /// Parses the last `GRADER_DONE_<marker> <exit>` in `console` (guest serial capture).
    nonisolated static func parseLastSentinelExit(console: String, marker: String) -> Int? {
        let token = "GRADER_DONE_\(marker)"
        guard let range = console.range(of: token, options: .backwards) else { return nil }
        var tail = String(console[range.upperBound...])
        while let first = tail.first, first.isWhitespace {
            tail.removeFirst()
        }
        var digits = ""
        for ch in tail {
            if ch == "-" && digits.isEmpty {
                digits.append(ch)
            } else if ch.isNumber {
                digits.append(ch)
            } else {
                break
            }
        }
        return Int(digits)
    }

    /// Runs each ``CKADGradingCheck`` sequentially over the guest serial. Returns `nil` if there are no checks.
    @MainActor
    static func runChecks(question: CKADQuestion, labManager: LabManager) async -> CKADAutoGradeOutcome? {
        guard let checks = question.gradingChecks, !checks.isEmpty else { return nil }
        guard labManager.phase == .running else { return nil }

        labManager.isSerialGradingBusy = true
        defer { labManager.isSerialGradingBusy = false }

        var results: [CKADGradingCheckResult] = []

        for check in checks {
            let marker = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let line = wrapBashCommand(check.command, marker: marker)
            labManager.sendSerialLine(line)

            let deadline = Date().addingTimeInterval(check.timeoutSeconds)
            var observed: Int?
            while Date() < deadline {
                if Task.isCancelled {
                    break
                }
                observed = parseLastSentinelExit(console: labManager.consoleOutput, marker: marker)
                if observed != nil {
                    break
                }
                try? await Task.sleep(for: .milliseconds(200))
            }

            let passed = observed == check.expectExitCode
            let message: String
            if observed == nil {
                message = "Timeout waiting for sentinel (>\(Int(check.timeoutSeconds))s)."
            } else if passed {
                message = "Exit code \(observed!) matches expected \(check.expectExitCode)."
            } else {
                message = "Exit code \(observed!) does not match expected \(check.expectExitCode)."
            }
            results.append(
                CKADGradingCheckResult(
                    checkId: check.id,
                    command: check.command,
                    passed: passed,
                    observedExitCode: observed,
                    message: message
                )
            )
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
