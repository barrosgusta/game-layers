import CryptoKit
import Foundation

/// Names outside this vocabulary stay local to the parser. Keep unrelated images
/// distinct without copying arbitrary filenames into the interface or an export.
struct FaultImage: Hashable, Sendable {
    let label: String
    private let key: String
    let offset: UInt64?
    static let unknown = Self(label: "Unknown image", key: "?", offset: nil)
    private static let known = [
        "D3DMetal", "libd3dshared.dylib", "Metal", "MetalFX", "QuartzCore", "AppKit", "Foundation",
        "CoreFoundation",
        "AGXMetalG13X", "AGXMetalG14X", "AGXMetalG15X", "AGXMetalG16X", "AGXMetalG17X", "IOGPU", "dyld",
        "libsystem_kernel.dylib", "libsystem_pthread.dylib", "libsystem_c.dylib", "libobjc.A.dylib",
        "libc++abi.dylib", "libdispatch.dylib", "libRosettaRuntime", "runtime", "wine", "wine64",
        "wine-preloader",
        "wine64-preloader", "winemac.drv", "winemac.so", "ntdll.so", "ntdll.dll", "kernelbase.dll",
        "kernel32.dll",
        "msvcrt.dll", "ucrtbase.dll", "user32.dll", "win32u.dll", "wined3d.dll", "winevulkan.dll", "dxgi.dll",
        "d3d9.dll", "d3d10core.dll", "d3d11.dll", "d3d12.dll", "d9mtmetal.dll", "dinput8.dll",
        "xinput1_3.dll",
        "version.dll", "winmm.dll", "dsound.dll", "opengl32.dll", "vulkan-1.dll", "gameoverlayrenderer64.dll",
        "steam_api64.dll", "steam_api.dll", "libMoltenVK.dylib", "libdxmt.dylib", "dxmt.dll", "dxvk.dll",
    ]
    static func identify(_ name: String?, exe: String, offset: UInt64?) -> Self {
        guard let name, !name.isEmpty, name != "???", name.utf8.count <= 255 else { return .unknown }
        let base = name.lowercased()
        let game = exe.lowercased()
        if base == game || (game.hasSuffix(".exe") && base == String(game.dropLast(4))) {
            return Self(label: "Game executable", key: "game", offset: offset)
        }
        if let value = known.first(where: { $0.lowercased() == base || $0.lowercased() == base + ".dll" }) {
            return Self(label: value, key: value, offset: offset)
        }
        return Self(label: "Other image", key: fingerprint([base]), offset: offset)
    }
    var location: String {
        guard let offset else { return label }
        return label + String(format: " + 0x%llX", offset)
    }
}

struct CrashIncident: Equatable, Sendable {
    let date: Date
    let build: String?
    let exception: String
    let image: FaultImage
    let exact: Bool
    let identity: String
}

/// Decode just the fields required for attribution. Never use command lines,
/// parent processes, filenames of reports, or nearby timestamps to identify a game.
enum AppleCrash {
    private struct Header: Decodable {
        let bug_type: String
        let timestamp: String?
        let incident_id: UUID?
    }
    private struct Report: Decodable {
        struct OS: Decodable { let build: String? }
        struct Exception: Decodable { let type: String? }
        struct Image: Decodable {
            let path: String?
            let name: String?
            let size: UInt64?
        }
        struct Frame: Decodable {
            let imageIndex: Int?
            let imageOffset: UInt64?
        }
        struct Thread: Decodable {
            let triggered: Bool?
            let frames: [Frame]?
        }
        let procName: String?
        let procPath: String?
        let captureTime: String?
        let incident: UUID?
        let osVersion: OS?
        let exception: Exception?
        let faultingThread: Int?
        let threads: [Thread]?
        let usedImages: [Image]?

        func match(_ executable: URL) -> Bool? {
            let name = executable.lastPathComponent.lowercased()
            let paths = Set([executable.path, executable.canonical.path])
            let proc = procName?.lowercased() ?? ""
            let file = procPath.map { ($0 as NSString).lastPathComponent.lowercased() } ?? ""
            if let procPath, paths.contains(procPath) { return true }
            let hosts = ["wine", "wine64", "wine-preloader", "wine64-preloader"]
            guard proc == name || file == name || hosts.contains(proc) || hosts.contains(file) else {
                return nil
            }
            // Another Windows program can share a Wine host, bottle or basename.
            if [proc, file].contains(where: { $0.hasSuffix(".exe") && $0 != name }) { return nil }
            let programs = (usedImages ?? []).filter {
                ($0.path ?? $0.name ?? "").lowercased().hasSuffix(".exe")
            }
            let matching = programs.filter {
                (($0.path ?? $0.name ?? "") as NSString).lastPathComponent.lowercased() == name
            }
            if matching.isEmpty && proc != name && file != name { return nil }
            if programs.count == 1, let path = matching.first?.path, paths.contains(path),
                hosts.contains(proc) || hosts.contains(file), file != name
            {
                return true
            }
            return false
        }

