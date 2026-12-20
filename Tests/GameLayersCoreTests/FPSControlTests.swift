import Foundation
import Testing

@testable import GameLayersCore

extension Fixture {
    fileprivate var app: URL { base.appending(path: "Applications/Play.app") }
    fileprivate var runtime: URL { app.appending(path: "Contents/SharedSupport/CrossOver") }
    fileprivate var client: URL { steam.appending(path: "steam.exe") }
    fileprivate var config: URL { bottle.appending(path: "cxbottle.conf") }
    fileprivate var library: URL { base.appending(path: "State/Library.json") }

    fileprivate func prepareFPS() throws {
        try write(client, "client")
        try fm.createSymbolicLink(
            at: bottle.appending(path: "dosdevices/c:"), withDestinationURL: bottle.appending(path: "drive_c")
        )
        try write(
            app.appending(path: RuntimePart.app.path),
            #"<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.codeweavers.CrossOver</string></dict></plist>"#
        )
        let stub = runtime.appending(path: "bin/wine")
        try write(stub, "fixture")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        try write(runtime.appending(path: RuntimePart.metal.path), "D3DM_MAX_FPS")
        try write(runtime.appending(path: RuntimePart.dxmt.path), "d3d11.preferredMaxFrameRate")
        try write(
            runtime.appending(path: RuntimePart.dxvk.path),
            "DXVK_FRAME_RATE\0DXVK_CONFIG_FILE\0dxgi.maxFrameLatency")
    }

    fileprivate func review(_ processes: Set<String> = []) throws -> FPSReview {
        FPSReview.inspect(try one(), applications: [app], processes: processes)
    }

    fileprivate func serviceForFPS() throws -> LibraryService {
        try settings.save(to: library)
        return LibraryService(
            settingsFile: library,
            runtimeLocations: RuntimeLocations(
                applications: [app.deletingLastPathComponent()], runtimes: base.appending(path: "Runtimes")))
    }
}

@Test func fpsLimitsAcceptOnlyWholeTargets() {
    for n in FPSProfile.presets + [10, 72, 144, 360] { #expect(FPSProfile.parse(String(n)) == n) }
    for entry in [
        "", "0", "00", "059", "-20", "9", "361", "+30", "٣٠", "1e2", "60 ", "45.0", "60\n", "60 --env x",
    ] {
        #expect(FPSProfile.parse(entry) == nil)
    }
    for layer in [Renderer.wine, .auto, .other, .azimuth] {
        #expect(
            FPSProfile(limit: 60, layer: layer, route: String(repeating: "a", count: 64), lowLatency: false)
                .setting == nil)
    }
}

@Test func steamFPSUsesFixedClientAndAppID() throws {
    let f = try Fixture()
    try f.prepareFPS()
    let review = try f.review()
    #expect(review.routes.count == 1 && review.blocked == nil)
    let route = try #require(review.routes.first)
    let profile = route.profile(45)
    #expect(profile.setting == "D3DM_MAX_FPS=45")
    #expect(
        try route.arguments(for: profile, bottle: f.bottle) == [
            "--bottle", f.bottle.path, "--no-update", "--no-gui", "--no-wait", "--env", "D3DM_MAX_FPS=45",
            "--workdir",
            #"C:\Program Files (x86)\Steam"#, "--cx-app", #"C:\Program Files (x86)\Steam\steam.exe"#,
            "-applaunch", "56789",
        ])
    #expect(throws: Problem.self) { try route.arguments(for: route.profile(1), bottle: f.bottle) }
    let fake = FPSProfile(limit: 60, layer: .dxmt, route: route.id, lowLatency: false)
    #expect(throws: Problem.self) { try route.arguments(for: fake, bottle: f.bottle) }
    try f.write(f.client, "new client")
    #expect(try f.review().routes.first?.id != route.id)
    try f.fm.removeItem(at: f.client)
    #expect(try f.review().routes.isEmpty)
}

