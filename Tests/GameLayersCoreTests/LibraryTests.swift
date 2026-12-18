import Foundation
import Testing

@testable import GameLayersCore

final class Fixture {
    let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).canonical
    let fm = FileManager.default
    var bottle: URL { base.appending(path: "Bottles/Play") }
    var steam: URL { bottle.appending(path: "drive_c/Program Files (x86)/Steam") }
    var external: URL { base.appending(path: "Storage/Library/steamapps") }
    var folder: URL { external.appending(path: "common/Example Game") }
    var cache: URL { base.appending(path: "cache/Game.exe") }
    var settings = Settings()
    var store: CacheStore {
        CacheStore(
            root: settings.backupRoot, environment: { _ in CacheEnvironment(gpu: "gpu", runtime: "runtime") })
    }
    init() throws {
        try write(bottle.appending(path: "cxbottle.conf"), #""CX_GRAPHICS_BACKEND" = "d3dmetal""#)
        try write(
            steam.appending(path: "steamapps/libraryfolders.vdf"),
            #"""
            "libraryfolders"
            {
                "0"
                {
                    "path" "D:\\Library"
                }
            }
            """#)
        try write(
            external.appending(path: "appmanifest_56789.acf"),
            """
            "AppState"
            {
                "appid" "56789"
                "name" "Example Game"
                "installdir" "Example Game"
                "buildid" "7"
            }
            """)
        try write(folder.appending(path: "Game.exe"), "fixture")
        try fm.createDirectory(at: bottle.appending(path: "dosdevices"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            at: bottle.appending(path: "dosdevices/d:"), withDestinationURL: base.appending(path: "Storage"))
        try write(cache.appending(path: "shaders.cache/foo"), "initial")
        settings.bottles = base.appending(path: "Bottles").path
        settings.backups = base.appending(path: "Backups").path
    }
    deinit { try? fm.removeItem(at: base) }
    func write(_ path: URL, _ text: String) throws {
        try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: path)
    }
    func scan(_ processes: Set<String> = []) -> Inventory {
        Discovery(settings: settings, processes: processes, cacheRoot: base.appending(path: "cache")).scan()
    }
    func one() throws -> Game { try #require(scan().games.first) }
    func history() -> History { History(steam: steam, bottle: Bottle(root: bottle), settings: settings) }
}

@Test func mappedSteamDrive() throws {
    let f = try Fixture()
    let g = try f.one()
    #expect(g.title == "Example Game")
    #expect(g.exe == "Game.exe")
    #expect(g.renderer == .d3dMetal)
    #expect(g.bytes == 7)
    #expect(f.scan(["game.exe"]).games.first?.running == true)
}
@Test func standaloneAndAmbiguity() throws {
    let f = try Fixture()
    try f.write(f.folder.appending(path: "Other.exe"), "fixture")
    #expect(try f.one().executable == nil)
    let id = LibraryService.overrideID(for: try f.one())
    f.settings.custom = [
        Entry(id: id, title: "Test", executable: f.folder.appending(path: "Game.exe").path, bottle: "Play"),
        Entry(title: "Manual", executable: f.folder.appending(path: "Other.exe").path, bottle: "Play"),
    ]
    let scan = f.scan()
    #expect(scan.games.count == 2)
    #expect(scan.games.filter { $0.present && $0.executable != nil }.count == 2)
}
@Test func malformedManifestIsSkipped() throws {
    let f = try Fixture()
    try f.write(
        f.external.appending(path: "appmanifest_568.acf"),
        "\"appid\" \"568\"\n\"name\" \"Bad\"\n\"installdir\" \"../Example Game\"")
    #expect(f.scan().games.count == 1)
}
@Test(arguments: ["dxmt", "dxvk", "wined3d", "auto", "future"])
func alternateBottles(_ engine: String) throws {
    let f = try Fixture()
    try f.write(f.bottle.appending(path: "cxbottle.conf"), "\"CX_GRAPHICS_BACKEND\" = \"\(engine)\"")
    let g = try f.one()
    let expected: [String: Renderer] = ["dxmt": .dxmt, "dxvk": .dxvk, "wined3d": .wine, "auto": .auto]
    #expect(g.renderer == expected[engine, default: .other])
    #expect(g.cache == nil)
}
@Test func unknownProxyIsNotD9MT() throws {
    let f = try Fixture()
    try f.write(f.folder.appending(path: "d3d9.dll"), "fixture")
    #expect(try f.one().renderer != .d9mt)
    try f.write(f.folder.appending(path: "dxvk.conf"), "fixture")
    #expect(try f.one().renderer == .dxvk)
}
@Test func d9mtFileRoundTrip() throws {
    let f = try Fixture()
    let file = f.folder.appending(path: "d9mt_pso_cache.bin")
    try f.write(f.folder.appending(path: "d3d9.dll"), "proxy")
    try f.write(file, "before")
    let g = try f.one()
    #expect(g.renderer == .d9mt)
    #expect(g.bottle.preference == .d3dMetal)
    let copy = try f.store.backup(g) {}
    try f.write(file, "after")
    _ = try f.store.restore(g, id: copy.lastPathComponent) {}
    #expect(file.text() == "before")
}
@Test func cacheRoundTripKeepsDisplacedFiles() throws {
    let f = try Fixture()
    let g = try f.one()
    let id = try f.store.backup(g) {}.lastPathComponent
    let file = f.cache.appending(path: "shaders.cache/foo")
    try f.write(file, "second")
    _ = try f.store.restore(g, id: id) {}
    #expect(file.text() == "initial")
    let snapshots = try f.one().snapshots
    #expect(snapshots.count == 2)
    let second = try #require(snapshots.first { $0.id != id })
    _ = try f.store.restore(g, id: second.id) {}
    #expect(file.text() == "second")
}
@Test func tamperedBackupFailsClosed() throws {
    let f = try Fixture()
    let g = try f.one()
    let backup = try f.store.backup(g) {}
    try f.write(backup.appending(path: "data/shaders.cache/foo"), "damaged")
    #expect(throws: Problem.self) { try f.store.restore(g, id: backup.lastPathComponent) {} }
    #expect(f.cache.appending(path: "shaders.cache/foo").text() == "initial")
}
@Test func refusesBuildAndSystemChange() throws {
    let f = try Fixture()
    let g = try f.one()
    let backup = try f.store.backup(g) {}
    let meta = backup.appending(path: "snapshot.json")
    for k in ["build", "system", "sourceID", "layer", "executable"] {
        var record = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: meta)) as? [String: Any])
        let original = try Data(contentsOf: meta)
        record[k] = "different"
        try JSONSerialization.data(withJSONObject: record).write(to: meta)
        #expect(throws: Problem.self) { try f.store.restore(g, id: backup.lastPathComponent) {} }
        try original.write(to: meta)
    }
}
@Test func noSymlinksOrEscapingPaths() throws {
    let f = try Fixture()
    let g = try f.one()
    try f.fm.createSymbolicLink(at: f.cache.appending(path: "alias"), withDestinationURL: f.base)
    #expect(throws: Problem.self) { try f.store.backup(g) {} }
    #expect(throws: Problem.self) { try f.store.restore(g, id: "../backup") {} }
    f.settings.custom = [Entry(id: "../move", title: "Unsafe", executable: "/tmp/test.exe", bottle: "Play")]
    #expect(throws: Problem.self) { try f.settings.validate() }
}
@Test func overlappingFoldersRejected() throws {
    let f = try Fixture()
    let g = try f.one()
    f.settings.backups = f.cache.appending(path: "Backups").path
    #expect(throws: Problem.self) { try f.store.backup(g) {} }
}
@Test func runningProcessBlocksWrite() throws {
    let f = try Fixture()
    let g = try #require(f.scan(["game.exe"]).games.first)
    #expect(throws: Problem.self) { try f.store.backup(g) {} }
    #expect(Processes.busy(["steam.exe"]))
}
@Test func sharedCacheLocksRestore() throws {
    let f = try Fixture()
    try f.write(f.base.appending(path: "Copy/Game.exe"), "alternative")
    f.settings.custom = [
        Entry(title: "Other", executable: f.base.appending(path: "Copy/Game.exe").path, bottle: "Play")
    ]
    #expect(f.scan().games.allSatisfy { $0.restriction != nil })
}
#if LOCAL_STAGEIN
    @Test func steamOptionGuard() throws {
        let option = HotPursuit.encoded(.original)
        let config = "\"1328660\"\r\n{\r\n   \"LaunchOptions\" \"\(option)\"\r\n}\r\n"
        let more = "\"1328660\"\r\n{\r\n \"LastPlayed\" \"123\"\r\n}\r\n"
        #expect(HotPursuit.parse(config + more) == .original)
        #expect(HotPursuit.parse(config + config) == nil)
        #expect(HotPursuit.parse(config.replacingOccurrences(of: option, with: "custom")) == nil)
        let shared = config.replacingOccurrences(of: option, with: HotPursuit.encoded(.shared))
        #expect(HotPursuit.parse(shared) == .shared)
        #expect(shared.replacingOccurrences(of: HotPursuit.encoded(.shared), with: option) == config)
    }
#endif
@Test func steamChildrenAndCRLF() throws {
    let f = try Fixture()
    try f.write(
        f.steam.appending(path: "logs/gameprocess_log.txt"),
        [
            #"[2026-01-01 10:00:00] AppID 56789 adding PID 24 as a tracked process ""D:\Game.exe""#,
            #"[2026-01-01 10:00:01] AppID 56789 adding PID 27 as a tracked process ""D:\Game.exe" --type=renderer"#,
            "[2026-01-01 10:01:04] AppID 56789 no longer tracking PID 27, exit code 0",
            "[2026-01-01 10:01:06] AppID 56789 no longer tracking PID 24, exit code -1073741819",
        ].joined(separator: "\r\n"))
    let rows = f.history().sessions("56789", exe: "Game.exe")
    #expect(rows.map(\.code) == ["0xC0000005"])
}
@Test func settingsPersistAndDetectConcurrentEdits() async throws {
    let f = try Fixture()
    let config = f.base.appending(path: "settings.json")
    try f.settings.save(to: config)
    let service = LibraryService(settingsFile: config)
    let initial = try await service.scan()
    #expect(initial.settings == f.settings)
    f.settings.backups = f.base.appending(path: "Other").path
    try f.settings.save(to: config)
    await #expect(throws: Problem.self) {
        try await service.update(initial.settings, previous: initial.settings)
    }
}

@Test func missingBottleFolderIsRecoverable() throws {
    let f = try Fixture()
    f.settings.bottles = f.base.appending(path: "absent").path
    let scan = f.scan()
    #expect(scan.bottles.isEmpty)
    #expect(scan.games.isEmpty)
    #expect(!scan.warnings.isEmpty)
}
@Test func neverCreateDisconnectedVolume() throws {
    let missing = URL(fileURLWithPath: "/Volumes").appending(path: UUID().uuidString)
    #expect(!CacheStore.available(missing.appending(path: "Backups")))
    #expect(!missing.exists)
}
@Test func idleGuardBeforeCommit() throws {
    let f = try Fixture()
    let g = try f.one()
    var checks = 0
    #expect(throws: Problem.self) {
        try f.store.backup(g) {
            checks += 1
            if checks > 1 { throw Problem("Game reopened") }
        }
    }
    #expect(checks == 2)
    #expect(try f.one().snapshots.isEmpty)
}
@Test func unavailableRendererDoesNotEnableWrites() throws {
    let f = try Fixture()
    try f.write(f.bottle.appending(path: "cxbottle.conf"), #""CX_GRAPHICS_BACKEND" = "unknown""#)
    let game = try f.one()
    #expect(throws: Problem.self) { try f.store.backup(game) {} }
}
@Test func multipleBottlesKeepDistinctIdentities() throws {
    let f = try Fixture()
    let alt = f.base.appending(path: "Bottles/Second")
    try f.fm.copyItem(at: f.bottle, to: alt)
    let games = f.scan().games
    #expect(games.count == 2)
    #expect(Set(games.map(\.id)).count == 2)
    #expect(games.allSatisfy { $0.restriction != nil })
}
#if !LOCAL_STAGEIN
    @Test func publicBuildCannotSwitchSteamLaunchOptions() throws {
        let f = try Fixture()
        let g = try f.one()
        #expect(throws: Problem.self) { try HotPursuit.change(g, to: .shared, settings: f.settings) {} }
    }
#endif
