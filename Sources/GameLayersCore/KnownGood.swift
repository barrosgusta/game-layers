import Foundation

package enum ConfigurationField: String, CaseIterable, Codable, Sendable {
    case build = "Game build"
    case system = "macOS"
    case crossOver = "CrossOver"
    case wine = "Wine"
    case sidecar = "Wine with x87"
    case metal = "D3DMetal"
    case dxvk = "DXVK"
    case dxmt = "DXMT"
    case preference = "Bottle graphics"
    case renderer = "Configured layer"
    case msync = "MSync"
    case display = "Display"
    case hiDPI = "Bottle HiDPI"
    case storage = "Game USB link"
    case proxies = "Local DLLs"
    case files = "Local file digest"
    case overrides = "DLL override digest"
    case environment = "Graphics environment digest"
    case launch = "Steam launch digest"
    case cache = "Shader cache"
    case gpu = "GPU digest"
    case runtime = "Cache runtime digest"
    case location = "Installation digest"

    var isRuntime: Bool {
        [.crossOver, .wine, .sidecar, .metal, .dxvk, .dxmt, .runtime].contains(self)
    }
    var isDigest: Bool {
        [.files, .overrides, .environment, .launch, .gpu, .runtime, .location].contains(self)
    }
}

package struct ConfigurationRow: Identifiable, Sendable {
    package let id: ConfigurationField
    package let before: String?
    package let current: String
    package var changed: Bool { before != nil && before != current }
    package func label(_ value: String) -> String {
        id.isDigest && value.count > 12 ? String(value.prefix(12)) : value
    }
}

struct GameConfiguration: Codable, Hashable, Sendable {
    var values: [ConfigurationField: String]

    func rows(since saved: Self?) -> [ConfigurationRow] {
        ConfigurationField.allCases.compactMap { field in
            guard values[field] != nil || saved?.values[field] != nil else { return nil }
            return ConfigurationRow(
                id: field, before: saved.map { $0.values[field] ?? "Unknown" },
                current: values[field] ?? "Unknown")
        }
    }

    static func capture(
        _ game: Game, installed: [RuntimeItem], steam: SteamEvidence?,
        overrides: OverrideEvidence, link: StorageLink.Link?, environment: CacheEnvironment?
    ) -> Self {
        var fields: [ConfigurationField: String] = [
            .system: ProcessInfo.processInfo.operatingSystemVersionString,
            .renderer: game.renderer.rawValue, .preference: game.bottle.preference.rawValue,
            .msync: game.bottle.msync ? "On" : "Off",
            .cache: game.cache == nil ? "Unsupported" : game.renderer.rawValue,
            .location: fingerprint([game.bottle.root.path, game.executable?.path ?? ""]),
        ]
        if game.steamID != nil {
            fields[.build] = DiagnosticReport.number(game.build) ?? "Unknown"
            fields[.launch] = steam?.digest ?? "Unknown"
        }
        if !game.display.isEmpty { fields[.display] = game.display }
        if game.bottle.inheritsResolution { fields[.hiDPI] = "Default" }
        if let flag = game.bottle.highResolution { fields[.hiDPI] = flag ? "On" : "Off" }
        fields[.storage] = link?.rawValue
        fields[.proxies] =
            overrides.proxies.isEmpty ? "None detected" : overrides.proxies.joined(separator: ", ")
        func digest(_ values: [String]) -> String {
            if overrides.incomplete { return "Unknown" }
            return values.isEmpty ? "None" : fingerprint(values)
        }
        fields[.files] = digest(overrides.files)
        fields[.overrides] = digest(overrides.rules.sorted())
        let bottleConfig = game.bottle.root.appending(path: "cxbottle.conf")
        if let data = RuntimeCatalog.read(bottleConfig, limit: 1 << 20),
            let doc = try? AdvancedDocument(data, scope: .environment, subject: ""), !doc.values.isEmpty
        {
            fields[.environment] = fingerprint(
                doc.values.keys.sorted().map { $0 + "=" + (doc.values[$0] ?? "") })
        }
        if let environment {
            fields[.gpu] = environment.gpu
            fields[.runtime] = environment.runtime.map { fingerprint([$0]) } ?? "Unknown"
        }
        for field in ConfigurationField.allCases where field.isRuntime && field != .runtime {
            let versions = installed.compactMap { $0.versions[field] }.sorted()
            if !versions.isEmpty { fields[field] = versions.joined(separator: ", ") }
        }
        return Self(values: fields)
    }
}

package struct KnownGood: Codable, Equatable, Sendable {
    let schema: Int
    let owner: String
    let configuration: GameConfiguration
    package let date: Date
    package let notes: String
    package static let noteLimit = 500
}

struct KnownGoodStore: Sendable {
    let root: URL

    func file(_ id: String) -> URL { root.appending(path: fingerprint([id]) + ".json") }

    func load(_ id: String) throws -> KnownGood? {
        let url = file(id)
        try require(!root.linked && !url.linked, "Unexpected snapshot link.")
        guard url.exists else { return nil }
        guard let data = RuntimeCatalog.read(url, limit: 256 << 10),
            let value = try? JSONDecoder().decode(KnownGood.self, from: data), value.schema == 1,
            value.owner == fingerprint([id]), value.notes.count <= KnownGood.noteLimit,
            value.configuration.values[.location] != nil, value.date.timeIntervalSinceReferenceDate.isFinite
        else { throw Problem("The saved snapshot is unreadable or belongs to another installation.") }
        return value
    }

    // A nil note means remove. An empty string saves a configuration without notes.
    @discardableResult
    func update(_ id: String, configuration: GameConfiguration, notes: String?, previous: KnownGood?) throws
        -> KnownGood?
    {
        let fm = FileManager.default
        try require(!root.linked && root.canonical.path == root.path, "Unexpected snapshot location.")
        try fm.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        try lockForUpdate(
            fd, unavailable: "Cannot open the snapshot folder.",
            busy: "Another snapshot update is in progress.")
        defer { finishUpdate(fd) }
        let saved = try load(id)
        try require(saved == previous, "The saved snapshot changed. Refresh before continuing.")
        let url = file(id)
        if let notes {
            try require(notes.count <= KnownGood.noteLimit && notes.utf8.count <= 8192, "Shorten the notes.")
            let record = KnownGood(
                schema: 1, owner: fingerprint([id]), configuration: configuration,
                date: Date(), notes: notes.trimmingCharacters(in: .whitespacesAndNewlines))
            let data = try JSONEncoder().encode(record)
            try require(data.count <= 256 << 10, "This configuration is too large to save.")
            try data.write(to: url, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            let check = try load(id)
            try require(check == record, "Couldn’t verify the snapshot. Refresh to check its status.")
            return check
        }
        try require(previous != nil, "No saved snapshot to remove.")
        try fm.removeItem(at: url)
        return nil
    }
}
