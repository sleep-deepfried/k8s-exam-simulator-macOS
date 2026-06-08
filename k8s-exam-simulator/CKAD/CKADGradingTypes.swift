//
//  CKADGradingTypes.swift
//  k8s-exam-simulator
//

import Foundation

/// Machine-checkable assertion (run inside the guest via serial `bash -lc` in MVP).
enum CKADGradingCheckKind: String, Codable, Sendable, Equatable {
    /// Run `command` in bash; compare exit code to `expectExitCode`.
    case scriptExit
}

struct CKADGradingCheck: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let kind: CKADGradingCheckKind
    /// Shell command as passed to `bash -lc` (avoid unescaped single quotes; prefer double quotes inside).
    let command: String
    let expectExitCode: Int
    let timeoutSeconds: TimeInterval

    init(
        id: UUID = UUID(),
        kind: CKADGradingCheckKind = .scriptExit,
        command: String,
        expectExitCode: Int = 0,
        timeoutSeconds: TimeInterval = 45
    ) {
        self.id = id
        self.kind = kind
        self.command = command
        self.expectExitCode = expectExitCode
        self.timeoutSeconds = timeoutSeconds
    }
}

struct CKADGradingCheckResult: Sendable, Equatable {
    let checkId: UUID
    let command: String
    let passed: Bool
    let observedExitCode: Int?
    let message: String
}

/// Outcome of running all checks for one question (stored on ``CKADExamSession``).
struct CKADAutoGradeOutcome: Sendable, Equatable {
    let checkResults: [CKADGradingCheckResult]
    let finishedAt: Date

    var passedCount: Int { checkResults.filter(\.passed).count }
    var totalCount: Int { checkResults.count }
    var allPassed: Bool { totalCount > 0 && passedCount == totalCount }
}
