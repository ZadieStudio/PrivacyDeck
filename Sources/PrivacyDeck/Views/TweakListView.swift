import SwiftUI

struct TweakListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let groups = model.visibleGroups
        Group {
            if groups.isEmpty {
                ContentUnavailableView {
                    Label(model.sidebar == .selected && !model.isFiltering ? "Nothing Selected" : "No Matches",
                          systemImage: model.sidebar == .selected && !model.isFiltering ? "checklist.unchecked" : "line.3.horizontal.decrease.circle")
                } description: {
                    Text(model.isFiltering ? "No settings here match the current filters."
                         : model.sidebar == .selected ? "Toggle settings on, or pick a profile." : "Try a different search.")
                } actions: {
                    if model.isFiltering { Button("Clear Filters") { model.clearFilters() } }
                }
            } else {
                List(selection: $model.inspectedID) {
                    if let b = model.activeBuiltIn {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.name).font(.callout.weight(.semibold))
                                Text(b.summary).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } icon: {
                            Image(systemName: b.icon).foregroundStyle(Color.accentColor)
                        }
                        .padding(10)
                        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        .listRowSeparator(.hidden)
                    }
                    if case .category(let id) = model.sidebar,
                       model.index.catalog.categories.first(where: { $0.id == id })?.name == "Privacy over security" {
                        WarningBanner()
                    }
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.tweaks) { tweak in
                                TweakRow(tweak: tweak).tag(tweak.id)
                            }
                        } header: {
                            GroupHeader(group: group)
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { FilterBar() }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
    }

    private var title: String {
        switch model.sidebar {
        case .all: "All Settings"
        case .selected: "Selected"
        case .category(let id): model.index.catalog.categories.first { $0.id == id }?.name ?? ""
        }
    }

    private var subtitle: String {
        if let name = model.activeProfileName {
            return "Profile: \(name)\(model.activeProfileIsDirty ? " (edited)" : "")"
        }
        return "\(model.selection.count) selected"
    }
}

private struct WarningBanner: View {
    var body: some View {
        Label {
            Text("These trade security for privacy. They turn off protections like Gatekeeper, File Quarantine and automatic security updates. Only enable them if you understand the risk.")
                .font(.callout)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .listRowSeparator(.hidden)
    }
}

private struct GroupHeader: View {
    @Environment(AppModel.self) private var model
    let group: TweakGroup

    var body: some View {
        let state = model.state(of: group.tweaks)
        HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { state == .all },
                set: { model.setSelected(group.tweaks, $0) }
            )) { EmptyView() }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .overlay {
                // Show a mixed-state dash when partially selected.
                if state == .some {
                    Image(systemName: "minus").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 14, height: 14)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 3))
                        .allowsHitTesting(false)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                if !group.breadcrumb.isEmpty {
                    Text(group.breadcrumb).font(.caption2).foregroundStyle(.secondary)
                }
                Text(group.title).font(.headline)
            }
            Spacer()
            Text("\(group.tweaks.filter { model.isSelected($0) }.count)/\(group.tweaks.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct TweakRow: View {
    @Environment(AppModel.self) private var model
    let tweak: Tweak

    var body: some View {
        HStack(spacing: 10) {
            StateDot(state: model.liveStates[tweak.id], history: model.history[tweak.id])
            VStack(alignment: .leading, spacing: 3) {
                Text(tweak.displayName)
                    .lineLimit(2)
                    .help(tweak.displayName)
                HStack(spacing: 4) {
                    LevelBadge(level: tweak.level)
                    if !tweak.isRevertible {
                        Badge(text: "One-way", color: .gray, systemImage: "arrow.right")
                            .help("Can't be undone from PrivacyDeck")
                    }
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { model.isSelected(tweak) },
                set: { model.setSelected(tweak, $0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Apply Now…") { model.requestRun(.apply, tweaks: [tweak]) }
            if tweak.isRevertible {
                Button("Revert Now…") { model.requestRun(.revert, tweaks: [tweak]) }
            }
        }
    }
}

struct StateDot: View {
    let state: LiveState?
    let history: HistoryEntry?

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 9, height: 9)
            .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
            .help(help)
    }

    private var color: Color {
        switch state {
        case .active: return .green
        case .inactive: return .orange
        default: break
        }
        guard let h = history else { return .clear }
        if !h.succeeded { return .red }
        return h.action == .applied ? .green.opacity(0.45) : .clear
    }

    private var help: String {
        var parts: [String] = []
        switch state {
        case .active: parts.append("Currently active on this Mac")
        case .inactive: parts.append("Not active on this Mac")
        default: parts.append("Current state can't be detected")
        }
        if let h = history {
            parts.append("Last \(h.action.rawValue)\(h.succeeded ? "" : " (failed)") \(h.date.formatted(.relative(presentation: .named)))")
        }
        return parts.joined(separator: " · ")
    }
}

struct LevelBadge: View {
    let level: Level?
    var body: some View {
        switch level {
        case .standard: Badge(text: "Recommended", color: .green, systemImage: "checkmark.seal")
        case .strict: Badge(text: "Strict", color: .orange, systemImage: "exclamationmark.circle")
        case nil: Badge(text: "Not recommended", color: .red, systemImage: "hand.raised")
        }
    }
}

struct Badge: View {
    let text: String
    let color: Color
    var systemImage: String?

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .foregroundStyle(color)
        .background(color.opacity(0.12), in: Capsule())
    }
}

/// Chip row for filtering by recommendation level and status.
private struct FilterBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            Chip(title: "All", count: nil, color: .accentColor, isOn: model.levelFilter.isEmpty) {
                model.levelFilter = []
            }
            ForEach(LevelFilter.allCases) { level in
                Chip(title: level.title, count: model.count(for: level), color: color(level),
                     isOn: model.levelFilter.contains(level)) {
                    if model.levelFilter.contains(level) { model.levelFilter.remove(level) }
                    else { model.levelFilter.insert(level) }
                }
            }
            Spacer(minLength: 8)
            Picker("Status", selection: $model.statusFilter) {
                ForEach(StatusFilter.allCases) { f in
                    Text(f.title).tag(f)
                    if f == .any { Divider() }
                }
            }
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
            .help("Filter by current state or whether a setting can be undone")
            if model.isFiltering {
                Button { model.clearFilters() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Clear filters")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func color(_ level: LevelFilter) -> Color {
        switch level {
        case .recommended: .green
        case .strict: .orange
        case .notRecommended: .red
        }
    }
}

private struct Chip: View {
    let title: String
    let count: Int?
    let color: Color
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                if let count {
                    Text("\(count)").monospacedDigit().opacity(0.7)
                }
            }
            .font(.callout.weight(isOn ? .semibold : .regular))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .foregroundStyle(isOn ? color : .secondary)
            .background(isOn ? color.opacity(0.15) : Color.primary.opacity(0.05), in: Capsule())
            .overlay(Capsule().strokeBorder(isOn ? color.opacity(0.5) : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
