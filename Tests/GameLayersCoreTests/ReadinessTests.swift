import Foundation
import Testing

@testable import GameLayersCore

private func release(
    _ tag: String, beta: Bool = true, draft: Bool = false,
    asset: String = "Game-Layers-macOS-arm64.dmg", state: String = "uploaded",
    size: Int = 10
) -> String {
    """
    {"tag_name":"\(tag)","draft":\(draft),"prerelease":\(beta),"body":"private text",
    "html_url":"https://example.invalid/untrusted","assets":[{"name":"\(asset)",
    "state":"\(state)","size":\(size),"browser_download_url":"https://example.invalid/file"}]}
    """
}

private func feed(_ entries: [String]) throws -> AppReleases {
    try AppReleases(data: Data(("[" + entries.joined(separator: ",") + "]").utf8))
}

@Test func appUpdateRanksBetasFinalsAndPriorZipsNumerically() throws {
    let releases = try feed([
        release("v0.10.0-beta.11"), release("v0.9.0", beta: false),
        release("v0.10.0-beta.2"), release("v0.9.0-beta.7"),
        release("v0.8.0-beta.1", asset: "Game-Layers-macOS-arm64.zip"),
    ])
    let preview = try #require(releases.newest(includeBetas: true))
    #expect(preview.tag == "v0.10.0-beta.11")
    #expect(
        preview.page?.absoluteString
            == "https://github.com/barrosgusta/game-layers/releases/tag/v0.10.0-beta.11")
    #expect(releases.newest(includeBetas: false)?.tag == "v0.9.0")
    let final = try #require(AppVersion("v0.9.0"))
    #expect(final > (try #require(AppVersion("v0.9.0-beta.999"))))
    #expect(final < preview)
    let past = try feed([release("v0.8.0-beta.1", asset: "Game-Layers-macOS-arm64.zip")])
    #expect(past.newest(includeBetas: true)?.tag == "v0.8.0-beta.1")
    #expect(past.newest(includeBetas: false) == nil)
}

@Test func appUpdatesIgnoreDraftsOtherPlatformsAndIncompleteUploads() throws {
    let result = try feed([
        release("v1.0.0-beta.1", draft: true), release("v2.0.0"), release("v3.0.0-beta.2", beta: false),
        release("v0.9.0-beta.1"), release("v5.0.0-beta.2", asset: "Other.dmg"),
        release("v5.0.0-beta.3", state: "starter"), release("v6.0.0-beta.1", size: 0),
    ])
    #expect(result.newest(includeBetas: true)?.tag == "v0.9.0-beta.1")
    #expect(result.newest(includeBetas: false) == nil)
    for tag in [
        "v0.9", "v1.0.0.1", "v-1.0.0", "v01.0.0", "v1.0.0-beta.0", "v1.0.0-beta.04",
        "v1.0.0-beta.1/../../foo", "v1.0.0-rc.1", "v1.0.0-beta.3\n", "v1.0.0-beta.9999999999",
    ] {
        #expect(AppVersion(tag) == nil)
    }
}

@Test func unusableUpdatesNeverImplyUpToDate() {
    for data in [Data("[]".utf8), Data("{}".utf8), Data("[null]".utf8), Data(count: (2 << 20) + 1)] {
        #expect(throws: Problem.self) { try AppReleases(data: data) }
    }
    #expect(throws: Problem.self) { try feed([release("v1.0.0-beta.1", draft: true)]) }
}

@Test func welcomeIsForNewLibrariesOnly() async throws {
    let f = try Fixture()
    let first = Inventory()
    #expect(first.needsWelcome(hasVisited: false))
    #expect(!first.needsWelcome(hasVisited: true))
    let file = f.base.appending(path: "Library.json")
    try f.settings.save(to: file)
    let original = try Data(contentsOf: file)
    let service = LibraryService(settingsFile: file)
    let saved = try await service.scan()
    #expect(!saved.needsWelcome(hasVisited: false))
    #expect(try Data(contentsOf: file) == original)
}

@Test func localSystemCheckReadsHostWithoutCreatingFolders() async throws {
    let f = try Fixture()
    let file = f.base.appending(path: "Library.json")
    try f.settings.save(to: file)
    let original = try Data(contentsOf: file)
    let result = try await LibraryService(settingsFile: file).systemCheck()
    #expect(result.system.hasPrefix("macOS "))
    #expect(result.memoryGB > 0)
    #expect(result.temporaryWritable)
    #expect(result.backups == "Not created yet")
    #expect(!f.settings.backupRoot.exists)
    #expect(try Data(contentsOf: file) == original)
    #expect(!String(describing: result).contains(f.base.path))
    print(
        "System Check · \(result.appleSilicon ? "arm64" : "other") · \(result.system) · \(result.metalFamily ?? "family unknown") · default GPU \(result.gpu == nil ? "absent" : "present")"
    )
}

@Test func simulatedHardwareKeepsUnknownMetalAndStorageExplicit() {
    for (name, ram, modern, earlier, family) in [
        ("Apple M1", 8, false, true, "Metal 3"), ("Apple M2 Pro", 16, true, true, "Metal 4"),
        ("Apple M4 Max", 64, true, true, "Metal 4"), ("Virtual GPU", 12, false, false, nil),
        (nil, 24, true, true, nil),
    ] {
        let check = SystemCheck(
            version: OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0),
            appleSilicon: true, memory: UInt64(ram) << 30, gpu: name,
            metal4: modern, metal3: earlier, library: "Connected", backups: "Drive offline",
            temporaryWritable: false)
        #expect(check.memoryGB == ram && check.gpu == name && check.metalFamily == family)
        #expect(check.system == "macOS 27.0.0")
    }
    let missing = URL(fileURLWithPath: "/Volumes/" + UUID().uuidString + "/folder")
    #expect(SystemCheck.folder(missing, optional: true) == "Drive offline")
    #expect(SystemCheck.folder(missing, optional: false) == "Drive offline")
}

@Test func indexedHistoryKeepsSimilarIDsAndReusedPIDsSeparate() throws {
    var lines = [String]()
    for id in 1...120 {
        lines.append(#"[2026-02-01 12:00:00] AppID \#(id) adding PID 12 as a tracked process ""D:\Game.exe""#)
        lines.append("[2026-02-01 12:00:40] AppID \(id) no longer tracking PID 12, exit code \(id)")
    }
    let history = History(log: lines.joined(separator: "\r\n"))
    for id in 1...120 {
        let exits = history.sessions(String(id), exe: "game.exe")
        #expect(exits.count == 1 && exits.first?.seconds == 40)
        #expect(exits.first?.code == String(format: "0x%08X", id))
    }
    #expect(history.sessions("121", exe: "game.exe").isEmpty)
    #expect(history.sessions("1", exe: "launcher.exe").isEmpty)
}

@Test func historyReadsOnlyTheRecentTailAndPicksUpReplacements() throws {
    let f = try Fixture()
    let url = f.base.appending(path: "test.log")
    #expect(History.recentText(url).isEmpty)
    try f.write(url, String(repeating: "x", count: 2048) + "\nnew")
    #expect(History.recentText(url, limit: 3) == "new")
    try f.write(url, "rotated")
    #expect(History.recentText(url) == "rotated")
}