        func fault(exe: String) -> FaultImage {
            guard let threads, let images = usedImages else { return .unknown }
            let marked = threads.indices.filter { threads[$0].triggered == true }
            guard marked.count <= 1, let index = faultingThread ?? marked.first,
                threads.indices.contains(index),
                marked.isEmpty || marked.first == index, threads[index].triggered != false,
                let first = threads[index].frames?.first, let i = first.imageIndex, images.indices.contains(i)
            else { return .unknown }
            let image = images[i]
            if let size = image.size, let offset = first.imageOffset, offset >= size { return .unknown }
            let file = image.path.map { ($0 as NSString).lastPathComponent }
            if let file, let name = image.name, file.lowercased() != name.lowercased() { return .unknown }
            return .identify(file ?? image.name, exe: exe, offset: first.imageOffset)
        }
    }
    private static func date(_ value: String?) -> Date? {
        guard let value, value.utf8.count <= 48 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in [
            "yyyy-MM-dd HH:mm:ss.SSSS Z", "yyyy-MM-dd HH:mm:ss Z", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
        ] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
    enum Failure: Error { case invalid }
    static func parse(_ data: Data, executable: URL) throws -> CrashIncident? {
        guard let line = data.prefix(16384).firstIndex(of: 10) else { throw Failure.invalid }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: data[..<line])
        guard header.bug_type == "309" else { return nil }
        let report = try decoder.decode(Report.self, from: data[(line + 1)...])
        guard let exact = report.match(executable) else { return nil }
        if let a = header.incident_id, let b = report.incident, a != b { throw Failure.invalid }
        guard let date = date(report.captureTime) ?? date(header.timestamp) else { throw Failure.invalid }
        let id =
            (header.incident_id ?? report.incident)?.uuidString
            ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let allowed = [
            "EXC_BAD_ACCESS", "EXC_BAD_INSTRUCTION", "EXC_ARITHMETIC", "EXC_BREAKPOINT", "EXC_CRASH",
            "EXC_RESOURCE", "EXC_GUARD", "EXC_CORPSE_NOTIFY", "EXC_SOFTWARE", "EXC_EMULATION",
        ]
        let exception = allowed.first(where: { $0 == report.exception?.type }) ?? "Unknown exception"
        let build = report.osVersion?.build.flatMap { value in
            value.utf8.count <= 16
                && value.range(of: #"^[0-9]{1,3}[A-Z][0-9]{1,7}[a-z]?\z"#, options: .regularExpression) != nil
                ? value : nil
        }
        return CrashIncident(
            date: date, build: build, exception: exception,
            image: report.fault(exe: executable.lastPathComponent), exact: exact, identity: id)
    }
}

struct CrashScan: Sendable {
    var incidents = [CrashIncident]()
    var skipped = 0
    var inaccessible = false
    var limited = false
    var duplicates = 0
    static let standard = Settings.home.appending(path: "Library/Logs/DiagnosticReports")
    static func read(
        executable: URL, root: URL = standard, additional: [URL] = [], fileLimit: Int = 128,
        byteLimit: Int = 64 << 20
    ) throws -> Self {
        var result = Self()
        var files = [(URL, Date)]()
        for directory in [root, root.appending(path: "Retired")] {
            if !directory.exists && directory != root { continue }
            guard !directory.linked, directory.canonical.path == directory.path,
                let children = try? FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
                    options: .skipsHiddenFiles)
            else {
                result.inaccessible = true
                continue
            }
            for file in children where file.pathExtension.lowercased() == "ips" {
                let date = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate
                files.append((directory.appending(path: file.lastPathComponent), date ?? .distantPast))
            }
        }
        files.sort { $0.1 == $1.1 ? $0.0.path < $1.0.path : $0.1 > $1.1 }
        let queue = additional + files.map(\.0)
        var seen = Set<URL>()
        var indexed = [String: CrashIncident]()
        var conflicts = Set<String>()
        var remaining = byteLimit
        for file in queue where seen.insert(file).inserted {
            try Task.checkCancellation()
            guard seen.count <= fileLimit, remaining > 0 else {
                result.limited = true
                break
            }
            guard file.pathExtension.lowercased() == "ips", file.isFileURL,
                let data = try? VerifiedSettingsFile(file: file, limit: min(8 << 20, remaining)).read()
            else {
                result.skipped += 1
                continue
            }
            remaining -= data.count
            do {
                guard let incident = try AppleCrash.parse(data, executable: executable) else { continue }
                if let other = indexed[incident.identity] {
                    if other == incident {
                        result.duplicates += 1
                    } else {
                        conflicts.insert(incident.identity)
                    }
                } else {
                    indexed[incident.identity] = incident
                }
            } catch { result.skipped += 1 }
        }
        result.skipped += conflicts.count
        result.incidents = indexed.values.filter { !conflicts.contains($0.identity) }.sorted {
            $0.date == $1.date ? $0.identity < $1.identity : $0.date > $1.date
        }
        return result
    }
}
