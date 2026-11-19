import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                Toggle("Sync profiles with iCloud Drive", isOn: Binding(
                    get: { model.sync.isEnabled },
                    set: { model.setSyncEnabled($0) }
                ))
                .disabled(!model.sync.isAvailable && !model.sync.isEnabled)
                Text("Your saved profiles are kept in iCloud Drive › PrivacyDeck › Profiles, one file per profile, so they show up on your other Macs. Selections and run history stay on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LabeledContent("Status") { SyncStatusLabel(status: model.sync.status, showText: true) }
                HStack {
                    Button("Sync Now") { model.syncProfiles() }
                        .disabled(!model.sync.isEnabled)
                    Button("Show Folder in Finder") { model.sync.revealFolder() }
                        .disabled(!model.sync.isAvailable)
                }
            } header: {
                Text("iCloud")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize()
    }
}

struct SyncStatusLabel: View {
    let status: SyncStatus
    var showText = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(color)
            if showText { Text(text).foregroundStyle(.secondary) }
        }
        .help(text)
    }

    private var icon: String {
        switch status {
        case .off: "icloud.slash"
        case .unavailable: "exclamationmark.icloud"
        case .syncing: "arrow.triangle.2.circlepath.icloud"
        case .synced: "checkmark.icloud"
        case .failed: "exclamationmark.icloud"
        }
    }

    private var color: Color {
        switch status {
        case .failed, .unavailable: .orange
        case .synced: .accentColor
        default: .secondary
        }
    }

    private var text: String {
        switch status {
        case .off: "iCloud sync is off"
        case .unavailable: "iCloud Drive isn't turned on for this Mac"
        case .syncing: "Syncing…"
        case .synced(let d): "Synced \(d.formatted(date: .omitted, time: .shortened))"
        case .failed(let msg): "Sync failed: \(msg)"
        }
    }
}
