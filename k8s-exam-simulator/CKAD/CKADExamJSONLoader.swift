//
//  CKADExamJSONLoader.swift
//  k8s-exam-simulator
//

import Foundation

enum CKADExamJSONError: Error, Equatable {
    case unknownDomain(String)
    case invalidQuestionUUID(String)
    case missingBundleResource(String)
    case unsupportedGradingKind(String)
}

/// Loads bundled CKAD practice JSON decks from ``Resources/Exams/`` (e.g. `ckad-practice-exam.json`, `ckad-practice-exam-2.json`).
enum CKADExamJSONLoader {

    private static let resourceExtension = "json"

    /// Base name (without `.json`) of the bundle resource for JSON-backed papers; `nil` for Set A.
    static func bundleResourceBaseName(for paper: CKADExamPaper) -> String? {
        switch paper {
        case .practiceSetA:
            return nil
        case .practiceSetB:
            return "ckad-practice-exam"
        case .practiceSet2:
            return "ckad-practice-exam-2"
        }
    }

    /// Decodes the on-disk practice exam format (`schemaVersion` + `paper` + `questions`).
    static func decodePaper(from data: Data) throws -> [CKADQuestion] {
        let doc = try JSONDecoder().decode(CKADExamPaperDocument.self, from: data)
        return try doc.questions.map { try $0.toCKADQuestion() }
    }

    /// URL for a JSON-backed paper in the app bundle, or `nil` if missing / not a JSON paper.
    static func examJSONURL(for paper: CKADExamPaper) -> URL? {
        guard let baseName = bundleResourceBaseName(for: paper) else { return nil }
        let bundle = Bundle(for: BundleLocator.self)
        let subdirs = ["Exams", "Resources/Exams"]
        for sub in subdirs {
            if let url = bundle.url(forResource: baseName, withExtension: resourceExtension, subdirectory: sub) {
                return url
            }
        }
        return bundle.url(forResource: baseName, withExtension: resourceExtension)
    }

    /// Loads questions for a JSON-backed paper (Set B, Set 2, …). Throws if the file is missing or invalid.
    static func loadExamQuestionsThrowing(for paper: CKADExamPaper) throws -> [CKADQuestion] {
        guard bundleResourceBaseName(for: paper) != nil else {
            throw CKADExamJSONError.missingBundleResource("paper has no JSON deck")
        }
        guard let url = examJSONURL(for: paper) else {
            let name = bundleResourceBaseName(for: paper) ?? "unknown"
            throw CKADExamJSONError.missingBundleResource("\(name).\(resourceExtension)")
        }
        let data = try Data(contentsOf: url)
        return try decodePaper(from: data)
    }

    static func loadExamQuestions(for paper: CKADExamPaper) -> [CKADQuestion]? {
        guard bundleResourceBaseName(for: paper) != nil else { return nil }
        return try? loadExamQuestionsThrowing(for: paper)
    }

    /// Loads Set B questions from the app bundle, or throws if the file is missing or invalid.
    static func loadPracticeExamThrowing() throws -> [CKADQuestion] {
        try loadExamQuestionsThrowing(for: .practiceSetB)
    }

    static func loadPracticeExam() -> [CKADQuestion]? {
        try? loadPracticeExamThrowing()
    }

    /// Exam duration from bundled JSON (`paper.defaultTimeLimitSeconds`), or **7200** if missing.
    static func examDurationSeconds(for paper: CKADExamPaper) -> Int {
        switch paper {
        case .practiceSetA:
            return 7200
        case .practiceSetB, .practiceSet2:
            guard let url = examJSONURL(for: paper),
                  let data = try? Data(contentsOf: url),
                  let root = try? JSONDecoder().decode(CKADExamPaperRootForDuration.self, from: data) else {
                return 7200
            }
            return root.paper?.defaultTimeLimitSeconds ?? 7200
        }
    }
}

// MARK: - Decodable document

