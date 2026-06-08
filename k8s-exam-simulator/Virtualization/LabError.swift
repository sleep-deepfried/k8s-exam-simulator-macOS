//
//  LabError.swift
//  k8s-exam-simulator
//

import Foundation

nonisolated enum LabError: LocalizedError, Sendable {
    case virtualizationUnsupported
    case missingFile(URL)
    case labScenariosDirectoryMissing(URL)
    case configurationValidationFailed(String)
    case virtualMachineOperationFailed(String)

    var errorDescription: String? {
        switch self {
        case .virtualizationUnsupported:
            return "Virtualization is not supported on this Mac (requires Apple Silicon and a supported macOS build)."
        case let .missingFile(url):
            return "Required file is missing: \(url.path)"
        case let .labScenariosDirectoryMissing(url):
            return "Lab Scenarios folder does not exist: \(url.path)"
        case let .configurationValidationFailed(message):
            return "VM configuration is invalid: \(message)"
        case let .virtualMachineOperationFailed(message):
            return message
        }
    }
}
