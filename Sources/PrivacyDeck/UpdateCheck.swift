import Foundation

/// Asks GitHub, once a day, whether a newer PrivacyDeck release exists.
///
/// The check never downloads or replaces the app. A direct install opens the
/// disk image. A Homebrew install is told to upgrade the cask.
enum UpdateCheck {
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/ZadieStudio/PrivacyDeck/releases/latest")!
    static let brewCommand = "brew upgrade --cask privacydeck"
    static let lastCheckKey = "privacydeck.updateCheckAt"
    static let checkInterval: TimeInterval = 24 * 60 * 60
    static let caskReceipts = [
        "/opt/homebrew/Caskroom/privacydeck",
        "/usr/local/Caskroom/privacydeck",
    ]

    struct Release: Equatable {
        var version: String
        var dmgURL: URL?
    }

    struct Prompt: Equatable {
        var version: String
        var dmgURL: URL?
        var homebrew: Bool
    }

    static func skipsAutomaticCheck(arguments: [String] = CommandLine.arguments) -> Bool {
        arguments.contains { $0 == "--snapshot" || $0.hasPrefix("--test-") }
    }

    static func shouldCheck(lastCheck: Date?, now: Date, interval: TimeInterval = checkInterval) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval
    }

    /// `v0.2.10` and `0.2.10` both become `[0, 2, 10]`. Anything else is rejected.
    static func parseVersion(_ raw: String) -> [Int]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "v" || text.first == "V" { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isNumber), let number = Int(part) else { return nil }
            numbers.append(number)
        }
        return numbers
    }

    static func isNewer(_ remote: String, than current: String) -> Bool {
        guard let next = parseVersion(remote), let have = parseVersion(current) else { return false }
        let count = max(next.count, have.count)
        for index in 0..<count {
            let left = index < next.count ? next[index] : 0
            let right = index < have.count ? have[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    static func isHomebrewInstall(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        caskReceipts.contains(where: fileExists)
    }

    static func release(from data: Data) -> Release? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let payload = try? decoder.decode(Payload.self, from: data),
              parseVersion(payload.tagName) != nil else { return nil }
        return Release(version: displayVersion(payload.tagName), dmgURL: dmgURL(in: payload.assets))
    }

    static func prompt(current: String, release: Release, homebrew: Bool) -> Prompt? {
        guard isNewer(release.version, than: current) else { return nil }
        if homebrew {
            return Prompt(version: release.version, dmgURL: nil, homebrew: true)
        }
        guard let url = release.dmgURL else { return nil }
        return Prompt(version: release.version, dmgURL: url, homebrew: false)
    }

    static func message(for prompt: Prompt) -> String {
        if prompt.homebrew {
            return "PrivacyDeck \(prompt.version) is available. Update it from Terminal with \(brewCommand)."
        }
        return "PrivacyDeck \(prompt.version) is available."
    }

    static func fetchLatest(session: URLSession = .shared) async -> Release? {
        var request = URLRequest(url: latestReleaseURL)
        request.setValue("PrivacyDeck", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200 else { return nil }
        return release(from: data)
    }

    private static func displayVersion(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "v" || text.first == "V" { text.removeFirst() }
        return text
    }

    private static func dmgURL(in assets: [Payload.Asset]) -> URL? {
        let images = assets.filter { $0.name.lowercased().hasSuffix(".dmg") }
        let chosen = images.first { $0.name.hasPrefix("PrivacyDeck-") } ?? images.first
        guard let chosen else { return nil }
        return URL(string: chosen.browserDownloadUrl)
    }

    private struct Payload: Decodable {
        var tagName: String
        var assets: [Asset]
        struct Asset: Decodable {
            var name: String
            var browserDownloadUrl: String
        }
    }
}
