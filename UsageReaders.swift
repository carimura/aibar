import Foundation

enum Provider: String, CaseIterable {
    case codex, claude
    var name: String { self == .codex ? "OpenAI" : "Anthropic" }
}

struct Quota {
    let usedPercent: Double
    let windowMinutes: Int?
    let resetsAt: Date?

    var remaining: Int { Int((100 - min(100, max(0, usedPercent))).rounded()) }

    func label(fallback: String) -> String {
        guard let minutes = windowMinutes, minutes > 0 else { return fallback }
        switch minutes {
        case 10080: return "Weekly"
        case let m where m.isMultiple(of: 1440): return "\(m / 1440)-day"
        case let m where m.isMultiple(of: 60): return "\(m / 60)-hour"
        default: return "\(minutes)-minute"
        }
    }

    var resetTime: String? {
        resetsAt?.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

struct Usage {
    let primary: Quota?
    let secondary: Quota?
    let tertiary: Quota?
    let fable: Quota?

    var rows: [(String, Quota)] {
        [("Session", primary), ("Weekly", secondary), ("Model limit", tertiary)].compactMap { name, quota in
            guard let quota else { return nil }
            return (name == "Model limit" ? name : quota.label(fallback: name), quota)
        }
    }

    func resetFooter(for provider: Provider) -> String? {
        var windows = rows
        if provider == .claude {
            windows.removeAll { label, quota in quota.windowMinutes == 300 || label == "Session" }
            if let fable { windows.append(("Fable weekly", fable)) }
        }
        guard !windows.isEmpty else { return nil }
        let weeklyReset = windows.first { $0.0 == "Weekly" }?.1.resetTime
        guard let time = weeklyReset ?? windows.compactMap({ $0.1.resetTime }).first else {
            return "Reset time unavailable"
        }
        return "Resets " + time
    }
}

// Rate-window decoding and mapping adapted from CodexBar v0.70.0 (MIT).
// The upstream copyright and license are in Resources/CodexBar-LICENSE.
private struct CodexSnapshot: Decodable {
    struct Window: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Int?

        var quota: Quota {
            Quota(usedPercent: usedPercent, windowMinutes: windowDurationMins,
                  resetsAt: resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
    }
    let primary: Window?
    let secondary: Window?
}

private struct CodexLimits: Decodable {
    let rateLimits: CodexSnapshot?
    let rateLimitsByLimitId: [String: CodexSnapshot]?
}

func codexUsage(_ data: Data) throws -> Usage? {
    let result = try JSONDecoder().decode(CodexLimits.self, from: data)
    guard let limits = result.rateLimitsByLimitId?["codex"] ?? result.rateLimits else { return nil }
    return Usage(primary: limits.primary?.quota, secondary: limits.secondary?.quota, tertiary: nil, fable: nil)
}

private struct ClaudeLimits: Decodable {
    struct Window: Decodable {
        let utilization: Double?
        let resetsAt: String?
        let displayName: String?
    }
    struct Limit: Decodable {
        struct Scope: Decodable {
            struct Model: Decodable { let displayName: String? }
            let model: Model?
        }
        let scope: Scope?
        let kind: String?
        let group: String?
        let percent: Double?
        let resetsAt: String?
    }
    let fiveHour: Window?
    let sevenDay: Window?
    let sevenDayOpus: Window?
    let sevenDaySonnet: Window?
    let modelScoped: [Window]?
    let limits: [Limit]?
}

func claudeUsage(_ data: Data) throws -> Usage {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let limits = try decoder.decode(ClaudeLimits.self, from: data)
    func quota(_ percent: Double?, _ timestamp: String?, minutes: Int) -> Quota? {
        guard let percent else { return nil }
        let date = timestamp.flatMap {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: $0) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: $0)
        }
        return Quota(usedPercent: percent, windowMinutes: minutes, resetsAt: date)
    }
    func window(_ value: ClaudeLimits.Window?, minutes: Int) -> Quota? {
        quota(value?.utilization, value?.resetsAt, minutes: minutes)
    }
    let week = 7 * 24 * 60
    let weekly = limits.limits?.first { $0.kind == "weekly_all" }
    let session = limits.limits?.first { $0.kind == "session" }
    let fable = limits.limits?.first {
        $0.group == "weekly" && $0.kind == "weekly_scoped" &&
            $0.scope?.model?.displayName?.localizedCaseInsensitiveContains("fable") == true
    }
    let scoped = limits.modelScoped?.first { $0.displayName?.localizedCaseInsensitiveContains("fable") == true }
    return Usage(primary: window(limits.fiveHour, minutes: 300) ?? quota(session?.percent, session?.resetsAt, minutes: 300),
                 secondary: window(limits.sevenDay, minutes: week) ?? quota(weekly?.percent, weekly?.resetsAt, minutes: week),
                 tertiary: window(limits.sevenDayOpus, minutes: week) ?? window(limits.sevenDaySonnet, minutes: week),
                 fable: quota(fable?.percent, fable?.resetsAt, minutes: week) ?? window(scoped, minutes: week))
}

private typealias Message = [String: Any]
private enum ReaderError: Error { case unavailable, invalidReply, timeout }

// Both CLIs speak newline-delimited JSON. Wait for the matching reply because startup
// events can arrive between replies. Bound the entire exchange, including partial lines.
private final class CLIConnection {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    private var buffer = Data()
    private let deadline = ProcessInfo.processInfo.systemUptime + 30

