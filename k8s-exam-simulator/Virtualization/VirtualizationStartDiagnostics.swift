//
//  VirtualizationStartDiagnostics.swift
//  k8s-exam-simulator
//

import Foundation

/// Surfaces nested `NSError` chains; `VZVirtualMachine.start` often wraps the real cause under `NSUnderlyingErrorKey`.
nonisolated enum VirtualizationStartDiagnostics {

    static func formatVirtualMachineStartError(_ error: Error) -> String {
        var lines: [String] = []
        var current: Error? = error
        var depth = 0
        while let e = current, depth < 8 {
            let n = e as NSError
            lines.append("[\(depth)] \(n.domain) (\(n.code)): \(n.localizedDescription)")
            if let reason = n.userInfo[NSLocalizedFailureReasonErrorKey] {
                lines.append("    reason: \(reason)")
            }
            current = n.userInfo[NSUnderlyingErrorKey] as? Error
            depth += 1
        }
        return lines.joined(separator: "\n")
    }
}
