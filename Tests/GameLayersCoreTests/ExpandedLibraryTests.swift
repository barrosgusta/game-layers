import Foundation
import Testing

@testable import GameLayersCore

extension Fixture {
    fileprivate var apps: URL { base.appending(path: "Applications") }

    @discardableResult fileprivate func macApp(
        _ name: String, category: String = "public.app-category.games",
        identifier: String = "example.game", work: URL? = nil
    ) throws -> URL {
        let app = apps.appending(path: name + ".app")
        var info = [
            "CFBundleIdentifier": identifier, "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "Example Game", "CFBundleShortVersionString": "2.1",
            "LSApplicationCategoryType": category,
        ]
        if let work {
            info["MNGWorkFolder"] = work.path
            info["MNGSourceCommit"] = "0fe45bd"
        }
        let binary = app.appending(path: "Contents/MacOS/Example Game")
        try write(binary, "fixture")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try data.write(to: app.appending(path: "Contents/Info.plist"))
        return app
    }

    fileprivate func library() throws -> LibraryService {
        let file = base.appending(path: "Preferences/Library.json")
        try settings.save(to: file)
        return LibraryService(settingsFile: file, applicationRoots: [apps])
    }

    fileprivate func prefix(_ name: String) throws -> URL {
        let root = base.appending(path: name + "/Steam")
        for file in ["user.reg", "system.reg"] { try write(root.appending(path: file), "registry") }
        let steamapps = root.appending(path: "drive_c/Steam/steamapps")
        try write(
            steamapps.appending(path: "appmanifest_1328660.acf"),
            """
            "appid" "1328660"
            "name" "Prefix Game"
            "installdir" "Example"
            "buildid" "10351285"
            """)
        try write(steamapps.appending(path: "common/Example/NFS11Remastered.exe"), "game")
        try settings.addPrefix(root)
        return root
    }
}

@Test func appDiscoveryDeduplicatesLinksAndDistinguishesSources() throws {
    let f = try Fixture()
    let app = try f.macApp("Rally", category: "public.app-category.racing-games")
    try f.fm.createSymbolicLink(at: f.apps.appending(path: "Linked.app"), withDestinationURL: app)
    try f.macApp("Island", category: "", identifier: "org.macnativegames.island", work: f.folder)
    try f.macApp("Utility", category: "public.app-category.utilities")
    try f.macApp("Helper", identifier: "com.codeweavers.launcher")
    try f.macApp("Launcher", identifier: "org.macnativegames.launcher")
    try f.macApp("Recursive", identifier: "io.github.barrosgusta.GameLayers")
    let result = Discovery(
        settings: f.settings, processes: [], cacheRoot: f.cache, applicationRoots: [f.apps]
    ).scan()
    #expect(result.games.count == 3)
    #expect(result.bottles.count == 1)
    var filter = LibraryFilters()
    func matches(_ source: LibraryFilters.Source, query: String = "") -> [String] {
        filter.source = source
        return filter.apply(result.games, query: query, running: []).map(\.title)
    }
    #expect(matches(.macOS) == ["Island", "Rally"])
    #expect(matches(.macNativeGames, query: "island macnative") == ["Island"])
    #expect(matches(.crossOver) == ["Example Game"])
    #expect(matches(.steam) == ["Example Game"])
    #expect(matches(.custom).isEmpty)
    filter.layer = .other
    #expect(matches(.macOS).isEmpty)
}

@Test func linkedApplicationRevalidatesMetadataExecutableAndDestination() async throws {
    let f = try Fixture()
    let app = try f.macApp("Private", category: "")
    let id = try f.settings.addApplication(app)
    #expect(throws: Problem.self) { try f.settings.addApplication(app) }
    let service = try f.library()
    let scan = try await service.scan()
    let game = try #require(scan.games.first { $0.id == id })
    let launch = try await service.prepareLaunch(for: game)
    #expect(launch.url.path == app.path)
    #expect(launch.environment == (try LaunchEnvironment()).overrides)
    let exe = try #require(game.executable)
    try f.write(exe, "new contents")
    try f.fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
    await #expect(throws: Problem.self) { try await service.launchTarget(for: game) }
    let moved = f.base.appending(path: "Moved.app")
    try f.fm.moveItem(at: app, to: moved)
    let offline = try await service.scan()
    #expect(offline.games.first { $0.id == id }?.present == false)
    try f.fm.createSymbolicLink(at: app, withDestinationURL: moved)
    await #expect(throws: Problem.self) { try await service.launchTarget(for: game) }
    #expect(try await service.scan().games.first { $0.id == id }?.present == false)
}

