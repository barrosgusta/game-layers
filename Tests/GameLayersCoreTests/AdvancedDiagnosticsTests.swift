import Foundation
import Testing

@testable import GameLayersCore

private func ips(
    _ exe: URL, id: UUID = UUID(), type: String = "309", build: String = "26C60",
    name: String = "D3DMetal", offset: Int = 24, day: Int = 15,
    edit: (inout [String: Any]) -> Void = { _ in }
) throws -> Data {
    let header = [
        "bug_type": type, "incident_id": id.uuidString, "app_name": "Private Title",
        "timestamp": "2026-12-\(day) 11:34:15.00 -0300",
    ]
    let images: [[String: Any]] = [
        ["path": exe.path, "name": exe.lastPathComponent],
        ["name": name, "path": "/hidden/" + name, "size": 4096, "uuid": UUID().uuidString],
    ]
    var report: [String: Any] = [
        "incident": id.uuidString, "osVersion": ["build": build], "procName": "wine64-preloader",
        "procPath": "/hidden/wine64-preloader", "usedImages": images, "faultingThread": 1,
        "exception": ["type": "EXC_BAD_ACCESS", "subtype": "private subtype"],
        "threads": [
            ["frames": [["imageIndex": 0]]],
            [
                "triggered": true,
                "frames": [
                    ["imageIndex": 1, "imageOffset": offset, "symbol": "private function"], ["imageIndex": 0],
                ],
            ],
        ],
        "captureTime": "2026-12-\(day) 11:34:15.1000 -0300",
    ]
    edit(&report)
    return try JSONSerialization.data(withJSONObject: header) + Data([10])
        + JSONSerialization.data(withJSONObject: report)
}

@Test func ipsUsesFaultingFrameAndExactWineImage() throws {
    let f = try Fixture()
    let exe = try #require(f.one().executable)
    let item = try #require(try AppleCrash.parse(ips(exe), executable: exe))
    #expect(item.exact && item.image.location == "D3DMetal + 0x18")
    #expect(item.exception == "EXC_BAD_ACCESS" && item.build == "26C60")
    #expect(item.date.formatted(.iso8601) == "2026-12-15T14:34:15Z")
    let direct = try ips(exe) { report in
        report["procPath"] = exe.path
        report["procName"] = "Game.exe"
        report["faultingThread"] = nil
        report["captureTime"] = nil
        report["threads"] = [["triggered": true, "frames": [["imageIndex": 0]]]]
    }
    let match = try #require(try AppleCrash.parse(direct, executable: exe))
    #expect(match.exact && match.image.label == "Game executable")
}

@Test func ambiguousReportsNeverBecomeBuildEvidence() throws {
    let f = try Fixture()
    let game = try f.one()
    let exe = try #require(game.executable)
    let elsewhere = f.base.appending(path: "Another/Game.exe")
    let weak = try #require(try AppleCrash.parse(ips(elsewhere), executable: exe))
    #expect(!weak.exact)
    let nameOnly = try ips(exe) {
        $0["procName"] = "Game.exe"
        $0["usedImages"] = nil
    }
    #expect(try AppleCrash.parse(nameOnly, executable: exe)?.exact == false)
    let helper = try ips(exe) { $0["procName"] = "steam.exe" }
    #expect(try AppleCrash.parse(helper, executable: exe) == nil)
    let different = try ips(f.base.appending(path: "Other.exe"))
    #expect(try AppleCrash.parse(different, executable: exe) == nil)
    #expect(try AppleCrash.parse(ips(exe, type: "211"), executable: exe) == nil)
    let data = AdvancedDiagnostics(game: game, scan: CrashScan(incidents: [weak]), history: [], tests: [])
    #expect(data.matches == 0 && data.possible == 1 && data.builds.isEmpty)
    #expect(!data.summary.contains("D3DMetal"))
}

@Test func inconsistentThreadsAndOutOfBoundsImagesStayUnknown() throws {
    let f = try Fixture()
    let exe = try #require(f.one().executable)
    for data in try [
        ips(exe) { $0["faultingThread"] = 0 }, ips(exe) { $0["faultingThread"] = -1 },
        ips(exe) { $0["threads"] = nil }, ips(exe, offset: 4096),
        ips(exe) { $0["usedImages"] = [["path": exe.path]] },
        ips(exe) { $0["threads"] = [["triggered": true], ["triggered": true]] },
    ] {
        #expect(try AppleCrash.parse(data, executable: exe)?.image == .unknown)
    }
    let conflict = try ips(exe) { $0["incident"] = UUID().uuidString }
    #expect(throws: AppleCrash.Failure.self) { try AppleCrash.parse(conflict, executable: exe) }
}

