import Foundation
import Testing

@testable import GameLayersCore

private func profile(_ body: String) -> String {
    #""UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "Apps" { "56789" { "#
        + body + #" } } } } } "controller" { "56789" { "LaunchOptions" "ignore" } } }"#
}

@Test func profileScopeAndAmbiguity() {
    func option(_ body: String) -> String? { SteamEvidence.option(profile(body), app: "56789") }
    #expect(option("") == "")
    #expect(option(#""cloud" { "LaunchOptions" "ignore" }"#) == "")
    #expect(
        option(#""Name" "Rali do verão" "launchoptions" "\"example\" %command%""#)
            == #"\"example\" %command%"#)
    #expect(option(#""LaunchOptions" "one" "LaunchOptions" "two""#) == nil)
    #expect(option(#""LaunchOptions" "truncated"#) == nil)
    #expect(SteamEvidence.option(String(profile("").dropLast()), app: "56789") == nil)
}

@Test func steamFingerprintsAndUnknownProfiles() throws {
    let f = try Fixture()
    func read() -> SteamEvidence { SteamEvidence.read(f.steam, app: "56789") }
    #expect(read().digest == nil)
    let user = f.steam.appending(path: "userdata/111/config/localconfig.vdf")
    let other = f.steam.appending(path: "userdata/222/config/localconfig.vdf")
    try f.write(user, profile(#""LaunchOptions" "WINEDLLOVERRIDES=dxgi=n secret""#))
    try f.write(other, profile(""))
    let result = read()
    #expect(result.profiles == 2 && result.configured == 1)
    #expect(result.dllOverrides && !result.incomplete)
    #expect(result.digest?.count == 64)
    try f.write(user, profile(#""LaunchOptions" "new""#))
    #expect(read().digest != result.digest)
    try f.write(other, "unreadable")
    #expect(read().incomplete && read().digest == nil)
}

@Test func displayAndStorageEvidence() {
    #expect(
        Display.hotPursuit("DisplayMode=2\r\nVSync=0\r\n", width: "1920", height: "1080")
            == "1920 × 1080 · DisplayMode 2 · VSync off")
    #expect(Display.hotPursuit("DisplayMode=secret\nVSync=10", width: "800", height: "600") == "800 × 600")
    #expect(StorageLink.speed(2) == .slow && StorageLink.speed(3) == .fast)
    #expect(StorageLink.speed(4) == .faster && StorageLink.speed(5) == .fastest)
    #expect(StorageLink.speed(-1) == nil && StorageLink.speed(6) == nil)
    #expect(
        StorageLink.detect(FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)) == nil)
}

@Test func prioritizeConflictsAndCacheEvidence() throws {
    let f = try Fixture()
    var game = try f.one()
    game.snapshots = [
        Snapshot(id: "a", time: "", bytes: 1, compatibility: .blocked("The game build changed.")),
        Snapshot(id: "b", time: "", bytes: 1, compatibility: .unverified("Unknown GPU")),
    ]
    game.sessions = Array(repeating: Session(time: "", code: "0xC0000005", detail: ""), count: 2)
    func findings(_ report: LiveReport) -> [Finding] {
        CompatibilityDoctor(
            game: game, checks: [], live: report, overrides: OverrideEvidence(proxies: ["dxgi.dll"]),
            steam: SteamEvidence(profiles: 2, configured: 1), gameLink: .slow, backupLink: nil
        )
        .findings(changes: [ConfigurationRow(id: .wine, before: "10.0", current: "11.0")])
    }
    let rows = findings(LiveReport(state: .matched(2), layers: [.dxvk]))
    #expect(rows.first?.priority == .attention)
    #expect(rows.map(\.priority.rawValue) == rows.map(\.priority.rawValue).sorted())
    for title in [
        "Graphics mismatch", "Incompatible shader backups", "Unverified shader backups",
        "Repeated game exits", "Local proxy candidates", "Runtime environment changed", "Game drive",
    ] {
        #expect(rows.contains { $0.title == title && !$0.action.isEmpty })
    }
    #expect(rows.contains { $0.title == "Steam launch settings" && $0.action.contains("unknown") })
    for state in [
        LiveReport(state: .ambiguous), LiveReport(state: .idle), LiveReport(state: .unavailable),
        LiveReport(state: .matched(3), layers: [.dxmt, .dxvk]),
    ] {
        #expect(!findings(state).contains { $0.title == "Graphics mismatch" })
    }
}

@Test func safeComparisonAndScopedOverrides() throws {
    let f = try Fixture()
    let game = try f.one()
    let file = f.folder.appending(path: "dxgi.dll")
    try f.write(file, "secret")
    try f.write(
        f.bottle.appending(path: "user.reg"),
        #"""
        [Software\\Wine\\AppDefaults\\other.exe\\DllOverrides]
        "dxgi"="wrong"
        [Software\\Wine\\AppDefaults\\Game.exe\\DllOverrides] 123
        "d3d11"="secret"
        [Software\\Wine\\DllOverrides]
        "*dxgi"="native,builtin"
        "unrelated"="secret"
        """#)
    try f.write(
        f.steam.appending(path: "userdata/111/config/localconfig.vdf"),
        profile(#""LaunchOptions" "secret %command%""#))
    let overrides = OverrideEvidence.read(game)
    #expect(overrides.rules.count == 2)
    #expect(overrides.proxies == ["dxgi.dll"])
    let app = f.base.appending(path: "Applications/secret.app/Contents")
    try f.write(
        app.appending(path: "Info.plist"),
        #"""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>com.codeweavers.CrossOver</string>
        <key>CFBundleShortVersionString</key><string>secret</string>
        </dict></plist>
        """#)
    try f.write(app.appending(path: "SharedSupport/CrossOver/lib/wine/x86_64-unix/ntdll.so"), "wine-11.0\0")
    let installed = RuntimeCatalog.inventory(
        for: game, applications: [f.base.appending(path: "Applications")], runtimes: f.base)
    func capture() -> GameConfiguration {
        GameConfiguration.capture(
            game, installed: installed, steam: SteamEvidence.read(f.steam, app: "56789"),
            overrides: OverrideEvidence.read(game), link: .faster,
            environment: CacheEnvironment(gpu: "gpu", runtime: "opaque"))
    }
    let old = capture()
    #expect(old.values[.wine] == "11.0" && old.values[.crossOver] == "Unknown")
    try f.write(file, "a different build")
    try f.write(f.steam.appending(path: "userdata/111/config/localconfig.vdf"), profile(""))
    var current = capture()
    current.values[.wine] = "12.0"
    let changes = current.rows(since: old).filter(\.changed)
    #expect(changes.map(\.id) == [.wine, .files, .launch])
    #expect(changes.first?.before == "11.0" && changes.first?.current == "12.0")
    #expect(current.rows(since: nil).filter(\.changed).isEmpty)
    let store = KnownGoodStore(root: f.base.appending(path: "Known Good"))
    try store.update(game.id, configuration: old, notes: "Private notes", previous: nil)
    let json = store.file(game.id).text()
    let markdown = DiagnosticReport.markdown(
        game: game, live: nil, history: [], appVersion: "0.5.0", backupsOnline: true)
    for word in ["secret", "%command%", f.base.path, game.id, "Game.exe", "native,builtin"] {
        #expect(!json.contains(word) && !markdown.contains(word))
    }
    #expect(!markdown.contains("Private notes"))
    #expect(!markdown.contains(try #require(old.values[.launch])))
}

@Test func localSnapshotsRejectStaleOrInvalidWrites() throws {
    let f = try Fixture()
    let store = KnownGoodStore(root: f.base.appending(path: "Known Good"))
    let key = "steam/Play/56789"
    let config = GameConfiguration(values: [.location: fingerprint(["here"]), .msync: "On"])
    let first = try #require(
        try store.update(key, configuration: config, notes: "  Gameplay OK  ", previous: nil))
    #expect(try store.load(key)?.notes == "Gameplay OK")
    #expect(try store.load("steam/Another/56789") == nil)
    #expect(throws: Problem.self) { try store.update(key, configuration: config, notes: "", previous: nil) }
    let next = try store.update(key, configuration: config, notes: "Rechecked", previous: first)
    #expect(throws: Problem.self) {
        try store.update(key, configuration: config, notes: nil, previous: first)
    }
    #expect(throws: Problem.self) {
        try store.update(
            key, configuration: config, notes: String(repeating: "x", count: 501), previous: next)
    }
    try f.fm.copyItem(at: store.file(key), to: store.file("wrong"))
    #expect(throws: Problem.self) { try store.load("wrong") }
    try store.update(key, configuration: config, notes: nil, previous: next)
    #expect(try store.load(key) == nil)
    try f.write(store.file(key), "corrupted")
    #expect(throws: Problem.self) { try store.update(key, configuration: config, notes: "", previous: nil) }
    #expect(store.file(key).text() == "corrupted")
    try f.fm.createSymbolicLink(at: store.file("link"), withDestinationURL: store.file(key))
    #expect(throws: Problem.self) { try store.load("link") }
}

@Test func revalidateLiveConfigurationBeforeSaving() async throws {
    let f = try Fixture()
    let file = f.base.appending(path: "Library.json")
    try f.settings.save(to: file)
    let service = LibraryService(settingsFile: file)
    let game = try f.one()
    let first = try await service.diagnose(game)
    #expect(first.canSave && first.baseline == nil)
    let saved = try await service.updateKnownGood(for: game, reviewed: first, notes: "Race complete")
    #expect(saved.baseline?.notes == "Race complete" && saved.changes.isEmpty)
    try f.write(f.bottle.appending(path: "cxbottle.conf"), #""CX_GRAPHICS_BACKEND" = "dxvk""#)
    await #expect(throws: Problem.self) {
        try await service.updateKnownGood(for: game, reviewed: saved, notes: "")
    }
    let changed = try await service.diagnose(game)
    #expect(
        changed.changes.contains { $0.id == .renderer && $0.before == "D3DMetal" && $0.current == "DXVK" })
    try f.fm.removeItem(at: f.folder.appending(path: "Game.exe"))
    await #expect(throws: Problem.self) {
        try await service.updateKnownGood(for: game, reviewed: changed, notes: nil)
    }
    let store = await service.knownGood
    #expect(try store.load(game.id) == saved.baseline)
}

@Test func offlineEntryHasNoFabricatedChanges() async throws {
    let f = try Fixture()
    let file = f.base.appending(path: "Library.json")
    f.settings.custom = [
        Entry(title: "Missing", executable: f.base.appending(path: "Offline.exe").path, bottle: "Play")
    ]
    try f.settings.save(to: file)
    let service = LibraryService(settingsFile: file)
    let game = try #require(f.scan().games.first { $0.isCustom })
    let report = try await service.diagnose(game)
    #expect(!report.canSave && report.rows.isEmpty && report.findings.first?.priority == .attention)
}

@Test func disconnectedMappedLibraryIsVisibleWithoutInventingGames() throws {
    let f = try Fixture()
    try f.fm.moveItem(at: f.base.appending(path: "Storage"), to: f.base.appending(path: "Disconnected"))
    let inventory = f.scan()
    #expect(inventory.games.isEmpty)
    #expect(inventory.warnings.count == 1)
    #expect(inventory.warnings.first?.contains("mapped drive") == true)
    #expect(!f.base.appending(path: "Storage").exists)
}

@Test func missingBuildAndBackupDriveAreReportedSeparately() async throws {
    let f = try Fixture()
    let file = f.base.appending(path: "Library.json")
    let manifest = f.external.appending(path: "appmanifest_56789.acf")
    try f.write(manifest, manifest.text().replacingOccurrences(of: #""buildid" "7""#, with: ""))
    f.settings.backups = URL(fileURLWithPath: "/Volumes").appending(path: UUID().uuidString).path
    try f.settings.save(to: file)
    let game = try f.one()
    let report = try await LibraryService(settingsFile: file).diagnose(game)
    #expect(!report.canSave)
    #expect(report.findings.contains { $0.title == "Backup location offline" })
    #expect(report.findings.contains { $0.evidence.contains("Steam manifest") })
    #expect(!f.settings.backupRoot.exists)
}

@Test func confirmReplaceReopenAndRemoveInDisposableLibrary() async throws {
    let f = try Fixture()
    let file = f.base.appending(path: "Library.json")
    try f.settings.save(to: file)
    let original = try Data(contentsOf: file)
    let game = try f.one()
    let service = LibraryService(settingsFile: file)
    let first = try await service.diagnose(game)
    let saved = try await service.updateKnownGood(for: game, reviewed: first, notes: "First note")
    try f.write(f.bottle.appending(path: "cxbottle.conf"), #""WINEMSYNC" = "1""#)
    let check = try await service.diagnose(game)
    #expect(check.changes.contains { $0.id == .msync && $0.before == "Off" && $0.current == "On" })
    let updated = try await service.updateKnownGood(for: game, reviewed: check, notes: "Second note")
    #expect(updated.baseline != saved.baseline && updated.changes.isEmpty)
    let reopened = LibraryService(settingsFile: file)
    let report = try await reopened.diagnose(game)
    #expect(report.baseline?.notes == "Second note")
    let removed = try await reopened.updateKnownGood(for: game, reviewed: report, notes: nil)
    #expect(removed.baseline == nil && removed.changes.isEmpty)
    #expect(try Data(contentsOf: file) == original)
    #expect(f.folder.appending(path: "Game.exe").text() == "fixture")
    #expect(f.cache.appending(path: "shaders.cache/foo").text() == "initial")
}

@Test func malformedBaselineLeavesFindingsAvailable() async throws {
    let f = try Fixture()
    let file = f.base.appending(path: "Library.json")
    try f.settings.save(to: file)
    let service = LibraryService(settingsFile: file)
    let game = try f.one()
    let store = await service.knownGood
    try f.write(store.file(game.id), "malformed")
    let report = try await service.diagnose(game)
    #expect(!report.canSave && report.snapshotError != nil && !report.findings.isEmpty)
    await #expect(throws: Problem.self) {
        try await service.updateKnownGood(for: game, reviewed: report, notes: "")
    }
    #expect(store.file(game.id).text() == "malformed")
}