@Test func appVisibilityAndFavoritesSurviveRescanWithoutChangingFiles() async throws {
    let f = try Fixture()
    let app = try f.macApp("Rally")
    let service = try f.library()
    let scan = try await service.scan()
    let game = try #require(scan.games.first { $0.application != nil })
    _ = try await service.manage(game, favorite: true, shortcut: nil, banner: .keep)
    let hidden = try await service.removeEntry(game, previous: scan.settings)
    #expect(!hidden.games.contains { $0.id == game.id })
    var settings = hidden.settings
    settings.hiddenApplications = nil
    let restored = try await service.update(settings, previous: hidden.settings)
    #expect(restored.games.first { $0.id == game.id }?.management.favorite == true)
    settings.discoverMacGames = false
    let disabled = try await service.update(settings, previous: restored.settings)
    #expect(disabled.games.count == 1)
    #expect(try settings.addApplication(app) == game.id)
    let manual = try await service.update(settings, previous: disabled.settings)
    #expect(manual.games.count == 2)
    #expect(try #require(game.executable).text() == "fixture")
}

@Test func workFolderOfflineBlocksLaunchAndReportsStayPrivate() async throws {
    let f = try Fixture()
    let work = f.base.appending(path: "private-work")
    try f.macApp("PrivateTitle", category: "", identifier: "org.macnativegames.hidden", work: work)
    let service = try f.library()
    let scan = try await service.scan()
    let game = try #require(scan.games.first { $0.application != nil })
    #expect(game.application?.revision == "0fe45bd")
    #expect(try await service.checks(game).filter { !$0.passed }.count == 1)
    await #expect(throws: Problem.self) { try await service.launchTarget(for: game) }
    let text = DiagnosticReport.markdown(
        game: game, live: nil, history: [], appVersion: nil, backupsOnline: true)
    #expect(text.contains("MacNativeGames"))
    #expect(text.contains("offline"))
    for secret in ["private-work", "PrivateTitle", f.base.path, "hidden", "0fe45bd", "Bottle", "MSync"] {
        #expect(!text.contains(secret))
    }
    try f.fm.createDirectory(at: work, withIntermediateDirectories: true)
    await #expect(throws: Problem.self) { try await service.launchTarget(for: game) }
    let fresh = try await service.scan()
    let online = try #require(fresh.games.first { $0.id == game.id })
    #expect(try await service.launchTarget(for: online) == game.folder)
}

@Test func rejectEscapingAppExecutablesAndMalformedSettings() throws {
    let f = try Fixture()
    let app = try f.macApp("Unsafe")
    let exe = app.appending(path: "Contents/MacOS/Example Game")
    try f.fm.removeItem(at: exe)
    try f.fm.createSymbolicLink(at: exe, withDestinationURL: f.folder.appending(path: "Game.exe"))
    #expect(throws: Problem.self) { try f.settings.addApplication(app) }
    f.settings.applications = ["../app.app"]
    #expect(throws: Problem.self) { try f.settings.validate() }
    f.settings.applications = nil
    f.settings.winePrefixes = ["/"]
    #expect(throws: Problem.self) { try f.settings.validate() }
}

@Test func macProcessMatchesExactPathAndOwnerOnly() throws {
    let f = try Fixture()
    let app = try f.macApp("Rally")
    let exe = app.appending(path: "Contents/MacOS/Example Game")
    let other = try #require(ProcessEntry("501 7 /Other.app/Contents/MacOS/Example Game"))
    let foreign = try #require(ProcessEntry(Substring("502 8 " + exe.path)))
    let same = try #require(ProcessEntry(Substring("501 9 " + exe.path)))
    func state(_ entries: [ProcessEntry]) -> LiveReport.State {
        LiveRenderer.inspect(executable: exe, processes: entries, user: 501, application: true) { _ in
            Issue.record("App checks should not read Wine mappings")
            return nil
        }.state
    }
    #expect(state([other, foreign]) == .idle)
    #expect(state([other, foreign, same]) == .matched(9))
    #expect(state([same, same]) == .ambiguous)
}

@Test func winePrefixesStayIndependentAndNeverUseManagedLaunchers() async throws {
    let f = try Fixture()
    let first = try f.prefix("One")
    let second = try f.prefix("Two")
    #expect(throws: Problem.self) { try f.settings.addPrefix(first) }
    #expect(throws: Problem.self) { try f.settings.addPrefix(f.bottle) }
    let service = try f.library()
    let result = try await service.scan()
    #expect(result.bottles.count == 1 && result.prefixes.count == 2)
    var filter = LibraryFilters()
    filter.source = .wine
    let games = filter.apply(result.games, query: "wine 1328660", running: [])
    #expect(games.count == 2 && Set(games.map(\.id)).count == 2)
    #expect(games.allSatisfy { !$0.isCrossOver && $0.cache == nil && $0.launcher == nil })
    let game = try #require(games.first { $0.bottle.root.path == first.path })
    #expect(try await service.checks(game).allSatisfy(\.passed))
    _ = try await service.manage(game, favorite: true, shortcut: nil, banner: .keep)
    var next = result.settings
    next.unlinkPrefix(first.path)
    let remaining = try await service.update(next, previous: result.settings)
    #expect(remaining.games.count == 2)
    #expect(remaining.games.allSatisfy { !$0.management.favorite })
    #expect(remaining.prefixes.first?.id == second.path)
    #expect(first.appending(path: "user.reg").text() == "registry")
    #expect(game.executable?.text() == "game")
}

