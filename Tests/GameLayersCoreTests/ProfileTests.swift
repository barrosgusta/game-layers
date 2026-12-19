import Foundation
import Testing

@testable import GameLayersCore

private func setup(_ layer: Renderer = .d3dMetal, build: String = "7", location: String = "fixture")
    -> GameConfiguration
{
    GameConfiguration(values: [
        .renderer: layer.rawValue, .build: build, .location: fingerprint([location]), .msync: "On",
        .crossOver: "26.3", .wine: "11.0", .metal: "4.0b4", .dxvk: "1.10.3",
    ])
}

private func result(_ outcome: PlayOutcome, _ configuration: GameConfiguration = setup()) -> PlayTest {
    PlayTest(
        id: UUID(), date: Date(), outcome: outcome, issues: outcome == .limited ? [.exit, .controls] : [],
        notes: "Private result", configuration: configuration)
}

private func profile(
    _ game: Game, current: GameConfiguration? = setup(), tests: [PlayTest] = [],
    baseline: GameConfiguration? = nil, live: LiveReport = LiveReport(state: .idle),
    history: [PlaySession]? = []
) -> CompatibilityProfile {
    CompatibilityProfile(
        current: current,
        baseline: baseline.map {
            KnownGood(
                schema: 1,
                owner: fingerprint([game.id]), configuration: $0, date: Date(), notes: "Private note")
        },
        graphics: RuntimeSummary(game: game, report: live), tests: tests, readError: false,
        sessions: history, published: nil)
}

@Test func localOutcomesAreIndependentOfKnownGood() throws {
    let f = try Fixture()
    let game = try f.one()
    #expect(profile(game).status == .untested)
    #expect(profile(game, baseline: setup()).status == .knownGood)
    for outcome in PlayOutcome.allCases {
        let summary = profile(game, tests: [result(outcome)], baseline: setup())
        #expect(summary.status == .tested(outcome))
        #expect(summary.currentTest?.outcome == outcome)
        #expect(summary.guidance.rows.isEmpty == (outcome != .played))
    }
    #expect(result(.limited).issueList == "Controls, Exit")
}

@Test func newestFailureSupersedesTheSameSetupOnly() throws {
    let f = try Fixture()
    let old = setup(.dxvk)
    let current = setup()
    let previous = result(.played, old)
    let latest = result(.failed, current)
    let summary = profile(
        try f.one(), tests: [latest, result(.played, current), previous], baseline: current)
    #expect(summary.status == .tested(.failed))
    #expect(summary.guidance.date == previous.date)
    let changes = summary.guidance.rows.filter(\.changed)
    #expect(changes.map(\.id) == [.renderer])
    #expect(changes.first?.before == "DXVK" && changes.first?.current == "D3DMetal")
    #expect(summary.guidance.rows.contains { $0.id == .dxvk && $0.before == "1.10.3" })
    #expect(!summary.guidance.rows.contains { $0.id == .metal })
    let corrected = profile(try f.one(), tests: [result(.played), latest])
    #expect(corrected.status == .tested(.played))
}

@Test func changingTheBuildOrLocationRequiresAnotherTest() throws {
    let f = try Fixture()
    let game = try f.one()
    let test = result(.played)
    for current in [setup(build: "8"), setup(location: "another bottle")] {
        let summary = profile(game, current: current, tests: [test], baseline: setup())
        #expect(summary.status == .changed)
        #expect(summary.currentTest == nil && summary.guidance.rows.isEmpty)
        #expect(summary.rows(for: test).filter(\.changed).count == 1)
    }
    let offline = profile(game, current: nil, tests: [test], baseline: setup())
    #expect(offline.status == .unavailable && !offline.canRecord)
    #expect(offline.rows(for: test).isEmpty && offline.guidance.rows.isEmpty)
}

@Test func usefulDifferencesAgainstTestedRuntimeAndMSync() throws {
    let f = try Fixture()
    var current = setup()
    current.values[.msync] = "Off"
    current.values[.wine] = "12.0"
    current.values[.launch] = fingerprint(["local secret"])
    let summary = profile(try f.one(), current: current, baseline: setup())
    #expect(summary.status == .changed)
    #expect(summary.guidance.heading == "Known Good")
    #expect(summary.guidance.rows.filter(\.changed).map(\.id) == [.wine, .msync])
    #expect(!summary.guidance.rows.contains { $0.id == .launch })
    let conflict = profile(
        try f.one(), tests: [result(.played)],
        live: LiveReport(state: .matched(17), layers: [.dxmt, .dxvk]))
    #expect(conflict.guidance.explanation.contains("loaded modules"))
}

