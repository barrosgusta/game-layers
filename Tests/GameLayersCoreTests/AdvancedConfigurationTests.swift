import Foundation
import Testing

@testable import GameLayersCore

private let config =
    "[Bottle]\r\n\"Note\" = \"Do not change\"\r\n[EnvironmentVariables]\r\n;;\"WINEMSYNC\" = \"0\"\r\n\"WINEMSYNC\" = \"1\"\r\n\"CX_GRAPHICS_BACKEND\" = \"dxvk\"\r\n\"PRIVATE_KEY\" = \"local-only\"\r\n[Other]\r\n\"WINEMSYNC\" = \"0\"\r\n"
private let reg =
    "WINE REGISTRY Version 2\n\n[Software\\\\Wine\\\\DllOverrides] 123\n\"dxgi\"=\"builtin\"\n\n[Software\\\\Wine\\\\AppDefaults\\\\other.exe\\\\DllOverrides] 123\n\"dinput8\"=\"native\"\n"
private func steamFile(_ contents: String, tail: String = "") -> String {
    """
    // UTF-8 fixture · 游戏
    "UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "Apps" {
        "56789"
        {
            "LastPlayed" "100"
            \(contents)
        }
        \(tail)
        "234" { "LaunchOptions" "private-other-game" }
    } } } } "Controller" { "56789" { "LaunchOptions" "private-mapping" } } }
    """ + "\n"
}
extension Fixture {
    fileprivate var advStore: AdvancedStore {
        AdvancedStore(root: base.appending(path: "Settings/Configuration Backups"))
    }
    fileprivate var conf: URL { bottle.appending(path: "cxbottle.conf") }
    fileprivate func prepare(_ scope: AdvancedScope) throws -> AdvancedTarget {
        try write(conf, config)
        try write(bottle.appending(path: "user.reg"), reg)
        return try AdvancedTarget.locate(one(), scope: scope, profileID: nil)
    }
    fileprivate func account(_ user: String, _ contents: String) throws -> URL {
        let file = steam.appending(path: "userdata/" + user + "/config/localconfig.vdf")
        try write(file, steamFile(contents))
        return file
    }
}

@Test func graphicsChangesStayInTheEnvironmentSection() throws {
    let bytes = Data(config.utf8)
    let doc = try AdvancedDocument(bytes, scope: .graphics, subject: "")
    #expect(doc.values == ["WINEMSYNC": "1", "CX_GRAPHICS_BACKEND": "dxvk"])
    for layer in ["auto", "dxmt", "d3dmetal", "wined3d"] {
        let next = ["WINEMSYNC": "0", "CX_GRAPHICS_BACKEND": layer]
        let data = try doc.encoded(next)
        let expected = config.replacingOccurrences(of: "\"WINEMSYNC\" = \"1\"", with: "\"WINEMSYNC\" = \"0\"")
            .replacingOccurrences(of: "dxvk", with: layer)
        #expect(data == Data(expected.utf8))
        #expect(try AdvancedDocument(data, scope: .graphics, subject: "").encoded(doc.values) == bytes)
    }
    for bad in [
        ["WINEMSYNC": "yes"], ["CX_GRAPHICS_BACKEND": "d9mt"], ["PATH": "value"], ["WINEMSYNC": "1\nnew"],
    ] {
        #expect(throws: Problem.self) { try doc.encoded(bad) }
    }
}

@Test func environmentSkipsUnknownAndSensitiveValues() throws {
    let text = config.replacingOccurrences(of: "[Other]", with: "\"DXVK_HUD\" = \"unknown-token\"\r\n[Other]")
    let doc = try AdvancedDocument(Data(text.utf8), scope: .environment, subject: "")
    #expect(doc.values.isEmpty)
    #expect(!doc.fields.contains(where: { $0.id == "DXVK_HUD" }))
    #expect(!doc.notes.joined().contains("unknown-token"))
    let changes = ["MTL_HUD_ENABLED": "1", "DXVK_LOG_LEVEL": "info", "D3DM_MAX_FPS": "60"]
    let data = try doc.encoded(changes)
    #expect(try AdvancedDocument(data, scope: .environment, subject: "").encoded([:]) == Data(text.utf8))
    #expect(throws: Problem.self) { try doc.encoded(["DXVK_HUD": "fps"]) }
    for value in ["-1", "60 ", "144.1", "600", "10;anything"] {
        #expect(throws: Problem.self) { try doc.encoded(["D3DM_MAX_FPS": value]) }
    }
}

