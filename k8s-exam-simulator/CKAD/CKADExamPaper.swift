//
//  CKADExamPaper.swift
//  k8s-exam-simulator
//

import Foundation

/// Which fixed question bank the learner selects before **Start Exam**.
enum CKADExamPaper: String, CaseIterable, Identifiable, Sendable {
    case practiceSetA
    case practiceSetB
    case practiceSet2

    var id: String { rawValue }

    /// Short label for segmented control / menus.
    var shortTitle: String {
        switch self {
        case .practiceSetA: return "Set A"
        case .practiceSetB: return "Set B"
        case .practiceSet2: return "Set 2"
        }
    }

    /// Longer description under the picker.
    var blurb: String {
        switch self {
        case .practiceSetA:
            return "Practice paper A (Swift bank; same default timing as JSON papers)."
        case .practiceSetB:
            return "Practice paper B — `ckad-practice-exam.json` in the app bundle (21 items)."
        case .practiceSet2:
            return "Practice paper 2 — `ckad-practice-exam-2.json` in the app bundle (20 items)."
        }
    }
}
