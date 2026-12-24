import AppKit
import SwiftUI

@main
struct PrivacyDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("PrivacyDeck") {
            ContentView()
                .environment(model)
                .frame(minWidth: 1000, minHeight: 620)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .newItem) {
                Button("Run Privacy Checkup…") { model.openWizard() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
            }
            CommandMenu("Selection") {
                ForEach(BuiltInPreset.allCases) { preset in
                    Button("Select \(preset.title)") { model.apply(preset: preset) }
                }
                Divider()
                Button("Select What's Active on This Mac") { model.selectCurrentlyActive() }
            }
            CommandMenu("Run") {
                Button("Apply Selected…") { model.requestRun(.apply) }
                    .keyboardShortcut(.return, modifiers: .command)
                Button("Revert Selected…") { model.requestRun(.revert) }
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                Divider()
                Button("Export Apply Script…") { model.exportScript(.apply) }
                Button("Export Revert Script…") { model.exportScript(.revert) }
                Divider()
                Button("History & Restore Points…") { model.showHistory = true }
                    .keyboardShortcut("y", modifiers: .command)
                Button("Undo Everything PrivacyDeck Changed…") { model.requestUndoEverything() }
                Button("Reset to Apple's Defaults…") { model.requestAppleDefaults() }
                Divider()
                Button("Refresh Current State") { Task { await model.refreshLiveStates() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
            CommandGroup(after: .importExport) {
                Button("Sync Profiles Now") { model.syncProfiles() }
                    .disabled(!model.sync.isEnabled)
                Button("Import Profile…") { model.importProfile() }
            }
        }
        Settings {
            SettingsView().environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Running from `swift run` has no bundle; make sure we still get a Dock icon and focus.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        SyncSelfTest.runIfRequested()
        RestoreSelfTest.runIfRequested()
        KnowledgeGraphSelfTest.runIfRequested()
        UpdateCheckSelfTest.runIfRequested()
        Snapshot.runIfRequested()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
