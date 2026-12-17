import Foundation

package struct Session: Sendable {
    package let time: String
    package let code: String
    package var detail: String
    package var sources: [String] = ["Steam"]
    package var seconds: Int?
    package var instruction: UInt64?
    package var clean: Bool { code == "0x00000000" }

    package static func pattern(in rows: [Session]) -> String? {
        let failed = rows.filter { !$0.clean }
        let common = Dictionary(grouping: failed, by: \.code)
        guard let count = common.values.map(\.count).max(), count > 1,
            let code = failed.first(where: { common[$0.code]?.count == count })?.code,
            let repeated = common[code]
        else { return nil }
        let addresses = Dictionary(grouping: repeated.compactMap(\.instruction), by: { $0 })
        let suffix: String
        if let pc = repeated.compactMap(\.instruction).first(where: { (addresses[$0]?.count ?? 0) > 1 }) {
            suffix = " · \(addresses[pc]?.count ?? 0) at " + String(format: "0x%llX", pc)
        } else {
            suffix = ""
        }
        let name = code == "0xC0000005" ? "access violations" : "exits with " + code
        return "\(repeated.count) \(name) in \(rows.count) recorded exits" + suffix
    }
}

struct History {
    struct Event {
        var date: Date
        var row: Session
    }
    let log: String
    let ea: String
    let settings: Settings
    init(steam: URL, bottle: Bottle, settings: Settings) {
        self.init(
            log: steam.appending(path: "logs/gameprocess_log.txt").text(limit: 2 << 20),
            ea: bottle.root.appending(path: "drive_c/ProgramData/EA Desktop/Logs/EASteamLauncher.log").text(
                limit: 2 << 20),
            settings: settings)
    }
    init(log: String, ea: String = "", settings: Settings = Settings()) {
        self.log = log
        self.ea = ea
        self.settings = settings
    }

    private static func exit(_ value: String) -> String? {
        guard let n = Int64(value), n >= Int32.min && n <= UInt32.max else { return nil }
        return String(format: "0x%08X", UInt32(truncatingIfNeeded: n))
    }

    func sessions(_ id: String, exe: String, folder: URL? = nil) -> [Session] {
        var events = [Event]()
        var active = [String: Date]()
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func event(_ when: Date, _ code: String, _ source: String, start: Date? = nil) -> Event {
            let duration = start.map { Int(when.timeIntervalSince($0)) }
            let detail =
                code == "0x00000000"
                ? "Clean exit" : code == "0xC0000005" ? "Access violation" : "Nonzero exit"
            return Event(
                date: when,
                row: Session(
                    time: date.string(from: when), code: code, detail: detail,
                    sources: [source], seconds: duration.flatMap { $0 >= 0 ? $0 : nil }))
        }
        for row in log.split(whereSeparator: \.isNewline) where row.contains("AppID " + id + " ") {
            let line = String(row)
            if let m = line.groups(#"adding PID (\d+) as a tracked process "+\s*([^"]+)""#).first {
                active.removeValue(forKey: m[0])
                if !line.contains(" --type=")
                    && m[1].lowercased().replacingOccurrences(of: "\\", with: "/").hasSuffix(
                        "/" + exe.lowercased())
                {
                    active[m[0]] = date.date(from: String(line.dropFirst().prefix(19)))
                }
            } else if let m = line.groups(#"no longer tracking PID (\d+), exit code (-?\d+)"#).first,
                let start = active.removeValue(forKey: m[0]), let code = Self.exit(m[1]),
                let when = date.date(from: String(line.dropFirst().prefix(19))), when >= start
            {
                events.append(event(when, code, "Steam", start: start))
            }
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let whole = ISO8601DateFormatter()
        for row in ea.split(whereSeparator: \.isNewline)
        where row.contains("exit code=") && row.contains(#""exe""#) {
            let text = String(row)
            guard let filename = text.groups(#""exe"\s*:\s*"([^"]+)""#).first?.first,
                filename.lowercased() == exe.lowercased(),
                let m = text.groups(#"\[([\d\-T:.]+Z)\].*?exit code=\[(-?\d+)\]"#).first,
                let code = Self.exit(m[1]), let when = iso.date(from: m[0]) ?? whole.date(from: m[0])
            else { continue }
            let neighbors = events.indices.filter { abs(events[$0].date.timeIntervalSince(when)) < 8 }
            let matches = neighbors.filter {
                events[$0].row.code == code && events[$0].row.sources == ["Steam"]
            }
            if matches.count == 1, let index = matches.first {
                events[index].row.sources.append("EA")
            } else if neighbors.isEmpty {
                events.append(event(when, code, "EA"))
            }
        }

        events = Array(events.sorted { $0.date > $1.date }.prefix(5))
        guard events.contains(where: { $0.row.code == "0xC0000005" }) else { return events.map(\.row) }
        var files = [URL]()
        if let folder {
            files = folder.children.filter {
                $0.lastPathComponent.lowercased().range(
                    of: #"^backtrace[0-9]*\.txt$"#, options: .regularExpression) != nil
            }
        }
        if id == HotPursuit.id && exe.lowercased() == "nfs11remastered.exe" {
            files += Settings.home.appending(path: "Library/Logs/NFS Hot Pursuit Remastered").children
                .filter { $0.lastPathComponent.hasPrefix("launch-") && $0.pathExtension == "log" }
            if let location = settings.diagnostics {
                files += URL(fileURLWithPath: location).children.filter {
                    $0.lastPathComponent.hasPrefix("HotPursuit-") && $0.directory
                }.map { $0.appending(path: "events.log") }
            }
        }
        Self.attachFaults(files, to: &events)
        return events.map(\.row)
    }

    static func attachFaults(_ files: [URL], to events: inout [Event]) {
        struct Fault: Hashable {
            let operation: String
            let address: UInt64
            let instruction: UInt64
        }
        var evidence = [Int: Set<Fault>]()
        let pattern =
            #"(?i)Unhandled (?:exception:\s*)?page fault on (read|write|execute) access to (?:0x)?([0-9a-f]+)(?: at address | in (?:wow64 )?(?:32|64)-bit code \()(?:0x)?([0-9a-f]+)\b"#
        for file in files where file.file && !file.linked {
            guard
                let when = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate
            else { continue }
            let near = events.indices.filter { abs(events[$0].date.timeIntervalSince(when)) < 12 }
            guard near.count == 1, let i = near.first, events[i].row.code == "0xC0000005" else { continue }
            for m in file.text().groups(pattern) {
                guard let addr = UInt64(m[1], radix: 16), let pc = UInt64(m[2], radix: 16) else { continue }
                evidence[i, default: []].insert(
                    Fault(operation: m[0].capitalized, address: addr, instruction: pc))
            }
        }
        for (index, matches) in evidence where matches.count == 1 {
            guard let match = matches.first else { continue }
            events[index].row.detail =
                match.operation + String(format: " 0x%llX at 0x%llX", match.address, match.instruction)
            events[index].row.instruction = match.instruction
            events[index].row.sources.append("Wine")
        }
    }
}
