import Foundation

package struct RuntimeItem: Sendable, Identifiable {
    package let id: String
    package let name: String
    package let components: [String]
    var versions: [ConfigurationField: String] = [:]
}

enum RuntimeCatalog {
    // Only read known metadata and version markers. Never launch a discovered binary to query its version.
    static func propertyList(_ file: URL) -> [String: Any]? {
        guard let bytes = read(file, limit: 512 << 10) else { return nil }
        return try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any]
    }

    static func read(_ file: URL, limit: Int) -> Data? {
        guard file.file, let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            size > 0, size <= limit
        else { return nil }
        return try? Data(contentsOf: file, options: .mappedIfSafe)
    }

    static func version(_ info: [String: Any]?) -> String? {
        for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
            if let value = info?[key] as? String, !value.isEmpty, value.count <= 64 { return value }
        }
        return nil
    }

    static func metalVersion(_ framework: URL) -> String? {
        for file in ["Info.plist", "version.plist"] {
            if let v = version(propertyList(framework.appending(path: "Resources/" + file))) { return v }
        }
        return nil
    }

    static func tag(_ file: URL, prefix: String) -> String? {
        guard let bytes = read(file, limit: 12 << 20) else { return nil }
        var offset = 0
        while offset < bytes.count, let marker = bytes.range(of: Data(prefix.utf8), in: offset..<bytes.count)
        {
            offset = marker.upperBound
            let tail = String(decoding: bytes[offset...].prefix(72), as: UTF8.self)
            if let v = tail.groups(#"^([0-9]+\.[0-9]+(?:\.[0-9]+)?(?:-\d+)*(?:-g[0-9a-f]+)?)\x00"#).first?
                .first
            {
                return v
            }
        }
        return nil
    }

    static func wineVersion(_ file: URL) -> String? { tag(file, prefix: "wine-") }

    static func isD9MT(_ file: URL) -> Bool {
        guard let bytes = read(file, limit: 64 << 20) else { return false }
        return bytes.range(of: Data("D9MT_PSO_PREWARM".utf8)) != nil
            && bytes.range(of: Data("D9MT_ASYNC".utf8)) != nil
    }

    static func inventory(
        for game: Game,
        applications: [URL] = applicationRoots,
        runtimes: URL = RuntimeCatalog.runtimes
    ) -> [RuntimeItem] {
        var result = [RuntimeItem]()
        if game.renderer == .d9mt {
            let dll = game.folder.appending(path: "d3d9.dll")
            var markers = [String]()
            if isD9MT(dll) {
                markers.append("D9MT markers found")
                if let digest = try? dll.digest() {
                    markers.append("d3d9.dll · SHA-256 " + digest.prefix(12))
                }
            } else {
                markers.append("D3D9 proxy · D9MT build unconfirmed")
            }
            result.append(RuntimeItem(id: "local", name: "Game folder", components: markers))
        }

        var seen = Set<String>()
        for app in applications.flatMap(\.children).filter({ $0.pathExtension == "app" }).sorted(by: {
            $0.path < $1.path
        }) {
            guard let item = RuntimeInstallation.bundle(app, source: .system, hash: false),
                seen.insert(item.id).inserted
            else { continue }
            let fields: [(RuntimePart, ConfigurationField)] = [
                (.app, .crossOver), (.wine, .wine), (.metal, .metal), (.dxmt, .dxmt), (.dxvk, .dxvk),
            ]
            var versions = [ConfigurationField: String]()
            var components = [String]()
            for (part, field) in fields {
                guard let found = item.record.parts[part] else { continue }
                let version = found.version ?? (part == .app ? "Unknown" : "Installed")
                versions[field] = version
                components.append((part == .metal ? "D3DMetal (GPTK)" : part.rawValue) + " " + version)
            }
            result.append(
                RuntimeItem(id: app.path, name: item.name, components: components, versions: versions))
        }
        for folder in runtimes.children.sorted(by: { $0.path < $1.path }) where folder.directory {
            let wine = folder.appending(path: "wine")
            let sidecar = wine.appending(path: "bin/x87sidecar")
            guard sidecar.file else { continue }
            var components = ["x87 sidecar installed"]
            var build = "Installed"
            if let v = wineVersion(wine.appending(path: "lib/wine/x86_64-unix/ntdll.so")) {
                components.append("Wine " + v)
                build = v
            }
            result.append(
                RuntimeItem(
                    id: folder.path, name: folder.lastPathComponent, components: components,
                    versions: [.sidecar: build]))
        }
        return result
    }
}