private struct CKADExamPaperDocument: Decodable {
    let schemaVersion: Int
    let paper: CKADExamPaperMeta?
    let questions: [CKADExamJSONQuestion]

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case paper
        case questions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        paper = try c.decodeIfPresent(CKADExamPaperMeta.self, forKey: .paper)
        questions = try c.decode([CKADExamJSONQuestion].self, forKey: .questions)
    }
}

private struct CKADExamPaperMeta: Decodable {
    let id: String?
    let title: String?
    let defaultTimeLimitSeconds: Int?
}

/// Decodes only `paper.defaultTimeLimitSeconds` for ``examDurationSeconds(for:)``.
private struct CKADExamPaperRootForDuration: Decodable {
    let paper: CKADExamPaperMeta?
}

private struct CKADExamJSONQuestion: Decodable {
    let order: Int
    let id: String
    let title: String
    let domain: String
    let primaryNamespace: String
    let stem: String
    let hint: String
    let verificationScript: String
    let docsURL: String?
    let checks: [CKADExamJSONGradingCheck]?
    let solutionBlocks: [CKADExamJSONSolutionBlock]

    func toCKADQuestion() throws -> CKADQuestion {
        guard let uuid = UUID(uuidString: id) else {
            throw CKADExamJSONError.invalidQuestionUUID(id)
        }
        guard let domainEnum = CKADDomain(domainKey: domain) else {
            throw CKADExamJSONError.unknownDomain(domain)
        }
        let docs = docsURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let docsFinal: String? = (docs == nil || docs?.isEmpty == true) ? nil : docs
        let ref = Self.formatSolutionBlocks(solutionBlocks)
        let gradingModel: [CKADGradingCheck]?
        if let checks, !checks.isEmpty {
            gradingModel = try checks.map { try $0.toModel() }
        } else {
            gradingModel = nil
        }
        return CKADQuestion(
            id: uuid,
            domain: domainEnum,
            title: title,
            namespace: primaryNamespace,
            task: stem,
            hint: hint,
            verificationScript: verificationScript,
            docsURL: docsFinal,
            referenceSolution: ref.isEmpty ? nil : ref,
            gradingChecks: gradingModel
        )
    }

    private static func formatSolutionBlocks(_ blocks: [CKADExamJSONSolutionBlock]) -> String {
        blocks.map(\.renderedLine).joined(separator: "\n\n")
    }
}

private struct CKADExamJSONGradingCheck: Decodable {
    let id: String?
    let kind: String
    let command: String
    let expectExitCode: Int?
    let timeoutSeconds: Double?

    func toModel() throws -> CKADGradingCheck {
        guard kind == CKADGradingCheckKind.scriptExit.rawValue else {
            throw CKADExamJSONError.unsupportedGradingKind(kind)
        }
        let uuid = id.flatMap(UUID.init(uuidString:)) ?? UUID()
        return CKADGradingCheck(
            id: uuid,
            kind: .scriptExit,
            command: command,
            expectExitCode: expectExitCode ?? 0,
            timeoutSeconds: timeoutSeconds ?? 45
        )
    }
}

private struct CKADExamJSONSolutionBlock: Decodable {
    let type: String
    let language: String?
    let value: String

    var renderedLine: String {
        switch type {
        case "code":
            if let lang = language, !lang.isEmpty {
                return "```\(lang)\n\(value)\n```"
            }
            return "```\n\(value)\n```"
        default:
            return value
        }
    }
}

private extension CKADDomain {
    init?(domainKey: String) {
        switch domainKey {
        case "applicationDesignAndBuild": self = .applicationDesignAndBuild
        case "applicationDeployment": self = .applicationDeployment
        case "observabilityAndMaintenance": self = .observabilityAndMaintenance
        case "configEnvSecurity": self = .configEnvSecurity
        case "servicesAndNetworking": self = .servicesAndNetworking
        default: return nil
        }
    }
}

private final class BundleLocator {}