@Test func boundedScanIncludesRetiredAndSelectedFilesOnce() throws {
    let f = try Fixture()
    let game = try f.one()
    let exe = try #require(game.executable)
    let root = f.base.appending(path: "Reports")
    let active = root.appending(path: "active.ips")
    let retired = root.appending(path: "Retired/old.ips")
    let imported = f.base.appending(path: "add.ips")
    try f.write(retired, "old")
    let original = try ips(exe)
    try original.write(to: active)
    try original.write(to: retired)
    try ips(exe, day: 16).write(to: imported)
    try f.write(root.appending(path: "bad.ips"), "bad")
    try f.fm.createSymbolicLink(at: root.appending(path: "link.ips"), withDestinationURL: imported)
    let scan = try CrashScan.read(executable: exe, root: root, additional: [imported, imported])
    #expect(scan.duplicates == 1 && scan.skipped == 2 && scan.incidents.count == 2)
    let data = AdvancedDiagnostics(game: game, scan: scan, history: [], tests: [])
    #expect(data.crashes.count == 1 && data.crashes.first?.count == 2)
    let limited = try CrashScan.read(executable: exe, root: root, additional: [imported], fileLimit: 1)
    #expect(limited.limited && limited.incidents.count == 1)
    #expect(try CrashScan.read(executable: exe, root: root, byteLimit: 4).incidents.isEmpty)
    #expect(try Data(contentsOf: active) == original && Data(contentsOf: retired) == original)
}

@Test func conflictingIncidentIDsAreRemoved() throws {
    let f = try Fixture()
    let exe = try #require(f.one().executable)
    let id = UUID()
    try ips(exe, id: id).write(to: f.base.appending(path: "first.ips"))
    try ips(exe, id: id, offset: 33).write(to: f.base.appending(path: "second.ips"))
    let scan = try CrashScan.read(executable: exe, root: f.base)
    #expect(scan.incidents.isEmpty && scan.skipped == 1)
}

@Test func offsetsSeparateLocalGroupsButNotModuleComparisons() throws {
    let f = try Fixture()
    let game = try f.one()
    let exe = try #require(game.executable)
    let reports = try [
        ips(exe, build: "26A1", day: 10), ips(exe, offset: 60), ips(exe, name: "dxgi.dll", day: 16),
    ]
    let rows = try reports.compactMap { try AppleCrash.parse($0, executable: exe) }
    let result = AdvancedDiagnostics(game: game, scan: CrashScan(incidents: rows), history: [], tests: [])
    #expect(result.crashes.count == 3)
    let samples = try #require(result.builds[.mac])
    try #require(samples.count == 2)
    #expect(samples[0].id == "26C60" && samples[1].id == "26A1")
    let diff = samples[0].differences(from: samples[1])
    #expect(diff.map(\.delta) == [1, 0])
    #expect(diff.first?.id.contains("dxgi.dll") == true && diff.first?.change == "Only in target")
    #expect(samples[1].differences(from: samples[0]).last?.change == "Only in baseline")
}

@Test func observedBuildComesFromVerifiedManifestAndNeverBackfills() async throws {
    let f = try Fixture()
    let game = try f.one()
    let monitor = SessionMonitor(url: f.base.appending(path: "Sessions.json"))
    let initial = try await monitor.apply([game.id: LiveReport(state: .matched(12))], to: [game], at: Date())
    #expect(initial.running[game.id]?.steamBuild == "7")
    let manifest = f.external.appending(path: "appmanifest_56789.acf")
    try f.write(manifest, manifest.text().replacingOccurrences(of: "\"7\"", with: "\"8\""))
    #expect(game.observedBuild() == nil)
    let final = try await monitor.apply([game.id: LiveReport(state: .matched(34))], to: [game], at: Date())
    #expect(final.history[game.id]?.first?.steamBuild == "7" && final.running[game.id]?.steamBuild == nil)
    let old = PlaySession(id: UUID(), start: Date(), end: Date())
    let decoded = try JSONDecoder().decode(PlaySession.self, from: JSONEncoder().encode(old))
    #expect(decoded.steamBuild == nil)
}

@Test func comparisonsKeepUnknownExitsTestsAndVersionsSeparate() throws {
    let f = try Fixture()
    let game = try f.one()
    let now = Date()
    func session(_ build: String?, _ code: String?, _ wine: String) -> PlaySession {
        PlaySession(
            id: UUID(), start: now, end: now, wine: wine, metal: "Loaded", code: code, steamBuild: build)
    }
    let history = [
        session("7", "0x00000000", "10.1"), session("7", nil, "10.1"), session("8", "0xC0000005", "11.1"),
        session(nil, "0x00000001", "invalid"),
    ]
    let location = fingerprint([game.bottle.root.path, game.executable?.path ?? ""])
    func test(_ key: String) -> PlayTest {
        PlayTest(
            id: UUID(), date: now, outcome: .limited, issues: [.crash], notes: "private play test",
            configuration: GameConfiguration(values: [.location: key, .build: "8"]))
    }
    let data = AdvancedDiagnostics(
        game: game, scan: CrashScan(), history: history, tests: [test(location), test("other")])
    let before = try #require(data.builds[.steam]?.first(where: { $0.id == "7" }))
    let after = try #require(data.builds[.steam]?.first(where: { $0.id == "8" }))
    #expect(before.sessions == 2 && before.unknown == 1 && before.nonzero == 0)
    #expect(after.tests == 1 && after.nonzero == 1)
    #expect(after.differences(from: before).map(\.id) == ["Exit 0xC0000005", "Test · Crash"])
    #expect(data.unassigned == 1 && data.builds[.wine]?.count == 2 && data.builds[.metal] == nil)
    #expect(!data.summary.contains("private play test") && !data.summary.contains("Test · Crash"))
}

