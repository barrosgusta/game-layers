import Foundation

struct Discovery {
    let settings: Settings
    let processes: Set<String>
    let cacheRoot: URL
    var applicationRoots: [URL] = []
    var runningApplications: Set<String> = []
    static let defaultCache: URL = {
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_CACHE_DIR, &bytes, bytes.count)
        guard length > 1 && length <= bytes.count else { return URL(fileURLWithPath: "/dev/null") }
        return URL(
            fileURLWithPath: String(
                decoding: bytes.prefix(length - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        ).canonical.appending(path: "d3dm")
    }()
    // Only disambiguate installations with a separate launcher or multiple executables.
    static let hints = [
        "1328660": "NFS11Remastered.exe", "1222680": "NeedForSpeedHeat.exe",
        "1846380": "NeedForSpeedUnbound.exe",
        "284160": "Bin64/BeamNG.drive.x64.exe", "1174180": "RDR2.exe", "4164420": "mywintercar.exe",
        "12210": "GTAIV/GTAIV.exe", "4874400": "framepacer.exe",
    ]
    static func executable(in root: URL, appID: String) -> URL? {
        if let hint = hints[appID] { return root.appending(path: hint) }
        let executables = root.children.filter {
            $0.pathExtension.lowercased() == "exe" && $0.file && !$0.linked
                && !$0.lastPathComponent.lowercased().starts(with: "unins")
                && !["setup.exe", "crashreporter.exe", "uninstall.exe", "launcher.exe"].contains(
                    $0.lastPathComponent.lowercased())
        }
        return executables.count == 1 ? executables.first : nil
    }
    static func steamRoots(_ steam: URL, bottle: Bottle, offline: () -> Void) -> [URL] {
        let root = steam.appending(path: "steamapps").canonical
        var roots = [root]
        let config = root.appending(path: "libraryfolders.vdf").text(limit: 8 << 20)
        for group in config.groups(#"(?im)^\s*"path"\s+"([a-z]):([\\][^"]*)""#) {
            let parts = group[1].split(separator: "\\").map(String.init)
            guard parts.allSatisfy(\.component) else { continue }
            let drive = bottle.root.appending(path: "dosdevices/" + group[0].lowercased() + ":")
            guard drive.canonical.directory else {
                offline()
                continue
            }
            let location = parts.reduce(drive.canonical) { $0.appending(path: $1) }.appending(
                path: "steamapps"
            ).canonical
            if !roots.contains(where: { $0.path == location.path }) { roots.append(location) }
        }
        return roots
    }
    func scan() -> Inventory {
        var output = Inventory()
        output.settings = settings
        output.backupsOnline = CacheStore.available(settings.backupRoot)
        output.clientsRunning = Processes.busy(processes)
        let root = settings.bottleRoot
        if !root.directory { output.warnings.append("Choose your CrossOver Bottles folder in Settings.") }
        for child in root.children.sorted(by: {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }) {
            if child.appending(path: "cxbottle.conf").file {
                output.bottles.append(Bottle(root: child))
            } else if child.directory {
                // Preserve pre-0.14 Steam IDs and executable choices in the configured Bottles folder.
                let prefix = child.canonical
                if Bottle.validPrefix(prefix, legacy: true),
                    settings.winePrefixes?.contains(prefix.path) != true
                {
                    output.prefixes.append(Bottle(external: prefix, kind: .legacyWine))
                }
            }
        }
        var games = [Game]()
        for path in settings.winePrefixes ?? [] {
            let url = URL(fileURLWithPath: path)
            if Bottle.validPrefix(url) {
                output.prefixes.append(Bottle(external: url, kind: .wine))
            } else {
                output.sourceWarnings.append("Wine prefix unavailable · " + url.lastPathComponent)
            }
        }
        for bottle in output.environments {
            var seen = Set<String>()
            for relative in [
                "drive_c/Program Files (x86)/Steam", "drive_c/Program Files/Steam", "drive_c/Steam",
            ] {
                let steam = bottle.root.appending(path: relative)
                guard steam.appending(path: "steamapps").directory else { continue }
                let history = History(steam: steam, bottle: bottle, settings: settings)
                func markOffline() {
                    let warning =
                        "Steam library unavailable in " + bottle.name
                        + ". Check the mapped drive and refresh."
                    if bottle.isWine {
                        if !output.sourceWarnings.contains(warning) { output.sourceWarnings.append(warning) }
                    } else if !output.warnings.contains(warning) {
                        output.warnings.append(warning)
                    }
                }
                for folder in Self.steamRoots(steam, bottle: bottle, offline: markOffline) {
                    if !folder.directory {
                        markOffline()
                        continue
                    }
                    for manifest in folder.children
                    where manifest.lastPathComponent.hasPrefix("appmanifest_")
                        && manifest.pathExtension == "acf" && manifest.file && !manifest.linked
                    {
                        let data = manifest.text(limit: 4 << 20)
                        func field(_ key: String) -> String? {
                            data.groups("(?im)^\\s*\"" + key + "\"\\s+\"([^\"]+)\"").first?.first
                        }
                        guard let appID = field("appid"), appID.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                            manifest.lastPathComponent == "appmanifest_" + appID + ".acf",
                            appID != "228980", let dir = field("installdir"), dir.component,
                            let title = field("name"), !seen.contains(appID)
                        else { continue }
                        let path = folder.appending(path: "common").appending(path: dir)
                        let id =
                            bottle.linkedPrefix != nil
                            ? "wine/" + fingerprint([bottle.id]) + "/" + appID
                            : "steam/" + bottle.name + "/" + appID
                        let override = settings.custom.first {
                            $0.id == Self.overrideKey(id) && $0.winePrefix == bottle.linkedPrefix
                        }
                        let exe =
                            override.map { URL(fileURLWithPath: $0.executable) }
                            ?? Self.executable(in: path, appID: appID)
                        seen.insert(appID)
                        var game = make(
                            id, title.trimmingCharacters(in: .whitespaces), bottle, path, exe, steam, appID,
                            field("buildid") ?? "")
                        game.steamInstall = path
                        if let exe {
                            game.sessions = history.sessions(
                                appID, exe: exe.lastPathComponent, folder: game.folder,
                                includeLauncherLogs: !bottle.isWine)
                        }
                        if !bottle.isWine && appID == HotPursuit.id {
                            HotPursuit.inspect(&game, settings: settings)
                        }
                        games.append(game)
                    }
                }
            }
        }
        for entry in settings.custom where !entry.id.hasPrefix("override-") {
            let bottle: Bottle
            if let path = entry.winePrefix {
                bottle =
                    output.prefixes.first { $0.id == path }
                    ?? Bottle(external: URL(fileURLWithPath: path), kind: .wine)
            } else {
                bottle =
                    output.environments.first { $0.linkedPrefix == nil && $0.name == entry.bottle }
                    ?? Bottle(root: root.appending(path: entry.bottle))
            }
            let path = URL(fileURLWithPath: entry.executable)
            games.append(
                make(entry.id, entry.title, bottle, path.deletingLastPathComponent(), path, nil, nil, ""))
        }
        let shared = Dictionary(grouping: games.compactMap { $0.cache?.path.lowercased() }, by: { $0 })
        lazy var framework = CacheEnvironment.frameworkDigest()
        for i in games.indices {
            guard let cache = games[i].cache else { continue }
            if shared[cache.path.lowercased(), default: []].count > 1 {
                games[i].restriction = "Multiple entries share this cache. Restore is disabled."
            }
            do {
                games[i].bytes = try CacheStore.describe(cache, hash: false).bytes
            } catch { games[i].restriction = error.localizedDescription }
            if output.backupsOnline {
                games[i].snapshots = CacheStore.list(games[i], root: settings.backupRoot) {
                    CacheEnvironment.resolve($0, framework: framework)
                }
            }
        }
        games += MacGame.discover(settings: settings, roots: applicationRoots, running: runningApplications)
        output.games = games.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return output
    }
    static func overrideKey(_ id: String) -> String {
        "override-" + id.replacingOccurrences(of: "/", with: "-")
    }

    private func make(
        _ id: String, _ title: String, _ bottle: Bottle, _ root: URL, _ exe: URL?, _ steam: URL?,
        _ steamID: String?, _ build: String
    ) -> Game {
        let actual = exe?.canonical
        let folder = actual?.deletingLastPathComponent() ?? root
        let present = (actual?.file ?? root.directory) && (!bottle.isWine || bottle.prefixAvailable)
        let running = actual.map { processes.contains($0.lastPathComponent.lowercased()) } ?? false
        let adapter = LayerAdapter.detect(bottle: bottle, exe: actual, cacheRoot: cacheRoot)
        return Game(
            id: id, title: title, bottle: bottle, steamID: steamID, steam: steam, build: build,
            folder: folder, executable: actual,
            present: present, running: running, renderer: adapter.layer, evidence: adapter.reason,
            display: bottle.isWine
                ? ""
                : Display.read(steamID, exe: actual, bottle: bottle, folder: folder, layer: adapter.layer),
            cache: bottle.isWine ? nil : adapter.cache)
    }
}

struct LayerAdapter {
    let layer: Renderer
    let reason: String
    let cache: URL?
    static func detect(bottle: Bottle, exe: URL?, cacheRoot: URL) -> Self {
        let pref = bottle.preference
        guard let exe, exe.pathExtension.lowercased() == "exe" else {
            return Self(
                layer: pref,
                reason: bottle.isWine
                    ? "Choose an executable to inspect local graphics files."
                    : "Bottle preference. Choose a game executable to inspect local overrides.", cache: nil)
        }
        let directory = exe.deletingLastPathComponent()
        func has(_ name: String) -> Bool { directory.appending(path: name).file }
        if exe.lastPathComponent.lowercased() == "azimuth.exe" {
            return Self(
                layer: .azimuth, reason: "Azimuth launcher. The renderer is selected by the game.", cache: nil
            )
        }
        if has("d3d9.dll") && (has("d9mtmetal.dll") || has("d9mt_pso_cache.bin")) {
            return Self(
                layer: .d9mt, reason: "Local D3D9 proxy and D9MT files",
                cache: directory.appending(path: "d9mt_pso_cache.bin"))
        }
        if has("dxvk.conf") && (has("d3d11.dll") || has("d3d9.dll") || has("dxgi.dll")) {
            return Self(layer: .dxvk, reason: "Local Direct3D proxy and dxvk.conf suggest DXVK", cache: nil)
        }
        if has("dxmt.conf") && (has("d3d11.dll") || has("dxgi.dll")) {
            return Self(layer: .dxmt, reason: "Local Direct3D proxy and dxmt.conf suggest DXMT", cache: nil)
        }
        if bottle.isWine {
            return Self(
                layer: .other,
                reason: "No recognized local graphics layer. Inspect a running session for more evidence.",
                cache: nil)
        }
        let proxy = ["d3d9.dll", "d3d11.dll", "dxgi.dll", "d3d12.dll"].contains(where: has)
        let reason = proxy ? "Bottle preference. A local graphics DLL may override it." : "Bottle preference"
        let cache = cacheRoot.appending(path: exe.lastPathComponent)
        return Self(
            layer: pref, reason: reason, cache: pref == .d3dMetal && (!proxy || cache.directory) ? cache : nil
        )
    }
}
enum Display {
    static func hotPursuit(_ data: String, width: String, height: String) -> String {
        var fields = [width + " × " + height]
        if let mode = data.groups(#"(?m)^DisplayMode=([0-9]{1,3})\s*$"#).first?.first {
            fields.append("DisplayMode " + mode)
        }
        if let sync = data.groups(#"(?m)^VSync=([01])\s*$"#).first?.first {
            fields.append(sync == "1" ? "VSync on" : "VSync off")
        }
        return fields.joined(separator: " · ")
    }
    static func read(_ steamID: String?, exe: URL?, bottle: Bottle, folder: URL, layer: Renderer) -> String {
        if let format = DisplayFormat.resolve(steamID, exe: exe),
            let target = try? DisplayTarget.find(format, bottle: bottle.root),
            let raw = try? target.read()
        {
            if let document = try? DisplayDocument(raw, format: format) {
                return document.value.summary
            }
            // Preserve partial, read-only evidence for older Hot Pursuit configurations.
            if format == .hotPursuit, let data = String(data: raw, encoding: .utf8),
                let width = data.groups(#"(?m)^Width=([0-9]{1,5})\s*$"#).first?.first,
                let height = data.groups(#"(?m)^Height=([0-9]{1,5})\s*$"#).first?.first
            {
                return hotPursuit(data, width: width, height: height)
            }
        }
        if layer == .d9mt {
            for file in folder.appending(path: "scripts").children
            where file.pathExtension.lowercased() == "ini" {
                if !file.text().groups(#"(?im)^\s*WindowedMode\s*=\s*(3)\b"#).isEmpty {
                    return "Resizable window"
                }
            }
        }
        return ""
    }
}
