import Foundation

package struct CrashGroup: Identifiable, Sendable {
    struct Key: Hashable {
        let exception: String
        let image: FaultImage
        let exact: Bool
    }
    package let id: Int
    package let exception: String
    package let module: String
    package let exact: Bool
    package let dates: [Date]
    package let builds: [String]
    package var count: Int { dates.count }
    static func grouped(_ incidents: [CrashIncident]) -> [Self] {
        let rows = Dictionary(grouping: incidents) {
            Key(exception: $0.exception, image: $0.image, exact: $0.exact)
        }
        return rows.sorted {
            if $0.key.exact != $1.key.exact { return $0.key.exact }
            if $0.value.count != $1.value.count { return $0.value.count > $1.value.count }
            if $0.value[0].date != $1.value[0].date { return $0.value[0].date > $1.value[0].date }
            return $0.value[0].identity < $1.value[0].identity
        }.enumerated().map { index, pair in
            let (key, items) = pair
            return Self(
                id: index, exception: key.exception, module: key.image.location, exact: key.exact,
                dates: items.map(\.date).sorted(by: >),
                builds: Set(items.map { $0.build ?? "Unknown" }).sorted())
        }
    }
}

package struct ExitGroup: Identifiable, Sendable {
    package let id: Int
    package let code: String
    package let module: String?
    package let count: Int
    package let last: String
    package let sources: [String]
    package var clean: Bool { code == "0x00000000" }
    package var description: String {
        clean ? "Clean exit" : code == "0xC0000005" ? "Access violation" : "Nonzero exit"
    }
    static func grouped(_ sessions: [Session]) -> [Self] {
        struct Key: Hashable {
            let code: String
            let image: FaultImage?
        }
        let rows = Dictionary(grouping: sessions.filter { DiagnosticReport.exitCode($0.code) != nil }) {
            Key(code: $0.code, image: $0.faultImage)
        }
        return rows.sorted {
            $0.value[0].time > $1.value[0].time
        }.enumerated().map { index, pair in
            let (key, items) = pair
            let sources = Set(items.flatMap(\.sources))
            return Self(
                id: index, code: key.code, module: key.image?.location, count: items.count,
                last: items[0].time,
                sources: ["Steam", "EA", "Wine"].filter { sources.contains($0) })
        }
    }
}

package enum BuildSource: String, CaseIterable, Sendable {
    case mac = "macOS"
    case steam = "Steam"
    case wine = "Wine"
    case metal = "D3DMetal"
    package var guidance: String {
        switch self {
        case .mac:
            return
                "Only path-matched reports with a macOS build are counted. Offsets can shift, so comparisons use exception and image."
        case .steam:
            return
                "Uses recorded game builds from monitored sessions and manual tests for this installation. Older sessions can lack a build."
        case .wine, .metal:
            return
                "Only monitored sessions with a recorded \(rawValue) version are counted. A mapped runtime does not prove which layer rendered frames."
        }
    }
}

package struct BuildSample: Identifiable, Sendable {
    package let id: String
    package var latest: Date
    package var reports = 0
    package var sessions = 0
    package var unknown = 0
    package var nonzero = 0
    package var tests = 0
    package var counts = [String: Int]()
    package var context: String {
        var values = [String]()
        if reports > 0 { values.append(reports == 1 ? "1 report" : "\(reports) reports") }
        if sessions > 0 { values.append("\(nonzero) nonzero / \(sessions-unknown) known exits") }
        if unknown > 0 { values.append("\(unknown) unknown exits") }
        if tests > 0 { values.append(tests == 1 ? "1 play test" : "\(tests) play tests") }
        return values.joined(separator: " · ")
    }
    package func differences(from earlier: Self) -> [BuildDifference] {
        Set(counts.keys).union(earlier.counts.keys).map { key in
            BuildDifference(id: key, before: earlier.counts[key] ?? 0, after: counts[key] ?? 0)
        }.sorted { $0.delta == $1.delta ? $0.id < $1.id : $0.delta > $1.delta }
    }
}

package struct BuildDifference: Identifiable, Sendable {
    package let id: String
    package let before: Int
    package let after: Int
    package var delta: Int { after - before }
    package var change: String {
        if before == 0 { return "Only in target" }
        if after == 0 { return "Only in baseline" }
        return delta == 0 ? "Unchanged" : String(format: "%+d", delta)
    }
}