@Test func wineCustomEntryAndOverrideStayBoundToTheSelectedPrefix() async throws {
    let f = try Fixture()
    let root = try f.prefix("One")
    let game = try #require(f.scan().games.first { $0.bottle.isWine })
    let target = root.appending(path: "drive_c/Other.exe")
    try f.write(target, "fixture")
    var entry = Entry(title: "Custom", executable: target.path, bottle: "Steam")
    entry.winePrefix = root.path
    var override = entry
    override.id = LibraryService.overrideID(for: game)
    f.settings.custom = [entry, override]
    let service = try f.library()
    let scan = try await service.scan()
    #expect(scan.games.filter { $0.executable?.path == target.path }.count == 2)
    try f.fm.removeItem(at: root.appending(path: "system.reg"))
    let offline = try await service.scan()
    #expect(!offline.sourceWarnings.isEmpty)
    #expect(offline.games.first { $0.id == entry.id }?.present == false)
    var settings = offline.settings
    settings.unlinkPrefix(root.path)
    #expect(settings.custom.isEmpty)
    #expect(target.text() == "fixture")
}

@Test func externalEntriesRejectCrossOverOnlyActions() async throws {
    let f = try Fixture()
    try f.macApp("Rally")
    _ = try f.prefix("One")
    let service = try f.library()
    let scan = try await service.scan()
    let external = scan.games.filter { !$0.isCrossOver }
    #expect(external.count == 2)
    for game in external {
        await #expect(throws: Problem.self) { try await service.advancedReview(game, scope: .environment) }
        await #expect(throws: Problem.self) { try await service.displayReview(game, scope: .bottle) }
        await #expect(throws: Problem.self) { try await service.fpsReview(game) }
        await #expect(throws: Problem.self) {
            try await service.perform(.backup, for: game, settings: scan.settings)
        }
        if game.bottle.isWine {
            await #expect(throws: Problem.self) { try await service.launchTarget(for: game) }
        }
    }
}

@Test func legacyWineFolderPreservesLibraryIdentityAndExecutableChoice() throws {
    let f = try Fixture()
    let original = try f.one()
    try f.fm.removeItem(at: f.bottle.appending(path: "cxbottle.conf"))
    try f.write(f.bottle.appending(path: "system.reg"), "registry")
    let exe = f.folder.appending(path: "Override.exe")
    try f.write(exe, "application")
    f.settings.custom = [
        Entry(
            id: LibraryService.overrideID(for: original), title: "Legacy",
            executable: exe.path, bottle: original.bottle.name)
    ]
    let scan = f.scan()
    let game = try #require(scan.games.first)
    #expect(game.id == original.id && game.executable?.path == exe.path)
    #expect(game.bottle.isWine && !game.isCrossOver)
    #expect(scan.prefixes.count == 1 && scan.bottles.isEmpty)
    try f.write(f.bottle.appending(path: "user.reg"), "registry")
    #expect(throws: Problem.self) { try f.settings.addPrefix(f.bottle) }
}

@Test func redirectedAutoLinkCannotLaunchTheReplacementFromAnOldReview() async throws {
    let f = try Fixture()
    let one = try f.macApp("First")
    let two = try f.macApp("Second")
    let source = f.base.appending(path: "Links")
    try f.fm.createDirectory(at: source, withIntermediateDirectories: true)
    let link = source.appending(path: "Favorite.app")
    try f.fm.createSymbolicLink(at: link, withDestinationURL: one)
    let file = f.base.appending(path: "Library.json")
    try f.settings.save(to: file)
    let service = LibraryService(settingsFile: file, applicationRoots: [source])
    let scan = try await service.scan()
    let game = try #require(scan.games.first { $0.application != nil })
    #expect(try await service.launchTarget(for: game).path == one.path)
    try f.fm.removeItem(at: link)
    try f.fm.createSymbolicLink(at: link, withDestinationURL: two)
    await #expect(throws: Problem.self) { try await service.launchTarget(for: game) }
    let changed = try await service.scan()
    #expect(changed.games.first { $0.application != nil }?.folder.path == two.path)
}