@Test func dllOverridesUseTheSelectedExecutableAndLeaveGlobalRulesAlone() throws {
    let doc = try AdvancedDocument(Data(reg.utf8), scope: .libraries, subject: "game.exe")
    #expect(doc.values.isEmpty)
    let rules = ["dxgi": "native,builtin", "winmm": "disabled", "d3d11": "builtin"]
    let encoded = try doc.encoded(rules)
    #expect(String(decoding: encoded, as: UTF8.self).hasPrefix(reg))
    #expect(String(decoding: encoded, as: UTF8.self).contains(#""winmm"="""#))
    let check = try AdvancedDocument(encoded, scope: .libraries, subject: "game.exe")
    #expect(check.values == rules)
    #expect(try check.encoded([:]) == Data(reg.utf8))
    #expect(throws: Problem.self) { try doc.encoded(["arbitrary": "native"]) }
    #expect(throws: Problem.self) { try doc.encoded(["dxgi": "native\"\n"]) }
    for bad in ["evil.exe\\bad.exe", "bad]\n[other.exe", "../bad.exe", "bad.bat"] {
        #expect(throws: Problem.self) {
            try AdvancedDocument(Data(reg.utf8), scope: .libraries, subject: bad)
        }
    }
}

@Test func inheritedAndCustomDllRulesArePreserved() throws {
    let text =
        reg
        + "\n[Software\\\\Wine\\\\AppDefaults\\\\GAME.EXE\\\\DllOverrides] 123\n#time=1234\n\"*dxgi\"=\"builtin\"\n\"d3d9.dll\"=\"native\"\n\"winmm\"=\"odd\"\n"
    let doc = try AdvancedDocument(Data(text.utf8), scope: .libraries, subject: "game.exe")
    #expect(doc.fields.allSatisfy { !["dxgi", "d3d9", "winmm"].contains($0.id) })
    let data = try doc.encoded(["dinput8": "builtin,native"])
    #expect(String(decoding: data, as: UTF8.self).hasPrefix(text))
    #expect(
        try AdvancedDocument(data, scope: .libraries, subject: "game.exe").encoded([:]) == Data(text.utf8))
}

@Test func duplicatesAndMalformedConfigsStayReadOnly() {
    for text in [
        "", config + "[EnvironmentVariables]\n", "[Bottle]\n",
        config.replacingOccurrences(of: "[Other]", with: "\"winemsync\" = \"1\"\n"), config + "\0",
    ] {
        #expect(throws: Problem.self) { try AdvancedDocument(Data(text.utf8), scope: .graphics, subject: "") }
    }
    for input in [
        steamFile(#""LaunchOptions" "-novid" "launchoptions" "-windowed""#),
        steamFile(#""LaunchOptions" {}"#), steamFile("", tail: #""56789" {}"#),
        steamFile("") + "}", steamFile("") + "\"unclosed",
        steamFile("").replacingOccurrences(of: "56789", with: "999"),
    ] {
        #expect(throws: Problem.self) {
            try AdvancedDocument(Data(input.utf8), scope: .launch, subject: "56789")
        }
    }
}

@Test func launchSwitchesCannotContainCommandsPathsOrConflicts() {
    for allowed in [
        "", "-windowed -noborder", "-w 1600 -h 900 -refresh 60 -novid", "-dx11",
        "-fullscreen -width 1920 -height 1080",
    ] {
        #expect(AdvancedField.safeOptions(allowed))
    }
    for denied in [
        "-novid;pwd", "-w -4", "%command%", "-windowed -fullscreen", "-dx11 -vulkan", "-novid -NOVid",
        "-width 18000", "-refresh", "-w 1440 -width 1440", "-h 0", "-password private", "-w 720\n",
        "-nomemrestrict /folder", "-dx12 & calc", "-novid   ", "+exec path", "-dataPath ModData/Example",
    ] {
        #expect(!AdvancedField.safeOptions(denied))
    }
}

@Test func steamWritesOnlyTheAppRecordAndCanRemoveAnInsertedKey() throws {
    for original in [
        steamFile(""), steamFile("").replacingOccurrences(of: "\n", with: "\r\n"),
        steamFile("").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(
            of: "// UTF-8 fixture · 游戏", with: ""),
        steamFile(#""LaunchOptions" """#), steamFile(#""LaunchOptions" "-novid""#),
    ] {
        let doc = try AdvancedDocument(Data(original.utf8), scope: .launch, subject: "56789")
        let data = try doc.encoded(["LaunchOptions": "-windowed -noborder"])
        let text = String(decoding: data, as: UTF8.self)
        #expect(SteamEvidence.option(text, app: "56789") == "-windowed -noborder")
        #expect(text.contains("private-other-game") && text.contains("private-mapping"))
        #expect(
            try AdvancedDocument(data, scope: .launch, subject: "56789").encoded(doc.values)
                == Data(original.utf8))
    }
}

@Test func steamKeepsOnlyKnownRelativeModPrefixesAndHidesWrappers() throws {
    for path in [#"-dataPath ModData/Example"#, #"-dataPath \"ModData/My Example\""#] {
        let original = steamFile("\"LaunchOptions\" \"" + path + "\"").replacingOccurrences(
            of: "56789", with: "1846380")
        let doc = try AdvancedDocument(Data(original.utf8), scope: .launch, subject: "1846380")
        #expect(doc.values == ["LaunchOptions": ""])
        #expect(!doc.notes.joined().contains("Example"))
        let data = try doc.encoded(["LaunchOptions": "-windowed"])
        #expect(
            SteamEvidence.option(String(decoding: data, as: UTF8.self), app: "1846380") == path + " -windowed"
        )
        #expect(
            try AdvancedDocument(data, scope: .launch, subject: "1846380").encoded(doc.values)
                == Data(original.utf8))
        #expect(throws: Problem.self) { try doc.encoded([:]) }
    }
    for value in [
        "private-tool %command%", "TOKEN=secret", "-dataPath ModData/../file",
        "-dataPath ModData/a -private key",
    ] {
        let doc = steamFile("\"LaunchOptions\" \"" + value + "\"").replacingOccurrences(
            of: "56789", with: "1222680")
        #expect(throws: Problem.self) {
            try AdvancedDocument(Data(doc.utf8), scope: .launch, subject: "1222680")
        }
    }
}

