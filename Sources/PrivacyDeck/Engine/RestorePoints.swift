import Foundation

/// One setting inside a recorded run, with its state just before the run (the restore point).
struct RunItem: Codable, Hashable {
    var tweakID: String
    var mode: RunMode
    /// Whether the setting was in effect before this run.
    var wasApplied: Bool
    /// True when `wasApplied` came from reading the Mac; false when it was inferred from PrivacyDeck's own history.
    var stateKnown: Bool
    var succeeded: Bool
}

/// A finished run. Every run doubles as a restore point: "go back to before this".
struct RunRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var title: String
    var items: [RunItem]

    var succeededCount: Int { items.filter(\.succeeded).count }
    var failedCount: Int { items.count - succeededCount }
}

/// Works out what to apply or revert to get back to an earlier state.
enum Restore {
    struct Plan {
        var operations: [Operation] = []
        /// One-way items (cleanups) that changed since the restore point and can't be brought back.
        var cannotRestore: [Tweak] = []
        /// Settings already in the target state.
        var unchanged = 0
        /// Settings left alone because their state can't be read and PrivacyDeck never changed them.
        var leftAlone = 0

        var isEmpty: Bool { operations.isEmpty }
    }

    /// Desired state for every setting touched in `log[from...]`: its state before the first of those runs.
    /// `log` is oldest first.
    static func target(since from: Int, log: [RunRecord]) -> [String: Bool] {
        var target: [String: Bool] = [:]
        for record in log[from...] {
            for item in record.items where target[item.tweakID] == nil {
                target[item.tweakID] = item.wasApplied
            }
        }
        return target
    }

    /// Plan to reach `target`. `current` reports whether a setting is in effect right now.
    static func plan(target: [String: Bool], index: CatalogIndex, current: (Tweak) -> Bool) -> Plan {
        var plan = Plan()
        for id in target.keys.sorted() {
            guard let tweak = index.byID[id], let want = target[id] else { continue }
            let now = current(tweak)
            if want == now { plan.unchanged += 1; continue }
            if want {
                // Re-running a cleanup wouldn't restore anything, so only settings are re-applied.
                if tweak.isRevertible { plan.operations.append(Operation(tweak: tweak, mode: .apply)) } else { plan.unchanged += 1 }
            } else if tweak.isRevertible {
                plan.operations.append(Operation(tweak: tweak, mode: .revert))
            } else {
                plan.cannotRestore.append(tweak)
            }
        }
        plan.operations.sort { ($0.mode.rawValue, $0.tweak.name) < ($1.mode.rawValue, $1.tweak.name) }
        return plan
    }

    /// Undo everything PrivacyDeck changed: back to before the first recorded run. Settings PrivacyDeck
    /// applied before run recording existed (from `history`) are treated as "wasn't on before".
    static func undoEverythingTarget(log: [RunRecord], history: [String: HistoryEntry]) -> [String: Bool] {
        var target = log.isEmpty ? [:] : self.target(since: 0, log: log)
        for (id, entry) in history where target[id] == nil && entry.action == .applied && entry.succeeded {
            target[id] = false
        }
        return target
    }

    /// Reset to Apple's defaults: revert every revertible setting that is in effect, whoever turned it on.
    static func appleDefaultsPlan(index: CatalogIndex, current: (Tweak) -> Bool, isKnown: (Tweak) -> Bool) -> Plan {
        var plan = Plan()
        for tweak in index.tweaks where tweak.isRevertible {
            if current(tweak) {
                plan.operations.append(Operation(tweak: tweak, mode: .revert))
            } else if isKnown(tweak) {
                plan.unchanged += 1
            } else {
                plan.leftAlone += 1
            }
        }
        return plan
    }
}
