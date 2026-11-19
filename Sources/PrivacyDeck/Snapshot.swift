#if DEBUG
import AppKit
import SwiftUI

/// Debug aid: `PrivacyDeck --snapshot out.png [sidebarIndex] [inspectIndex]` renders the main window offscreen.
@MainActor
enum Snapshot {
    static func runIfRequested() {
        let args = CommandLine.arguments
        if let d = args.firstIndex(of: "--dump-script"), args.count > d + 1 {
            let idx = try! CatalogIndex.loadBundled()
            let ops = idx.tweaks.map { Operation(tweak: $0, mode: .apply) }
                + idx.tweaks.filter(\.isRevertible).map { Operation(tweak: $0, mode: .revert) }
            try? ScriptBuilder.script(for: ops, catalogVersion: idx.catalog.version)
                .write(toFile: args[d + 1], atomically: true, encoding: .utf8)
            exit(0)
        }
        guard let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 else { return }
        let out = URL(fileURLWithPath: args[i + 1])
        let model = AppModel()
        if args.count > i + 2, let cat = Int(args[i + 2]), model.index.catalog.categories.indices.contains(cat) {
            model.sidebar = .category(model.index.catalog.categories[cat].id)
        }
        if let b = model.builtInProfiles.first(where: { $0.id == "builtin.hardened" }) { model.load(b) }
        model.setSelected([model.index.byID["Disable remote Apple events"]!], false)
        if args.contains("--filter") { model.levelFilter = [.strict, .notRecommended]; model.statusFilter = .revertible }
        if args.count > i + 3, let t = Int(args[i + 3]) { model.inspectedID = model.visibleGroups.flatMap(\.tweaks)[t].id }
        var root: AnyView = AnyView(ContentView().environment(model))
        var size = NSSize(width: 1400, height: 860)
        if let w = args.firstIndex(of: "--wizard"), args.count > w + 1, let pageIndex = Int(args[w + 1]) {
            model.openWizard(firstRun: true)
            let s = model.wizard!
            if args.contains("--developer") { s.togglePersona(s.content.personas.first { $0.id == "developer" }!) }
            if args.contains("--traveler") { s.togglePersona(s.content.personas.first { $0.id == "traveler" }!) }
            s.page = s.pages[pageIndex]
            root = AnyView(WizardView(session: s).environment(model))
            size = NSSize(width: 780, height: 640)
        }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: root)
        window.setFrameOrigin(NSPoint(x: -3000, y: -3000))
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            let view = window.contentView!.superview ?? window.contentView!
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out)
            }
            exit(0)
        }
    }
}
#endif
