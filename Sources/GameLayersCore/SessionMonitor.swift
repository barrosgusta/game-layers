import CryptoKit
import Foundation

extension Game {
    // Verify the manifest once, at the first matched sample. The library may have
    // been open through an update. Never fill earlier sessions from today's build.
    func observedBuild() -> String? {
        guard let app = DiagnosticReport.number(steamID), let number = DiagnosticReport.number(build),
            number != "0"
        else { return nil }
        guard let steamInstall, let executable, executable.path.hasPrefix(steamInstall.canonical.path + "/")
        else { return nil }
        let manifest = steamInstall.deletingLastPathComponent().deletingLastPathComponent().appending(
            path: "appmanifest_" + app + ".acf")
        guard let data = try? VerifiedSettingsFile(file: manifest, limit: 4 << 20).read(),
            let text = String(data: data, encoding: .utf8),
            text.groups(#"(?im)^[ \t]*"appid"[ \t]+"([^"]+)""#) == [[app]],
            text.groups(#"(?im)^[ \t]*"installdir"[ \t]+"([^"]+)""#) == [[steamInstall.lastPathComponent]],
            text.groups(#"(?im)^[ \t]*"buildid"[ \t]+"([^"]+)""#) == [[number]]
        else { return nil }
        return number
    }

    var historyKey: String {
        let key = id + "\u{0}" + (executable?.path ?? "")
        return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

package struct PlaySession: Codable, Identifiable, Equatable, Sendable {
    package let id: UUID
    package let start: Date
    package var end: Date
    package var layers: [Renderer] = []
    package var wine: String?
    package var metal: String?
    package var code: String?
    package var steamBuild: String?
    package var duration: Int { Int(min(31_536_000, max(0, end.timeIntervalSince(start)))) }

    mutating func observe(_ report: LiveReport, at date: Date) {
        end = max(end, date)
        layers = Array(Set(layers + report.layers)).sorted { $0.rawValue < $1.rawValue }
        if let value = DiagnosticReport.version(report.wine) { wine = value }
        if let value = DiagnosticReport.version(report.metal) { metal = value }
    }
}

// No process IDs, paths, game names or raw log data are serialized.
struct SessionBook: Codable, Equatable, Sendable {
    var version = 1
    var rows = [String: [PlaySession]]()

    mutating func record(_ row: PlaySession, for key: String) {
        rows[key] = [row] + (rows[key] ?? []).prefix(19)
    }

    // Log timestamps are local and rounded to whole seconds. Reject ambiguous rapid restarts.
    mutating func reconcile(_ games: [Game]) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        for game in games where !game.sessions.isEmpty {
            let key = game.historyKey
            guard var history = rows[key] else { continue }
            let events = game.sessions.compactMap { event -> (Date, String)? in
                guard let date = formatter.date(from: event.time),
                    let code = DiagnosticReport.exitCode(event.code)
                else { return nil }
                return (date, code)
            }
            func matches(_ date: Date, _ row: PlaySession) -> Bool {
                date >= row.start.addingTimeInterval(-1) && abs(date.timeIntervalSince(row.end)) <= 10
            }
            for index in history.indices where history[index].code == nil {
                let candidates = events.filter { matches($0.0, history[index]) }
                guard candidates.count == 1, let event = candidates.first,
                    history.filter({ matches(event.0, $0) }).count == 1
                else { continue }
                history[index].code = event.1
            }
            rows[key] = history
        }
    }
}

struct SessionFile {
    let url: URL
    func read() throws -> SessionBook {
        try require(!url.linked, "Unexpected history link.")
        guard url.exists else { return SessionBook() }
        try require(url.file, "Invalid history file.")
        let book = try JSONDecoder().decode(SessionBook.self, from: Data(contentsOf: url))
        try require(book.version == 1, "Unsupported session history format.")
        return book
    }

    func save(_ book: SessionBook, replacing previous: SessionBook) throws {
        guard book != previous else { return }
        let current = try read()
        try require(current == previous, "Session history changed. Reopen Game Layers.")
        let fm = FileManager.default
        try fm.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(book).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

struct Tracker {
    private(set) var active = [String: (pid: Int32, row: PlaySession)]()

    mutating func step(
        key: String, report: LiveReport, date: Date, build: @autoclosure () -> String?,
        into book: inout SessionBook
    ) {
        switch report.state {
        case .ambiguous, .unavailable:
            // Losing visibility is not evidence of a process exit.
            return
        case .matched(let pid):
            if let old = active[key], old.pid != pid {
                book.record(old.row, for: key)
                active[key] = nil
            }
            var row = active[key]?.row ?? PlaySession(id: UUID(), start: date, end: date, steamBuild: build())
            row.observe(report, at: date)
            active[key] = (pid, row)
        case .idle:
            if var ended = active.removeValue(forKey: key)?.row {
                if date.timeIntervalSince(ended.end) <= 15 { ended.end = max(date, ended.end) }
                book.record(ended, for: key)
            }
        }
    }

    mutating func keep(_ keys: Set<String>) { active = active.filter { keys.contains($0.key) } }
}

package struct MonitorState: Sendable, Equatable {
    package var reports = [String: LiveReport]()
    package var running = [String: PlaySession]()
    package var history = [String: [PlaySession]]()
    package init() {}
}

package actor SessionMonitor {
    private let file: SessionFile
    private var book: SessionBook?
    private var tracker = Tracker()
    private var reports = [String: LiveReport]()

    package init(url: URL = Settings.support.appending(path: "Sessions.json")) {
        file = SessionFile(url: url)
    }

    private func state(_ games: [Game]) -> MonitorState {
        var result = MonitorState()
        result.reports = reports
        for game in games {
            let key = game.historyKey
            result.history[game.id] = book?.rows[key]
            result.running[game.id] = tracker.active[key]?.row
        }
        return result
    }

    package func history(_ games: [Game], reconcile: Bool) throws -> MonitorState {
        let old = try book ?? file.read()
        var updated = old
        if reconcile { updated.reconcile(games) }
        try file.save(updated, replacing: old)
        book = updated
        return state(games)
    }

    package func clear() throws {
        let old = try book ?? file.read()
        let empty = SessionBook()
        try file.save(empty, replacing: old)
        book = empty
        stop()
    }

    package func stop() {
        tracker = Tracker()
        reports = [:]
    }

    // Share the process snapshot and each candidate's mapped file list across the entire library.
    static func sample(
        _ games: [Game], entries: [ProcessEntry],
        paths: (Int32) -> Set<String>? = LiveRenderer.paths
    ) -> [String: LiveReport] {
        let shared = Dictionary(grouping: games.compactMap(\.executable), by: { $0 })
        var files = [Int32: Set<String>?]()
        var result = [String: LiveReport]()
        for game in games {
            guard let exe = game.executable, game.present else {
                result[game.id] = LiveReport(state: .unavailable)
                continue
            }
            var report = LiveRenderer.inspect(
                executable: exe, processes: entries, application: game.application != nil
            ) { pid in
                if let known = files[pid] { return known }
                let mapped = paths(pid)
                files[pid] = .some(mapped)
                return mapped
            }
            if case .matched = report.state, (shared[exe]?.count ?? 0) > 1 {
                report = LiveReport(state: .ambiguous)
            }
            result[game.id] = report
        }
        return result
    }

    package func poll(_ games: [Game]) throws -> MonitorState {
        let samples = Self.sample(games, entries: try Processes.list())
        try Task.checkCancellation()
        return try apply(samples, to: games, at: Date())
    }

    func apply(_ samples: [String: LiveReport], to games: [Game], at date: Date) throws -> MonitorState {
        let old = try book ?? file.read()
        var updated = old
        var next = tracker
        next.keep(Set(games.map(\.historyKey)))
        for game in games {
            if let report = samples[game.id] {
                next.step(
                    key: game.historyKey, report: report, date: date, build: game.observedBuild(),
                    into: &updated)
            }
        }
        try file.save(updated, replacing: old)
        book = updated
        reports = samples
        tracker = next
        return state(games)
    }
}
