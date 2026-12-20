import Darwin
import Foundation

struct ProcessEntry: Sendable {
    let pid: Int32
    let uid: UInt32
    let name: String
    let command: String

    init?(_ line: Substring) {
        let fields = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
        guard fields.count == 3, let user = UInt32(fields[0]), let id = Int32(fields[1]), id > 0,
            let last = fields[2].split(whereSeparator: { $0 == "/" || $0 == "\\" }).last
        else { return nil }
        command = String(fields[2])
        pid = id
        uid = user
        name = last.trimmingCharacters(in: .whitespaces).lowercased()
    }

    var isWine: Bool {
        ["wine", "wine64", "wine-preloader", "wine64-preloader"].contains(name)
    }
}

package struct LiveReport: Sendable, Equatable {
    package enum State: Equatable, Sendable {
        case idle, unavailable, ambiguous
        case matched(Int32)
    }
    package let state: State
    package var layers: [Renderer] = []
    package var modules: [String] = []
    package var wine: String?
    package var metal: String?
}

enum LiveRenderer {
    enum Region {
        case mapping(UInt64, UInt64, String?)
        case end, failed
    }

    // Large Wine processes can have tens of thousands of anonymous mappings.
    // Require a complete walk and keep a safety bound for a changing address space.
    static func collect(_ read: (UInt64) -> Region) -> Set<String>? {
        var next: UInt64 = 0
        var paths = Set<String>()
        for _ in 0..<262_144 {
            if Task.isCancelled { return nil }
            switch read(next) {
            case .end: return next == 0 ? nil : paths
            case .failed: return nil
            case .mapping(let address, let length, let path):
                let (end, overflow) = address.addingReportingOverflow(length)
                guard length > 0, !overflow, end > next else { return nil }
                next = end
                if let path { paths.insert(path) }
            }
        }
        return nil
    }

