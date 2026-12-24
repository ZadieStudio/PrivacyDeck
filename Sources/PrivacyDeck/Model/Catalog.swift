import Foundation

/// Recommendation level as defined by privacy.sexy.
enum Level: String, Codable, CaseIterable {
    case standard
    case strict

    var label: String {
        switch self {
        case .standard: "Recommended"
        case .strict: "Strict"
        }
    }
}

/// One toggleable item (a privacy.sexy "script").
struct Tweak: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let level: Level?
    let docs: [String]
    let code: String
    let revertCode: String?

    var isRevertible: Bool { !(revertCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Plain-text name (privacy.sexy uses a little markdown in a few names).
    var displayName: String { name.replacingOccurrences(of: "**", with: "") }
}

final class TweakCategory: Codable, Identifiable {
    let id: String
    let name: String
    let docs: [String]
    let categories: [TweakCategory]
    let scripts: [Tweak]

    init(id: String, name: String, docs: [String], categories: [TweakCategory] = [], scripts: [Tweak] = []) {
        self.id = id
        self.name = name
        self.docs = docs
        self.categories = categories
        self.scripts = scripts
    }

    var allTweaks: [Tweak] { scripts + categories.flatMap(\.allTweaks) }
}

struct Catalog: Codable {
    let source: String
    let version: String
    let exportedAt: String
    let totalScripts: Int
    let categories: [TweakCategory]

    func appending(_ extra: TweakCategory) -> Catalog {
        Catalog(
            source: source,
            version: version,
            exportedAt: exportedAt,
            totalScripts: totalScripts + extra.allTweaks.count,
            categories: categories + [extra]
        )
    }
}

/// A group of tweaks shown under one heading in the list (one per category node that owns scripts).
struct TweakGroup: Identifiable {
    let id: String
    let path: [String]
    let category: TweakCategory
    let tweaks: [Tweak]

    var title: String { path.last ?? "" }
    var breadcrumb: String { path.dropLast().joined(separator: " › ") }
}

/// Flattened, indexed view of the catalog.
struct CatalogIndex {
    let catalog: Catalog
    let tweaks: [Tweak]
    let byID: [String: Tweak]
    /// Category path for each tweak id.
    let paths: [String: [String]]
    /// Top-level category id for each tweak id.
    let topLevel: [String: String]
    /// Groups per top-level category id.
    let groups: [String: [TweakGroup]]

    init(catalog: Catalog) {
        self.catalog = catalog
        var tweaks: [Tweak] = []
        var paths: [String: [String]] = [:]
        var topLevel: [String: String] = [:]
        var groups: [String: [TweakGroup]] = [:]

        func walk(_ cat: TweakCategory, path: [String], top: String) {
            let p = path + [cat.name]
            if !cat.scripts.isEmpty {
                groups[top, default: []].append(TweakGroup(id: cat.id, path: p, category: cat, tweaks: cat.scripts))
            }
            for t in cat.scripts {
                tweaks.append(t)
                paths[t.id] = p
                topLevel[t.id] = top
            }
            for sub in cat.categories { walk(sub, path: p, top: top) }
        }
        for top in catalog.categories { walk(top, path: [], top: top.id) }

        self.tweaks = tweaks
        self.byID = Dictionary(tweaks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.paths = paths
        self.topLevel = topLevel
        self.groups = groups
    }

    static func loadBundled() throws -> CatalogIndex {
        guard let url = Bundle.module.url(forResource: "catalog", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode(Catalog.self, from: data)
        return CatalogIndex(catalog: decoded.appending(try NativeCatalog.category()))
    }

    /// Ids matching a built-in preset, mirroring privacy.sexy's selection levels.
    func ids(for preset: BuiltInPreset) -> Set<String> {
        switch preset {
        case .none: []
        case .standard: Set(tweaks.filter { $0.level == .standard }.map(\.id))
        case .strict: Set(tweaks.filter { $0.level != nil }.map(\.id))
        case .all: Set(tweaks.map(\.id))
        }
    }
}

enum BuiltInPreset: String, CaseIterable, Identifiable {
    case none, standard, strict, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "None"
        case .standard: "Recommended"
        case .strict: "Strict"
        case .all: "Everything"
        }
    }
    var subtitle: String {
        switch self {
        case .none: "Clear the selection"
        case .standard: "Safe for most people"
        case .strict: "Recommended + stricter tweaks that may affect features"
        case .all: "Every tweak, including unrecommended ones"
        }
    }
}
