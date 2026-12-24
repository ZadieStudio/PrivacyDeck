import AppKit
import Foundation

enum ItemStatus: Equatable {
    case pending, running, succeeded, failed(Int32)
}

/// Runs a batch with administrator privileges (one macOS password prompt) and
/// streams per-item progress by tailing the log file.
@Observable
@MainActor
final class RunSession: Identifiable {
    let id = UUID()
    /// Shown in the run sheet and used as the history entry's title, e.g. "Applied “Everyday Privacy”".
    let title: String
    /// Each setting's state just before the run, for the restore point.
    var before: [String: (applied: Bool, known: Bool)] = [:]
    let operations: [Operation]
    var statuses: [ItemStatus]
    var output: [String]
    var log = ""
    var finished = false
    var cancelled = false
    var errorMessage: String?
    /// A native tweak failed because this app cannot read the knowledge graph.
    var needsFullDiskAccess = false

    private let scriptURL: URL
    private let logURL: URL
    private let runsScript: Bool
    private var process: Process?
    private var timer: Timer?
    private var readOffset: UInt64 = 0
    private var currentIndex: Int?
    private var lineBuffer = ""
    /// The privileged script and the in-app tweaks each count as one. Finish when both are done.
    private var pendingParts = 0

    var onFinish: ((RunSession) -> Void)?

    init(title: String, operations: [Operation], catalogVersion: String) {
        self.title = title
        self.operations = operations
        self.statuses = Array(repeating: .pending, count: operations.count)
        self.output = Array(repeating: "", count: operations.count)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        scriptURL = Storage.runsDirectory.appendingPathComponent("run-\(stamp).sh")
        logURL = Storage.runsDirectory.appendingPathComponent("run-\(stamp).log")
        // The knowledge graph tweak runs in this app, as the user. The sudo script would
        // open the databases as root and leave them owned by root.
        let scripted = operations.enumerated().filter { !KnowledgeGraph.isNative($0.element.tweak.id) }
        runsScript = !scripted.isEmpty
        if runsScript {
            let script = ScriptBuilder.script(indexed: scripted.map { ($0.offset, $0.element) }, catalogVersion: catalogVersion)
            try? script.write(to: scriptURL, atomically: true, encoding: .utf8)
        }
    }

    var succeededCount: Int { statuses.filter { $0 == .succeeded }.count }
    var failedCount: Int { statuses.filter { if case .failed = $0 { true } else { false } }.count }
    var completedCount: Int { succeededCount + failedCount }

    func start() {
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let native = operations.enumerated().filter { KnowledgeGraph.isNative($0.element.tweak.id) }
        pendingParts = (runsScript ? 1 : 0) + (native.isEmpty ? 0 : 1)
        if pendingParts == 0 { finish(); return }
        if !native.isEmpty {
            runNatives(native.map { ($0.offset, $0.element.mode) })
        }
        if runsScript { startPrivilegedScript() }
    }

    /// In-app tweaks do not need an administrator password, and they must run as the user.
    private func runNatives(_ jobs: [(Int, RunMode)]) {
        Task {
            for (index, mode) in jobs {
                statuses[index] = .running
                let outcome = await Task.detached {
                    mode == .apply ? KnowledgeGraph.apply() : KnowledgeGraph.revert()
                }.value
                statuses[index] = outcome.ok ? .succeeded : .failed(1)
                if outcome.needsFullDiskAccess { needsFullDiskAccess = true }
                output[index] = outcome.message + "\n"
                log += outcome.message + "\n"
                if let data = (outcome.message + "\n").data(using: .utf8),
                   let handle = try? FileHandle(forWritingTo: logURL) {
                    handle.seekToEndOfFile()
                    handle.write(data)
                    try? handle.close()
                }
                if !outcome.ok {
                    errorMessage = [errorMessage, outcome.message].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
                }
            }
            partDone()
        }
    }