@Test func steamRequiresAProfileAndKeepsOtherAccountsUntouched() throws {
    let f = try Fixture()
    let first = try f.account("10001", "")
    let second = try f.account("20002", #""LaunchOptions" "-novid""#)
    let game = try f.one()
    let choices = try AdvancedTarget.profiles(for: game)
    try #require(choices.count == 2)
    #expect(choices[0].0.id != choices[1].0.id)
    #expect(throws: Problem.self) { try AdvancedTarget.locate(game, scope: .launch, profileID: nil) }
    let target = try AdvancedTarget.locate(game, scope: .launch, profileID: choices[0].0.id)
    let other = try AdvancedTarget.locate(game, scope: .launch, profileID: choices[1].0.id)
    let store = f.advStore
    let initial = try store.inspect(target)
    let original = try Data(contentsOf: first)
    let untouched = try Data(contentsOf: second)
    #expect(throws: Problem.self) {
        try store.apply(["LaunchOptions": "-novid"], to: other, reviewed: initial) {}
    }
    try store.apply(["LaunchOptions": "-novid"], to: target, reviewed: initial) {}
    let state = try store.inspect(target)
    #expect(try Data(contentsOf: second) == untouched)
    #expect(try Data(contentsOf: first) != original)
    let record = store.backup(target).text()
    #expect(
        !record.contains(#""10001""#) && !record.contains("private-mapping") && !record.contains(f.base.path))
    try store.apply(try #require(state.previous), to: target, reviewed: state) {}
    #expect(try Data(contentsOf: first) == original)
}

@Test func configurationRollbackPreservesLaterUnrelatedEdits() throws {
    let f = try Fixture()
    let target = try f.prepare(.graphics)
    let store = f.advStore
    let first = try store.inspect(target)
    var change = first.current
    change["WINEMSYNC"] = "0"
    try store.apply(change, to: target, reviewed: first) {}
    #expect(throws: Problem.self) { try store.apply(change, to: target, reviewed: first) {} }
    try f.write(f.conf, f.conf.text().replacingOccurrences(of: "dxvk", with: "dxmt"))
    let reopened = try store.inspect(target)
    let before = try #require(reopened.previous)
    #expect(before["CX_GRAPHICS_BACKEND"] == "dxmt")
    #expect(
        !store.backup(target).text().contains("PRIVATE_KEY")
            && !store.backup(target).text().contains("local-only"))
    try store.apply(before, to: target, reviewed: reopened) {}
    #expect(f.conf.text() == config.replacingOccurrences(of: "dxvk", with: "dxmt"))
    try f.write(f.conf, f.conf.text().replacingOccurrences(of: "\"1\"", with: "\"0\""))
    #expect(try store.inspect(target).previous == nil)
}

@Test func staleOrDamagedBackupAndRacedSourceCannotBeOverwritten() throws {
    let f = try Fixture()
    let target = try f.prepare(.environment)
    let store = f.advStore
    let state = try store.inspect(target)
    let request = ["MTL_HUD_ENABLED": "1"]
    #expect(throws: Problem.self) {
        try store.apply(request, to: target, reviewed: state) { throw Problem("Busy") }
    }
    #expect(f.conf.text() == config && !store.backup(target).exists)
    #expect(throws: Problem.self) {
        try store.apply(request, to: target, reviewed: state) { try f.write(f.conf, config + "New=1\n") }
    }
    #expect(f.conf.text() == config + "New=1\n" && !store.backup(target).exists)
    try f.write(f.conf, config)
    try f.write(store.backup(target), "corrupt")
    #expect(throws: Problem.self) { try store.inspect(target) }
    #expect(throws: Problem.self) { try store.apply(request, to: target, reviewed: state) {} }
    #expect(store.backup(target).text() == "corrupt" && f.conf.text() == config)
}

