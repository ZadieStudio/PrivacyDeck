import Foundation

/// Current on-disk state of a tweak, where it can be read without admin rights.
enum LiveState: Equatable {
    case active      // the Mac already matches what the tweak sets
    case inactive    // the Mac differs from what the tweak sets
    case unknown     // can't be read (one-shot cleanups, root-only domains, complex scripts)
}

/// Reads a tweak's current state. Supports:
///  * scripts made only of `defaults write <domain> <key> -<type> <value>` lines
///  * the Application Firewall toggles (`socketfilterfw`)
///  * Gatekeeper (`spctl`)
struct StateProbe {
    private struct DefaultsCheck {
        let domain: String
        let key: String
        let type: String
        let value: String
    }

    private enum Check {
        case defaults([DefaultsCheck])
        case command(args: [String], activeIf: (String) -> Bool)
    }

    private let checks: [String: Check]

    init(tweaks: [Tweak]) {
        var checks: [String: Check] = [:]
        for t in tweaks {
            if let c = StateProbe.check(for: t) { checks[t.id] = c }
        }
        self.checks = checks
    }

    var probeableIDs: Set<String> { Set(checks.keys) }

    func probeAll() async -> [String: LiveState] {
        await withTaskGroup(of: (String, LiveState).self) { group in
            for (id, check) in checks {
                group.addTask { (id, StateProbe.evaluate(check)) }
            }
            var result: [String: LiveState] = [:]
            for await (id, state) in group { result[id] = state }
            return result
        }
    }

    // MARK: - Building checks

    private static let defaultsLine = try! NSRegularExpression(
        pattern: #"^(sudo\s+)?defaults\s+write\s+('[^']+'|"[^"]+"|\S+)\s+('[^']+'|"[^"]+"|\S+)\s+-(bool|boolean|int|integer|string)\s+('[^']*'|"[^"]*"|\S+)$"#
    )

    private static func check(for tweak: Tweak) -> Check? {
        let lines = tweak.code
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard !lines.isEmpty else { return nil }

        // Firewall & Gatekeeper
        if lines.contains(where: { $0.contains("socketfilterfw --setglobalstate on") }) {
            return .command(args: ["/usr/libexec/ApplicationFirewall/socketfilterfw", "--getglobalstate"]) { $0.contains("enabled") }
        }
        if lines.contains(where: { $0.contains("socketfilterfw --setstealthmode on") }) {
            return .command(args: ["/usr/libexec/ApplicationFirewall/socketfilterfw", "--getstealthmode"]) { $0.contains("on") || $0.contains("enabled") }
        }
        if lines.contains(where: { $0.contains("socketfilterfw --setloggingmode on") }) {
            return .command(args: ["/usr/libexec/ApplicationFirewall/socketfilterfw", "--getloggingmode"]) { $0.localizedCaseInsensitiveContains("on") }
        }
        if tweak.code.contains("spctl --master-disable") {
            return .command(args: ["/usr/sbin/spctl", "--status"]) { $0.contains("disabled") }
        }

        var items: [DefaultsCheck] = []
        for line in lines {
            let range = NSRange(line.startIndex..., in: line)
            guard let m = defaultsLine.firstMatch(in: line, range: range) else { return nil }
            func g(_ i: Int) -> String? {
                guard let r = Range(m.range(at: i), in: line) else { return nil }
                return unquote(String(line[r]))
            }
            let sudo = g(1) != nil
            guard let domain = g(2), let key = g(3), let type = g(4), let value = g(5) else { return nil }
            // `sudo defaults write com.foo` targets root's own preferences, which we can't read.
            if sudo && !domain.hasPrefix("/") { return nil }
            items.append(DefaultsCheck(domain: domain, key: key, type: type, value: value))
        }
        return .defaults(items)
    }

    private static func unquote(_ s: String) -> String {
        if s.count >= 2, let f = s.first, let l = s.last, (f == "'" && l == "'") || (f == "\"" && l == "\"") {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    // MARK: - Evaluating

    private static func evaluate(_ check: Check) -> LiveState {
        switch check {
        case let .command(args, activeIf):
            guard let out = run(args) else { return .unknown }
            return activeIf(out) ? .active : .inactive
        case let .defaults(items):
            for item in items {
                // Plain `defaults read` returns 1/0 for booleans, which is what we normalise to.
                guard let out = run(["/usr/bin/defaults", "read", item.domain, item.key]) else {
                    return .inactive  // key missing → the tweak hasn't been applied
                }
                if normalise(out, type: item.type) != normalise(item.value, type: item.type) { return .inactive }
            }
            return .active
        }
    }

    private static func normalise(_ raw: String, type: String) -> String {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case "bool", "boolean":
            return ["1", "true", "yes"].contains(v.lowercased()) ? "1" : "0"
        default:
            return v
        }
    }

    /// Runs a command, returning stdout on exit status 0.
    private static func run(_ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
