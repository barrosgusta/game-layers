import CryptoKit
import Darwin
import Foundation

package enum DisplayScope: String, CaseIterable, Sendable {
    case game = "Game"
    case bottle = "Bottle HiDPI"
}

package struct DisplayReview: Equatable, Sendable {
    package let scope: DisplayScope
    package let source: String
    package var current: DisplayValue?
    package var previous: DisplayValue?
    package var blocked: String?
    package var shared = false
    package var bottleCount = 0
    package var previousChanged = false
    var owner = ""
    var digest = Data()
    var backupDigest = Data()
    var selection = ""
}

struct DisplayTarget: Equatable {
    let file: URL
    let format: DisplayFormat
    let shared: Bool
    var owner: String { fingerprint([format.rawValue, file.path]) }
    static let offline = Problem("Check the installation, bottle and display settings, then refresh.")
    static let ambiguous = Problem(
        "No unique settings file in the bottle’s Windows user folders. Check the game’s profile and folder mappings."
    )
    static let unsafe = Problem(
        "This settings file is linked, shared through a hard link, or outside the expected folder.")

    static func find(_ format: DisplayFormat, bottle: URL, home: URL = Settings.home) throws -> Self {
        let root = bottle.canonical
        guard !bottle.linked, root.directory, root.appending(path: "cxbottle.conf").file else {
            throw offline
        }
        if format == .retina {
            let file = root.appending(path: format.relative)
            guard file.file, !file.linked, file.path == file.canonical.path else { throw offline }
            return Self(file: file, format: format, shared: true)
        }
        let documents = home.canonical.appending(path: "Documents")
        var targets = [Self]()
        for base in try profileFolders(root: root, home: home, inDocuments: format != .elden) {
            let file = base.appending(path: format.relative)
            guard file.exists || file.linked else { continue }
            guard file.file, !file.linked, file.canonical.path == file.path else { throw unsafe }
            targets.append(Self(file: file, format: format, shared: base.path == documents.path))
        }
        guard targets.count == 1, let item = targets.first else { throw ambiguous }
        return item
    }

    static func profileFolders(root: URL, home: URL, inDocuments: Bool) throws -> [URL] {
        let users = root.appending(path: "drive_c/users")
        guard users.canonical.path == users.path else { throw unsafe }
        let documents = home.canonical.appending(path: "Documents")
        var folders = [URL]()
        for candidate in users.children
        where !["public", "default", "default user", "all users"].contains(
            candidate.lastPathComponent.lowercased())
        {
            guard !candidate.linked else { throw unsafe }
            let user = candidate.canonical
            guard user.directory, user.deletingLastPathComponent().path == users.path else { continue }
            let base: URL
            if !inDocuments {
                base = user
            } else {
                let docs = user.appending(path: "Documents")
                base = docs.canonical
                guard base.path == docs.path || base.path == documents.path else { throw unsafe }
            }
            folders.append(base)
        }
        return folders
    }

    var settingsFile: VerifiedSettingsFile {
        VerifiedSettingsFile(file: file, limit: format == .retina ? 8 << 20 : 512 << 10)
    }

    func read() throws -> Data { try settingsFile.read() }
}

// One reversible change per physical profile. Never persist a registry dump, account names,
// executable paths or unrelated game settings.
private struct DisplayBackup: Codable, Equatable {
    let owner: String
    let before: DisplayValue
    let after: DisplayValue
}

struct DisplayStore {
    let root: URL
    private static let stale = Problem(
        "Display settings changed. Refresh and check the new values before continuing.")
    private static let damaged = Problem(
        "The display backup is unreadable or belongs to a different profile. Changes are disabled.")
    private func backupFile(_ target: DisplayTarget) -> URL { root.appending(path: target.owner + ".json") }
    private func record(_ target: DisplayTarget) throws -> (DisplayBackup?, Data) {
        let url = backupFile(target)
        guard !root.linked, root.canonical.path == root.path, !url.linked else { throw Self.damaged }
        guard url.exists else { return (nil, Data()) }
        guard let bytes = RuntimeCatalog.read(url, limit: 16 << 10),
            let row = try? JSONDecoder().decode(DisplayBackup.self, from: bytes),
            row.owner == target.owner, row.before.valid(for: target.format),
            row.after.valid(for: target.format)
        else { throw Self.damaged }
        return (row, Data(SHA256.hash(data: bytes)))
    }

    func inspect(_ target: DisplayTarget, scope: DisplayScope) throws -> DisplayReview {
        let bytes = try target.read()
        let doc: DisplayDocument
        do { doc = try DisplayDocument(bytes, format: target.format) } catch {
            if scope == .bottle {
                throw Problem("No recognized Mac driver section. Review High Resolution Mode in CrossOver.")
            }
            throw error
        }
        var result = DisplayReview(scope: scope, source: target.format.source)
        result.current = doc.value
        result.owner = target.owner
        result.shared = target.shared
        result.digest = Data(SHA256.hash(data: bytes))
        let (previous, digest) = try record(target)
        result.backupDigest = digest
        if let previous {
            if previous.after == doc.value {
                result.previous = previous.before
            } else {
                result.previousChanged = true
            }
        }
        return result
    }