package struct AdvancedDiagnostics: Sendable {
    package let crashes: [CrashGroup]
    package let exits: [ExitGroup]
    package let launches: [RockstarLaunch]
    package let builds: [BuildSource: [BuildSample]]
    package let notices: [String]
    package let unassigned: Int
    package let observations: Int
    package var matches: Int { crashes.filter(\.exact).reduce(0) { $0 + $1.count } }
    package var possible: Int { crashes.filter { !$0.exact }.reduce(0) { $0 + $1.count } }
    package var exitCount: Int { exits.reduce(0) { $0 + $1.count } }

    init(
        game: Game, scan: CrashScan, history: [PlaySession]?, tests: [PlayTest]?,
        launches: [RockstarLaunch] = []
    ) {
        self.launches = launches
        var messages = [String]()
        if scan.inaccessible {
            messages.append("A diagnostic folder was unavailable. Results may be incomplete.")
        }
        if scan.limited {
            messages.append("Report scan limit reached. Add specific reports to prioritize them.")
        }
        if scan.skipped > 0 {
            messages.append(
                "Skipped \(scan.skipped) unreadable, conflicting, oversized or unsupported files.")
        }
        if scan.duplicates > 0 { messages.append("Ignored \(scan.duplicates) duplicate reports.") }
        if history == nil { messages.append("Session history could not be read.") }
        if tests == nil { messages.append("The local compatibility profile could not be read.") }
        if !game.present { messages.append("Game offline. Matches use the last known executable path.") }
        crashes = CrashGroup.grouped(scan.incidents)
        exits = ExitGroup.grouped(game.sessions)
        var samples = [BuildSource: [String: BuildSample]]()
        func add(_ source: BuildSource, _ version: String, _ date: Date, update: (inout BuildSample) -> Void)
        {
            var sample = samples[source]?[version] ?? BuildSample(id: version, latest: date)
            sample.latest = max(date, sample.latest)
            update(&sample)
            samples[source, default: [:]][version] = sample
        }
        for item in scan.incidents where item.exact {
            guard let build = item.build else { continue }
            add(.mac, build, item.date) {
                $0.reports += 1
                $0.counts[item.exception + " · " + item.image.label, default: 0] += 1
            }
        }
        var missing = 0
        func note(_ session: PlaySession, _ sample: inout BuildSample) {
            sample.sessions += 1
            guard let code = DiagnosticReport.exitCode(session.code) else {
                sample.unknown += 1
                return
            }
            if code != "0x00000000" {
                sample.nonzero += 1
                sample.counts["Exit " + code, default: 0] += 1
            }
        }
        observations = history?.count ?? 0
        for session in history ?? [] {
            if let build = DiagnosticReport.number(session.steamBuild), build != "0", game.steamID != nil {
                add(.steam, build, session.start) { note(session, &$0) }
            } else {
                missing += 1
            }
            if let wine = DiagnosticReport.version(session.wine), wine != "Loaded" {
                add(.wine, wine, session.start) { note(session, &$0) }
            }
            if let metal = DiagnosticReport.version(session.metal), metal != "Loaded" {
                add(.metal, metal, session.start) { note(session, &$0) }
            }
        }
        unassigned = missing
        let location = fingerprint([game.bottle.root.path, game.executable?.path ?? ""])
        for test in tests ?? [] where game.steamID != nil && test.configuration.values[.location] == location
        {
            guard let build = DiagnosticReport.number(test.configuration.values[.build]), build != "0" else {
                continue
            }
            add(.steam, build, test.date) {
                $0.tests += 1
                if test.outcome == .failed { $0.counts["Test · Failed to launch", default: 0] += 1 }
                for issue in test.issues { $0.counts["Test · " + issue.rawValue, default: 0] += 1 }
            }
        }
        notices = messages
        builds = samples.mapValues {
            $0.values.sorted {
                $0.latest == $1.latest ? $0.id > $1.id : $0.latest > $1.latest
            }
        }
    }

    // Rebuild from validated fields. Never export file names, offsets, timestamps,
    // identifiers, symbols, manual test outcomes, notes or possible matches.
    package var summary: String {
        var lines = [
            "## Game Layers advanced diagnostics", "", "### macOS reports", "",
            "\(matches) path matches. Possible matches excluded.",
        ]
        var totals = [String: Int]()
        for group in crashes where group.exact {
            let image = group.module.components(separatedBy: " + ").first ?? "Unknown image"
            totals[group.exception + " · " + image, default: 0] += group.count
        }
        for key in totals.keys.sorted() { lines.append("- \(key) · \(totals[key] ?? 0)") }
        lines += ["", "### Recent launcher exits", ""]
        for row in exits {
            let image = row.module?.components(separatedBy: " + ").first.map { " · " + $0 } ?? ""
            lines.append("- \(row.code) · \(row.count)" + image)
        }
        if exits.isEmpty { lines.append("No recorded exits.") }
        for source in BuildSource.allCases {
            let samples = (builds[source] ?? []).filter { $0.sessions > 0 || $0.reports > 0 }
            if samples.isEmpty { continue }
            lines += ["", "### " + source.rawValue + " builds", ""]
            for sample in samples.prefix(10) {
                let text =
                    source == .mac
                    ? "\(sample.reports) reports"
                    : "\(sample.sessions) sessions, \(sample.nonzero) nonzero exits, \(sample.unknown) unknown exits"
                lines.append("- \(sample.id) · " + text)
            }
        }
        if !notices.isEmpty { lines += ["", "Some reports or history may be missing."] }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension LibraryService {
    package func advancedDiagnostics(_ selected: Game, additional: [URL] = []) throws -> AdvancedDiagnostics {
        try diagnostics(selected, root: CrashScan.standard, additional: additional)
    }
    func diagnostics(_ selected: Game, root: URL, additional: [URL] = []) throws -> AdvancedDiagnostics {
        let game = try fresh(selected, in: scan())
        guard let executable = game.executable else {
            throw Problem("Choose the game executable before inspecting crash reports.")
        }
        let reports = try CrashScan.read(executable: executable, root: root, additional: additional)
        let sessions = try? sessionFile.read()
        return AdvancedDiagnostics(
            game: game, scan: reports, history: sessions.map { $0.rows[game.historyKey] ?? [] },
            tests: try? profiles.load(game.id), launches: RockstarHistory.recent(for: game))
    }
}
