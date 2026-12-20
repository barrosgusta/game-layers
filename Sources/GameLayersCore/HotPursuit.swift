import Foundation

package enum LauncherState: String, Sendable {
    case original = "Game-specific fix"
    case shared = "Shared Stage-In fix"
    package var other: Self { self == .original ? .shared : .original }
}

// Optional integration for users with both managed launchers already installed.
// No arbitrary command templates, scripts, game files or patched runtimes are distributed.
enum HotPursuit {
    static let id = "1328660"
    #if LOCAL_STAGEIN
        static let support = Settings.home.appending(path: "Library/Application Support/CrossOver")
        static let legacy = support.appending(path: "Launchers/NFSHPR-launch.py")
        static let adapter = support.appending(path: "Runtimes/D3DMetal-StageIn-b4/stagein.py")
        static func option(_ state: LauncherState) -> String {
            let prefix = #""C:\windows\system32\cxnative.exe" "Z:\usr\bin\python3" "#
            switch state {
            case .original:
                return prefix
                    + #""Y:\Library\Application Support\CrossOver\Launchers\NFSHPR-launch.py" --steam %command%"#
            case .shared:
                return prefix + #""Z:"# + adapter.path.replacingOccurrences(of: "/", with: "\\")
                    + #"" run "--bottle=Steam" "--target=NFS11Remastered.exe" --ea-hpr -- %command%"#
            }
        }
        static func encoded(_ state: LauncherState) -> String {
            option(state).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
                of: "\"", with: "\\\"")
        }
        static func parse(_ text: String) -> LauncherState? {
            let groups = text.groups(#"(?ms)^([ \t]*)"1328660"\s*\{(.*?)^\1\}"#)
            let active = groups.filter { $0[1].lowercased().contains("\"launchoptions\"") }
            guard active.count == 1 else { return nil }
            let options = active[0][1].groups(#"(?im)^[ \t]*"LaunchOptions"[ \t]+"([^\r\n]+)"[ \t]*\r?$"#)
            guard options.count == 1, let value = options.first?.first, !value.isEmpty,
                text.components(separatedBy: value).count == 2
            else { return nil }
            return [LauncherState.original, .shared].first { encoded($0) == value }
        }
        static func config(_ steam: URL) throws -> (URL, Data, LauncherState) {
            var result = [(URL, Data, LauncherState)]()
            for user in steam.appending(path: "userdata").children {
                let file = user.appending(path: "config/localconfig.vdf")
                guard file.file, !file.linked, file.canonical.path == file.path else { continue }
                let data = try Data(contentsOf: file)
                guard let text = String(data: data, encoding: .utf8), text.contains(#""1328660""#) else {
                    continue
                }
                if let mode = parse(text) { result.append((file, data, mode)) }
            }
            try require(result.count == 1, "Missing, custom or ambiguous Steam launch option.")
            return result[0]
        }
        static func inspect(_ game: inout Game, settings: Settings) {
            guard settings.launcherPins?.count == 2, game.bottle.name == "Steam",
                game.bottle.root.deletingLastPathComponent().canonical.path
                    == Settings.standardBottles.canonical.path,
                game.exe.lowercased() == "nfs11remastered.exe", let steam = game.steam
            else { return }
            game.launcher = try? config(steam).2
            let logs = Settings.home.appending(path: "Library/Logs/D3DMetal-StageIn")
            for file in logs.children.sorted(by: { $0.lastPathComponent > $1.lastPathComponent })
            where file.pathExtension == "log" && !file.linked {
                let text = file.text()
                guard text.lowercased().hasPrefix("[stagein] requested nfs11remastered.exe\n") else {
                    continue
                }
                game.shaderLog = file
                let variants = Set(text.groups(#"\[stagein\] supplied (full|compact|padded) "#).map { $0[0] })
                game.shaderEvent =
                    variants.isEmpty
                    ? "No replacement recorded"
                    : "Replaced " + variants.sorted().joined(separator: ", ") + " layout"
                break
            }
        }
        static func verify(_ game: Game, settings: Settings) throws {
            guard let pins = settings.launcherPins, pins.count == 2, game.launcher != nil, game.steamID == id,
                game.build == "10351285", game.present, game.bottle.name == "Steam",
                game.bottle.root.deletingLastPathComponent().canonical.path
                    == Settings.standardBottles.canonical.path,
                game.exe.lowercased() == "nfs11remastered.exe"
            else { throw Problem("This build or launcher is not configured for switching.") }
            try require(
                game.bottle.root.appending(path: "dosdevices/y:").canonical.path
                    == Settings.home.canonical.path
                    && game.bottle.root.appending(path: "dosdevices/z:").canonical.path == "/",
                "Unexpected drive mappings.")
            for (index, script) in [legacy, adapter].enumerated() {
                guard script.file, script.canonical.path == script.path, try script.digest() == pins[index]
                else { throw Problem("Launcher changed. Verify both managed helpers before switching.") }
                let p = Process()
                p.environment = try LaunchEnvironment().process()
                let pipe = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                p.arguments =
                    ["-I", "-B", script.path]
                    + (index == 0 ? ["--check"] : ["doctor", "--bottle", "Steam", "--ea-hpr"])
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                try p.run()
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                try require(
                    p.terminationStatus == 0 && !output.isEmpty,
                    "The installed launcher failed its runtime check.")
            }
        }
        static func change(
            _ game: Game, to desired: LauncherState, settings: Settings, guardIdle: () throws -> Void
        ) throws {
            try guardIdle()
            try verify(game, settings: settings)
            guard let steam = game.steam else { throw Problem("Steam unavailable.") }
            let (file, data, mode) = try config(steam)
            try require(
                mode == desired.other && game.launcher == mode,
                "The launch option changed. Refresh and try again.")
            guard let range = data.range(of: Data(encoded(mode).utf8)) else {
                throw Problem("Launch option not found.")
            }
            var updated = data
            updated.replaceSubrange(range, with: Data(encoded(desired).utf8))
            try require(parse(String(decoding: updated, as: UTF8.self)) == desired, "Ambiguous Steam option.")
            let store = CacheStore(root: settings.backupRoot)
            let folder = try store.prepare(game).appending(path: "Launchers")
            try require(!folder.linked, "Unexpected backup location.")
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let backup = folder.appending(path: UUID().uuidString + ".json")
            let record = try JSONEncoder().encode([
                "previous": mode.rawValue, "launchOption": encoded(mode), "hash": try file.digest(),
            ])
            try record.write(to: backup, options: .withoutOverwriting)
            guard try Data(contentsOf: backup) == record else { throw Problem("Backup verification failed.") }
            try guardIdle()
            guard !file.linked, try Data(contentsOf: file) == data else {
                throw Problem("Steam settings changed. Refresh and try again.")
            }
            try updated.write(to: file, options: .atomic)
            do {
                guard try Data(contentsOf: file) == updated, try config(steam).2 == desired else {
                    throw Problem("Steam verification failed.")
                }
            } catch {
                if try Data(contentsOf: file) == updated { try data.write(to: file, options: .atomic) }
                throw error
            }
        }
    #else
        static func inspect(_ game: inout Game, settings: Settings) {}
        static func verify(_ game: Game, settings: Settings) throws {
            throw Problem("This build has read-only Steam integration.")
        }
        static func change(
            _ game: Game, to desired: LauncherState, settings: Settings, guardIdle: () throws -> Void
        ) throws {
            throw Problem("This build has read-only Steam integration.")
        }
    #endif
}
