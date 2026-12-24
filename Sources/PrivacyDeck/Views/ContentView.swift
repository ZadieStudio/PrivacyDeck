import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var showSaveProfile = false
    @State private var showInspector = true

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
        } detail: {
            TweakListView()
                .frame(minWidth: 480)
                .searchable(text: $model.search, placement: .toolbar, prompt: "Search settings")
                .inspector(isPresented: $showInspector) {
                    InspectorView()
                        .inspectorColumnWidth(min: 300, ideal: 400, max: 560)
                }
        }
        .toolbar { toolbar }
        .sheet(isPresented: $showSaveProfile) { SaveProfileSheet() }
        .sheet(isPresented: Binding(
            get: { model.pendingConfirmation != nil },
            set: { if !$0 { model.pendingConfirmation = nil } }
        )) { ConfirmRunSheet() }
        .sheet(item: $model.session) { session in RunSheet(session: session) }
        .sheet(isPresented: $model.showHistory) { HistoryView() }
        .sheet(item: $model.wizard) { wizard in
            WizardView(session: wizard).interactiveDismissDisabled()
        }
        .alert("PrivacyDeck", isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button("OK") { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .alert("Full Disk Access", isPresented: $model.fullDiskPrompt) {
            Button("Not Now", role: .cancel) {}
            Button(FullDiskAccess.buttonTitle()) { model.openFullDiskAccess() }
                .keyboardShortcut(.defaultAction)
        } message: {
            Text(FullDiskAccess.promptMessage())
        }
        .alert(
            "Update Available",
            isPresented: Binding(
                get: { model.updatePrompt != nil },
                set: { if !$0 { model.updatePrompt = nil } }
            ),
            presenting: model.updatePrompt
        ) { prompt in
            if prompt.homebrew {
                Button("Copy Command") { model.copyBrewUpgradeCommand() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Download") { model.downloadUpdate() }
                    .keyboardShortcut(.defaultAction)
            }
            Button("Not Now", role: .cancel) {}
        } message: { prompt in
            Text(UpdateCheck.message(for: prompt))
        }
        .onAppear { Task { await model.checkForUpdateIfDue() } }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            ProfileSwitcher(showSaveProfile: $showSaveProfile)
        }
        ToolbarItem {
            Button {
                model.openWizard()
            } label: {
                Label("Checkup", systemImage: "wand.and.stars")
            }
            .help(model.activeProfile?.wizardAnswers != nil
                  ? "Run the Privacy Checkup again to change “\(model.activeProfile!.name)”"
                  : "Run the Privacy Checkup: a few plain questions that build a profile for you")
        }
        ToolbarItem {
            Button {
                showSaveProfile = true
            } label: {
                Label("Save Profile", systemImage: "square.and.arrow.down.on.square")
            }
            .help("Save the current selection as a profile")
        }
        ToolbarItem {
            Menu {
                Button("Open in Terminal Instead…") {
                    model.requestRun(.apply, forTerminal: true)
                }
                Button("Export Apply Script…") { model.exportScript(.apply) }
                Button("Export Revert Script…") { model.exportScript(.revert) }
                Divider()
                Button("Refresh Current State") { Task { await model.refreshLiveStates() } }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
        ToolbarItem {
            Button {
                model.showHistory = true
            } label: {
                Label("History", systemImage: "clock.arrow.circlepath")
            }
            .help("See past changes and go back to an earlier state")
        }
        ToolbarItem {
            Button {
                model.requestRun(.revert)
            } label: {
                Label("Revert", systemImage: "arrow.uturn.backward")
            }
            .help("Revert the selected settings that support it")
            .disabled(!model.selectedTweaks.contains(where: \.isRevertible))
        }
        ToolbarItem {
            Button { showInspector.toggle() } label: { Label("Details", systemImage: "sidebar.right") }
                .help("Show or hide details")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.requestRun(.apply)
            } label: {
                Label("Apply \(model.selection.count)", systemImage: "checkmark.shield.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.selection.isEmpty)
            .help("Apply the selected settings (asks for your password once)")
        }
    }
}

/// Toolbar menu for switching between built-in profiles, the user's profiles and quick presets.
struct ProfileSwitcher: View {
    @Environment(AppModel.self) private var model
    @Binding var showSaveProfile: Bool

    var body: some View {
        Menu {
            Section("Built-in Profiles") {
                ForEach(model.builtInProfiles) { b in
                    Toggle(isOn: Binding(get: { model.activeBuiltInID == b.id }, set: { _ in model.load(b) })) {
                        Label(b.name, systemImage: b.icon)
                    }
                }
            }
            Section("My Profiles") {
                if model.profiles.isEmpty {
                    Text("No saved profiles yet")
                }
                ForEach(model.profiles) { p in
                    Toggle(p.name, isOn: Binding(get: { model.activeProfileID == p.id }, set: { _ in model.load(p) }))
                }
            }
            Section("Quick Presets") {
                ForEach(BuiltInPreset.allCases) { preset in
                    Button {
                        model.apply(preset: preset)
                    } label: {
                        Text(preset.title)
                        Text(preset.subtitle)
                    }
                }
                Button("What's Active on This Mac") { model.selectCurrentlyActive() }
            }
            Divider()
            Button("Run Privacy Checkup…") { model.openWizard() }
            if let p = model.activeProfile, model.activeProfileIsDirty {
                Button("Update “\(p.name)” with Changes") { model.updateProfile(p) }
            }
            if let b = model.activeBuiltIn {
                Button("Duplicate “\(b.name)” to Edit") { model.duplicate(b) }
            }
            Button("Save Selection as Profile…") { showSaveProfile = true }
            Button("Import Profile…") { model.importProfile() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: model.activeBuiltIn?.icon ?? (model.activeProfile != nil ? "person.crop.square" : "slider.horizontal.3"))
                Text(label).lineLimit(1)
            }
        }
        .menuIndicator(.visible)
        .fixedSize()
        .help("Switch profile")
    }

    private var label: String {
        guard let name = model.activeProfileName else { return "Custom" }
        return model.activeProfileIsDirty ? "\(name) (edited)" : name
    }
}
