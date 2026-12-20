import Foundation

package struct Session: Sendable {
    package let time: String
    package let code: String
    package var detail: String
    package var sources: [String] = ["Steam"]
    package var seconds: Int?
    package var instruction: UInt64?
    var faultImage: FaultImage?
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
    private let steamRows: [String: [String]]
    private let eaRows: [String: [String]]
    let settings: Settings
    init(steam: URL, bottle: Bottle, settings: Settings) {
        self.init(
            log: Self.recentText(steam.appending(path: "logs/gameprocess_log.txt")),
            ea: Self.recentText(
                bottle.root.appending(path: "drive_c/ProgramData/EA Desktop/Logs/EASteamLauncher.log")),
            settings: settings)
    }

    static func recentText(_ url: URL, limit: Int = 2 << 20) -> String {
        guard limit > 0, url.file, let file = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? file.close() }
        do {
            let size = try file.seekToEnd()
            try file.seek(toOffset: size > UInt64(limit) ? size - UInt64(limit) : 0)
            return String(decoding: try file.read(upToCount: limit) ?? Data(), as: UTF8.self)
        } catch { return "" }
    }

    // Index each bounded log once per Steam installation. Preserve line order for PID reuse.
    init(log: String, ea: String = "", settings: Settings = Settings()) {
        var steamRows = [String: [String]]()
        for row in log.split(whereSeparator: \.isNewline) {
            guard let marker = row.range(of: "AppID ") else { continue }
            let tail = row[marker.upperBound...]
            guard let end = tail.firstIndex(of: " ") else { continue }
            let id = tail[..<end]
            guard !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else { continue }
            steamRows[String(id), default: []].append(String(row))
        }
        var eaRows = [String: [String]]()
        for row in ea.split(whereSeparator: \.isNewline) where row.contains("exit code=") {
            let line = String(row)
            guard let name = line.groups(#""exe"\s*:\s*"([^"]+)""#).first?.first else { continue }
            eaRows[name.lowercased(), default: []].append(line)
        }
        self.steamRows = steamRows
        self.eaRows = eaRows
        self.settings = settings
    }

    private static func exit(_ value: String) -> String? {
        guard let n = Int64(value), n >= Int32.min && n <= UInt32.max else { return nil }
        return String(format: "0x%08X", UInt32(truncatingIfNeeded: n))
    }

    func sessions(_ id: String, exe: String, folder: URL? = nil, includeLauncherLogs: Bool = true)
        -> [Session]
    {
        let steam = steamRows[id] ?? []
        let ea = eaRows[exe.lowercased()] ?? []
        guard !steam.isEmpty || !ea.isEmpty else { return [] }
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
        for line in steam {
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
        for text in ea {
            guard let m = text.groups(#"\[([\d\-T:.]+Z)\].*?exit code=\[(-?\d+)\]"#).first,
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
        if includeLauncherLogs && id == HotPursuit.id && exe.lowercased() == "nfs11remastered.exe" {
            files += Settings.home.appending(path: "Library/Logs/NFS Hot Pursuit Remastered").children
                .filter { $0.lastPathComponent.hasPrefix("launch-") && $0.pathExtension == "log" }
            if let location = settings.diagnostics {
                files += URL(fileURLWithPath: location).children.filter {
                    $0.lastPathComponent.hasPrefix("HotPursuit-") && $0.directory
                }.map { $0.appending(path: "events.log") }
            }
        }
        Self.attachFaults(files, to: &events, exe: exe)
        return events.map(\.row)
    }

    // Wine module ranges are half-open. Reject overlapping or mismatched
    // evidence and retain only a known module label and a relative offset.
    static func wineImage(_ text: String, pc: UInt64, exe: String) -> FaultImage? {
        let pattern =
            #"(?im)^[ \t]*(?:PE(?:-Wine)?|ELF(?:-Wine)?|Mach-O)[ \t]+(?:0x)?([0-9a-f]{1,16})[ \t]*-[ \t]*(?:0x)?([0-9a-f]{1,16})[ \t]+\S+[ \t]+([^\s]+)[ \t]*\r?$"#
        let images = text.groups(pattern).compactMap { row -> FaultImage? in
            guard let start = UInt64(row[0], radix: 16), let end = UInt64(row[1], radix: 16), start <= pc,
                pc < end
            else { return nil }
            return .identify(row[2], exe: exe, offset: pc - start)
        }
        return images.count == 1 ? images.first : nil
    }

    static func attachFaults(_ files: [URL], to events: inout [Event], exe: String = "") {
        struct Fault: Hashable {
            let operation: String
            let address: UInt64
            let instruction: UInt64
        }
        var evidence = [Int: Set<Fault>]()
        var images = [Int: Set<FaultImage>]()
        let pattern =
            #"(?i)Unhandled (?:exception:\s*)?page fault on (read|write|execute) access to (?:0x)?([0-9a-f]+)(?: at address | in (?:wow64 )?(?:32|64)-bit code \()(?:0x)?([0-9a-f]+)\b"#
        for file in files where file.file && !file.linked {
            guard
                let when = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate
            else { continue }
            let near = events.indices.filter { abs(events[$0].date.timeIntervalSince(when)) < 12 }
            guard near.count == 1, let i = near.first, events[i].row.code == "0xC0000005" else { continue }
            let text = file.text()
            let faults = text.groups(pattern)
            for m in faults {
                guard let addr = UInt64(m[1], radix: 16), let pc = UInt64(m[2], radix: 16) else { continue }
                if faults.count == 1, let image = wineImage(text, pc: pc, exe: exe) {
                    images[i, default: []].insert(image)
                }
                evidence[i, default: []].insert(
                    Fault(operation: m[0].capitalized, address: addr, instruction: pc))
            }
        }
        for (index, matches) in evidence where matches.count == 1 {
            guard let match = matches.first else { continue }
            events[index].row.detail =
                match.operation + String(format: " 0x%llX at 0x%llX", match.address, match.instruction)
            events[index].row.instruction = match.instruction
            if let found = images[index], found.count == 1 { events[index].row.faultImage = found.first }
            events[index].row.sources.append("Wine")
        }
    }
}
