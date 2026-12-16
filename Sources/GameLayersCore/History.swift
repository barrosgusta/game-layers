import Foundation

package struct Session: Identifiable, Sendable {
    package var id: String { time + code }
    package var time: String
    package var code: String
    package var detail: String
    package var clean: Bool { code == "0x00000000" }
}
struct History {
    let log: String
    let ea: String
    let settings: Settings
    init(steam: URL, bottle: Bottle, settings: Settings) {
        self.settings = settings
        log = steam.appending(path: "logs/gameprocess_log.txt").text(limit: 2 << 20)
        ea = bottle.root.appending(path: "drive_c/ProgramData/EA Desktop/Logs/EASteamLauncher.log").text(
            limit: 2 << 20)
    }
    func sessions(_ id: String, exe: String) -> [Session] {
        var rows = [Session]()
        var active = Set<String>()
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func append(_ when: String, _ raw: String) {
            guard let value = Int64(raw) else { return }
            let code = UInt32(truncatingIfNeeded: value)
            let detail = code == 0 ? "Clean exit" : code == 0xc000_0005 ? "Access violation" : "Nonzero exit"
            rows.append(Session(time: when, code: String(format: "0x%08X", code), detail: detail))
        }
        for row in log.split(whereSeparator: { $0.isNewline }) where row.contains("AppID " + id + " ") {
            let line = String(row)
            if let m = line.groups(#"adding PID (\d+) as a tracked process "+\s*([^"]+)""#).first {
                active.remove(m[0])
                if !line.contains(" --type=")
                    && m[1].lowercased().replacingOccurrences(of: "\\", with: "/").hasSuffix(
                        "/" + exe.lowercased())
                {
                    active.insert(m[0])
                }
            }
            if let m = line.groups(#"no longer tracking PID (\d+), exit code (-?\d+)"#).first,
                active.remove(m[0]) != nil
            {
                append(String(line.dropFirst().prefix(19)), m[1])
            }
        }
        if id == HotPursuit.id && exe.lowercased() == "nfs11remastered.exe" {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            func nearby(_ row: Session, _ when: Date, _ tolerance: TimeInterval) -> Bool {
                guard let time = date.date(from: row.time) else { return false }
                return abs(time.timeIntervalSince(when)) < tolerance
            }
            for row in ea.split(whereSeparator: { $0.isNewline })
            where row.contains(#""exe":"NFS11Remastered.exe""#) && row.contains("exit code=") {
                if let m = String(row).groups(#"\[([\d\-T:.]+Z)\].*?exit code=\[(\d+)\]"#).first,
                    let when = iso.date(from: m[0]) ?? ISO8601DateFormatter().date(from: m[0]),
                    !rows.contains(where: { nearby($0, when, 8) })
                {
                    append(date.string(from: when), m[1])
                }
            }
            rows = Array(rows.sorted { $0.time > $1.time }.prefix(5))
            var files = Settings.home.appending(path: "Library/Logs/NFS Hot Pursuit Remastered").children
                .filter { $0.lastPathComponent.hasPrefix("launch-") && $0.pathExtension == "log" }
            if let location = settings.diagnostics {
                files += URL(fileURLWithPath: location).children.filter {
                    $0.lastPathComponent.hasPrefix("HotPursuit-")
                }.map { $0.appending(path: "events.log") }
            }
            for file in files where file.file && !file.linked {
                guard
                    let when = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                        .contentModificationDate,
                    let index = rows.firstIndex(where: { $0.code == "0xC0000005" && nearby($0, when, 12) }),
                    let m = file.text().groups(
                        #"(?i)Unhandled page fault on (read|write) access to ([0-9a-f]+) at address ([0-9a-f]+)"#
                    ).first,
                    let addr = UInt64(m[1], radix: 16), let pc = UInt64(m[2], radix: 16)
                else { continue }
                rows[index].detail = m[0].capitalized + " " + String(format: "0x%llX at 0x%llX", addr, pc)
            }
        }
        return Array(rows.sorted { $0.time > $1.time }.prefix(5))
    }
}
