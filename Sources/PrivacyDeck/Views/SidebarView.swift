import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: Profile?
    @State private var newName = ""

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebar) {
            Section("Library") {
                row("All Settings", icon: "square.grid.2x2", tweaks: model.index.tweaks)
                    .tag(SidebarItem.all)
                Label {
                    HStack {
                        Text("Selected")
                        Spacer()
                        Text("\(model.selection.count)").foregroundStyle(.secondary).monospacedDigit()
                    }
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
                .tag(SidebarItem.selected)
            }
            Section("Categories") {
                ForEach(model.index.catalog.categories) { cat in
                    row(cat.name, icon: Self.icon(for: cat.name), tweaks: cat.allTweaks)
                        .tag(SidebarItem.category(cat.id))
                }
            }
            Section("Built-in Profiles") {
                ForEach(model.builtInProfiles) { b in
                    builtInRow(b)
                }
            }
            Section {
                if model.profiles.isEmpty {
                    Text("Save a selection as a profile to reuse it on this or another Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.profiles) { p in
                    profileRow(p)
                }
            } header: {
                HStack {
                    Text("My Profiles")
                    Spacer()
                    SettingsLink {
                        SyncStatusLabel(status: model.sync.status)
                    }
                    .buttonStyle(.plain)
                    .help("iCloud sync settings")
                    Button { model.importProfile() } label: { Image(systemName: "square.and.arrow.down") }
                        .buttonStyle(.plain)
                        .help("Import a profile")
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { footer }
        .alert("Rename Profile", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let p = renaming, !newName.isEmpty { model.rename(p, to: newName) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func row(_ title: String, icon: String, tweaks: [Tweak]) -> some View {
        let selected = tweaks.filter { model.selection.contains($0.id) }.count
        return Label {
            HStack {
                Text(title)
                Spacer()
                Text("\(selected)/\(tweaks.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(selected > 0 ? Color.accentColor : .secondary)
            }
        } icon: {
            Image(systemName: icon)
        }
    }

    private func builtInRow(_ b: BuiltInProfile) -> some View {
        let isActive = model.activeBuiltInID == b.id
        return Button {
            model.load(b)
        } label: {
            Label {
                HStack {
                    Text(b.name).lineLimit(1)
                    if isActive && model.activeProfileIsDirty {
                        Text("edited").font(.caption2).foregroundStyle(.orange)
                    }
                    Spacer()
                    Text("\(b.tweakIDs.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: b.icon).symbolVariant(isActive ? .fill : .none)
                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Load") { model.load(b) }
            Button("Duplicate to Edit") { model.duplicate(b) }
        }
        .help(b.summary)
    }

    private func profileRow(_ p: Profile) -> some View {
        let isActive = model.activeProfileID == p.id
        return Button {
            model.load(p)
        } label: {
            Label {
                HStack {
                    Text(p.name).lineLimit(1)
                    if isActive && model.activeProfileIsDirty {
                        Text("edited").font(.caption2).foregroundStyle(.orange)
                    }
                    Spacer()
                    Text("\(p.tweakIDs.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: p.wizardAnswers != nil ? "wand.and.stars" : (isActive ? "person.crop.square.fill" : "person.crop.square"))
                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Load") { model.load(p) }
            Button("Update with Current Selection") { model.updateProfile(p) }
            Button("Rename…") { newName = p.name; renaming = p }
            Button("Export…") { model.export(p) }
            Divider()
            Button("Delete", role: .destructive) { model.delete(p) }
        }
        .help(p.notes.isEmpty ? "Click to load · right-click for options" : p.notes)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("privacy.sexy \(model.index.catalog.version) · \(model.index.tweaks.count) settings")
            Text("Scripts © undergroundwires, AGPL-3.0")
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
    }

    static func icon(for name: String) -> String {
        switch name {
        case "Privacy cleanup": "trash"
        case "Configure programs": "app.badge.checkmark"
        case "Configure OS": "gearshape.2"
        case "Security improvements": "lock.shield"
        case "Privacy over security": "exclamationmark.shield"
        default: "folder"
        }
    }
}
