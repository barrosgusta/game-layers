import Foundation
import Testing

@testable import GameLayersCore

private let target = #"D:\Library\steamapps\common\Example Game\RDR2.exe"#
private let timeout = "60 seconds elapsed and still no game window."
private let detected = "Found game window: Private dialog"
private func attempt(_ hour: String, _ result: String) -> String {
    """
    [2026-01-10 \(hour):10:01.001] [DISPLAY] [Main ] [gamelaunch] Begin game launch: rdr2
    [2026-01-10 \(hour):10:02.001] [DISPLAY] [ 1000] [gamelaunch] Launch Path: \(target)
    [2026-01-10 \(hour):10:02.008] [DISPLAY] [ 1000] [gamelaunch]  Command Line: private-token \(detected)
    [2026-01-10 \(hour):10:03.001] [DISPLAY] [ 1000] [gamelaunch] Phase Three: Find Game Window
    [2026-01-10 \(hour):11:03.001] [WARNING] [ 1000] [gamelaunch] \(result)
    [2026-01-10 \(hour):11:03.002] [DISPLAY] [ 1000] [gamelaunch] Phase Four: Game Window Active
    [2026-01-10 \(hour):11:04.001] [DISPLAY] [ 1000] [gamelaunch] Game launch thread: ended
    """ + "\n"
}

@Test func rockstarTimeoutIsSeparateFromExitsAndLaterWindow() throws {
    let f = try Fixture()
    let file = f.folder.appending(path: "RDR2.exe")
    try f.write(file, "fixture")
    f.settings.custom = [Entry(title: "Private Game", executable: file.path, bottle: "Play")]
    let game = try #require(f.scan().games.first { $0.exe == "RDR2.exe" })
    let documents = f.base.appending(path: "Documents")
    let user = f.bottle.appending(path: "drive_c/users/Example")
    try f.fm.createDirectory(at: user, withIntermediateDirectories: true)
    try f.fm.createSymbolicLink(at: user.appending(path: "Documents"), withDestinationURL: documents)
    let log = documents.appending(path: "Rockstar Games/Launcher/launcher.log")
    let old = log.deletingLastPathComponent().appending(path: "launcher.01.log")
    let failed = attempt("11", timeout).replacingOccurrences(of: "\n", with: "\r\n")
    try f.write(old, failed)
    func rows() -> [RockstarLaunch] { RockstarHistory.recent(for: game, home: f.base) }
    func doctor() -> [Finding] {
        CompatibilityDoctor(
            game: game, checks: [], live: nil, overrides: OverrideEvidence(), steam: nil,
            gameLink: nil, backupLink: nil, launches: rows()
        ).findings(changes: []).filter { $0.title.contains("Rockstar") }
    }
    #expect(rows().map(\.outcome) == [.timeout])
    #expect(doctor().first?.priority == .attention)
    try f.write(log, failed + attempt("12", detected))
    #expect(rows().map(\.outcome) == [.window, .timeout])
    #expect(doctor().first?.priority == .information)
    let review = AdvancedDiagnostics(game: game, scan: CrashScan(), history: [], tests: [], launches: rows())
    #expect(review.exitCount == 0 && review.matches == 0 && review.builds.isEmpty)
    #expect(review.launches.count == 2)
    for secret in ["Private", "private-token", "RDR2.exe", "2026-01-10", f.base.path, target] {
        #expect(!review.summary.contains(secret))
        #expect(!String(describing: doctor()).contains(secret))
    }
    try f.fm.removeItem(at: old)
    try f.fm.moveItem(at: log, to: f.base.appending(path: "untrusted"))
    try f.fm.createSymbolicLink(at: log, withDestinationURL: f.base.appending(path: "untrusted"))
    #expect(rows().isEmpty)
    #expect(RockstarHistory.recent(for: game, home: f.folder).isEmpty)
}

@Test func rockstarRequiresGamePathAndSameLaunchThread() {
    func outcomes(_ log: String) -> [RockstarLaunch.Outcome] {
        RockstarHistory.parse(log, title: "rdr2", path: target).map(\.outcome)
    }
    let log = attempt("09", timeout)
    #expect(outcomes(log.replacingOccurrences(of: target, with: target.uppercased())) == [.timeout])
    #expect(outcomes(log.replacingOccurrences(of: "rdr2", with: "gta4")).isEmpty)
    #expect(outcomes(log.replacingOccurrences(of: "D:", with: "E:")).isEmpty)
    #expect(outcomes(log.replacingOccurrences(of: "2026-01", with: "2026-15")).isEmpty)
    #expect(outcomes(attempt("10", "Game exited with code 0x1")) == [.unknown])
    #expect(outcomes(attempt("10", "Command Line: " + timeout)) == [.unknown])
    #expect(
        outcomes(log.replacingOccurrences(of: "[WARNING] [ 1000]", with: "[WARNING] [ 1001]")) == [.unknown])
    #expect(
        outcomes(
            log.replacingOccurrences(of: "Phase Three: Find Game Window", with: "Begin game launch: gta4"))
            == [.unknown])
    #expect(outcomes(log.replacingOccurrences(of: "Launch Path:", with: "Command Line:")).isEmpty)
}