    private func startPrivilegedScript() {
        let user = NSUserName()
        let command = "PD_USER=\(shellQuote(user)) /bin/bash \(shellQuote(scriptURL.path)) > \(shellQuote(logURL.path)) 2>&1"
        let prompt = "PrivacyDeck wants to change \(operations.count) privacy setting\(operations.count == 1 ? "" : "s")."
        let appleScript = "do shell script \"\(appleEscape(command))\" with prompt \"\(appleEscape(prompt))\" with administrator privileges"

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", appleScript]
        let errPipe = Pipe()
        p.standardError = errPipe
        p.standardOutput = Pipe()
        p.terminationHandler = { [weak self] proc in
            let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            Task { @MainActor in self?.processEnded(status: proc.terminationStatus, stderr: err) }
        }
        do {
            try p.run()
            process = p
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.poll() }
            }
        } catch {
            errorMessage = error.localizedDescription
            partDone()
        }
    }

    private func processEnded(status: Int32, stderr: String) {
        poll()
        if status != 0 {
            if stderr.contains("-128") || stderr.localizedCaseInsensitiveContains("cancel") {
                cancelled = true
            } else if completedCount < operations.count {
                let text = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { errorMessage = [errorMessage, text].compactMap { $0 }.joined(separator: "\n") }
            }
        }
        partDone()
    }

    private func partDone() {
        pendingParts -= 1
        if pendingParts <= 0, !finished { finish() }
    }

    private func finish() {
        timer?.invalidate()
        timer = nil
        for i in statuses.indices where statuses[i] == .running || statuses[i] == .pending {
            if statuses[i] == .running { statuses[i] = .failed(-1) }
        }
        finished = true
        onFinish?(self)
    }

    private func poll() {
        guard let handle = try? FileHandle(forReadingFrom: logURL) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: readOffset)
        let data = handle.readDataToEndOfFile()
        guard !data.isEmpty else { return }
        readOffset += UInt64(data.count)
        lineBuffer += String(decoding: data, as: UTF8.self)
        while let nl = lineBuffer.firstIndex(of: "\n") {
            let line = String(lineBuffer[..<nl])
            lineBuffer.removeSubrange(...nl)
            process(line: line)
        }
    }

    private func process(line: String) {
        if line.hasPrefix(ScriptBuilder.beginMarker), let i = Int(line.dropFirst(ScriptBuilder.beginMarker.count)), statuses.indices.contains(i) {
            currentIndex = i
            statuses[i] = .running
            return
        }
        if line.hasPrefix(ScriptBuilder.endMarker) {
            let parts = line.dropFirst(ScriptBuilder.endMarker.count).split(separator: ":")
            if parts.count == 2, let i = Int(parts[0]), let code = Int32(parts[1]), statuses.indices.contains(i) {
                statuses[i] = code == 0 ? .succeeded : .failed(code)
            }
            currentIndex = nil
            return
        }
        if line == "@@PD:DONE" { return }
        log += line + "\n"
        if let i = currentIndex { output[i] += line + "\n" }
    }

    func revealLog() {
        NSWorkspace.shared.activateFileViewerSelecting([logURL, scriptURL])
    }

    private func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private func appleEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

enum ScriptExporter {
    /// Writes a self-elevating script and opens it in Terminal (for people who prefer to watch sudo work).
    static func openInTerminal(operations: [Operation], catalogVersion: String) throws {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = Storage.runsDirectory.appendingPathComponent("privacydeck-\(stamp).command")
        let script = ScriptBuilder.script(for: operations, catalogVersion: catalogVersion)
            + "echo\necho 'Finished. Press any key to close.'\nread -n 1 -s\n"
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        NSWorkspace.shared.open(url)
    }

    static func save(operations: [Operation], catalogVersion: String, to url: URL) throws {
        let script = ScriptBuilder.script(for: operations, catalogVersion: catalogVersion)
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
}
