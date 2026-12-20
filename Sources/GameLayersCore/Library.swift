import CryptoKit
import Foundation

package struct Problem: LocalizedError, Sendable {
    package let errorDescription: String?
    package init(_ message: String) { errorDescription = message }
}
func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw Problem(message) }
}

func lockForUpdate(_ fd: Int32, unavailable: String, busy: String) throws {
    guard fd >= 0 else { throw Problem(unavailable) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        close(fd)
        throw Problem(busy)
    }
}

func finishUpdate(_ fd: Int32) {
    // Closing alone can leave the lock held if another process inherited a duplicate.
    flock(fd, LOCK_UN)
    close(fd)
}

extension URL {
    var canonical: URL { standardizedFileURL.resolvingSymlinksInPath() }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
    var file: Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeRegular
    }
    var directory: Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType)
            == .typeDirectory
    }
    var linked: Bool { (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil }
    var children: [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: self, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }
    func text(limit: Int = 1_048_576) -> String {
        guard file, let data = try? Data(contentsOf: self, options: .mappedIfSafe) else { return "" }
        return String(decoding: data.suffix(limit), as: UTF8.self)
    }
    func digest() throws -> String {
        let input = try FileHandle(forReadingFrom: self)
        defer { try? input.close() }
        var hash = SHA256()
        while let part = try input.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
extension String {
    var component: Bool {
        !isEmpty && self != "." && self != ".." && !contains("/") && !contains("\\") && !contains("\0")
    }
    func groups(_ pattern: String) -> [[String]] {
        guard let r = try? NSRegularExpression(pattern: pattern) else { return [] }
        return r.matches(in: self, range: NSRange(startIndex..., in: self)).map { m in
            (1..<m.numberOfRanges).map { n in
                Range(m.range(at: n), in: self).map { String(self[$0]) } ?? ""
            }
        }
    }
}
package struct Entry: Identifiable, Codable, Sendable, Hashable {
    package var id: String
    package var title: String
    package var executable: String
    package var bottle: String
    package var winePrefix: String?
    package init(id: String = UUID().uuidString, title: String, executable: String, bottle: String) {
        self.id = id
        self.title = title
        self.executable = executable
        self.bottle = bottle
    }
}
package struct Settings: Codable, Sendable, Equatable {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    package static let support = home.appending(path: "Library/Application Support/Game Layers")
    package static let standardBottles = home.appending(path: "Library/Application Support/CrossOver/Bottles")
    package var version = 1
    package var bottles = standardBottles.path
    package var backups = support.appending(path: "Backups").path
    package var custom: [Entry] = []
    package var discoverMacGames: Bool?
    package var applications: [String]?
    package var winePrefixes: [String]?
    package var hiddenApplications: [String]?
    var diagnostics: String?
    var launcherPins: [String]?
    package var bottleRoot: URL { URL(fileURLWithPath: bottles) }
    package var backupRoot: URL { URL(fileURLWithPath: backups) }
    package init() {}
    func validate() throws {
        try require(
            version == 1 && bottles.hasPrefix("/") && backups.hasPrefix("/") && backups != "/",
            "Check library locations and format.")
        for paths in [applications ?? [], winePrefixes ?? []] {
            try require(
                Set(paths).count == paths.count
                    && paths.allSatisfy {
                        $0.hasPrefix("/") && $0 != "/" && !$0.contains("\0")
                            && URL(fileURLWithPath: $0).standardizedFileURL.path == $0
                    }, "Check the linked game locations.")
        }
        try require(
            (applications ?? []).allSatisfy { $0.lowercased().hasSuffix(".app") },
            "Choose a macOS application.")
        var ids = Set<String>()
        for e in custom {
            try require(
                e.id.component && ids.insert(e.id).inserted && e.bottle.component
                    && (e.winePrefix.map { winePrefixes?.contains($0) == true } ?? true)
                    && !e.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && e.executable.hasPrefix("/") && e.executable.lowercased().hasSuffix(".exe"),
                "A custom game has an invalid path or identifier.")
        }
    }
    static func load(from file: URL) throws -> Settings {
        guard file.exists else { return Settings() }
        let settings = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))
        try settings.validate()
        return settings
    }
    func save(to file: URL) throws {
        try validate()
        try require(!file.linked, "Unexpected settings link.")
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: file, options: .atomic)
    }
}
package enum Renderer: String, Codable, CaseIterable, Sendable, Identifiable {
    case d3dMetal = "D3DMetal"
    case d9mt = "D9MT"
    case dxmt = "DXMT"
    case dxvk = "DXVK"
    case wine = "WineD3D"
    case azimuth = "Azimuth"
    case auto = "Automatic"
    case other = "Unknown"
    package var id: String { rawValue }
    init(_ name: String) {
        switch name.lowercased() {
        case "d3dmetal": self = .d3dMetal
        case "dxmt": self = .dxmt
        case "dxvk": self = .dxvk
        case "wine", "wined3d": self = .wine
        case "", "auto", "default": self = .auto
        default: self = .other
        }
    }
}
package struct Bottle: Identifiable, Hashable, Sendable {
    package var id: String { root.path }
    enum Kind { case crossOver, wine, legacyWine, application }
    let kind: Kind
    package var name: String { kind == .application ? "macOS" : root.lastPathComponent }
    package var isWine: Bool { kind == .wine || kind == .legacyWine }
    package var linkedPrefix: String? { kind == .wine ? id : nil }
    var prefixAvailable: Bool { Self.validPrefix(root, legacy: kind == .legacyWine) }
    package var selectionLabel: String {
        isWine ? "Wine · " + name + " · " + root.deletingLastPathComponent().lastPathComponent : name
    }
    package let root: URL
    package let preference: Renderer
    package let rawPreference: String
    package let msync: Bool
    package let highResolution: Bool?
    package let inheritsResolution: Bool
    init(external root: URL, kind: Kind) {
        self.root = root
        self.kind = kind
        preference = .other
        rawPreference = ""
        msync = false
        highResolution = nil
        inheritsResolution = false
    }
    init(root: URL) {
        self.root = root
        kind = .crossOver
        if let target = try? DisplayTarget.find(.retina, bottle: root),
            let data = try? target.read(), let display = try? DisplayDocument(data, format: .retina),
            case .retina(let flag) = display.value
        {
            highResolution = flag
            inheritsResolution = flag == nil
        } else {
            highResolution = nil
            inheritsResolution = false
        }
        let text = root.appending(path: "cxbottle.conf").text()
        rawPreference = text.groups(#"(?im)^\s*"CX_GRAPHICS_BACKEND"\s*=\s*"([^"]+)""#).last?.first ?? "auto"
        preference = Renderer(rawPreference)
        msync = !text.groups(#"(?im)^\s*"WINEMSYNC"\s*=\s*"(1)""#).isEmpty
    }
}
package struct Game: Identifiable, Sendable {
    package let id: String
    package let title: String
    package let bottle: Bottle
    package let steamID: String?
    package let steam: URL?
    package let build: String
    package let folder: URL
    package let executable: URL?
    package let present: Bool
    package let running: Bool
    package let renderer: Renderer
    package let evidence: String
    package let display: String
    package var application: MacGame?
    var steamInstall: URL?
    package var management = GameManagement()
    package var cache: URL?
    package var restriction: String?
    package var bytes: Int64 = 0
    package var snapshots: [Snapshot] = []
    package var sessions: [Session] = []
    package var launcher: LauncherState?
    package var shaderLog: URL?
    package var shaderEvent: String?
    package var isCustom: Bool { application == nil && steamID == nil }
    package var isCrossOver: Bool { bottle.kind == .crossOver }
    package var hasLaunchTarget: Bool {
        application != nil || (isCrossOver && management.shortcut != nil)
    }
    package var sourceName: String {
        if let application { return application.isMNG ? "MacNativeGames" : "macOS app" }
        if bottle.isWine { return steamID == nil ? "Wine" : "Wine · Steam" }
        return isCustom ? "Custom entry" : "Steam"
    }
    package var environmentName: String {
        isCrossOver ? "CrossOver" : bottle.isWine ? "Wine" : sourceName
    }
    package var exe: String { executable?.lastPathComponent ?? "Unresolved executable" }
    package var cacheKey: String { steamID ?? id }
}
package struct Inventory: Sendable {
    var hasSavedSettings = false
    package var settings = Settings()
    package var bottles: [Bottle] = []
    package var prefixes: [Bottle] = []
    package var environments: [Bottle] { bottles + prefixes }
    package var games: [Game] = []
    package var sourceWarnings: [String] = []
    package var backupsOnline = false
    package var warnings: [String] = []
    package var clientsRunning = false
    package init() {}
}
package struct Check: Sendable, Hashable {
    package let title: String
    package let passed: Bool
    init(_ title: String, _ passed: Bool) {
        self.title = title
        self.passed = passed
    }
}
enum Processes {
    static func current() throws -> Set<String> {
        Set(try list().map(\.name))
    }
    static func list() throws -> [ProcessEntry] {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axww", "-o", "uid=,pid=,comm="]
        p.standardOutput = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        try require(p.terminationStatus == 0 && !data.isEmpty, "Could not check running processes.")
        let entries = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap(
            ProcessEntry.init)
        try require(!entries.isEmpty, "Could not read process names.")
        return entries
    }
    static func eaRunning(_ names: Set<String>) -> Bool {
        !names.isDisjoint(with: ["eadesktop.exe", "easteamlauncher.exe", "ealauncher.exe"])
    }
    static func busy(_ names: Set<String>) -> Bool {
        names.contains("steam.exe") || eaRunning(names)
    }
}
