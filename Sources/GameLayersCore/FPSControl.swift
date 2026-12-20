import Foundation

enum FPSChange {
    case keep
    case set(FPSProfile?)
}

/// A preference for a specific game installation, runtime and launch path. No shell commands or paths.
package struct FPSProfile: Codable, Equatable, Sendable {
    package static let presets = [30, 40, 45, 60, 90, 120]
    package static let range = 10...360
    package let limit: Int
    package let layer: Renderer
    package let route: String
    package let lowLatency: Bool

    package static func parse(_ text: String) -> Int? {
        guard (2...3).contains(text.utf8.count), text.first != "0",
            text.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(text), range.contains(n)
        else { return nil }
        return n
    }
    var valid: Bool {
        Self.range.contains(limit) && [.d3dMetal, .dxmt, .dxvk, .d9mt].contains(layer)
            && (!lowLatency || layer == .dxvk || layer == .d9mt)
            && route.utf8.count == 64
            && route.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    package var setting: String? {
        guard valid else { return nil }
        switch layer {
        case .d3dMetal: return "D3DM_MAX_FPS=\(limit)"
        case .dxmt: return "DXMT_CONFIG=d3d11.preferredMaxFrameRate=\(limit)"
        case .dxvk, .d9mt:
            let cap = "DXVK_FRAME_RATE=\(limit)"
            guard lowLatency else { return cap }
            let api = layer == .d9mt ? "d3d9" : "dxgi"
            return cap + " DXVK_CONFIG=\(api).maxFrameLatency=1"
        default: return nil
        }
    }
}

package struct FPSRoute: Sendable, Equatable, Identifiable {
    package let id: String
    package let name: String
    package let layer: Renderer
    package let supportsLatency: Bool
    package let applicationPath: String
    let wine: URL
    package let target: String
    let steamID: String?

    package func profile(_ limit: Int, lowLatency: Bool = false) -> FPSProfile {
        FPSProfile(limit: limit, layer: layer, route: id, lowLatency: lowLatency && supportsLatency)
    }

    func arguments(for profile: FPSProfile, bottle: URL) throws -> [String] {
        guard self.profile(profile.limit, lowLatency: profile.lowLatency) == profile,
            let variable = profile.setting,
            let slash = target.lastIndex(of: "\\")
        else { throw Problem("Review this limit and the selected CrossOver app.") }
        var folder = String(target[..<slash])
        if folder.hasSuffix(":") { folder += "\\" }
        var args = [
            "--bottle", bottle.path, "--no-update", "--no-gui", "--no-wait",
            "--env", variable, "--workdir", folder, "--cx-app", target,
        ]
        if let steamID {
            try require(
                DiagnosticReport.number(steamID) != nil && steamID.first != "0", "Invalid Steam game.")
            args += ["-applaunch", steamID]
        }
        return args
    }
}

package struct FPSReview: Sendable, Equatable {
    package var routes: [FPSRoute] = []
    package var warnings: [String] = []
    package var blocker: FPSBlocker?
    package private(set) var quitTargets = [FPSQuitTarget]()
    package private(set) var anotherGameRunning = false
    private var gameNames = Set<String>()
    private var clientPIDs = Set<Int32>()

    private func candidates(_ entries: [ProcessEntry]) -> Set<Int32> {
        guard let blocker else { return [] }
        let clients = blocker.clients
        return Set(
            entries.filter { entry in
                entry.uid == getuid() && clients.contains { $0.filename == entry.name }
            }.map(\.pid))
    }

    mutating func identifyClients(for game: Game, games: [Game], entries: [ProcessEntry]) {
        guard let blocker, !blocker.clients.isEmpty, !routes.isEmpty else { return }
        gameNames = Set(
            games.filter {
                $0.bottle.root == game.bottle.root && $0.executable != nil
            }.map { $0.exe.lowercased() })
        clientPIDs = candidates(entries)
        anotherGameRunning = !gameNames.isDisjoint(with: entries.map(\.name))
        guard !anotherGameRunning else { return }
        quitTargets = FPSQuitTarget.resolve(game: game, blocker: blocker, entries: entries)
    }

    func needsRefresh(game: Game, entries: [ProcessEntry]) -> Bool {
        let names = Set(entries.map(\.name))
        let current = FPSBlocker.running(exe: game.exe, steam: game.steamID != nil, processes: names)
        if current != blocker { return true }
        guard let current, !current.clients.isEmpty else { return false }
        let running = !gameNames.isDisjoint(with: names)
        return candidates(entries) != clientPIDs || running != anotherGameRunning
            || quitTargets.contains(where: { !$0.isCurrent })
    }

    package var blocked: String? { blocker.map { $0.title + ". " + $0.guidance } }
    package var unavailable: String?

    static func containsControl(_ text: String) -> Bool {
        let value = text.lowercased()
        return [
            "d3dm_max_fps", "dxvk_frame_rate", "dxmt_config", "dxvk_config", "maxframerate",
            "gametime.maxvariablefps", "fps_max", "framelimit", "fpslimit", "fps_limit", "fps-limit",
            "framepacer",
        ].contains(where: value.contains)
    }

    static func windowsPath(_ file: URL, bottle: URL) -> String? {
        let path = file.canonical.path
        let drives = bottle.appending(path: "dosdevices")
        let letters =
            ["c"]
            + drives.children.compactMap { entry -> String? in
                let name = entry.lastPathComponent
                guard name.utf8.count == 2, name.hasSuffix(":"), let first = name.utf8.first,
                    (97...122).contains(first), name != "c:"
                else { return nil }
                return String(name.prefix(1))
            }.sorted()
        for letter in letters {
            let base = drives.appending(path: letter + ":").canonical
            guard base.directory else { continue }
            let prefix = base.path == "/" ? "/" : base.path + "/"
            guard path.hasPrefix(prefix) else { continue }
            let tail = String(path.dropFirst(prefix.count))
            guard !tail.isEmpty,
                tail.rangeOfCharacter(
                    from: CharacterSet(charactersIn: "\\:\"*?<>|").union(.controlCharacters)) == nil
            else { return nil }
            return letter.uppercased() + ":\\" + tail.replacingOccurrences(of: "/", with: "\\")
        }
        return nil
    }

    private static func stamp(_ file: URL) -> String {
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
            let size = values.fileSize, let date = values.contentModificationDate
        else { return "" }
        return String(size) + "-" + String(date.timeIntervalSince1970)
    }

    private static func target(_ game: Game) -> URL? {
        guard game.present, let exe = game.executable, exe.file, exe.pathExtension.lowercased() == "exe",
            exe.canonical.path == exe.path, !exe.linked, game.steamID != "4874400",
            !["framepacer.exe", "steam.exe"].contains(exe.lastPathComponent.lowercased()),
            game.bottle.root.appending(path: "cxbottle.conf").file
        else { return nil }
        guard let id = game.steamID else { return exe }
        guard DiagnosticReport.number(id) != nil, id.first != "0", let steam = game.steam else { return nil }
        let client = steam.appending(path: "steam.exe")
        let canonical = client.canonical
        let drive = game.bottle.root.canonical.appending(path: "drive_c")
        guard
            ["Steam", "Program Files/Steam", "Program Files (x86)/Steam"].contains(where: {
                drive.appending(path: $0 + "/steam.exe").path == canonical.path
            })
        else { return nil }
        guard client.file, !client.linked else { return nil }
        return canonical
    }

    private static func supports(_ file: URL, marker: String, root: URL) -> Bool {
        guard file.canonical.path.hasPrefix(root.path + "/"),
            let bytes = RuntimeCatalog.read(file, limit: 128 << 20)
        else { return false }
        return bytes.range(of: Data(marker.utf8)) != nil
    }

    static func inspect(_ game: Game, applications: [URL], processes: Set<String>) -> Self {
        var result = Self()
        guard let target = target(game), let exe = game.executable,
            let path = windowsPath(target, bottle: game.bottle.root)
        else {
            result.unavailable =
                "Connect the installation and check the bottle, executable and drive mappings. Utilities are excluded."
            return result
        }
        let bottle = game.bottle.root
        let configuration = bottle.appending(path: "cxbottle.conf")
        guard let data = RuntimeCatalog.read(configuration, limit: 1 << 20),
            let config = String(data: data, encoding: .utf8)
        else {
            result.unavailable = "The bottle configuration could not be verified."
            return result
        }
        let steam = game.steam.flatMap { url in game.steamID.map { SteamEvidence.read(url, app: $0) } }
        result.blocker =
            game.running
            ? .game
            : FPSBlocker.running(
                exe: game.exe, steam: game.steamID != nil, processes: processes)
        if steam?.incomplete == true || (steam?.profiles ?? 0) > 1 {
            result.warnings.append(
                "Check which Steam account is active and review its launch options.")
        }
        if (steam?.configured ?? 0) > 0 {
            result.warnings.append(
                "Custom Steam options are preserved. A launcher may replace or ignore this request.")
        }
        let files = ["dxvk.conf", "dxmt.conf", "user.cfg", "d3d9.cfg", "commandline.txt"]
        if files.contains(where: { name in
            game.folder.appending(path: name).text().split(whereSeparator: \.isNewline).contains { line in
                let value = line.trimmingCharacters(in: .whitespaces)
                return !value.hasPrefix("#") && !value.hasPrefix("//") && !value.hasPrefix(";")
                    && containsControl(value)
            }
        }) {
            result.warnings.append(
                "A local configuration also mentions a frame limit. Review it before combining controls.")
        }
        if game.folder.appending(path: "plugins/GTAIV.EFLC.FusionFix.ini").file {
            result.warnings.append(
                "FusionFix may already limit gameplay, cutscenes or loading. Check its in-game preset first.")
        }
        if game.display.contains("VSync on") {
            result.warnings.append("VSync is on and can affect frame timing.")
        }
        let bottleLimit = config.split(whereSeparator: \.isNewline).contains { line in
            let value = line.trimmingCharacters(in: .whitespaces)
            return !value.hasPrefix("#") && !value.hasPrefix(";") && containsControl(value)
        }
        if bottleLimit {
            result.blocker = steam?.limiter == true ? .bothSettings : .bottle
        } else if steam?.limiter == true {
            result.blocker = .steamOptions
        }
        let layers: [Renderer]
        switch game.renderer {
        case .d3dMetal, .dxmt, .dxvk, .d9mt: layers = [game.renderer]
        case .auto, .other:
            layers = [.d3dMetal, .dxmt, .dxvk]
            result.warnings.append(
                "Check the game’s graphics layer. Choosing a limiter here leaves the renderer unchanged.")
        default: layers = []
        }
        let installation = [
            game.id, bottle.canonical.path, exe.path, game.build, game.renderer.rawValue, game.steamID ?? "",
            path, stamp(exe), stamp(target), fingerprint([config]), steam?.digest ?? "",
        ]
        for candidate in applications.sorted(by: { $0.path < $1.path })
        where candidate.pathExtension == "app" && !candidate.linked {
            let app = candidate.canonical
            let root = app.appending(path: "Contents/SharedSupport/CrossOver")
            let wine = root.appending(path: "bin/wine")
            let info = app.appending(path: "Contents/Info.plist")
            guard root.canonical.path == root.path,
                info.canonical.path == info.path, wine.canonical.path.hasPrefix(root.path + "/"), wine.file,
                FileManager.default.isExecutableFile(atPath: wine.path),
                let plist = RuntimeCatalog.propertyList(info),
                plist["CFBundleIdentifier"] as? String == "com.codeweavers.CrossOver",
                let tool = try? wine.digest(), let metadata = try? info.digest()
            else { continue }
            for layer in layers {
                let library: URL
                var latency = false
                switch layer {
                case .d3dMetal:
                    library = root.appending(path: RuntimePart.metal.path)
                    guard supports(library, marker: "D3DM_MAX_FPS", root: root) else { continue }
                case .dxmt:
                    library = root.appending(path: RuntimePart.dxmt.path)
                    guard supports(library, marker: "d3d11.preferredMaxFrameRate", root: root) else {
                        continue
                    }
                case .dxvk:
                    library = root.appending(path: RuntimePart.dxvk.path)
                    guard supports(library, marker: "DXVK_FRAME_RATE", root: root) else { continue }
                    latency =
                        supports(library, marker: "DXVK_CONFIG\0", root: root)
                        && supports(library, marker: "dxgi.maxFrameLatency", root: root)
                case .d9mt:
                    library = game.folder.appending(path: "d3d9.dll")
                    guard RuntimeCatalog.isD9MT(library),
                        supports(library, marker: "DXVK_FRAME_RATE", root: game.folder)
                    else { continue }
                    latency =
                        supports(library, marker: "DXVK_CONFIG\0", root: game.folder)
                        && supports(library, marker: "d3d9.maxFrameLatency", root: game.folder)
                default: continue
                }
                guard let digest = try? library.digest() else { continue }
                let id = fingerprint(installation + [app.path, tool, metadata, layer.rawValue, digest])
                result.routes.append(
                    FPSRoute(
                        id: id, name: app.lastPathComponent, layer: layer, supportsLatency: latency,
                        applicationPath: app.path, wine: wine, target: path, steamID: game.steamID))
            }
        }
        if result.routes.isEmpty {
            result.unavailable = "No supported limiter detected for this game and CrossOver installation."
        }
        return result
    }
}

extension LibraryService {
    private func review(_ game: Game, checking games: [Game]? = nil) throws -> FPSReview {
        var apps = runtimeLocations.applications.flatMap(\.children)
        if game.renderer == .d9mt && game.steamID == nil {
            apps += runtimeLocations.runtimes.children
        }
        let entries = try Processes.list()
        var result = FPSReview.inspect(game, applications: apps, processes: Set(entries.map(\.name)))
        if let games { result.identifyClients(for: game, games: games, entries: entries) }
        return result
    }

    private func currentFPSGame(_ selected: Game, _ inventory: Inventory) throws -> Game {
        let game = try fresh(selected, in: inventory)
        try game.requireCrossOver()
        try require(
            game.management == selected.management && !game.management.unreadable
                && selected.renderer == game.renderer,
            "The game changed. Refresh and review its FPS settings.")
        return game
    }

    package func fpsNeedsRefresh(_ game: Game, reviewed: FPSReview) throws -> Bool {
        reviewed.needsRefresh(game: game, entries: try Processes.list())
    }

    package func fpsReview(_ game: Game) throws -> FPSReview {
        let inventory = try scan()
        return try review(currentFPSGame(game, inventory), checking: inventory.games)
    }

    package func verifyQuit(_ target: FPSQuitTarget, for game: Game) throws {
        // Recheck after confirmation, including other games in the bottle, the mapped
        // executable and the process creation time. A replacement needs fresh consent.
        let current = try fpsReview(game)
        let latest = try Processes.list()
        try require(
            current.quitTargets.contains(target) && target.isCurrent
                && !current.needsRefresh(game: game, entries: latest),
            "The client or bottle changed. Check running games and try again.")
    }

    package func saveFPS(_ profile: FPSProfile?, for selected: Game) throws -> GameManagement {
        let game = try currentFPSGame(selected, scan())
        if let profile {
            let state = try review(game)
            try require(
                profile.valid
                    && state.routes.contains {
                        $0.profile(profile.limit, lowLatency: profile.lowLatency) == profile
                    },
                "The launch configuration changed. Review the FPS settings again.")
        }
        return try management.save(
            game.id, previous: game.management, favorite: game.management.favorite,
            shortcut: game.management.shortcut, banner: .keep, limit: .set(profile))
    }

    func fpsCommand(for selected: Game, reviewed: FPSReview) throws -> (wine: URL, arguments: [String]) {
        let inventory = try scan()
        let game = try currentFPSGame(selected, inventory)
        let state = try review(game)
        if let reason = state.blocked { throw Problem(reason) }
        guard state == reviewed, let profile = game.management.fps,
            let route = state.routes.first(where: { $0.id == profile.route })
        else { throw Problem("Launch settings changed. Review the limit and save it again.") }
        #if LOCAL_STAGEIN
            if game.steamID == HotPursuit.id && inventory.settings.launcherPins != nil {
                try HotPursuit.verify(game, settings: inventory.settings)
            }
        #endif
        return (route.wine, try route.arguments(for: profile, bottle: game.bottle.root))
    }

    /// Only invoked after the user reviews the target and confirms a single launch.
    package func launchLimited(_ game: Game, reviewed: FPSReview) throws {
        let command = try fpsCommand(for: game, reviewed: reviewed)
        let task = Process()
        task.executableURL = command.wine
        task.environment = try LaunchEnvironment().process()
        task.arguments = command.arguments
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        try require(
            task.terminationReason == .exit && task.terminationStatus == 0,
            "CrossOver couldn’t start this session. Check the bottle and launch path.")
    }
}
