import Foundation
import Testing

@testable import GameLayersCore

private let log = [
    #"[2026-01-01 11:00:00] AppID 22 adding PID 34 as a tracked process ""D:\Game.exe""#,
    #"[2026-01-01 11:01:04] AppID 22 no longer tracking PID 34, exit code -1073741819"#,
].joined(separator: "\r\n")

private func eaEvent(seconds: Int, name: String = "Game.exe", code: String = "3221225477") throws -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let local = try #require(formatter.date(from: "2026-01-01 11:01:04"))
    let iso = ISO8601DateFormatter().string(from: local.addingTimeInterval(Double(seconds)))
    return "[\(iso)] exit code=[\(code)] {\"exe\":\"\(name)\"}"
}

@Test func mergeSteamAndEAByNameTimeAndCode() throws {
    let ea = try [
        eaEvent(seconds: 1, name: "GAME.EXE"), eaEvent(seconds: 2),
        eaEvent(seconds: 30, name: "GameLauncher.exe"),
    ].joined(separator: "\n")
    let rows = History(log: log, ea: ea).sessions("22", exe: "Game.exe")
    #expect(rows.count == 1)
    #expect(rows.first?.seconds == 64)
    #expect(rows.first?.sources == ["Steam", "EA"])
    #expect(rows.first?.code == "0xC0000005")
}

@Test func conflictingExitCodeDoesNotCorroborate() throws {
    let rows = try History(log: log, ea: eaEvent(seconds: 2, code: "0")).sessions("22", exe: "Game.exe")
    #expect(rows.count == 1)
    #expect(rows.first?.sources == ["Steam"])
}

@Test func separateEALaunchRetainsItsOwnExit() throws {
    let rows = try History(log: log, ea: eaEvent(seconds: 19, code: "0")).sessions("22", exe: "Game.exe")
    #expect(rows.count == 2)
    #expect(rows.first?.sources == ["EA"])
    #expect(rows.first?.clean == true)
    #expect(rows.first?.seconds == nil)
    #expect(Session.pattern(in: rows) == nil)
}

@Test func onlyCorrelateContemporaneousUnambiguousWineEvidence() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "backtrace2.txt")
    try Data(
        "Unhandled exception: page fault on read access to 0x00000018 in wow64 32-bit code (0x140a39045)"
            .utf8
    ).write(to: file)
    let event = History.Event(
        date: Date(), row: Session(time: "t", code: "0xC0000005", detail: "Access violation"))
    var events = [event]
    History.attachFaults([file], to: &events)
    #expect(events[0].row.instruction == 0x1_40a3_9045)
    #expect(events[0].row.sources == ["Steam", "Wine"])
    #expect(Session.pattern(in: [events[0].row, events[0].row])?.contains("2 at 0x140A39045") == true)
    events = [event, event]
    History.attachFaults([file], to: &events)
    #expect(events.allSatisfy { $0.row.instruction == nil })
    events = [event]
    events[0].date = Date().addingTimeInterval(-45)
    History.attachFaults([file], to: &events)
    #expect(events[0].row.instruction == nil)
}

@Test func repeatedNonzeroExitsAreNotAllCrashes() {
    let rows = [
        Session(time: "a", code: "0x00000001", detail: "Nonzero exit"),
        Session(time: "b", code: "0x00000001", detail: "Nonzero exit"),
        Session(time: "c", code: "0x00000000", detail: "Clean exit"),
    ]
    #expect(Session.pattern(in: rows) == "2 exits with 0x00000001 in 3 recorded exits")
}
