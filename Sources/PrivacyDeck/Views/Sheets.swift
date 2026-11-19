import SwiftUI

struct SaveProfileSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var notes = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Profile").font(.title3.weight(.semibold))
            Text("Saves the \(model.selection.count) selected settings so you can reload them later or export them to another Mac.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Name", text: $name, prompt: Text("e.g. Work laptop"))
            TextField("Notes", text: $notes, prompt: Text("Optional"), axis: .vertical)
                .lineLimit(2...4)
            if let existing = model.profiles.first(where: { $0.name == name }) {
                Text("A profile named “\(existing.name)” exists. Saving will replace its selection.")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    if var existing = model.profiles.first(where: { $0.name == trimmed }) {
                        existing.notes = notes.isEmpty ? existing.notes : notes
                        model.updateProfile(existing)
                    } else {
                        model.saveProfile(named: trimmed, notes: notes)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { name = model.activeProfile?.name ?? "" }
    }
}

struct ConfirmRunSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let pending = model.pendingConfirmation {
            let ops = pending.operations
            let oneWay = ops.filter { !$0.tweak.isRevertible && pending.mode == .apply }
            let risky = ops.filter { model.index.topLevel[$0.tweak.id].flatMap { id in
                model.index.catalog.categories.first { $0.id == id }?.name } == "Privacy over security" && pending.mode == .apply }
            let unrecommended = ops.filter { $0.tweak.level == nil && pending.mode == .apply }

            VStack(alignment: .leading, spacing: 14) {
                Label("\(pending.mode.verb) \(ops.count) setting\(ops.count == 1 ? "" : "s")?",
                      systemImage: pending.mode == .apply ? "checkmark.shield" : "arrow.uturn.backward")
                    .font(.title3.weight(.semibold))
                Text("macOS will ask for your administrator password once. Some changes need a restart or log-out to take effect.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !risky.isEmpty {
                    warning("\(risky.count) item(s) weaken macOS security (Gatekeeper, quarantine, updates).", color: .red)
                }
                if !unrecommended.isEmpty {
                    warning("\(unrecommended.count) item(s) are not recommended by privacy.sexy.", color: .orange)
                }
                if !oneWay.isEmpty {
                    warning("\(oneWay.count) item(s) delete data or can't be reverted.", color: .orange)
                }

                List(ops) { op in
                    HStack {
                        Text(op.tweak.displayName).lineLimit(1)
                        Spacer()
                        LevelBadge(level: op.tweak.level)
                    }
                }
                .frame(height: 200)
                .listStyle(.bordered(alternatesRowBackgrounds: true))

                HStack {
                    Button("Open in Terminal") { model.openPendingInTerminal() }
                        .help("Run the same script in Terminal and watch it with sudo")
                    Spacer()
                    Button("Cancel", role: .cancel) { model.pendingConfirmation = nil }
                        .keyboardShortcut(.cancelAction)
                    Button(pending.mode.verb) { model.confirmRun() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .tint(risky.isEmpty ? .accentColor : .red)
                }
            }
            .padding(20)
            .frame(width: 520)
        }
    }

    private func warning(_ text: String, color: Color) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(color)
            .font(.callout)
    }
}

struct RunSheet: View {
    @Environment(AppModel.self) private var model
    let session: RunSession
    @State private var expanded: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ProgressView(value: Double(session.completedCount), total: Double(max(session.operations.count, 1)))
            List {
                ForEach(Array(session.operations.enumerated()), id: \.offset) { i, op in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            icon(session.statuses[i])
                            Text(op.tweak.displayName).lineLimit(1)
                            Spacer()
                            if !session.output[i].isEmpty {
                                Button(expanded == i ? "Hide output" : "Output") { expanded = expanded == i ? nil : i }
                                    .buttonStyle(.link).font(.caption)
                            }
                        }
                        if expanded == i {
                            CodeView(code: session.output[i])
                        }
                    }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(minHeight: 260)

            if let err = session.errorMessage {
                Text(err).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button("Show Log in Finder") { session.revealLog() }
                Spacer()
                Button(session.finished ? "Done" : "Running…") { model.session = nil }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!session.finished)
            }
        }
        .padding(20)
        .frame(width: 560, height: 480)
    }

    @ViewBuilder
    private var header: some View {
        if session.cancelled {
            Label("Cancelled — nothing was changed", systemImage: "xmark.circle").font(.title3.weight(.semibold))
        } else if session.finished {
            Label("\(session.succeededCount) succeeded" + (session.failedCount > 0 ? ", \(session.failedCount) reported errors" : ""),
                  systemImage: session.failedCount > 0 ? "exclamationmark.triangle" : "checkmark.circle.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(session.failedCount > 0 ? .orange : .green)
        } else {
            Label("\(session.mode == .apply ? "Applying" : "Reverting") \(session.operations.count) settings…", systemImage: "gearshape.2")
                .font(.title3.weight(.semibold))
        }
    }

    @ViewBuilder
    private func icon(_ status: ItemStatus) -> some View {
        switch status {
        case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
        case .running: ProgressView().controlSize(.small)
        case .succeeded: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let code): Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).help("Exit code \(code)")
        }
    }
}
