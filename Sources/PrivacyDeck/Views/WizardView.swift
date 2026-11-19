import SwiftUI

/// The Privacy Checkup: a few plain-language screens that build a profile.
struct WizardView: View {
    @Environment(AppModel.self) private var model
    let session: WizardSession

    var body: some View {
        VStack(spacing: 0) {
            ProgressHeader(session: session)
            Divider()
            ScrollView {
                Group {
                    switch session.page {
                    case .welcome: WelcomePage(session: session)
                    case .personas: PersonaPage(session: session)
                    case .step(let i): StepPage(session: session, step: session.content.steps[i])
                    case .review: ReviewPage(session: session)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(session.page)
            Divider()
            footer
        }
        .frame(width: 780, height: 640)
    }

    private var footer: some View {
        HStack {
            if session.page == .welcome && session.isFirstRun {
                Button("Skip to advanced mode") { model.skipWizard() }
                    .buttonStyle(.link)
            } else {
                Button("Cancel") {
                    if session.isFirstRun { model.skipWizard() } else { model.wizard = nil }
                }
                .keyboardShortcut(.cancelAction)
            }
            Spacer()
            if session.page != .welcome {
                Button("Back") { session.back() }
            }
            switch session.page {
            case .welcome:
                Button("Get Started") { session.next() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            case .review:
                Button("See Every Setting") { model.finishWizard(session, .browse) }
                Button(session.editingProfile == nil ? "Save for Later" : "Save Changes") { model.finishWizard(session, .save) }
                Button("Apply Now…") { model.finishWizard(session, .apply) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(session.selectedTweaks.isEmpty)
            default:
                Button("Next") { session.next() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

private struct ProgressHeader: View {
    let session: WizardSession

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(session.pages.enumerated()), id: \.offset) { i, page in
                let current = i == session.pageIndex
                let done = i < session.pageIndex
                HStack(spacing: 5) {
                    ZStack {
                        Circle().fill(current || done ? Color.accentColor : Color.secondary.opacity(0.25))
                        if done {
                            Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                        } else {
                            Text("\(i + 1)").font(.system(size: 9, weight: .bold)).foregroundStyle(current ? .white : .secondary)
                        }
                    }
                    .frame(width: 18, height: 18)
                    if current {
                        Text(session.title(of: page)).font(.callout.weight(.semibold)).lineLimit(1).fixedSize()
                    }
                }
                if i < session.pages.count - 1 {
                    Rectangle().fill(done ? Color.accentColor : Color.secondary.opacity(0.2)).frame(height: 2)
                        .frame(maxWidth: current ? 24 : .infinity)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}

// MARK: - Pages

private struct WelcomePage: View {
    let session: WizardSession

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 54))
                .foregroundStyle(.white, Color.accentColor)
            VStack(alignment: .leading, spacing: 8) {
                Text(session.editingProfile == nil ? "Let's set up your Mac's privacy" : "Update “\(session.editingProfile!.name)”")
                    .font(.largeTitle.weight(.bold))
                Text("Answer a few plain questions and PrivacyDeck will pick the right settings for you. It takes about two minutes.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 14) {
                point("text.bubble", "No jargon", "Every choice says what it does and what you might notice.")
                point("eye", "Nothing happens behind your back", "You'll see the full list of changes before anything is applied.")
                point("arrow.uturn.backward.circle", "Undo is easy", "Almost every change can be reversed later with one click.")
                point("hand.thumbsup", "Not sure? Just click Next", "Each screen starts with our recommended answer already picked.")
            }
        }
    }

    private func point(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(Color.accentColor).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PersonaPage: View {
    let session: WizardSession

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageTitle(icon: "person.crop.circle", title: "How do you use this Mac?",
                      intro: "Pick any that apply, or none. This only changes which answers we recommend on the next screens.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(session.content.personas) { p in
                    let on = session.isPersonaSelected(p)
                    Button { session.togglePersona(p) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: p.icon).font(.title2).frame(width: 30)
                                .foregroundStyle(on ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.title).font(.headline).foregroundStyle(.primary)
                                Text(p.subtitle).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(on ? Color.accentColor : .secondary.opacity(0.5))
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                        .background(Card(selected: on))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct StepPage: View {
    let session: WizardSession
    let step: WizardStep

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageTitle(icon: step.icon, title: step.title, intro: step.intro)
            if let warning = step.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            ForEach(session.visibleItems(in: step)) { item in
                switch item.type {
                case .toggle: ToggleCard(session: session, item: item)
                case .choice: ChoiceCard(session: session, item: item)
                }
            }
        }
    }
}

private struct ReviewPage: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: WizardSession

    var body: some View {
        let all = session.selectedTweaks
        let reversible = all.filter(\.isRevertible).count
        let oneWay = all.count - reversible
        VStack(alignment: .leading, spacing: 18) {
            PageTitle(icon: "checklist", title: "Here's your plan",
                      intro: all.isEmpty ? "You haven't picked anything to change. Go back to choose some settings."
                             : "Nothing has changed yet. Check the list, name it, then apply it now or save it for later.")
            if !all.isEmpty {
                HStack(spacing: 12) {
                    stat("\(all.count)", "changes in total", .accentColor)
                    stat("\(reversible)", "can be undone any time", .green)
                    stat("\(oneWay)", "cleanups can't be undone", oneWay > 0 ? .orange : .secondary)
                }
            }
            ForEach(session.content.steps) { step in
                let lines = session.reviewLines(for: step)
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(step.title, systemImage: step.icon).font(.headline)
                        ForEach(lines) { line in
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: "checkmark").foregroundStyle(.green).font(.caption.weight(.bold))
                                Text(line.title)
                                Spacer()
                                Text("\(line.tweaks.count) setting\(line.tweaks.count == 1 ? "" : "s")")
                                    .font(.caption).foregroundStyle(.secondary)
                                if session.undo(for: line.tweaks) != .always {
                                    Badge(text: "Can't undo", color: .orange)
                                }
                            }
                            .padding(.leading, 4)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Card(selected: false))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Name this setup").font(.headline)
                TextField("Name", text: $session.profileName)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                Text("It's saved as a profile, so you can apply it again later or change your answers by running the checkup again.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func stat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title.weight(.bold)).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Card(selected: false))
    }
}

// MARK: - Cards

private struct ToggleCard: View {
    let session: WizardSession
    let item: WizardItem
    @State private var showSettings = false

    var body: some View {
        let tweaks = session.tweaks(for: item)
        let on = session.isOn(item)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(item.title).font(.headline)
                        if session.recommended(item) == .bool(true) { Badge(text: "Recommended", color: .green) }
                        if session.isAlreadyOn(tweaks) { Badge(text: "Already on", color: .blue, systemImage: "checkmark") }
                    }
                    Text(item.what ?? "").fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Toggle("", isOn: Binding(get: { on }, set: { session.setOn(item, $0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            Details(notice: item.notice ?? "", undo: session.undo(for: tweaks), tweaks: tweaks, expanded: $showSettings)
        }
        .padding(14)
        .background(Card(selected: on))
    }
}

private struct ChoiceCard: View {
    let session: WizardSession
    let item: WizardItem
    @State private var showSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.title).font(.headline)
            ForEach(item.options ?? []) { option in
                let selected = session.choice(item) == option.id
                let tweaks = session.available(option.tweakIDs)
                Button { session.choose(item, option) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .font(.title3)
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(option.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                                if session.recommended(item) == .option(option.id) { Badge(text: "Recommended", color: .green) }
                                if session.isAlreadyOn(tweaks) { Badge(text: "Already on", color: .blue, systemImage: "checkmark") }
                            }
                            Text(option.what).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected ? Color.accentColor.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let option = session.selectedOption(item) {
                let tweaks = session.available(option.tweakIDs)
                Details(notice: option.notice, undo: tweaks.isEmpty ? nil : session.undo(for: tweaks),
                        tweaks: tweaks, expanded: $showSettings)
                    .padding(.leading, 4)
            }
        }
        .padding(14)
        .background(Card(selected: false))
    }
}

/// "You might notice / Can I undo it? / Show the settings" block shared by both card types.
private struct Details: View {
    let notice: String
    let undo: UndoKind?
    let tweaks: [Tweak]
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            line("eye", "You might notice:", notice)
            if let undo {
                line(undo == .always ? "arrow.uturn.backward" : "exclamationmark.triangle",
                     "Can I undo it?", undo.text, color: undo == .always ? .secondary : .orange)
            }
            if !tweaks.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(tweaks) { t in
                            Text("• \(t.displayName)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("Show the \(tweaks.count) setting\(tweaks.count == 1 ? "" : "s") behind this")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .onTapGesture { expanded.toggle() }
                }
            }
        }
        .font(.callout)
    }

    private func line(_ icon: String, _ label: String, _ text: String, color: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).frame(width: 14).foregroundStyle(color)
            (Text(label).fontWeight(.medium) + Text(" " + text))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PageTitle: View {
    let icon: String
    let title: String
    let intro: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.title.weight(.bold))
            Text(intro)
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Card: View {
    let selected: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color.primary.opacity(0.04))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1))
    }
}