@Test func fpsLayerMarkersAndOptionalLatency() throws {
    let f = try Fixture()
    try f.prepareFPS()
    try f.write(f.config, #""CX_GRAPHICS_BACKEND" = "auto""#)
    let routes = try f.review().routes
    try #require(routes.map(\.layer) == [.d3dMetal, .dxmt, .dxvk], "Found \(routes.map(\.layer))")
    #expect(routes[1].profile(40).setting == "DXMT_CONFIG=d3d11.preferredMaxFrameRate=40")
    #expect(!routes[2].supportsLatency)
    #expect(routes[2].profile(90, lowLatency: true).setting == "DXVK_FRAME_RATE=90")
    try f.write(f.config, #""CX_GRAPHICS_BACKEND" = "wine""#)
    #expect(try f.review().unavailable != nil)
    try f.write(f.folder.appending(path: "d9mtmetal.dll"), "bridge")
    let proxy = f.folder.appending(path: "d3d9.dll")
    try f.write(proxy, "DXVK_FRAME_RATE")
    #expect(try f.review().routes.isEmpty)
    try f.write(proxy, "D9MT_PSO_PREWARM\0D9MT_ASYNC\0DXVK_FRAME_RATE\0DXVK_CONFIG\0d3d9.maxFrameLatency")
    let route = try #require(f.review().routes.first)
    #expect(route.layer == .d9mt && route.supportsLatency)
    #expect(
        route.profile(30, lowLatency: true).setting == "DXVK_FRAME_RATE=30 DXVK_CONFIG=d3d9.maxFrameLatency=1"
    )
}

@Test func fpsConflictsAndAmbiguousSteamArePrivate() throws {
    let f = try Fixture()
    try f.prepareFPS()
    for name in ["steam.exe", "eadesktop.exe", "framepacer.exe", "rtss.exe", "game.exe"] {
        #expect(try f.review([name]).blocked != nil)
    }
    try f.write(f.folder.appending(path: "dxvk.conf"), "# dxgi.maxFrameRate = 30")
    #expect(try f.review().warnings.isEmpty)
    try f.write(f.folder.appending(path: "user.cfg"), "GameTime.MaxVariableFps 40")
    try f.write(f.folder.appending(path: "plugins/GTAIV.EFLC.FusionFix.ini"), "fixture")
    #expect(try f.review().warnings.count == 2)
    let template =
        #""UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "Apps" { "56789" { "LaunchOptions" "OPTION" } } } } } }"#
    for (user, option) in [("11", "private-value DXVK_FRAME_RATE=40"), ("22", "")] {
        try f.write(
            f.steam.appending(path: "userdata/" + user + "/config/localconfig.vdf"),
            template.replacingOccurrences(of: "OPTION", with: option))
    }
    let review = try f.review()
    #expect(review.blocked != nil)
    #expect(review.warnings.contains { $0.contains("account") })
    #expect(!review.warnings.joined().contains("private-value"))
    let encoded = String(
        decoding: try JSONEncoder().encode(try #require(review.routes.first).profile(30)), as: UTF8.self)
    #expect(
        !encoded.contains("private-value") && !encoded.contains(f.base.path) && !encoded.contains("steam.exe")
    )
}

@Test func fpsRejectsEscapingRuntimeAndUnsupportedLayer() throws {
    let f = try Fixture()
    try f.prepareFPS()
    let metal = f.runtime.appending(path: RuntimePart.metal.path)
    try f.write(metal, "version")
    #expect(try f.review().routes.isEmpty)
    try f.write(metal, "D3DM_MAX_FPS")
    let bin = f.runtime.appending(path: "bin")
    let inside = f.runtime.appending(path: "libexec")
    try f.fm.moveItem(at: bin, to: inside)
    try f.fm.createSymbolicLink(at: bin, withDestinationURL: inside)
    #expect(try f.review().routes.count == 1)
    let outside = f.base.appending(path: "other")
    try f.fm.moveItem(at: inside, to: outside)
    try f.fm.removeItem(at: bin)
    try f.fm.createSymbolicLink(at: bin, withDestinationURL: outside)
    #expect(try f.review().routes.isEmpty)
}

@Test func standaloneFPSRechecksRuntimeAndKeepsPreferences() async throws {
    let f = try Fixture()
    try f.prepareFPS()
    let exe = f.external.appending(path: "Demo Tools/Example.exe")
    try f.write(exe, "fixture")
    f.settings.custom = [Entry(title: "Standalone", executable: exe.path, bottle: "Play")]
    let service = try f.serviceForFPS()
    let before = try f.config.digest()
    let library = try f.library.digest()
    let games = try await service.scan().games
    var game = try #require(games.first(where: { $0.isCustom }))
    let stale = game
    let state = try await service.fpsReview(game)
    let route = try #require(state.routes.first)
    let saved = route.profile(72)
    game.management = try await service.saveFPS(saved, for: game)
    await #expect(throws: Problem.self) { try await service.saveFPS(nil, for: stale) }
    let command = try await service.fpsCommand(for: game, reviewed: state)
    #expect(
        Array(command.arguments.suffix(4)) == [
            "--workdir", #"D:\Library\steamapps\Demo Tools"#, "--cx-app",
            #"D:\Library\steamapps\Demo Tools\Example.exe"#,
        ])
    game.management = try await service.manage(game, favorite: true, shortcut: nil, banner: .keep)
    #expect(game.management.fps == saved)
    try f.write(f.runtime.appending(path: RuntimePart.metal.path), "new D3DM_MAX_FPS")
    let updatedGame = game
    await #expect(throws: Problem.self) { try await service.fpsCommand(for: updatedGame, reviewed: state) }
    await #expect(throws: Problem.self) { try await service.saveFPS(saved, for: updatedGame) }
    let cleared = try await service.saveFPS(nil, for: game)
    #expect(cleared.fps == nil && cleared.favorite)
    #expect(try f.config.digest() == before)
    #expect(try f.library.digest() == library)
}

@Test func damagedFPSRecordIsNeverExecutedOrReplaced() throws {
    let f = try Fixture()
    let store = ManagementStore(root: f.base.appending(path: "Prefs"))
    let id = "owner"
    let invalid = FPSProfile(limit: 400, layer: .dxvk, route: "bad", lowLatency: true)
    #expect(throws: Problem.self) {
        try store.save(
            id, previous: GameManagement(), favorite: false, shortcut: nil, banner: .keep,
            limit: .set(invalid))
    }
    let old = try store.save(id, previous: GameManagement(), favorite: true, shortcut: nil, banner: .keep)
    let file = store.file(id)
    var record = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    #expect(record["fps"] == nil)
    record["fps"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(invalid))
    let bytes = try JSONSerialization.data(withJSONObject: record)
    try bytes.write(to: file)
    #expect(throws: Problem.self) { try store.load(id) }
    #expect(throws: Problem.self) {
        try store.save(id, previous: old, favorite: false, shortcut: nil, banner: .keep)
    }
    #expect(try Data(contentsOf: file) == bytes)
}

