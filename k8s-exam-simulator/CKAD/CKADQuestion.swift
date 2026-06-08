//
//  CKADQuestion.swift
//  k8s-exam-simulator
//

import SwiftUI

enum CKADDomain: String, CaseIterable {
    case applicationDesignAndBuild   = "Application Design & Build"
    case applicationDeployment       = "Application Deployment"
    case observabilityAndMaintenance = "Observability & Maintenance"
    case configEnvSecurity           = "Config, Env & Security"
    case servicesAndNetworking       = "Services & Networking"

    var weightPercent: Int {
        switch self {
        case .applicationDesignAndBuild:   return 20
        case .applicationDeployment:       return 20
        case .observabilityAndMaintenance: return 15
        case .configEnvSecurity:           return 25
        case .servicesAndNetworking:       return 20
        }
    }

    var color: Color {
        switch self {
        case .applicationDesignAndBuild:   return .blue
        case .applicationDeployment:       return .green
        case .observabilityAndMaintenance: return .orange
        case .configEnvSecurity:           return .purple
        case .servicesAndNetworking:       return .cyan
        }
    }
}

struct CKADQuestion: Identifiable {
    let id: UUID
    let domain: CKADDomain
    let title: String
    let namespace: String
    let task: String
    let hint: String
    let verificationScript: String
    let docsURL: String?
    /// Optional formatted solution (e.g. from bundled JSON); shown in a disclosure below the task.
    let referenceSolution: String?
    /// Optional auto-grader checks (serial MVP); empty or nil means no **Run auto-checks** for this item.
    let gradingChecks: [CKADGradingCheck]?

    init(
        id: UUID = UUID(),
        domain: CKADDomain,
        title: String,
        namespace: String,
        task: String,
        hint: String,
        verificationScript: String,
        docsURL: String?,
        referenceSolution: String? = nil,
        gradingChecks: [CKADGradingCheck]? = nil
    ) {
        self.id = id
        self.domain = domain
        self.title = title
        self.namespace = namespace
        self.task = task
        self.hint = hint
        self.verificationScript = verificationScript
        self.docsURL = docsURL
        self.referenceSolution = referenceSolution
        self.gradingChecks = gradingChecks
    }
}
