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
        .alert("PrivacyDeck", isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button("OK") { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Menu {
                Section("Presets") {
                    ForEach(BuiltInPreset.allCases) { preset in
                        Button {
                            model.apply(preset: preset)
                        } label: {
                            Text(preset.title)
                            Text(preset.subtitle)
                        }
                    }
                }
                Section {
                    Button("Select What's Active on This Mac") { model.selectCurrentlyActive() }
                }
                if !model.profiles.isEmpty {
                    Section("Profiles") {
                        ForEach(model.profiles) { p in
                            Button(p.name) { model.load(p) }
                        }
                    }
                }
            } label: {
                Label("Presets", systemImage: "slider.horizontal.3")
            }
            .help("Load a preset or saved profile")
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
                    model.requestRun(.apply)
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