@Test func fpsChecksBottleAndExistingLimiterBeforeLaunch() throws {
    let f = try Fixture()
    try f.prepareFPS()
    try f.write(f.config, "# DXVK_FRAME_RATE = 20\n\"CX_GRAPHICS_BACKEND\" = \"dxvk\"")
    let free = try f.review()
    #expect(free.blocked == nil && free.routes.count == 1)
    try f.write(f.config, "\"DXVK_FRAME_RATE\" = \"40\"\n\"CX_GRAPHICS_BACKEND\" = \"dxvk\"")
    let conflict = try f.review()
    #expect(conflict.blocked != nil)
    #expect(conflict.routes.first?.id != free.routes.first?.id)
    try f.write(f.config, "")
    #expect(try f.review().routes.isEmpty)
}

@Test func fpsUnknownAndMissingDrivesAreUnavailable() throws {
    let f = try Fixture()
    try f.prepareFPS()
    let game = try f.one()
    let review = try f.review()
    let route = try #require(review.routes.first)
    let fake = FPSProfile(limit: 30, layer: .d3dMetal, route: route.id, lowLatency: true)
    #expect(throws: Problem.self) { try route.arguments(for: fake, bottle: f.bottle) }
    try f.fm.removeItem(at: f.bottle.appending(path: "dosdevices/c:"))
    #expect(FPSReview.inspect(game, applications: [f.app], processes: []).unavailable != nil)
    #expect(FPSReview.windowsPath(f.base.appending(path: "outside.exe"), bottle: f.bottle) == nil)
}

