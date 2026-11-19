import SwiftUI

/// Run history with restore points: go back to before any run, undo everything, or reset to Apple's defaults.
struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Label("History", systemImage: "clock.arrow.circlepath").font(.title2.weight(.bold))
                Text("PrivacyDeck saves a restore point before every change, so you can always go back.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            HStack(spacing: 12) {
                ActionCard(icon: "arrow.uturn.backward.circle.fill", color: .accentColor,
                           title: "Undo everything PrivacyDeck changed",
                           text: "Put every setting PrivacyDeck touched back the way it was. Anything that was already on stays on.",
                           button: "Review…") { model.requestUndoEverything() }
                ActionCard(icon: "apple.logo", color: .orange,
                           title: "Reset to Apple's defaults",
                           text: "Turn off every setting PrivacyDeck knows about, including ones you turned on yourself, like the firewall.",
                           button: "Review…") { model.requestAppleDefaults() }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)

            Divider()

            if model.runLog.isEmpty {
                ContentUnavailableView("No Changes Yet", systemImage: "clock",
                                       description: Text("Each time you apply or revert settings, it shows up here as a restore point."))
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    Section("Restore points") {
                        ForEach(model.runLog.reversed()) { record in
                            RunRow(record: record)
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }

            Divider()
            HStack {
                Text("Cleanups delete data, so they can't be brought back by any restore.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { model.showHistory = false }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 680, height: 600)
    }
}

private struct ActionCard: View {
    let icon: String
    let color: Color
    let title: String
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.title2).foregroundStyle(color)
                Text(title).font(.headline)
            }
            Text(text).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(button, action: action)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }
}

private struct RunRow: View {
    @Environment(AppModel.self) private var model
    let record: RunRecord
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title).font(.body.weight(.medium))
                    HStack(spacing: 6) {
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                        Text("·")
                        Text("\(record.items.count) setting\(record.items.count == 1 ? "" : "s")")
                        if record.failedCount > 0 {
                            Text("·")
                            Text("\(record.failedCount) failed").foregroundStyle(.red)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(expanded ? "Hide" : "Details") { expanded.toggle() }
                    .buttonStyle(.link).font(.caption)
                Button("Go Back to Before This…") { model.requestRestore(before: record) }
                    .controlSize(.small)
                    .help("Restore every setting to how it was just before this, undoing this and everything after it")
            }
            if expanded {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(record.items, id: \.tweakID) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.mode == .apply ? "checkmark.circle" : "arrow.uturn.backward.circle")
                                .foregroundStyle(item.succeeded ? (item.mode == .apply ? Color.green : .blue) : .red)
                            Text(model.index.byID[item.tweakID]?.displayName ?? item.tweakID)
                            if item.wasApplied {
                                Text("was already on").font(.caption2).foregroundStyle(.secondary)
                            }
                            if !item.succeeded {
                                Text("failed").font(.caption2).foregroundStyle(.red)
                            }
                        }
                        .font(.caption)
                    }
                }
                .padding(.leading, 26)
            }
        }
        .padding(.vertical, 4)
    }

    private var icon: String {
        let modes = Set(record.items.map(\.mode))
        if modes == [.apply] { return "checkmark.shield" }
        if modes == [.revert] { return "arrow.uturn.backward" }
        return "clock.arrow.circlepath"
    }
}