    // Request file names only. No task port, debug attach or process memory reads.
    static func paths(for pid: Int32) -> Set<String>? {
        var region = proc_regionwithpathinfo()
        let size = Int32(MemoryLayout.size(ofValue: region))
        return collect { next in
            let count = proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, next, &region, size)
            guard count == size else {
                // Darwin returns EINVAL after the final mapping.
                return count == 0 && errno == EINVAL ? .end : .failed
            }
            let path: String? = withUnsafeBytes(of: &region.prp_vip.vip_path) { raw in
                guard raw.first == 47, let length = raw.firstIndex(of: 0) else { return nil }
                let path = String(decoding: raw[..<length], as: UTF8.self)
                let ext = (path as NSString).pathExtension.lowercased()
                if ["exe", "dll", "so", "dylib"].contains(ext) || path.hasSuffix("/D3DMetal") {
                    return path
                }
                return nil
            }
            return .mapping(region.prp_prinfo.pri_address, region.prp_prinfo.pri_size, path)
        }
    }

    static func inspect(
        executable: URL, processes: [ProcessEntry], user: UInt32 = getuid(),
        application: Bool = false, mappings: (Int32) -> Set<String>? = paths
    ) -> LiveReport {
        if application {
            let matches = processes.filter { $0.uid == user && $0.command == executable.path }
            if matches.count > 1 { return LiveReport(state: .ambiguous) }
            return LiveReport(state: matches.first.map { .matched($0.pid) } ?? .idle)
        }
        let name = executable.lastPathComponent.lowercased()
        let candidates = processes.filter { $0.uid == user && ($0.name == name || $0.isWine) }
        var matches = [(Int32, Set<String>)]()
        var uncertain = false
        for process in candidates {
            guard let files = mappings(process.pid) else {
                if process.name == name { uncertain = true }
                continue
            }
            let executables = files.filter { ($0 as NSString).lastPathComponent.lowercased() == name }
            // Wine may expose only a Windows process name. A name is not enough to select a bottle.
            guard executables.contains(where: { URL(fileURLWithPath: $0).canonical.path == executable.path })
            else {
                if process.name == name && executables.isEmpty { uncertain = true }
                continue
            }
            matches.append((process.pid, files))
        }
        guard matches.count <= 1 else { return LiveReport(state: .ambiguous) }
        guard let (pid, files) = matches.first else {
            return LiveReport(state: uncertain ? .unavailable : .idle)
        }
        return classify(pid: pid, files: files, executable: executable)
    }

    static func classify(pid: Int32, files: Set<String>, executable: URL) -> LiveReport {
        var result = LiveReport(state: .matched(pid))
        var modules = Set<String>()
        var layers = Set<Renderer>()
        var wineSupport = false
        let bridgeLoaded = files.contains { path in
            ["d9mtmetal.dll", "d9mtmetal.so"].contains((path as NSString).lastPathComponent.lowercased())
        }
        for file in files.sorted() {
            let lower = file.lowercased()
            let url = URL(fileURLWithPath: file)
            let name = url.lastPathComponent.lowercased()
            let direct3D = ["d3d9.dll", "d3d10.dll", "d3d10core.dll", "d3d11.dll", "d3d12.dll", "dxgi.dll"]
                .contains(name)
            let layer: Renderer
            if name == "ntdll.so" {
                let wine = RuntimeCatalog.wineVersion(url)
                let root = url.deletingLastPathComponent().deletingLastPathComponent()
                    .deletingLastPathComponent().deletingLastPathComponent()
                let sidecar = root.appending(path: "bin/x87sidecar").file
                result.wine = (wine ?? "Loaded") + (sidecar ? " · x87-capable" : "")
                continue
            } else if lower.contains("/d3dmetal.framework/") && name == "d3dmetal" {
                layer = .d3dMetal
                result.metal = RuntimeCatalog.metalVersion(url.deletingLastPathComponent())
            } else if lower.contains("/apple_gptk/") && direct3D {
                layer = .d3dMetal
            } else if ["d9mtmetal.so", "d9mtmetal.dll"].contains(name) {
                layer = .d9mt
            } else if name == "d3d9.dll"
                && url.deletingLastPathComponent() == executable.deletingLastPathComponent()
                && (bridgeLoaded || RuntimeCatalog.isD9MT(url))
            {
                layer = .d9mt
            } else if ["winemetal.so", "winemetal.dll"].contains(name) {
                // The x87 D9MT runtime also loads the DXMT Metal bridge.
                modules.insert(url.lastPathComponent)
                continue
            } else if lower.contains("/dxmt/") && direct3D {
                layer = .dxmt
            } else if lower.contains("/dxvk/") && direct3D {
                layer = .dxvk
            } else if name == "wined3d.dll" || name == "wined3d.so" {
                // DXVK can also load WineD3D helpers. Treat them as fallback evidence only.
                wineSupport = true
                modules.insert(url.lastPathComponent)
                continue
            } else {
                continue
            }
            modules.insert(url.lastPathComponent)
            layers.insert(layer)
        }
        if layers.isEmpty && wineSupport { layers.insert(.wine) }
        result.layers = layers.sorted { $0.rawValue < $1.rawValue }
        result.modules = modules.sorted()
        return result
    }
}

package actor RuntimeInspector {
    package init() {}
    package func observe(_ game: Game, sharedExecutable: Bool) -> LiveReport {
        Self.sample(game, sharedExecutable: sharedExecutable)
    }

    static func sample(_ game: Game, sharedExecutable: Bool) -> LiveReport {
        guard let exe = game.executable, game.present, let entries = try? Processes.list() else {
            return LiveReport(state: .unavailable)
        }
        let result = LiveRenderer.inspect(
            executable: exe, processes: entries, application: game.application != nil)
        if sharedExecutable, case .matched = result.state { return LiveReport(state: .ambiguous) }
        return result
    }

    package func installed(for game: Game) -> [RuntimeItem] {
        RuntimeCatalog.inventory(for: game)
    }
}
