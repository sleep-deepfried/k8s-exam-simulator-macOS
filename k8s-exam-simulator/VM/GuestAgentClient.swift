//
//  GuestAgentClient.swift
//  k8s-exam-simulator
//
//  Host side of the vsock grading channel. Connects to the guest agent
//  (guest-agent/agent.py) on the VM's virtio socket device, sends one command as
//  newline-delimited JSON, and decodes the {exitCode,stdout,stderr,timedOut} reply.
//  Deterministic replacement for serial-console sentinel scraping.
//

import Foundation
import Virtualization

struct GuestCommandResult: Sendable, Equatable {
    let exitCode: Int
    let stdout: String
    let stderr: String
    let timedOut: Bool
}

enum GuestAgentClient {

    /// Runs `command` in the guest via the agent. Returns nil if the connection itself
    /// fails (agent not up yet, vsock unavailable). Blocking socket I/O runs off the
    /// main actor; the connection is opened/closed on the VM's queue (main).
    @MainActor
    static func run(
        command: String,
        timeoutSeconds: TimeInterval,
        socketDevice: VZVirtioSocketDevice,
        port: UInt32 = VMConfiguration.agentVsockPort
    ) async -> GuestCommandResult? {
        let connection: VZVirtioSocketConnection
        do {
            connection = try await socketDevice.connect(toPort: port)
        } catch {
            return nil
        }
        let fd = connection.fileDescriptor
        let result = await exchange(fd: fd, command: command, timeoutSeconds: timeoutSeconds)
        connection.close()
        return result
    }

    private static func exchange(fd: Int32, command: String, timeoutSeconds: TimeInterval) async -> GuestCommandResult? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: blockingExchange(fd: fd, command: command, timeoutSeconds: timeoutSeconds))
            }
        }
    }

    private static func blockingExchange(fd: Int32, command: String, timeoutSeconds: TimeInterval) -> GuestCommandResult? {
        // Receive timeout a bit beyond the command's own budget.
        var tv = timeval(tv_sec: Int(timeoutSeconds) + 10, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let request: [String: Any] = ["command": command, "timeoutSeconds": timeoutSeconds]
        guard var payload = try? JSONSerialization.data(withJSONObject: request) else { return nil }
        payload.append(0x0A)

        let wrote = payload.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < raw.count {
                let n = write(fd, base + offset, raw.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
        guard wrote else { return nil }

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while !buffer.contains(0x0A) {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(contentsOf: chunk[0..<n])
            if buffer.count > (1 << 20) { break }
        }
        let line = buffer.firstIndex(of: 0x0A).map { buffer[..<$0] } ?? buffer[...]
        return decode(Data(line))
    }

    private static func decode(_ data: Data) -> GuestCommandResult? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return GuestCommandResult(
            exitCode: (obj["exitCode"] as? Int) ?? -1,
            stdout: (obj["stdout"] as? String) ?? "",
            stderr: (obj["stderr"] as? String) ?? "",
            timedOut: (obj["timedOut"] as? Bool) ?? false
        )
    }
}
