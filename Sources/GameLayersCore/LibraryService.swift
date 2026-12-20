import Foundation

package enum LibraryOperation: Sendable {
    case backup
    case restore(String, allowUnverified: Bool)
    case launcher(LauncherState)
}
package actor LibraryService {
    private let settingsFile: URL
    let runtimeLocations: RuntimeLocations
    var management: ManagementStore {
        ManagementStore(root: settingsFile.deletingLastPathComponent().appending(path: "Game Management"))
    }
    var runtimeStore: RuntimeStore { RuntimeStore(root: settingsFile.deletingLastPathComponent()) }
    var profiles: ProfileStore {
        ProfileStore(root: settingsFile.deletingLastPathComponent().appending(path: "Compatibility Profiles"))
    }
    var sessionFile: SessionFile {
        SessionFile(url: settingsFile.deletingLastPathComponent().appending(path: "Sessions.json"))
    }
    var knownGood: KnownGoodStore {
        KnownGoodStore(root: settingsFile.deletingLastPathComponent().appending(path: "Known Good"))
    }
    let applicationRoots: [URL]
    package init() {
        self.init(
            settingsFile: Settings.support.appending(path: "Library.json"), applicationRoots: MacGame.roots)
    }
    package init(settingsFile: URL, applicationRoots: [URL] = []) {
        self.applicationRoots = applicationRoots
        self.settingsFile = settingsFile
        self.runtimeLocations = RuntimeLocations()
    }
    init(settingsFile: URL, runtimeLocations: RuntimeLocations) {
        self.settingsFile = settingsFile
        self.applicationRoots = []
        self.runtimeLocations = runtimeLocations
    }
    package func systemCheck() throws -> SystemCheck {
        SystemCheck.current(settings: try Settings.load(from: settingsFile))
    }
    package func scan() throws -> Inventory {
        let settings = try Settings.load(from: settingsFile)
        let entries = try Processes.list()
        var inventory = Discovery(
            settings: settings, processes: Set(entries.map(\.name)), cacheRoot: Discovery.defaultCache,
            applicationRoots: applicationRoots,
            runningApplications: Set(entries.filter { $0.uid == getuid() }.map(\.command))
        ).scan()
        inventory.hasSavedSettings = settingsFile.exists
        for index in inventory.games.indices {
            let id = inventory.games[index].id
            do { inventory.games[index].management = try management.load(id) } catch {
                inventory.games[index].management.unreadable = true
            }
        }
        return inventory
    }
    package func update(_ settings: Settings, previous: Settings) throws -> Inventory {
        let saved = try Settings.load(from: settingsFile)
        try require(saved == previous, "Settings changed in another window. Refresh first.")
        try settings.save(to: settingsFile)
        return try scan()
    }
    package func checks(_ game: Game) throws -> [Check] {
        let current = try scan()
        let game = try fresh(game, in: current)
        var result = Self.installationChecks(game, backupsOnline: current.backupsOnline)
        if game.launcher != nil {
            do {
                try HotPursuit.verify(game, settings: current.settings)
                result.append(Check("Steam launch option and both Stage-In helpers", true))
            } catch { result.append(Check(error.localizedDescription, false)) }
        }
        return result
    }
    static func installationChecks(_ game: Game, backupsOnline: Bool) -> [Check] {
        if let app = game.application {
            var result = [
                Check("Application bundle", app.bundle.directory),
                Check("Validated executable", app.executable != nil),
            ]
            if let available = app.workFolderAvailable {
                result.append(Check("MacNativeGames work folder", available))
            }
            return result
        }
        var result = [
            game.bottle.isWine
                ? Check("Wine prefix", game.bottle.prefixAvailable)
                : Check("Bottle folder", game.bottle.root.appending(path: "drive_c").directory),
            Check("Game executable", game.executable?.file == true),
        ]
        if let id = game.steamID {
            result.append(Check("Steam manifest · " + id, DiagnosticReport.number(game.build) != nil))
        }
        if game.renderer == .d9mt {
            result.append(Check("D3D9 proxy", game.folder.appending(path: "d3d9.dll").file))
            result.append(
                Check(
                    "D9MT companion or pipeline cache",
                    game.folder.appending(path: "d9mtmetal.dll").file
                        || game.folder.appending(path: "d9mt_pso_cache.bin").file))
        }
        if game.renderer == .azimuth {
            result.append(
                Check("Azimuth compatibility library", game.folder.appending(path: "d3d12.dll").file))
        }
        if game.cache != nil { result.append(Check("Backup location connected", backupsOnline)) }
        return result
    }
    func fresh(_ game: Game, in current: Inventory) throws -> Game {
        guard let now = current.games.first(where: { $0.id == game.id }), game.executable == now.executable,
            game.cache == now.cache, game.application == now.application, game.bottle.kind == now.bottle.kind,
            game.build == now.build, game.bottle.root == now.bottle.root, game.launcher == now.launcher
        else {
            throw Problem("Your installation changed. Refresh before continuing.")
        }
        return now
    }
    package func perform(_ operation: LibraryOperation, for selected: Game, settings: Settings) throws
        -> String
    {
        let inventory = try scan()
        let game = try fresh(selected, in: inventory)
        try game.requireCrossOver()
        try require(
            settings == inventory.settings && inventory.backupsOnline,
            "Verify the backup folder and refresh the library.")
        guard game.present, game.executable != nil else { throw Problem("The game is offline.") }
        if case .launcher = operation {
            try require(game.launcher != nil, "No managed launcher for this game.")
        }
        let store = CacheStore(root: settings.backupRoot)
        _ = try store.prepare(game)
        let lock = settings.backupRoot.appending(path: ".operations.lock")
        let fd = open(lock.path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        try lockForUpdate(
            fd, unavailable: "Cannot write to the backup location.",
            busy: "Another backup operation is in progress.")
        defer { finishUpdate(fd) }
        func idle() throws {
            let names = try Processes.current()
            try require(!names.contains(game.exe.lowercased()), "Quit the game first.")
            if case .launcher = operation {
                try require(!Processes.busy(names), "Quit Steam and EA before switching launchers.")
            }
        }
        switch operation {
        case .backup:
            let saved = try store.backup(game, guardIdle: idle)
            if game.snapshots.contains(where: { $0.id == saved.lastPathComponent }) {
                return "The cache is unchanged. The existing backup passed verification."
            }
            return "Backup verified for " + game.title + "."
        case .restore(let id, let allow):
            return try store.restore(game, id: id, allowUnverified: allow, guardIdle: idle)
        case .launcher(let target):
            try HotPursuit.change(game, to: target, settings: settings, guardIdle: idle)
            return "Steam launch option verified."
        }
    }
    package static func overrideID(for game: Game) -> String { Discovery.overrideKey(game.id) }
}
