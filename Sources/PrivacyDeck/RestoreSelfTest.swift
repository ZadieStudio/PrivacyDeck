#if DEBUG
import Foundation

/// Debug aid: `PrivacyDeck --test-restore` checks the restore-point logic against scenarios.
@MainActor
enum RestoreSelfTest {
    static func runIfRequested() {
        guard CommandLine.arguments.contains("--test-restore") else { return }
        let index = try! CatalogIndex.loadBundled()
        var failures = 0
        func check(_ cond: Bool, _ msg: String) {
            print((cond ? "PASS " : "FAIL ") + msg)
            if !cond { failures += 1 }
        }
        let firewall = "Enable application firewall"          // revertible, was already on
        let ads = "Disable personalized advertisements and identifier tracking"  // revertible, was off
        let cache = "Clear DNS cache"                          // one-way cleanup
        let siri = "Disable participation in Siri data collection"
        var now: [String: Bool] = [:]
        func current(_ t: Tweak) -> Bool { now[t.id] ?? false }
        func ops(_ p: Restore.Plan) -> [String: RunMode] {
            Dictionary(uniqueKeysWithValues: p.operations.map { ($0.tweak.id, $0.mode) })
        }
        func item(_ id: String, _ mode: RunMode, was: Bool) -> RunItem {
            RunItem(tweakID: id, mode: mode, wasApplied: was, stateKnown: true, succeeded: true)
        }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // Run 1: apply firewall (already on), ads (off) and a cleanup.
        let run1 = RunRecord(date: t0, title: "Applied “Everyday”",
                             items: [item(firewall, .apply, was: true), item(ads, .apply, was: false), item(cache, .apply, was: false)])
        now = [firewall: true, ads: true, cache: true]
        var log = [run1]

        var plan = Restore.plan(target: Restore.target(since: 0, log: log), index: index, current: current)
        check(ops(plan) == [ads: .revert], "Going back before run 1 reverts only what wasn't on before")
        check(plan.cannotRestore.map(\.id) == [cache], "Cleanups are listed as can't-restore")
        check(plan.unchanged == 1, "A setting that was already on is left alone")

        // Run 2: revert ads, apply siri.
        let run2 = RunRecord(date: t0.addingTimeInterval(60), title: "Manual",
                             items: [item(ads, .revert, was: true), item(siri, .apply, was: false)])
        now = [firewall: true, ads: false, siri: true, cache: true]
        log.append(run2)

        plan = Restore.plan(target: Restore.target(since: 1, log: log), index: index, current: current)
        check(ops(plan) == [ads: .apply, siri: .revert], "Going back before run 2 re-applies ads and reverts siri")
        check(plan.cannotRestore.isEmpty, "No cleanups after run 2")

        plan = Restore.plan(target: Restore.target(since: 0, log: log), index: index, current: current)
        check(ops(plan) == [siri: .revert], "Going back before run 1 uses each setting's earliest state")

        // Undo everything also covers settings applied before run logging existed.
        let legacy = "Disable AirDrop file sharing"
        now[legacy] = true
        let history = [legacy: HistoryEntry(action: .applied, date: t0, succeeded: true)]
        plan = Restore.plan(target: Restore.undoEverythingTarget(log: log, history: history), index: index, current: current)
        check(ops(plan) == [siri: .revert, legacy: .revert], "Undo everything includes pre-history changes")

        // Nothing to do when already restored.
        now = [firewall: true]
        plan = Restore.plan(target: Restore.target(since: 0, log: log), index: index, current: current)
        check(plan.isEmpty && plan.cannotRestore == [], "Already-restored state produces no operations")

        // Apple defaults: revert everything on, leave unknown untouched.
        now = [firewall: true, ads: true]
        let known: Set<String> = [firewall, ads, siri]
        plan = Restore.appleDefaultsPlan(index: index, current: current, isKnown: { known.contains($0.id) })
        check(ops(plan) == [firewall: .revert, ads: .revert], "Apple defaults reverts every setting that's on, including ones already on")
        check(plan.unchanged == 1, "Known-off settings count as unchanged")
        check(plan.leftAlone == index.tweaks.filter(\.isRevertible).count - 3, "Unknown, untouched settings are left alone")

        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif
