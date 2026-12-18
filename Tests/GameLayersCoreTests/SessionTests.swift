import Foundation
import Testing

@testable import GameLayersCore

private func event(at time: Date) -> Session {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return Session(time: format.string(from: time), code: "0xC0000005", detail: "local detail")
}

@Test func monitorSharesInspectionAndRequiresUniquePaths() throws {
    let f = try Fixture()
    let game = try f.one()
    let exe = try #require(game.executable)
    let pid = try #require(ProcessEntry(Substring("\(getuid()) 1234 wine64")))
    var calls = 0
    let sample = SessionMonitor.sample([game], entries: [pid]) { _ in
        calls += 1
        return [exe.path, "/runtime/D3DMetal.framework/D3DMetal"]
    }
    #expect(sample[game.id]?.layers == [.d3dMetal])
    #expect(calls == 1)
    let shared = SessionMonitor.sample([game, game], entries: [pid]) { _ in
        calls += 1
        return [exe.path]
    }
    #expect(shared[game.id]?.state == .ambiguous)
    #expect(calls == 2)
    let unrelated = SessionMonitor.sample([game], entries: [pid]) { _ in ["/elsewhere/Game.exe"] }
    #expect(unrelated[game.id]?.state == .idle)
}

@Test func observedSessionsPersistAndMatchLateLogs() async throws {
    let f = try Fixture()
    var game = try f.one()
    let file = f.base.appending(path: "history/Sessions.json")
    let observer = SessionMonitor(url: file)
    let start = Date(timeIntervalSince1970: 1_770_000_000)
    let report = LiveReport(
        state: .matched(87999), layers: [.d3dMetal], modules: ["private-module"], wine: "10.1", metal: "4.0b4"
    )
    let running = try await observer.apply([game.id: report], to: [game], at: start)
    #expect(running.running[game.id]?.wine == "10.1")
    #expect(running.running[game.id]?.metal == "4.0b4")
    #expect(!file.exists)
    for state in [LiveReport.State.ambiguous, .unavailable, .matched(87999)] {
        let state = try await observer.apply(
            [game.id: LiveReport(state: state)], to: [game], at: start.addingTimeInterval(6))
        #expect(state.running[game.id]?.layers == [.d3dMetal])
        #expect(state.history.isEmpty)
    }
    let end = start.addingTimeInterval(12)
    let final = try await observer.apply([game.id: LiveReport(state: .idle)], to: [game], at: end)
    #expect(final.running.isEmpty)
    #expect(final.history[game.id]?.first?.duration == 12)
    #expect(final.history[game.id]?.first?.code == nil)
    game.sessions = [event(at: end.addingTimeInterval(-3))]
    let after = try await observer.history([game], reconcile: true)
    let fresh = SessionMonitor(url: file)
    let persisted = try await fresh.history([game], reconcile: false)
    #expect(after.history == persisted.history)
    #expect(persisted.history[game.id]?.first?.code == "0xC0000005")
    for value in [f.base.path, "private-module", "\"pid\"", game.title, game.bottle.name, "local detail"] {
        #expect(!file.text().contains(value))
    }
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    try await fresh.clear()
    let empty = try await fresh.history([game], reconcile: true)
    #expect(empty.history.isEmpty)
}

@Test func customSessionsCanStopAndRestartWithoutInventingExits() async throws {
    let f = try Fixture()
    try f.write(f.folder.appending(path: "Custom.exe"), "custom")
    f.settings.custom = [
        Entry(title: "Custom", executable: f.folder.appending(path: "Custom.exe").path, bottle: "Play")
    ]
    let game = try #require(f.scan().games.first { $0.isCustom })
    let observer = SessionMonitor(url: f.base.appending(path: "history.json"))
    let date = Date()
    for n in 1...26 {
        let report = LiveReport(state: .matched(Int32(n)), layers: [.d9mt])
        _ = try await observer.apply([game.id: report], to: [game], at: date.addingTimeInterval(Double(n)))
    }
    await observer.stop()
    let history = try await observer.history([game], reconcile: false)
    #expect(history.running.isEmpty)
    let rows = try #require(history.history[game.id])
    #expect(rows.count == 20)
    #expect(rows.allSatisfy { $0.layers == [.d9mt] && $0.code == nil })
    #expect(rows.first?.start == date.addingTimeInterval(25))
}

@Test func rejectsAmbiguousOrOldExitEvidence() throws {
    let f = try Fixture()
    var game = try f.one()
    var book = SessionBook()
    let now = Date()
    book.record(PlaySession(id: UUID(), start: now, end: now.addingTimeInterval(10)), for: game.historyKey)
    game.sessions = [event(at: now.addingTimeInterval(6)), event(at: now.addingTimeInterval(9))]
    book.reconcile([game])
    #expect(book.rows[game.historyKey]?.first?.code == nil)
    game.sessions = [event(at: now.addingTimeInterval(45))]
    book.reconcile([game])
    #expect(book.rows[game.historyKey]?.first?.code == nil)
}

@Test func preservesUnreadableAndConflictingHistory() throws {
    let f = try Fixture()
    let url = f.base.appending(path: "history.json")
    let history = SessionFile(url: url)
    try f.write(url, "corrupt")
    #expect(throws: (any Error).self) { try history.read() }
    #expect(url.text() == "corrupt")
    try f.write(url, #"{"version":2,"rows":{}}"#)
    #expect(throws: Problem.self) { try history.read() }
    try f.write(url, #"{"version":1,"rows":{"other":[]}}"#)
    var book = SessionBook()
    book.rows["new"] = []
    #expect(throws: Problem.self) { try history.save(book, replacing: SessionBook()) }
    #expect(url.text().contains("other"))
}

@Test func diagnosticExportUsesAllowlist() throws {
    let f = try Fixture()
    var game = try f.one()
    let secret = "sensitive-string"
    game.sessions = [
        Session(time: secret, code: secret, detail: secret, sources: [secret]), event(at: Date()),
    ]
    let report = LiveReport(
        state: .matched(15799), layers: [.dxvk], modules: [secret], wine: "10.0\n" + secret, metal: "4.0.1")
    let summary = PlaySession(
        id: UUID(), start: Date(), end: Date(), layers: [.wine], wine: secret, code: secret)
    let text = DiagnosticReport.markdown(
        game: game, live: report, history: [summary], appVersion: "0.3.0", backupsOnline: true)
    for value in [
        secret, "15799", game.title, game.exe, game.bottle.name, "private", "://", f.base.path,
        summary.id.uuidString,
    ] {
        #expect(!text.contains(value))
    }
    for value in ["Game Layers 0.3.0", "Steam app 56789", "DXVK", "D3DMetal 4.0.1", "WineD3D", "0xC0000005"] {
        #expect(text.contains(value))
    }
    #expect(DiagnosticReport.version("10.0 · x87-capable") != nil)
    #expect(DiagnosticReport.exitCode("0x12345678\n") == nil)
}
