import CryptoKit
import Foundation

struct AdvancedTarget: Equatable {
    let file: URL
    let scope: AdvancedScope
    let subject: String
    var owner: String { fingerprint([scope.rawValue, file.path, subject]) }
    var settings: VerifiedSettingsFile {
        VerifiedSettingsFile(file: file, limit: scope.bottleWide ? 1 << 20 : 8 << 20)
    }
    static let offline = Problem("The installation is unavailable. Reconnect the game and refresh.")
    static let unsafe = Problem("Check the bottle, profile and settings paths. Linked files are unsupported.")

    static func profiles(for game: Game) throws -> [(SteamProfileChoice, URL)] {
        guard let app = game.steamID, DiagnosticReport.number(app) != nil, let steam = game.steam else {
            throw Problem(
                "Steam options require a game registered with Windows Steam. For standalone games, use the original launcher."
            )
        }
        let base = game.bottle.root.canonical.appending(path: "drive_c")
        let root = steam.canonical.appending(path: "userdata")
        guard root.directory, root.canonical.path == root.path, !steam.linked,
            ["Program Files (x86)/Steam", "Program Files/Steam", "Steam"].contains(where: {
                base.appending(path: $0 + "/userdata").path == root.path
            })
        else { throw unsafe }
        var choices = [(SteamProfileChoice, URL)]()
        for candidate in root.children.sorted(by: { $0.path < $1.path }) {
            let number = candidate.lastPathComponent
            guard DiagnosticReport.number(number) != nil, number != "0" else { continue }
            let selected = root.appending(path: number)
            guard !candidate.linked, candidate.canonical.path == selected.path else { throw unsafe }
            let file = selected.appending(path: "config/localconfig.vdf")
            guard file.exists || file.linked else { continue }
            guard file.file, !file.linked, file.canonical.path == file.path else { throw unsafe }
            let choice = SteamProfileChoice(
                id: fingerprint([file.path, app]),
                name: "Profile \(choices.count+1) · …" + number.suffix(4))
            choices.append((choice, file))
        }
        guard !choices.isEmpty else { throw Problem("No readable Steam profiles found for this bottle.") }
        return choices
    }

    static func locate(_ game: Game, scope: AdvancedScope, profileID: String?) throws -> Self {
        let root = game.bottle.root.canonical
        guard !game.bottle.root.linked, root.directory, root.appending(path: "drive_c").directory,
            root.appending(path: "cxbottle.conf").file,
            let exe = game.executable, game.present, exe.file, exe.pathExtension.lowercased() == "exe"
        else { throw offline }
        let file: URL
        let subject: String
        switch scope {
        case .graphics, .environment:
            file = root.appending(path: "cxbottle.conf")
            subject = ""
        case .libraries:
            file = root.appending(path: "user.reg")
            subject = exe.lastPathComponent.lowercased()
        case .launch:
            guard let id = game.steamID, let profileID,
                let item = try profiles(for: game).first(where: { $0.0.id == profileID })
            else { throw Problem("Select a local Steam profile and review its options.") }
            file = item.1
            subject = id
        }
        guard file.file, !file.linked, file.canonical.path == file.path else { throw unsafe }
        return Self(file: file, scope: scope, subject: subject)
    }
}

private struct AdvancedBackup: Codable {
    let owner: String
    let before: [String: String]
    let after: [String: String]
    var keys: Set<String> { Set(before.keys).union(after.keys) }
    func valid(for target: AdvancedTarget) -> Bool {
        guard target.owner == owner, !keys.isEmpty else { return false }
        return keys.allSatisfy { key in
            guard let field = target.scope.fields.first(where: { $0.id == key }), before[key] != after[key]
            else { return false }
            return before[key].map(field.valid) != false && after[key].map(field.valid) != false
        }
    }
}

struct AdvancedStore {
    let root: URL
    private static let stale = Problem("Settings changed. Refresh and review the current values.")
    private static let damaged = Problem(
        "The configuration backup is unreadable or has the wrong owner. Changes are disabled.")
    func backup(_ target: AdvancedTarget) -> URL { root.appending(path: target.owner + ".json") }

    func inspect(_ target: AdvancedTarget) throws -> AdvancedReview {
        let bytes = try target.settings.read()
        let doc = try AdvancedDocument(bytes, scope: target.scope, subject: target.subject)
        var result = AdvancedReview(scope: target.scope)
        result.owner = target.owner
        result.digest = Data(SHA256.hash(data: bytes))
        result.fields = doc.fields
        result.current = doc.values
        result.notes = doc.notes
        let url = backup(target)
        guard !root.linked, root.canonical.path == root.path, !url.linked else { throw Self.damaged }
        if url.exists {
            let json = try VerifiedSettingsFile(file: url, limit: 64 << 10).read()
            guard let record = try? JSONDecoder().decode(AdvancedBackup.self, from: json),
                record.valid(for: target)
            else { throw Self.damaged }
            result.backupDigest = Data(SHA256.hash(data: json))
            if record.keys.allSatisfy({ key in
                doc.fields.contains(where: { $0.id == key }) && doc.values[key] == record.after[key]
            }) {
                var restored = doc.values
                for key in record.keys { restored[key] = record.before[key] }
                result.previous = restored
            } else {
                result.notes.append(
                    "An external change conflicts with the last edit. Restore is unavailable. Applying replaces this backup."
                )
            }
        }
        return result
    }