@Test func linkedOrOfflineAdvancedTargetsAreRejected() throws {
    let f = try Fixture()
    let target = try f.prepare(.graphics)
    let other = f.base.appending(path: "other")
    try f.fm.linkItem(at: f.conf, to: other)
    #expect(throws: Problem.self) { try f.advStore.inspect(target) }
    try f.fm.removeItem(at: f.conf)
    try f.fm.createSymbolicLink(at: f.conf, withDestinationURL: other)
    #expect(throws: Problem.self) { try f.advStore.inspect(target) }
    #expect(other.text() == config)
}

@Test func reviewRequiresAnExplicitAccountAndRechecksItsContents() async throws {
    let f = try Fixture()
    let first = try f.account("10001", #""LaunchOptions" "-novid""#)
    _ = try f.account("20002", #""LaunchOptions" "private %command%""#)
    let file = f.base.appending(path: "Settings/Library.json")
    try f.settings.save(to: file)
    let service = LibraryService(settingsFile: file)
    let inventory = try await service.scan()
    let game = try #require(inventory.games.first)
    let list = try await service.advancedReview(game, scope: .launch)
    try #require(list.profiles.count == 2)
    #expect(list.profileID == nil && list.fields.isEmpty && list.current.isEmpty)
    let selection = try await service.advancedReview(game, scope: .launch, profileID: list.profiles[0].id)
    #expect(selection.current == ["LaunchOptions": "-novid"])
    await #expect(throws: Problem.self) {
        try await service.advancedReview(game, scope: .launch, profileID: list.profiles[1].id)
    }
    let replacement = steamFile(#""LaunchOptions" "-noborder""#)
    try f.write(first, replacement)
    await #expect(throws: Problem.self) {
        try await service.applyAdvanced(["LaunchOptions": "-windowed"], for: game, reviewed: selection)
    }
    #expect(first.text() == replacement)
}

#if LOCAL_STAGEIN
    @Test func managedGameCannotEditSteamOptionsWithAdvancedConfiguration() async throws {
        let f = try Fixture()
        _ = try f.account("10001", "")
        let manifest = f.external.appending(path: "appmanifest_56789.acf")
        try f.write(
            f.external.appending(path: "appmanifest_1328660.acf"),
            manifest.text().replacingOccurrences(of: "56789", with: HotPursuit.id))
        try f.fm.removeItem(at: manifest)
        try f.write(f.folder.appending(path: "NFS11Remastered.exe"), "fixture")
        let file = f.base.appending(path: "Settings/Library.json")
        f.settings.launcherPins = ["first", "second"]
        try f.settings.save(to: file)
        let service = LibraryService(settingsFile: file)
        let inventory = try await service.scan()
        let game = try #require(inventory.games.first)
        #expect(game.steamID == HotPursuit.id)
        #expect(try AdvancedTarget.profiles(for: game).count == 1)
        await #expect(throws: Problem.self) {
            try await service.advancedReview(game, scope: .launch)
        }
    }
#endif

@Test func knownGoodOnlyFingerprintsSupportedEnvironmentChanges() throws {
    let f = try Fixture()
    let target = try f.prepare(.environment)
    let game = try f.one()
    func capture() -> GameConfiguration {
        GameConfiguration.capture(
            game, installed: [], steam: nil, overrides: OverrideEvidence(), link: nil, environment: nil)
    }
    let original = capture()
    #expect(original.values[.environment] == nil)
    let review = try f.advStore.inspect(target)
    try f.advStore.apply(["DXVK_HUD": "devinfo,fps"], to: target, reviewed: review) {}
    let changed = capture()
    #expect(changed.rows(since: original).filter(\.changed).map(\.id) == [.environment])
    let json = String(decoding: try JSONEncoder().encode(changed), as: UTF8.self)
    #expect(!json.contains("devinfo,fps") && !json.contains("local-only"))
    try f.write(f.conf, f.conf.text().replacingOccurrences(of: "local-only", with: "something-else"))
    #expect(capture() == changed)
}

@Test func newRegistrySectionKeepsWindowsLineEndings() throws {
    let original = Data(reg.replacingOccurrences(of: "\n", with: "\r\n").utf8)
    let doc = try AdvancedDocument(original, scope: .libraries, subject: "game.exe")
    let encoded = try doc.encoded(["d3d9": "builtin,native"])
    let check = try AdvancedDocument(encoded, scope: .libraries, subject: "game.exe")
    #expect(check.values == ["d3d9": "builtin,native"])
    #expect(try check.encoded([:]) == original)
}
