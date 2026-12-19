import Foundation

struct RuntimeLocations: Sendable {
    var applications = RuntimeCatalog.applicationRoots
    var runtimes = RuntimeCatalog.runtimes
}

package enum RuntimePart: String, CaseIterable, Codable, Sendable {
    case app = "CrossOver"
    case wine = "Wine"
    case metal = "D3DMetal"
    case dxmt = "DXMT"
    case dxvk = "DXVK"
    case x87 = "x87 sidecar"
    case proxy = "D3D9 proxy"
    case bridge = "D9MT bridge"

    var path: String {
        switch self {
        case .app: "Contents/Info.plist"
        case .wine: "lib/wine/x86_64-unix/ntdll.so"
        case .metal: "lib64/apple_gptk/external/D3DMetal.framework/Versions/A/D3DMetal"
        case .dxmt: "lib/dxmt/x86_64-windows/d3d11.dll"
        case .dxvk: "lib/dxvk/x86_64-windows/d3d11.dll"
        case .x87: "bin/x87sidecar"
        case .proxy: "d3d9.dll"
        case .bridge: "d9mtmetal.dll"
        }
    }
}

package struct RuntimeBuild: Equatable, Codable, Sendable {
    package let version: String?
    package var build: String?
    package var digest: String?
    package var linked = false
    package var minimum: String?
    package var label: String {
        if let build { return (version ?? "Unknown") + " · " + build }
        return version ?? (digest == nil ? "Unverified" : "Installed")
    }
}

package struct RuntimeRecord: Codable, Equatable, Sendable {
    package enum Source: String, Codable, Sendable {
        case system = "Applications"
        case user = "User Applications"
        case copy = "CrossOver Runtimes"
        case sidecar = "Wine with x87"
        case standalone = "Standalone Wine"
        case local = "Game folder"
        case candidate = "Selected app"
    }
    package let source: Source
    package var parts: [RuntimePart: RuntimeBuild]
    package var app: RuntimeBuild? { parts[.app] }
    package var complete: Bool {
        !parts.isEmpty
            && parts.allSatisfy { $0.key == .app ? $0.value.version != nil : $0.value.digest != nil }
            && (app == nil || parts[.wine] != nil)
    }
}

package struct RuntimeInstallation: Sendable, Identifiable, Equatable {
    package let id: String
    package let name: String
    package let record: RuntimeRecord

    static func bundle(_ app: URL, source: RuntimeRecord.Source, hash: Bool = true) -> Self? {
        let contents = app.appending(path: "Contents")
        let root = contents.appending(path: "SharedSupport/CrossOver")
        let infoFile = app.appending(path: RuntimePart.app.path)
        guard app.pathExtension.lowercased() == "app", app.directory,
            contains(app, infoFile), contains(app, root), root.directory,
            let info = RuntimeCatalog.propertyList(infoFile),
            info["CFBundleIdentifier"] as? String == "com.codeweavers.CrossOver"
        else { return nil }
        let version = DiagnosticReport.version(RuntimeCatalog.version(info))
        let build = DiagnosticReport.version(info["CFBundleVersion"] as? String)
        let minimum = info["LSMinimumSystemVersion"] as? String
        var parts: [RuntimePart: RuntimeBuild] = [
            .app: RuntimeBuild(
                version: version, build: build,
                minimum: ReleaseNumber(minimum) == nil ? nil : minimum)
        ]
        for part in [RuntimePart.wine, .metal, .dxmt, .dxvk] {
            parts[part] = inspect(part, root: root, hash: hash)
        }
        return Self(
            id: fingerprint([app.canonical.path]), name: app.deletingPathExtension().lastPathComponent,
            record: RuntimeRecord(source: source, parts: parts))
    }

    private static func contains(_ root: URL, _ file: URL) -> Bool {
        file.canonical.path.hasPrefix(root.canonical.path + "/")
    }

    private static func inspect(_ part: RuntimePart, root: URL, hash: Bool = true, allowed: [URL] = [])
        -> RuntimeBuild?
    {
        let file = root.appending(path: part.path)
        guard file.exists || file.linked else { return nil }
        let external = !contains(root, file)
        guard !external || allowed.contains(where: { contains($0, file) }), file.file,
            let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            size > 0, size <= 128 << 20
        else { return RuntimeBuild(version: nil) }
        let version: String?
        switch part {
        case .wine: version = RuntimeCatalog.wineVersion(file)
        case .metal:
            let directory = file.canonical.deletingLastPathComponent()
            let resources = directory.appending(path: "Resources")
            version = contains(directory, resources) ? RuntimeCatalog.metalVersion(directory) : nil
        case .dxmt, .dxvk: version = RuntimeCatalog.tag(file, prefix: "cxaddon-")
        default: version = nil
        }
        return RuntimeBuild(
            version: DiagnosticReport.version(version), digest: hash ? try? file.digest() : nil,
            linked: external)
    }

    static func scan(
        games: [Game], applications: [URL] = RuntimeCatalog.applicationRoots,
        runtimes: URL = RuntimeCatalog.runtimes
    ) -> [Self] {
        var entries = [Self]()
        var bundles = [URL]()
        var seen = Set<String>()
        for (index, folder) in (applications + [runtimes]).enumerated() {
            let source: RuntimeRecord.Source = folder == runtimes ? .copy : (index == 0 ? .system : .user)
            for url in folder.children.sorted(by: { $0.path < $1.path }) where url.directory {
                if let app = bundle(url, source: source), seen.insert(app.id).inserted {
                    entries.append(app)
                    bundles.append(url)
                }
            }
        }
        // Resolve shared components only after finding every app, independent of folder order.
        for url in runtimes.children.sorted(by: { $0.path < $1.path }) where url.directory {
            let root = url.appending(path: "wine")
            guard root.directory, let wine = inspect(.wine, root: root) else { continue }
            let id = fingerprint([root.canonical.path])
            guard seen.insert(id).inserted else { continue }
            var parts: [RuntimePart: RuntimeBuild] = [.wine: wine]
            for part in [RuntimePart.x87, .metal, .dxmt, .dxvk] {
                parts[part] = inspect(part, root: root, allowed: [url] + bundles)
            }
            entries.append(
                Self(
                    id: id, name: url.lastPathComponent,
                    record: RuntimeRecord(
                        source: parts[.x87] == nil ? .standalone : .sidecar, parts: parts)))
        }
        for game in games where game.present && game.renderer == .d9mt {
            let id = fingerprint([game.folder.canonical.path])
            guard seen.insert(id).inserted, let proxy = inspect(.proxy, root: game.folder) else { continue }
            var parts: [RuntimePart: RuntimeBuild] = [.proxy: proxy]
            parts[.bridge] = inspect(.bridge, root: game.folder)
            entries.append(
                Self(id: id, name: game.title, record: RuntimeRecord(source: .local, parts: parts)))
        }
        return entries
    }
}

extension RuntimeCatalog {
    static let applicationRoots = [
        URL(fileURLWithPath: "/Applications"), Settings.home.appending(path: "Applications"),
    ]
    static let runtimes = Settings.home.appending(path: "Library/Application Support/CrossOver/Runtimes")
}