    func apply(
        _ next: [String: String], to target: AdvancedTarget, reviewed: AdvancedReview,
        recheck: () throws -> Void
    ) throws {
        guard reviewed.scope == target.scope, reviewed.owner == target.owner, reviewed.blocked == nil,
            next != reviewed.current, reviewed.valid(next)
        else { throw Self.stale }
        if target.scope == .launch && next["LaunchOptions"] == nil && reviewed.previous != next {
            throw Self.stale
        }
        try target.settings.commit(
            root: root, backup: backup(target), digest: reviewed.digest, backupDigest: reviewed.backupDigest,
            prepare: { bytes in
                let doc = try AdvancedDocument(bytes, scope: target.scope, subject: target.subject)
                guard doc.values == reviewed.current, doc.fields == reviewed.fields else { throw Self.stale }
                let updated = try doc.encoded(next)
                let previous = doc.values.filter { next[$0.key] != $0.value }
                let changed = next.filter { doc.values[$0.key] != $0.value }
                let row = AdvancedBackup(owner: target.owner, before: previous, after: changed)
                guard row.valid(for: target) else { throw Self.damaged }
                return (updated, try JSONEncoder().encode(row))
            }, recheck: recheck)
    }
}

extension LibraryService {
    var advancedStore: AdvancedStore {
        AdvancedStore(
            root: management.root.deletingLastPathComponent().canonical.appending(
                path: "Configuration Backups"))
    }

    private func advancedState(_ game: Game, inventory: Inventory, scope: AdvancedScope, profileID: String?)
        throws -> AdvancedReview
    {
        try game.requireCrossOver()
        var choices = [SteamProfileChoice]()
        if scope == .launch {
            #if LOCAL_STAGEIN
                if game.steamID == HotPursuit.id && inventory.settings.launcherPins != nil {
                    throw Problem(
                        "This game uses managed launchers. Keep its Steam options intact and use the launcher controls in the game view."
                    )
                }
            #endif
            choices = try AdvancedTarget.profiles(for: game).map(\.0)
            guard let profileID else {
                var result = AdvancedReview(scope: .launch)
                result.profiles = choices
                return result
            }
            guard choices.contains(where: { $0.id == profileID }) else { throw AdvancedTarget.offline }
        }
        let target = try AdvancedTarget.locate(game, scope: scope, profileID: profileID)
        var result = try advancedStore.inspect(target)
        result.profiles = choices
        result.profileID = profileID
        let bottle = inventory.games.filter { $0.bottle.id == game.bottle.id }
        let affected =
            scope.bottleWide
            ? bottle : scope == .launch ? [game] : bottle.filter { $0.exe.lowercased() == target.subject }
        result.affected = affected.count
        result.selection = fingerprint(
            [game.id, game.build, game.executable?.path ?? "", game.bottle.root.path]
                + affected.map(\.id).sorted())
        if scope.bottleWide {
            if bottle.contains(where: { $0.management.fps != nil }) {
                result.notes.append("Review saved FPS targets again after changing the bottle configuration.")
            }
            if bottle.contains(where: { $0.renderer == .d9mt || $0.renderer == .azimuth }) {
                result.notes.append(
                    "A local proxy or launcher can override the bottle’s graphics preference.")
            }
            if bottle.contains(where: { $0.launcher != nil }) {
                result.notes.append(
                    "This bottle includes a managed launcher. Changing the graphics layer may affect its compatibility."
                )
            }
        }
        if scope == .libraries {
            let conf = game.bottle.root.appending(path: "cxbottle.conf").text()
            let steam = game.steam.flatMap { folder in
                game.steamID.map { SteamEvidence.read(folder, app: $0) }
            }
            if conf.localizedCaseInsensitiveContains("WINEDLLOVERRIDES") || steam?.dllOverrides == true {
                result.notes.append(
                    "Environment or Steam DLL overrides may take precedence. Existing rules are preserved.")
            }
            if game.folder.appending(path: "d3d9.dll").file || game.folder.appending(path: "dxgi.dll").file {
                result.notes.append(
                    "Local graphics DLLs detected. A different load order may disable a mod or prevent startup."
                )
            }
        }
        result.blocked = try liveBlock(game, scope: scope == .launch ? .game : .bottle)
        return result
    }

    package func advancedBlock(_ game: Game, scope: AdvancedScope) throws -> String? {
        try liveBlock(game, scope: scope == .launch ? .game : .bottle)
    }

    package func advancedReview(_ selected: Game, scope: AdvancedScope, profileID: String? = nil) throws
        -> AdvancedReview
    {
        let inventory = try scan()
        return try advancedState(
            fresh(selected, in: inventory), inventory: inventory, scope: scope, profileID: profileID)
    }
    package func applyAdvanced(_ next: [String: String], for selected: Game, reviewed: AdvancedReview) throws
    {
        let inventory = try scan()
        let game = try fresh(selected, in: inventory)
        let scope = reviewed.scope
        let current = try advancedState(
            game, inventory: inventory, scope: scope, profileID: reviewed.profileID)
        if let blocker = current.blocked { throw Problem(blocker) }
        guard current == reviewed, !current.fields.isEmpty else {
            throw Problem("Refresh before changing these settings.")
        }
        let target = try AdvancedTarget.locate(game, scope: scope, profileID: current.profileID)
        try advancedStore.apply(next, to: target, reviewed: current) {
            guard try AdvancedTarget.locate(game, scope: scope, profileID: current.profileID) == target,
                try self.liveBlock(game, scope: scope == .launch ? .game : .bottle) == nil
            else {
                throw Problem("The selection or running apps changed. Refresh before applying.")
            }
        }
    }
}