@Test func summaryExcludesSensitiveReportFieldsAndPrivateModules() throws {
    let f = try Fixture()
    let game = try f.one()
    let exe = try #require(game.executable)
    let id = UUID()
    let raw = try ips(exe, id: id, build: "private-build", name: "customer-private.dll") {
        $0["exception"] = ["type": "secret data"]
    }
    let row = try #require(try AppleCrash.parse(raw, executable: exe))
    #expect(row.build == nil && row.image.label == "Other image" && row.exception == "Unknown exception")
    let history = [
        PlaySession(
            id: UUID(), start: Date(), end: Date(), wine: "token", metal: "secrets", code: "private",
            steamBuild: "bad")
    ]
    let result = AdvancedDiagnostics(
        game: game, scan: CrashScan(incidents: [row]), history: history, tests: [])
    for forbidden in [
        "private", "0x18", "2026-12", f.base.path, id.uuidString, game.exe, "hidden", "secret", "token",
        "bad", "symbol",
    ] {
        #expect(!result.summary.lowercased().contains(forbidden.lowercased()))
    }
    #expect(result.builds.isEmpty)
}

@Test func wineInstructionRequiresExactlyOneContainingRange() throws {
    let f = try Fixture()
    let log = f.base.appending(path: "backtrace.txt")
    let text = """
        Unhandled exception: page fault on read access to 0x00000018 in wow64 32-bit code (0x140a39045)
        PE-Wine   140a39000-140a40000   Deferred    dxgi
        """
    try f.write(log, text)
    let event = History.Event(date: Date(), row: Session(time: "sample", code: "0xC0000005", detail: ""))
    var events = [event]
    History.attachFaults([log], to: &events, exe: "Game.exe")
    #expect(events.first?.row.faultImage?.location == "dxgi.dll + 0x45")
    let overlap = text + "\nPE 140a39043-140a39047 Export   private"
    #expect(History.wineImage(overlap, pc: 0x1_40a3_9045, exe: "Game.exe") == nil)
    #expect(History.wineImage(text, pc: 0x1_40a4_0000, exe: "Game.exe") == nil)
    #expect(History.wineImage(text, pc: 0x1_40a3_9000, exe: "Game.exe")?.offset == 0)
}

@Test func serviceScansOnlyWhenRequestedAndRejectsStaleInstallation() async throws {
    let f = try Fixture()
    let url = f.base.appending(path: "config/Library.json")
    try f.settings.save(to: url)
    let service = LibraryService(settingsFile: url)
    let inventory = try await service.scan()
    let game = try #require(inventory.games.first)
    let exe = try #require(game.executable)
    try ips(exe).write(to: f.base.appending(path: "example.ips"))
    let result = try await service.diagnostics(game, root: f.base)
    #expect(result.matches == 1 && result.notices.isEmpty)
    try f.fm.removeItem(at: exe)
    await #expect(throws: Problem.self) { try await service.diagnostics(game, root: f.base) }
}

@Test func configurationNamesBlockersAndKeepsAnUnchangedReview() throws {
    let f = try Fixture()
    let game = try f.one()
    let waiting = try #require(
        LibraryService.displayBlock(
            game, scope: .bottle, processes: ["crossover", "wineserver", "steam.exe", "another.exe"]))
    #expect(
        waiting.contains("CrossOver") && waiting.contains("Wine server") && waiting.contains("Windows Steam"))
    let later = try #require(LibraryService.displayBlock(game, scope: .bottle, processes: ["wineserver"]))
    #expect(!later.contains("CrossOver") && later.contains("Wine server"))
    #expect(LibraryService.displayBlock(game, scope: .game, processes: ["crossover", "wineserver"]) == nil)
    let running = try #require(f.scan(["game.exe"]).games.first)
    #expect(running.running && LibraryService.displayBlock(running, scope: .bottle, processes: []) == nil)
    var old = AdvancedReview(scope: .environment)
    old.blocked = waiting
    var ready = old
    ready.blocked = nil
    #expect(old.sameReview(as: ready))
    ready.digest = Data([1])
    #expect(!old.sameReview(as: ready))
}