@Test func fpsDistinguishesRunningClientsFromSettingsAndNotes() throws {
    let f = try Fixture()
    try f.prepareFPS()
    for (processes, expected) in [
        (["steam.exe"], FPSBlocker.steam),
        (["eadesktop.exe"], .ea),
        (["easteamlauncher.exe", "steam.exe"], .bothClients),
        (["game.exe", "steam.exe"], .game),
        (["rtss.exe", "steam.exe"], .limiter),
    ] {
        let review = try f.review(Set(processes))
        #expect(review.blocker == expected)
        #expect(expected.isRunning)
    }
    #expect(try f.review(["steam_osx", "steamwebhelper.exe"]).blocker == nil)
    #expect(try f.review(["steam.exe"]).blocked?.contains("EA") == false)
    #expect(try f.review(["ealauncher.exe"]).blocked?.contains("Steam") == false)
    #expect(FPSBlocker.running(exe: "game.exe", steam: false, processes: ["steam.exe"]) == nil)
    try f.write(f.config, #""D3DM_MAX_FPS" = "60""#)
    let blocked = try f.review(["steam.exe"])
    #expect(blocked.blocker == .bottle)
    #expect(blocked.blocker?.isRunning == false)
}

@Test func fpsNextStepSeparatesSavingFromLaunching() throws {
    let f = try Fixture()
    try f.prepareFPS()
    let ready = try f.review()
    let blocked = try f.review(["steam.exe"])
    var draft = FPSDraft(saved: nil)
    draft.reconcile(ready)
    #expect(draft.step(in: blocked, saved: nil) == .off)
    draft.choice = 30
    #expect(draft.step(in: blocked, saved: nil) == .save)
    let saved = try #require(draft.profile(in: ready))
    #expect(draft.step(in: blocked, saved: saved) == .blocked(.steam))
    #expect(draft.step(in: ready, saved: saved, observed: true) == .blocked(.game))
    var notes = ready
    notes.warnings = ["VSync is enabled"]
    #expect(draft.step(in: notes, saved: saved) == .launch)
    draft.choice = -1
    draft.custom = "9"
    #expect(draft.step(in: ready, saved: saved) == .invalid)
    draft.custom = "75"
    #expect(draft.step(in: ready, saved: saved) == .save)
    draft.choice = 0
    #expect(draft.step(in: blocked, saved: saved) == .turnOff)
    var unavailable = FPSReview()
    unavailable.unavailable = "Missing runtime"
    #expect(draft.step(in: unavailable, saved: saved) == .turnOff)
    draft.choice = 30
    #expect(draft.step(in: unavailable, saved: saved) == .unavailable)
}

@Test func fpsRefreshKeepsAnUnsavedRuntimeAndCustomLimit() throws {
    let f = try Fixture()
    try f.prepareFPS()
    try f.write(f.config, #""CX_GRAPHICS_BACKEND" = "auto""#)
    let review = try f.review()
    let saved = try #require(review.routes.first?.profile(60))
    let other = try #require(review.routes.last)
    var draft = FPSDraft(saved: saved)
    draft.reconcile(review)
    #expect(draft.step(in: review, saved: saved) == .launch)
    draft.routeID = other.id
    draft.choice = -1
    draft.custom = "72"
    draft.reconcile(try f.review(["steam.exe"]))
    #expect(draft.routeID == other.id && draft.custom == "72")
    #expect(draft.step(in: review, saved: saved) == .save)
    var changed = review
    changed.routes.removeLast()
    draft.reconcile(changed)
    #expect(draft.step(in: changed, saved: saved) == .chooseRuntime)
    #expect(draft.custom == "72")
}

@Test func quitOnlyIdentifiesTheExactClientInsideTheSelectedBottle() throws {
    let f = try Fixture()
    try f.prepareFPS()
    let game = try f.one()
    let ea = f.bottle.appending(
        path: "drive_c/Program Files/Electronic Arts/EA Desktop/13.1-8/EA Desktop/EADesktop.exe")
    try f.write(ea, "fixture")
    let foreign = f.base.appending(path: "Elsewhere/steam.exe")
    try f.write(foreign, "fixture")
    let entries = [
        #"501 31 C:\Program Files (x86)\Steam\steam.exe"#,
        #"501 32 C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\EADesktop.exe"#,
        #"501 33 C:\Apps\Other\Steam.exe"#,
        #"503 34 C:\Steam\steam.exe"#,
        #"501 35 C:\EA\EASteamLauncher.exe"#,
        #"501 36 /Applications/Steam.app/Contents/MacOS/steam_osx"#,
    ].compactMap { ProcessEntry($0[...]) }
    func find(_ blocker: FPSBlocker, _ paths: [Int32: Set<String>], stamp: UInt64 = 4) -> [FPSQuitTarget] {
        FPSQuitTarget.resolve(
            game: game, blocker: blocker, entries: entries, user: 501,
            mappings: { paths[$0] }, started: { _ in stamp })
    }
    let paths: [Int32: Set<String>] = [
        31: [f.client.path], 32: [ea.path], 33: [foreign.path], 34: [f.client.path], 35: [ea.path],
        36: [f.client.path],
    ]
    let both = find(.bothClients, paths)
    try #require(both.count == 2)
    #expect(both.map(\.client) == [.steam, .ea])
    #expect(both.map(\.pid) == [31, 32])
    #expect(find(.steam, paths) == [both[0]])
    #expect(find(.ea, paths) == [both[1]])
    #expect(find(.bothClients, paths, stamp: 5) != both)
    let temp = try #require(LaunchEnvironment.userDirectory).canonical
    let loader = temp.appending(path: "winetemp-12345-33568-1784107244-0/steam.exe")
    var withLoader = paths
    withLoader[31] = [f.client.path, loader.path]
    #expect(find(.bothClients, withLoader) == both)
    if loader.path.hasPrefix("/var/") {
        withLoader[31] = [f.client.path, "/private" + loader.path]
        #expect(find(.bothClients, withLoader) == both)
    }
    withLoader[31] = [loader.path]
    #expect(find(.steam, withLoader).isEmpty)
    withLoader[31] = [f.client.path, foreign.path]
    #expect(find(.steam, withLoader).isEmpty)
    #expect(find(.bothClients, [31: [foreign.path], 32: [f.client.path]]).isEmpty)
    #expect(find(.steam, [31: [f.client.path], 33: [f.client.path]]).isEmpty)
    #expect(find(.bothClients, [:]).isEmpty)
    #expect(find(.ea, [32: [f.folder.appending(path: "EADesktop.exe").path]]).isEmpty)
    for block in [FPSBlocker.game, .limiter, .bottle, .steamOptions, .bothSettings] {
        #expect(find(block, paths).isEmpty)
    }
}

@Test func clientQuitRejectsLinksAndChangedIdentity() throws {
    let f = try Fixture()
    try f.prepareFPS()
    let game = try f.one()
    let entry = try #require(ProcessEntry(#"501 22 C:\Steam\steam.exe"#))
    let ea = f.bottle.appending(
        path: "drive_c/Program Files/Electronic Arts/EA Desktop/EA Desktop/EADesktop.exe")
    try f.write(ea, "example")
    #expect(FPSClient.ea.matches(ea, game: game))
    let other = f.base.appending(path: "foreign/steam.exe")
    try f.write(other, "other")
    var calls: UInt64 = 0
    let changed = FPSQuitTarget.resolve(
        game: game, blocker: .steam, entries: [entry], user: 501,
        mappings: { _ in [f.client.path] },
        started: { _ in
            calls += 1
            return calls
        })
    #expect(changed.isEmpty)
    try f.fm.removeItem(at: f.client)
    try f.fm.createSymbolicLink(at: f.client, withDestinationURL: other)
    #expect(!FPSClient.steam.matches(f.client, game: game))
    #expect(!FPSClient.steam.matches(other, game: game))
}

@Test func fpsWaitsForOtherGamesAndDetectsReplacedClients() throws {
    let f = try Fixture()
    try f.prepareFPS()
    let other = f.external.appending(path: "Other/Another.exe")
    try f.write(other, "fixture")
    f.settings.custom = [Entry(title: "Other", executable: other.path, bottle: "Play")]
    let games = f.scan().games
    let game = try #require(games.first { $0.steamID != nil })
    let steam = try #require(ProcessEntry("\(getuid()) 2147483646 steam.exe"[...]))
    let replacement = try #require(ProcessEntry("\(getuid()) 2147483645 steam.exe"[...]))
    let active = try #require(ProcessEntry("\(getuid()) 2147483644 Another.exe"[...]))
    var review = FPSReview.inspect(game, applications: [f.app], processes: ["steam.exe"])
    review.identifyClients(for: game, games: games, entries: [steam, active])
    #expect(review.anotherGameRunning)
    #expect(review.quitTargets.isEmpty)
    #expect(!review.needsRefresh(game: game, entries: [steam, active]))
    #expect(review.needsRefresh(game: game, entries: [steam]))
    #expect(review.needsRefresh(game: game, entries: [replacement, active]))
    #expect(review.needsRefresh(game: game, entries: []))
}

@Test func eaHelperAloneNeverOffersAQuitButton() throws {
    let f = try Fixture()
    try f.prepareFPS()
    let game = try f.one()
    var review = try f.review(["easteamlauncher.exe"])
    let helper = try #require(ProcessEntry("\(getuid()) 2147483646 EASteamLauncher.exe"[...]))
    let desktop = try #require(ProcessEntry("\(getuid()) 2147483644 EADesktop.exe"[...]))
    review.identifyClients(for: game, games: [game], entries: [helper])
    #expect(review.blocker == .ea)
    #expect(review.quitTargets.isEmpty)
    #expect(!review.needsRefresh(game: game, entries: [helper]))
    #expect(review.needsRefresh(game: game, entries: [helper, desktop]))
}
