#if DEBUG
import Foundation

/// `PrivacyDeck --test-update-check` checks version comparison and the release prompt.
/// It does not contact GitHub.
enum UpdateCheckSelfTest {
    static func runIfRequested() {
        guard CommandLine.arguments.contains("--test-update-check") else { return }
        var failures = 0
        func check(_ cond: Bool, _ msg: String) {
            print((cond ? "PASS " : "FAIL ") + msg)
            if !cond { failures += 1 }
        }

        check(UpdateCheck.parseVersion("v0.2.10") == [0, 2, 10], "A release tag parses as numbers")
        check(UpdateCheck.parseVersion(" 0.2.1 ") == [0, 2, 1], "Space around a version is ignored")
        check(UpdateCheck.parseVersion("0.2") == [0, 2], "A short version parses")
        check(UpdateCheck.parseVersion("v0.2.1-beta") == nil, "A prerelease tag is ignored")
        check(UpdateCheck.parseVersion("nope") == nil, "A word is not a version")
        check(UpdateCheck.isNewer("0.2.10", than: "0.2.9"), "0.2.10 is newer than 0.2.9")
        check(UpdateCheck.isNewer("1.0", than: "0.9.9"), "1.0 is newer than 0.9.9")
        check(UpdateCheck.isNewer("0.2", than: "0.2.0") == false, "0.2 and 0.2.0 are the same release")
        check(UpdateCheck.isNewer("0.2.1", than: "0.2.1") == false, "The current release is not newer")
        check(UpdateCheck.isNewer("0.2.0", than: "0.2.1") == false, "An older release is not newer")

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        check(UpdateCheck.shouldCheck(lastCheck: nil, now: now), "The first launch checks")
        check(UpdateCheck.shouldCheck(lastCheck: now.addingTimeInterval(-23 * 60 * 60), now: now) == false, "A check less than a day old waits")
        check(UpdateCheck.shouldCheck(lastCheck: now.addingTimeInterval(-24 * 60 * 60), now: now), "A check a day old runs again")
        check(UpdateCheck.skipsAutomaticCheck(arguments: ["PrivacyDeck", "--test-update-check"]), "A self-test does not contact GitHub")
        check(UpdateCheck.skipsAutomaticCheck(arguments: ["PrivacyDeck", "--snapshot", "out.png"]), "A snapshot does not contact GitHub")
        check(UpdateCheck.skipsAutomaticCheck(arguments: ["PrivacyDeck"]) == false, "A normal launch may check")

        check(UpdateCheck.isHomebrewInstall { $0 == "/opt/homebrew/Caskroom/privacydeck" }, "An Apple silicon cask receipt counts as Homebrew")
        check(UpdateCheck.isHomebrewInstall { $0 == "/usr/local/Caskroom/privacydeck" }, "An Intel cask receipt counts as Homebrew")
        check(UpdateCheck.isHomebrewInstall { _ in false } == false, "No cask receipt means a direct install")

        let newer = Data(#"""
        {"tag_name":"v0.2.2","assets":[{"name":"notes.txt","browser_download_url":"https://example.test/notes.txt"},{"name":"PrivacyDeck-0.2.2.dmg","browser_download_url":"https://github.com/ZadieStudio/PrivacyDeck/releases/download/v0.2.2/PrivacyDeck-0.2.2.dmg"}]}
        """#.utf8)
        let parsed = UpdateCheck.release(from: newer)
        check(parsed?.version == "0.2.2", "The tag is shown without the v")
        check(parsed?.dmgURL?.lastPathComponent == "PrivacyDeck-0.2.2.dmg", "The disk image is chosen over other files")
        let direct = UpdateCheck.prompt(current: "0.2.1", release: parsed!, homebrew: false)
        check(direct?.homebrew == false && direct?.dmgURL == parsed?.dmgURL, "A direct install is offered the disk image")
        check(UpdateCheck.message(for: direct!) == "PrivacyDeck 0.2.2 is available.", "The direct prompt names the version")
        let brew = UpdateCheck.prompt(current: "0.2.1", release: parsed!, homebrew: true)
        check(brew?.homebrew == true && brew?.dmgURL == nil, "A Homebrew install is not offered the disk image")
        check(UpdateCheck.message(for: brew!).contains(UpdateCheck.brewCommand), "The Homebrew prompt includes the upgrade command")
        check(UpdateCheck.prompt(current: "0.2.2", release: parsed!, homebrew: false) == nil, "The installed version does not prompt")

        let noImage = Data(#"""
        {"tag_name":"v0.3.0","assets":[]}
        """#.utf8)
        let bare = UpdateCheck.release(from: noImage)!
        check(UpdateCheck.prompt(current: "0.2.1", release: bare, homebrew: false) == nil, "A direct install with no disk image does not prompt")
        check(UpdateCheck.prompt(current: "0.2.1", release: bare, homebrew: true)?.version == "0.3.0", "Homebrew can still be told about a release with no disk image")
        check(UpdateCheck.release(from: Data("{}".utf8)) == nil, "A release without a version is ignored")

        if failures == 0 { print("Update check self-test passed") }
        exit(failures == 0 ? 0 : 1)
    }
}
#endif