    init(_ provider: Provider, arguments: [String]) throws {
        let files = FileManager.default
        var env = ProcessInfo.processInfo.environment
        let paths = [files.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
                     "/opt/homebrew/bin", "/usr/local/bin"] +
            (env["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map(String.init)
        let executable = paths.filter { $0.hasPrefix("/") }.map {
            URL(fileURLWithPath: $0).appendingPathComponent(provider.rawValue)
        }.first { files.isExecutableFile(atPath: $0.path) }
        guard let executable else { throw ReaderError.unavailable }
        env["PATH"] = paths.joined(separator: ":")
        if provider == .claude {
            // An inherited API key selects metered API billing instead of the signed-in plan.
            env.removeValue(forKey: "ANTHROPIC_API_KEY")
        }
        process.executableURL = executable
        process.arguments = arguments
        process.environment = env
        process.currentDirectoryURL = files.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    func close() {
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        if process.isRunning { process.terminate() }
        let child = process
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            if child.isRunning { kill(child.processIdentifier, SIGKILL) }
        }
    }

    func send(_ message: Message) throws {
        var bytes = try JSONSerialization.data(withJSONObject: message)
        bytes.append(0x0a)
        try input.fileHandleForWriting.write(contentsOf: bytes)
    }

    func receive(where matches: (Message) -> Bool) throws -> Message {
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw ReaderError.timeout }
            if let newline = buffer.firstIndex(of: 0x0a) {
                let line = buffer[..<newline]
                buffer.removeSubrange(...newline)
                if let message = (try? JSONSerialization.jsonObject(with: line)) as? Message,
                   matches(message) { return message }
                continue
            }
            guard buffer.count < 4 * 1024 * 1024 else { throw ReaderError.invalidReply }
            let handle = output.fileHandleForReading
            var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, Int32(ceil(remaining * 1000)))
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { throw ReaderError.timeout }
            let data = handle.availableData
            guard !data.isEmpty else { throw ReaderError.invalidReply }
            buffer.append(data)
        }
    }
}

private func readCodex() throws -> Usage? {
    let cli = try CLIConnection(.codex, arguments: ["app-server", "--listen", "stdio://"])
    defer { cli.close() }
    try cli.send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "aibar", "version": "1.0"]]])
    let initialized = try cli.receive { $0["id"] as? Int == 1 }
    guard initialized["result"] != nil else { throw ReaderError.invalidReply }
    try cli.send(["method": "initialized"])
    try cli.send(["id": 2, "method": "account/rateLimits/read"])
    let reply = try cli.receive { $0["id"] as? Int == 2 }
    guard let result = reply["result"] as? Message else { throw ReaderError.invalidReply }
    return try codexUsage(JSONSerialization.data(withJSONObject: result))
}

private func readClaude() throws -> Usage? {
    let cli = try CLIConnection(.claude, arguments: [
        "-p", "--safe-mode", "--strict-mcp-config", "--tools", "", "--no-session-persistence",
        "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"
    ])
    defer { cli.close() }
    func request(_ subtype: String, fields: Message = [:]) throws -> Message {
        var request = fields
        request["subtype"] = subtype
        try cli.send(["type": "control_request", "request_id": subtype, "request": request])
        let reply = try cli.receive {
            $0["type"] as? String == "control_response" && ($0["response"] as? Message)?["request_id"] as? String == subtype
        }
        guard let envelope = reply["response"] as? Message, envelope["subtype"] as? String == "success",
              let result = envelope["response"] as? Message else { throw ReaderError.invalidReply }
        return result
    }
    _ = try request("initialize")
    let result = try request("get_usage", fields: ["skip_behaviors": true])
    guard let limits = result["rate_limits"] as? Message else { return nil }
    return try claudeUsage(JSONSerialization.data(withJSONObject: limits))
}

func fetch(_ provider: Provider) -> Usage? {
    switch provider {
    case .codex: return try? readCodex()
    case .claude: return try? readClaude()
    }
}
