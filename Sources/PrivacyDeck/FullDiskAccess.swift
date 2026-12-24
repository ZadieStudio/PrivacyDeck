import AppKit
import Foundation

/// Opens System Settings at Full Disk Access, or as close as the OS still allows.
enum FullDiskAccess {
    /// macOS 27.3 removed the Privacy_AllFiles anchor (Apple release note 194595765).
    /// The same URL then opens Privacy & Security, not the list.
    static func opensList(version: OperatingSystemVersion) -> Bool {
        if version.majorVersion > 27 { return false }
        if version.majorVersion == 27 && version.minorVersion >= 3 { return false }
        return true
    }

    static func settingsURL(version: OperatingSystemVersion) -> URL? {
        let anchor = opensList(version: version) ? "?Privacy_AllFiles" : ""
        return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension\(anchor)")
    }

    /// The in-app run is the one that needs this app in Full Disk Access. A Terminal run needs it on Terminal instead.
    static func shouldPrompt(includesKnowledgeGraph: Bool, accessDenied: Bool, forTerminal: Bool) -> Bool {
        includesKnowledgeGraph && accessDenied && !forTerminal
    }

    static func buttonTitle(version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        opensList(version: version) ? "Open Full Disk Access" : "Open Privacy & Security"
    }

    static func promptMessage(version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        let followUp = "If it still cannot change the graph, quit PrivacyDeck and open it again."
        if opensList(version: version) {
            return "PrivacyDeck needs Full Disk Access to change the personal knowledge graph. Turn PrivacyDeck on. If you do not see it, click + and add it. Then run this again. \(followUp)"
        }
        return "PrivacyDeck needs Full Disk Access to change the personal knowledge graph. Open Privacy & Security, then Full Disk Access, and turn PrivacyDeck on. If you do not see it, click + and add it. Then run this again. \(followUp)"
    }

    @MainActor
    static func open(version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        if let url = settingsURL(version: version), NSWorkspace.shared.open(url) {
            return
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: config)
    }
}
