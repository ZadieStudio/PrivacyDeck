import SwiftUI

struct InspectorView: View {
    @Environment(AppModel.self) private var model
    @State private var showRevert = false

    var body: some View {
        if let tweak = model.inspected {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(model.path(of: tweak).joined(separator: " › "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(tweak.displayName)
                        .font(.title2.weight(.semibold))
                        .textSelection(.enabled)
                    HStack(spacing: 6) {
                        LevelBadge(level: tweak.level)
                        Badge(text: tweak.isRevertible ? "Revertible" : "One-way",
                              color: tweak.isRevertible ? .blue : .gray,
                              systemImage: tweak.isRevertible ? "arrow.uturn.backward" : "arrow.right")
                        stateBadge(tweak)
                    }
                    if tweak.id == KnowledgeGraph.tweakID, !KnowledgeGraph.statusDetail.isEmpty {
                        Text(KnowledgeGraph.statusDetail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if KnowledgeGraph.needsFullDiskAccess() {
                            Button(FullDiskAccess.buttonTitle()) { FullDiskAccess.open() }
                        }
                    }

                    HStack {
                        Toggle("Include in selection", isOn: Binding(
                            get: { model.isSelected(tweak) },
                            set: { model.setSelected(tweak, $0) }
                        ))
                        .toggleStyle(.switch)
                        Spacer()
                        Button("Apply Now…") { model.requestRun(.apply, tweaks: [tweak]) }
                        if tweak.isRevertible {
                            Button("Revert…") { model.requestRun(.revert, tweaks: [tweak]) }
                        }
                    }

                    if let h = model.history[tweak.id] {
                        Label("Last \(h.action.rawValue) \(h.date.formatted(date: .abbreviated, time: .shortened))\(h.succeeded ? "" : " — reported an error")",
                              systemImage: h.succeeded ? "clock" : "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(h.succeeded ? Color.secondary : Color.red)
                    }

                    Divider()

                    if tweak.docs.isEmpty {
                        Text("No documentation for this item.").foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(tweak.docs.enumerated()), id: \.offset) { _, doc in
                            DocsView(markdown: doc)
                        }
                    }

                    Divider()

                    Picker("", selection: $showRevert) {
                        Text("Apply code").tag(false)
                        Text("Revert code").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(!tweak.isRevertible)

                    CodeView(code: showRevert ? (tweak.revertCode ?? "") : tweak.code)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: tweak.id) { showRevert = false }
        } else {
            ContentUnavailableView("Select a Setting", systemImage: "sidebar.right",
                                   description: Text("Click a row to see what it does and the exact script it runs."))
        }
    }

    @ViewBuilder
    private func stateBadge(_ tweak: Tweak) -> some View {
        switch model.liveStates[tweak.id] {
        case .active: Badge(text: "Active now", color: .green, systemImage: "circle.fill")
        case .inactive: Badge(text: "Not active", color: .orange, systemImage: "circle")
        default: EmptyView()
        }
    }
}

struct CodeView: View {
    let code: String
    var body: some View {
        ScrollView(.horizontal) {
            Text(code)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }
}

/// Renders privacy.sexy's docs markdown: paragraphs, bullet lists, `> **Caution**` callouts,
/// and reference-style links (`[1]: url "title"`) collected into a Sources list.
struct DocsView: View {
    let markdown: String

    private struct Ref: Identifiable { let id: String; let url: URL; let title: String }
    private enum Block: Identifiable {
        case paragraph(String), quote(String), list([String])
        var id: String {
            switch self {
            case .paragraph(let s), .quote(let s): s
            case .list(let items): items.joined()
            }
        }
    }

    var body: some View {
        let (blocks, refs) = parse()
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let s):
                    Text(inline(s)).fixedSize(horizontal: false, vertical: true)
                case .quote(let s):
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(inline(s)).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                case .list(let items):
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("•")
                                Text(inline(item)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            if !refs.isEmpty {
                DisclosureGroup("Sources (\(refs.count))") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(refs) { ref in
                            Link(destination: ref.url) {
                                Text("[\(ref.id)] \(ref.title)").multilineTextAlignment(.leading)
                            }
                            .font(.caption)
                        }
                    }
                    .padding(.top, 4)
                }
                .font(.callout)
            }
        }
        .textSelection(.enabled)
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    private static let refPattern = try! NSRegularExpression(pattern: #"^\[([^\]]+)\]:\s*(\S+)(?:\s+"(.*)")?\s*$"#)

    private static func isListItem(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("- ") || t.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil
    }

    private func parse() -> ([Block], [Ref]) {
        var blocks: [Block] = []
        var refs: [Ref] = []
        let paragraphs = markdown.components(separatedBy: "\n\n")
        for para in paragraphs {
            let lines = para.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard !lines.isEmpty else { continue }
            var rest: [String] = []
            for line in lines {
                let r = NSRange(line.startIndex..., in: line)
                if let m = Self.refPattern.firstMatch(in: line, range: r),
                   let idR = Range(m.range(at: 1), in: line), let urlR = Range(m.range(at: 2), in: line),
                   let url = URL(string: String(line[urlR])) {
                    let title = Range(m.range(at: 3), in: line).map { String(line[$0]) } ?? url.host() ?? url.absoluteString
                    refs.append(Ref(id: String(line[idR]), url: url, title: title))
                } else {
                    rest.append(line)
                }
            }
            guard !rest.isEmpty else { continue }
            if rest.allSatisfy({ $0.hasPrefix(">") }) {
                blocks.append(.quote(rest.map { $0.drop(while: { $0 == ">" || $0 == " " }) }.joined(separator: " ")))
            } else if let first = rest.first, Self.isListItem(first) {
                var items: [String] = []
                for l in rest {
                    let t = l.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("- ") { items.append(String(t.dropFirst(2))) }
                    else if Self.isListItem(t) { items.append(t) }
                    else if !items.isEmpty { items[items.count - 1] += " " + t }
                    else { items.append(t) }
                }
                blocks.append(.list(items))
            } else {
                blocks.append(.paragraph(rest.joined(separator: " ")))
            }
        }
        return (blocks, refs)
    }
}