@Test func sessionsCannotProveGameplayOrSupplyUntrustedStrings() throws {
    let f = try Fixture()
    let game = try f.one()
    let now = Date()
    let sessions = ["0x00000000", "0xC0000005", "secret"].map { code in
        PlaySession(
            id: UUID(), start: now.addingTimeInterval(-1800), end: now,
            layers: [.dxvk], wine: "11.0", metal: "secret", code: code)
    }
    let summary = profile(game, live: LiveReport(state: .matched(15), layers: [.dxvk]), history: sessions)
    #expect(summary.status == .untested)
    #expect(summary.guidance.rows.isEmpty)
    #expect(summary.latestRuntime == "DXVK · Wine 11.0")
    #expect(summary.sessionSummary == "3 observed · 1 clean · 1 nonzero · 1 unknown")
    #expect(profile(game, history: nil).sessionSummary.contains("could not be read"))
}

@Test func publishedEvidenceIsScopedToTheTestedSteamExecutable() throws {
    typealias Reference = CompatibilityProfile.PublishedTest
    let exe = "NFS11Remastered.exe"
    let evidence = try #require(Reference.lookup(app: "1328660", build: "10351285", exe: exe.uppercased()))
    #expect(evidence.details.contains("on quit"))
    #expect(evidence.source.host == "github.com")
    #expect(Reference.lookup(app: nil, build: "10351285", exe: exe) == nil)
    #expect(Reference.lookup(app: "1328660", build: "10351286", exe: exe) == nil)
    #expect(Reference.lookup(app: "1328660", build: "10351285", exe: "Launcher.exe") == nil)
}

@Test func manualTestsRoundTripIndependentlyOfSnapshotsAndSessions() async throws {
    let f = try Fixture()
    let settings = f.base.appending(path: "Library.json")
    try f.settings.save(to: settings)
    let service = LibraryService(settingsFile: settings)
    let game = try f.one()
    let file = f.base.appending(path: "Sessions.json")
    var book = SessionBook()
    let now = Date()
    book.record(
        PlaySession(id: UUID(), start: now, end: now, layers: [.dxmt], wine: "11.0"), for: game.historyKey)
    try SessionFile(url: file).save(book, replacing: SessionBook())
    let original = try Data(contentsOf: file)
    let initial = try await service.diagnose(game)
    #expect(initial.profile.sessions?.count == 1 && initial.profile.status == .untested)
    let marked = try await service.updateKnownGood(for: game, reviewed: initial, notes: "Race")
    let tested = try await service.updateProfile(
        for: game, reviewed: marked,
        change: .record(.limited, [.controls, .exit], "  Input and quit  "))
    let entry = try #require(tested.profile.currentTest)
    #expect(entry.notes == "Input and quit" && entry.issueList == "Controls, Exit")
    let reopened = LibraryService(settingsFile: settings)
    let read = try await reopened.diagnose(game)
    #expect(read.profile.currentTest == entry)
    await #expect(throws: Problem.self) {
        try await service.updateProfile(for: game, reviewed: marked, change: .record(.played, [], ""))
    }
    let second = try await reopened.updateProfile(for: game, reviewed: read, change: .record(.played, [], ""))
    #expect(second.profile.tests.count == 2)
    #expect(second.profile.status == .tested(.played))
    let newest = try #require(second.profile.tests.first)
    let removed = try await service.updateProfile(for: game, reviewed: second, change: .remove(newest.id))
    #expect(removed.profile.currentTest == entry)
    let empty = try await service.updateProfile(for: game, reviewed: removed, change: .remove(entry.id))
    #expect(empty.profile.status == .knownGood && empty.baseline == marked.baseline)
    #expect(try Data(contentsOf: file) == original)
    let store = await service.profiles
    #expect(!store.file(game.id).exists)
}

@Test func changedOrOfflineSetupRejectsStaleResultAndRemoval() async throws {
    let f = try Fixture()
    let settings = f.base.appending(path: "Library.json")
    try f.settings.save(to: settings)
    let service = LibraryService(settingsFile: settings)
    let game = try f.one()
    let first = try await service.diagnose(game)
    let saved = try await service.updateProfile(for: game, reviewed: first, change: .record(.played, [], ""))
    let entry = try #require(saved.profile.currentTest)
    try f.write(f.bottle.appending(path: "cxbottle.conf"), #""CX_GRAPHICS_BACKEND" = "dxvk""#)
    await #expect(throws: Problem.self) {
        try await service.updateProfile(for: game, reviewed: saved, change: .record(.failed, [], ""))
    }
    let changed = try await service.diagnose(game)
    #expect(changed.profile.status == .changed)
    try f.fm.removeItem(at: f.folder.appending(path: "Game.exe"))
    await #expect(throws: Problem.self) {
        try await service.updateProfile(for: game, reviewed: changed, change: .remove(entry.id))
    }
    let latest = try await service.latestTest(for: game)
    #expect(latest == entry)
}