    func apply(
        _ value: DisplayValue, to target: DisplayTarget, reviewed: DisplayReview,
        recheck: () throws -> Void
    ) throws {
        guard reviewed.blocked == nil, reviewed.owner == target.owner, let original = reviewed.current,
            value != original, value.valid(for: target.format),
            value != .retina(nil) || reviewed.previous == .retina(nil),
            (reviewed.scope == .bottle) == (target.format == .retina)
        else { throw Self.stale }
        try target.settingsFile.commit(
            root: root, backup: backupFile(target), digest: reviewed.digest,
            backupDigest: reviewed.backupDigest,
            prepare: { bytes in
                let doc = try DisplayDocument(bytes, format: target.format)
                guard doc.value == original, try doc.encoded(original) == bytes else {
                    throw DisplayDocument.invalid
                }
                let replacement = try doc.encoded(value)
                guard
                    try value == .retina(nil)
                        || DisplayDocument(replacement, format: target.format).encoded(original) == bytes
                else { throw DisplayDocument.invalid }

                let row = DisplayBackup(owner: target.owner, before: original, after: value)
                return (replacement, try JSONEncoder().encode(row))
            }, recheck: recheck)
    }
}

extension LibraryService {
    var displayStore: DisplayStore {
        DisplayStore(
            root: management.root.deletingLastPathComponent().canonical.appending(path: "Display Backups"))
    }

    static func displayBlock(_ game: Game, scope: DisplayScope, processes: Set<String>) -> String? {
        // A review can outlive the game and CrossOver. Use the fresh process
        // snapshot instead of carrying forward the library's running flag.
        var waiting = [String]()
        let gameName = game.exe.lowercased()
        if processes.contains(gameName) { waiting.append("the game") }
        if processes.contains("steam.exe") { waiting.append("Windows Steam") }
        if Processes.busy(processes.subtracting(["steam.exe"])) { waiting.append("EA") }
        if scope == .bottle {
            if processes.contains("crossover") { waiting.append("CrossOver") }
            let clients: Set<String> = [
                gameName, "steam.exe", "eadesktop.exe", "easteamlauncher.exe", "ealauncher.exe",
            ]
            let otherWindows = processes.subtracting(clients).filter { $0.hasSuffix(".exe") }
            if !otherWindows.isEmpty { waiting.append("other Windows apps") }
            let server = processes.contains { $0.hasPrefix("wineserver") }
            let wine = processes.contains { $0.hasPrefix("wine64") || $0 == "wine" || $0 == "wine-preloader" }
            if server { waiting.append("the Wine server") }
            if wine { waiting.append("Wine sessions") }
        }
        if !waiting.isEmpty {
            let list = ListFormatter.localizedString(byJoining: waiting)
            return "Waiting for \(list) to quit."
        }
        return nil
    }

    func liveBlock(_ game: Game, scope: DisplayScope) throws -> String? {
        let list = try Processes.list()
        if let reason = Self.displayBlock(game, scope: scope, processes: Set(list.map(\.name))) {
            return reason
        }
        if let exe = game.executable, scope == .game,
            LiveRenderer.inspect(executable: exe, processes: list).state != .idle
        {
            return "The game may still be running. Quit it and refresh."
        }
        return nil
    }

    private func displayTarget(_ game: Game, scope: DisplayScope) throws -> DisplayTarget {
        try game.requireCrossOver()
        guard game.present, let exe = game.executable, exe.file, exe.pathExtension.lowercased() == "exe",
            game.bottle.root.appending(path: "drive_c").directory
        else { throw DisplayTarget.offline }
        if scope == .bottle { return try DisplayTarget.find(.retina, bottle: game.bottle.root) }
        guard let format = DisplayFormat.resolve(game.steamID, exe: exe) else {
            throw Problem(
                "No supported display profile for this game. Use the in-game settings or review Bottle HiDPI."
            )
        }
        return try DisplayTarget.find(format, bottle: game.bottle.root)
    }

    private func inspectDisplay(_ game: Game, scope: DisplayScope, inventory: Inventory) throws
        -> DisplayReview
    {
        let target = try displayTarget(game, scope: scope)
        var review = try displayStore.inspect(target, scope: scope)
        review.selection = fingerprint([
            game.id, game.build, game.executable?.path ?? "", game.bottle.root.path,
        ])
        review.bottleCount = inventory.games.filter { $0.bottle.id == game.bottle.id }.count
        review.blocked = try liveBlock(game, scope: scope)
        return review
    }

    package func displayReview(_ game: Game, scope: DisplayScope) throws -> DisplayReview {
        let inventory = try scan()
        let current = try fresh(game, in: inventory)
        return try inspectDisplay(current, scope: scope, inventory: inventory)
    }

    package func applyDisplay(_ value: DisplayValue, for selected: Game, reviewed: DisplayReview) throws {
        let inventory = try scan()
        let game = try fresh(selected, in: inventory)
        let state = try inspectDisplay(game, scope: reviewed.scope, inventory: inventory)
        if let reason = state.blocked { throw Problem(reason) }
        guard state == reviewed else {
            throw Problem("The display review is out of date. Refresh and try again.")
        }
        let target = try displayTarget(game, scope: reviewed.scope)
        try displayStore.apply(value, to: target, reviewed: state) {
            guard try self.displayTarget(game, scope: state.scope) == target,
                try self.liveBlock(game, scope: state.scope) == nil
            else { throw Problem("The game, bottle or running processes changed. Refresh first.") }
        }
    }
}
