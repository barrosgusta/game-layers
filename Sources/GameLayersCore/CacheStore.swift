import Foundation

package struct Snapshot: Identifiable, Sendable, Hashable {
    package let id: String
    package let time: String
    package let bytes: Int64
}
struct CacheStore {
    struct Record: Codable {
        let game: String, build: String, path: String, time: String
        let bytes: Int64
        let files: [String: String]
        var sourceID: String?
        var system: String?
        var layer: String?
        var executable: String?
    }
    struct Summary: Equatable {
        var files = [String: String]()
        var bytes: Int64 = 0
    }
    let root: URL
    let fm = FileManager.default
    static func available(_ root: URL) -> Bool {
        let components = root.pathComponents
        if components.count >= 3 && components[1] == "Volumes" {
            let volume = URL(fileURLWithPath: "/Volumes").appending(path: components[2])
            guard volume.directory, let actual = try? volume.resourceValues(forKeys: [.volumeURLKey]).volume
            else { return false }
            return actual.path == volume.path
        }
        return true
    }
    static func describe(_ file: URL, hash: Bool = true) throws -> Summary {
        var result = Summary()
        try require(!file.linked, "This cache is a symbolic link.")
        guard file.exists else { return result }
        func visit(_ url: URL, _ key: String, _ depth: Int) throws {
            try require(depth < 64 && !url.linked, "Unexpected link or depth inside cache.")
            if url.directory {
                for child in try FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil)
                {
                    try visit(child, (key == "." ? "" : key + "/") + child.lastPathComponent, depth + 1)
                }
            } else {
                try require(url.file, "Unsupported cache item.")
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                guard let size = attributes[.size] as? NSNumber else {
                    throw Problem("Cannot read cache size.")
                }
                result.bytes += size.int64Value
                result.files[key] = hash ? try url.digest() : size.stringValue
            }
        }
        try visit(file, ".", 0)
        return result
    }
    static func list(_ game: Game, root: URL) -> [Snapshot] {
        let folder = root.appending(path: game.cacheKey)
        guard folder.canonical.path == folder.path else { return [] }
        return folder.children.sorted { $0.lastPathComponent > $1.lastPathComponent }.compactMap {
            candidate in
            let meta = candidate.appending(path: "snapshot.json")
            guard candidate.directory, !candidate.linked, !meta.linked, meta.file,
                let data = try? Data(contentsOf: meta),
                let record = try? JSONDecoder().decode(Record.self, from: data),
                record.game == game.cacheKey,
                URL(fileURLWithPath: record.path).canonical.path == game.cache?.canonical.path,
                record.sourceID == nil || record.sourceID == game.id
            else { return nil }
            return Snapshot(id: candidate.lastPathComponent, time: record.time, bytes: record.bytes)
        }
    }
    func prepare(_ game: Game) throws -> URL {
        try require(
            Self.available(root) && root.canonical.path == root.path && root.path != "/",
            "The backup folder is offline or points through a link.")
        try require(game.cacheKey.component, "Invalid game identifier.")
        let folder = root.appending(path: game.cacheKey)
        try require(!folder.linked, "The backup folder is a symbolic link.")
        if let cache = game.cache {
            try require(
                !(folder.path + "/").hasPrefix(cache.path + "/")
                    && !(cache.path + "/").hasPrefix(folder.path + "/"),
                "Choose a backup location outside the game cache.")
        }
        try fm.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }
    func destination(_ game: Game) throws -> URL {
        guard let file = game.cache, let exe = game.executable else {
            throw Problem("No supported cache for this game.")
        }
        try require(
            exe.file && !game.running && file.canonical.path == file.path && !file.linked,
            "Quit the game and verify its files and cache path.")
        let d9 = game.renderer == .d9mt
        try require(
            (d9 && file.lastPathComponent == "d9mt_pso_cache.bin")
                || (game.renderer == .d3dMetal && file.lastPathComponent == exe.lastPathComponent),
            "Unexpected cache name.")
        try require(!file.exists || (d9 ? file.file : file.directory), "Cache type changed.")
        return file
    }
    func stamp() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        return fmt.string(from: Date()) + "-" + UUID().uuidString.lowercased().prefix(6)
    }
    @discardableResult
    func backup(_ game: Game, guardIdle: () throws -> Void) throws -> URL {
        try guardIdle()
        let source = try destination(game)
        let before = try Self.describe(source)
        try require(!before.files.isEmpty, "There is no cache data to back up.")
        let base = try prepare(game)
        let temp = base.appending(path: ".partial-" + UUID().uuidString)
        try fm.createDirectory(
            at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temp) }
        let data = temp.appending(path: "data")
        try fm.copyItem(at: source, to: data)
        let copy = try Self.describe(data)
        let after = try Self.describe(source)
        try require(
            before == copy && after == copy,
            "The cache changed during backup. Try again with the game closed.")
        let record = Record(
            game: game.cacheKey, build: game.build, path: source.path,
            time: Date().formatted(date: .abbreviated, time: .standard),
            bytes: before.bytes, files: before.files, sourceID: game.id,
            system: ProcessInfo.processInfo.operatingSystemVersionString,
            layer: game.renderer.rawValue, executable: game.executable?.path)
        try JSONEncoder().encode(record).write(to: temp.appending(path: "snapshot.json"), options: .atomic)
        try guardIdle()
        let final = base.appending(path: stamp())
        try fm.moveItem(at: temp, to: final)
        return final
    }
    func restore(_ game: Game, id: String, guardIdle: () throws -> Void) throws -> String {
        try guardIdle()
        if let problem = game.restriction { throw Problem(problem) }
        let cache = try destination(game)
        try require(
            id.component
                && id.range(of: #"^[0-9]{8}-[0-9]{6}-[a-f0-9]{6}$"#, options: .regularExpression) != nil,
            "Invalid backup identifier.")
        let folder = try prepare(game).appending(path: id)
        let meta = folder.appending(path: "snapshot.json")
        let source = folder.appending(path: "data")
        try require(!folder.linked && !meta.linked && meta.file && !source.linked, "Invalid backup location.")
        let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: meta))
        try require(
            record.game == game.cacheKey
                && URL(fileURLWithPath: record.path).canonical.path == cache.canonical.path
                && record.build == game.build && (record.sourceID == nil || record.sourceID == game.id)
                && (record.executable == nil || record.executable == game.executable?.path)
                && (record.layer == nil || record.layer == game.renderer.rawValue),
            "Game, build, layer or cache path changed.")
        try require(
            record.system == nil || record.system == ProcessInfo.processInfo.operatingSystemVersionString,
            "This cache was created on a different macOS build.")
        let expected = Summary(files: record.files, bytes: record.bytes)
        try require(
            !expected.files.isEmpty && (game.renderer == .d9mt ? source.file : source.directory),
            "Wrong backup format.")
        let verified = try Self.describe(source)
        try require(verified == expected, "The backup failed SHA-256 verification.")
        let original = try Self.describe(cache)
        if original == expected { return "This cache is already in use." }
        let existed = cache.exists
        if !original.files.isEmpty { try backup(game, guardIdle: guardIdle) }
        let parent = cache.deletingLastPathComponent()
        try require(parent.directory && parent.canonical.path == parent.path, "Missing cache parent folder.")
        let temp = parent.appending(path: ".game-layers-" + UUID().uuidString)
        try fm.createDirectory(
            at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let next = temp.appending(path: "verified")
        let previous = temp.appending(path: "previous")
        var keep = false
        defer { if !keep { try? fm.removeItem(at: temp) } }
        try fm.copyItem(at: source, to: next)
        let check = try Self.describe(next)
        try require(check == expected, "Staged copy failed validation.")
        try guardIdle()
        let now = try Self.describe(cache)
        try require(now == original && cache.exists == existed, "Live cache changed. Try again.")
        if existed { try fm.moveItem(at: cache, to: previous) }
        do {
            try fm.moveItem(at: next, to: cache)
            let restored = try Self.describe(cache)
            try require(restored == expected, "Restore verification failed.")
        } catch {
            let failure = error
            do {
                if cache.exists && !next.exists { try fm.moveItem(at: cache, to: next) }
                if existed { try fm.moveItem(at: previous, to: cache) }
            } catch {
                keep = true
                throw Problem("Recovery files kept at " + temp.path)
            }
            throw failure
        }
        return "Restored and verified the shader cache."
    }
}