@Test func profileRejectsInvalidEntriesAndLinkedFiles() throws {
    let f = try Fixture()
    let store = ProfileStore(root: f.base.appending(path: "Profiles"))
    let id = "game"
    for change in [
        ProfileChange.record(.played, [.exit], ""), .record(.limited, [], ""),
        .record(.failed, [], String(repeating: "x", count: 501)), .remove(UUID()),
    ] {
        #expect(throws: Problem.self) {
            try store.update(id, configuration: setup(), previous: [], change: change)
        }
    }
    #expect(!store.file(id).exists)
    try store.update(id, configuration: setup(), previous: [], change: .record(.played, [], ""))
    let data = try Data(contentsOf: store.file(id))
    try data.write(to: store.file("wrong"))
    #expect(throws: Problem.self) { try store.load("wrong") }
    try f.fm.createSymbolicLink(at: store.file("linked"), withDestinationURL: store.file(id))
    #expect(throws: Problem.self) { try store.load("linked") }
    #expect(try Data(contentsOf: store.file(id)) == data)
    #expect(try f.fm.attributesOfItem(atPath: store.file(id).path)[.posixPermissions] as? Int == 0o600)
}

@Test func malformedProfileLeavesDoctorUsable() async throws {
    let f = try Fixture()
    let settings = f.base.appending(path: "Library.json")
    try f.settings.save(to: settings)
    let service = LibraryService(settingsFile: settings)
    let game = try f.one()
    let store = await service.profiles
    try f.write(store.file(game.id), "malformed")
    let report = try await service.diagnose(game)
    #expect(report.profile.status == .unreadable)
    #expect(!report.profile.canRecord && report.canSave && !report.findings.isEmpty)
    await #expect(throws: Problem.self) {
        try await service.updateProfile(for: game, reviewed: report, change: .record(.played, [], ""))
    }
    #expect(store.file(game.id).text() == "malformed")
}

@Test func customEntryProfilesStayLocalAndOutOfDiagnostics() async throws {
    let f = try Fixture()
    let settings = f.base.appending(path: "Library.json")
    let exe = f.folder.appending(path: "Game.exe")
    f.settings.custom = [Entry(title: "Private title", executable: exe.path, bottle: "Play")]
    try f.settings.save(to: settings)
    let game = try #require(f.scan().games.first { $0.isCustom })
    let service = LibraryService(settingsFile: settings)
    let report = try await service.diagnose(game)
    let saved = try await service.updateProfile(
        for: game, reviewed: report,
        change: .record(.menu, [.graphics], "Private play note"))
    let store = await service.profiles
    let text = store.file(game.id).text()
    #expect(text.contains("Private play note"))
    #expect(saved.profile.status == .tested(.menu))
    let other = try #require(f.scan().games.first { !$0.isCustom })
    #expect(try store.load(other.id).isEmpty)
    let markdown = DiagnosticReport.markdown(
        game: game, live: nil, history: [],
        appVersion: "0.6.0", backupsOnline: true)
    for value in [game.title, game.id, exe.lastPathComponent, f.base.path, "Library.json"] {
        #expect(!text.contains(value))
        #expect(!markdown.contains(value))
    }
    #expect(!markdown.contains("Private play note"))
    #expect(!markdown.contains(PlayOutcome.menu.rawValue))
}

@Test func nextStepsReflectTheGameAndReportedLimitations() throws {
    let f = try Fixture()
    let game = try f.one()
    let issue = profile(game, tests: [result(.limited)]).guidance
    #expect(issue.explanation.contains("input") && issue.explanation.contains("exit code"))
    let local = profile(game, current: setup(.d9mt))
    #expect(local.guidance.explanation.contains("D9MT"))
    let automatic = profile(game, current: setup(.auto))
    #expect(automatic.guidance.explanation.contains("rendering process"))
    let session = PlaySession(
        id: UUID(), start: Date(), end: Date(), layers: [.d3dMetal], wine: "11.0", metal: "4.0b4")
    #expect(profile(game, history: [session]).latestRuntime == "D3DMetal 4.0b4 · Wine 11.0")
}
