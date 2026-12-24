import Foundation

/// Tweaks PrivacyDeck owns. They are merged in at launch so a privacy.sexy catalog
/// export cannot wipe them, and so this one can run inside the app instead of under sudo.
enum NativeCatalog {
    private struct File: Codable {
        struct Cat: Codable { let id, name: String; let docs: [String] }
        struct Item: Codable { let id, name: String; let level: Level; let docs: [String] }
        let category: Cat
        let tweaks: [Item]
    }

    static func category() throws -> TweakCategory {
        guard let url = Bundle.module.url(forResource: "native", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        let tweaks = file.tweaks.map { item in
            Tweak(
                id: item.id,
                name: item.name,
                level: item.level,
                docs: item.docs,
                code: script(for: item.id, command: "apply"),
                revertCode: script(for: item.id, command: "revert")
            )
        }
        return TweakCategory(id: file.category.id, name: file.category.name, docs: file.category.docs, scripts: tweaks)
    }

    private static func script(for id: String, command: String) -> String {
        if id == KnowledgeGraph.tweakID { return KnowledgeGraph.shell(command: command) }
        return ":"
    }
}
