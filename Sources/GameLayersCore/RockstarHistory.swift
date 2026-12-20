import Foundation

/// Window detection and game exits are independent. Keep only structured, local evidence.
package struct RockstarLaunch: Identifiable, Sendable {
    package enum Outcome: Sendable {
        case timeout, window, unknown
    }
    package let id: Date
    package var date: Date
    package var outcome: Outcome = .unknown
}

enum RockstarHistory {
    static func recent(for game: Game, home: URL = Settings.home) -> [RockstarLaunch] {
        let title: String
        switch game.exe.lowercased() {
        case "rdr2.exe": title = "rdr2"
        case "gtaiv.exe": title = "gta4"
        case "gta5.exe": title = "gta5"
        default: return []
        }
        let root = game.bottle.root
        guard game.application == nil, game.present, let exe = game.executable, exe.file,
            let path = FPSReview.windowsPath(exe, bottle: root),
            let documents = try? DisplayTarget.profileFolders(
                root: root.canonical, home: home, inDocuments: true)
        else { return [] }
        let folders = Set(documents.map { $0.appending(path: "Rockstar Games/Launcher") }.filter(\.directory))
        guard folders.count == 1, let folder = folders.first, folder.path == folder.canonical.path else {
            return []
        }
        var rows = [Date: RockstarLaunch]()
        // A rotation can appear twice if the launcher is still running.
        for index in 0...9 {
            if Task.isCancelled { return [] }
            let name = index == 0 ? "launcher.log" : "launcher.0\(index).log"
            let file = VerifiedSettingsFile(file: folder.appending(path: name), limit: 2 << 20)
            guard let bytes = try? file.read(), !bytes.contains(0),
                let log = String(data: bytes, encoding: .utf8)
            else { continue }
            for row in parse(log, title: title, path: path) where rows[row.id] == nil {
                rows[row.id] = row
            }
        }
        return Array(rows.values.sorted { $0.id > $1.id }.prefix(5))
    }

    static func parse(_ log: String, title: String, path: String) -> [RockstarLaunch] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        var rows = [RockstarLaunch]()
        var started: Date?
        var thread: Substring?
        var waiting = false
        for line in log.split(whereSeparator: \.isNewline) where line.contains("[gamelaunch]") {
            guard line.utf8.count <= 4096,
                let match = line.wholeMatch(
                    of:
                        /^\[([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3})\] \[(?:DISPLAY|WARNING)\] \[ *([0-9]+|Main) *\] \[gamelaunch\] +(.+)$/
                )
            else { continue }
            let (_, stamp, source, message) = match.output
            if message.hasPrefix("Begin game launch:") {
                started =
                    message.lowercased() == "begin game launch: " + title
                    ? format.date(from: String(stamp)) : nil
                thread = nil
                waiting = false
                continue
            }
            guard let start = started else { continue }
            if message.hasPrefix("Launch Path:") {
                guard thread == nil, source != "Main",
                    message.dropFirst("Launch Path:".count).trimmingCharacters(in: .whitespaces)
                        .caseInsensitiveCompare(path) == .orderedSame
                else {
                    started = nil
                    continue
                }
                thread = source
                rows.append(RockstarLaunch(id: start, date: start))
                continue
            }
            guard thread == source else { continue }
            if message == "Game launch thread: ended" || message == "Phase Five: Game End" {
                started = nil
            } else if message == "Phase Three: Find Game Window" {
                waiting = true
            } else if waiting {
                // Phase Four also appears immediately after a timeout. Only an explicit
                // window record counts. Never retain the window title or command line.
                let outcome: RockstarLaunch.Outcome
                if message == "60 seconds elapsed and still no game window." {
                    outcome = .timeout
                } else if message.hasPrefix("Found game window:") {
                    outcome = .window
                } else {
                    continue
                }
                guard let date = format.date(from: String(stamp)), date >= start else { continue }
                rows[rows.count - 1] = RockstarLaunch(id: start, date: date, outcome: outcome)
                if outcome == .window { started = nil }
            }
        }
        return rows
    }
}
