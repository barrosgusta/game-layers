import CryptoKit
import Darwin
import Foundation

package enum DisplayScope: String, CaseIterable, Sendable {
    case game = "Game"
    case bottle = "Bottle HiDPI"
}

package struct DisplayReview: Equatable, Sendable {
    package let scope: DisplayScope
    package let source: String
    package var current: DisplayValue?
    package var previous: DisplayValue?
    package var blocked: String?
    package var shared = false
    package var bottleCount = 0
    package var previousChanged = false
    var owner = ""
    var digest = Data()
    var backupDigest = Data()
    var selection = ""
}

struct DisplayTarget: Equatable {
    let file: URL
    let format: DisplayFormat
    let shared: Bool
    var owner: String { fingerprint([format.rawValue, file.path]) }
    static let offline = Problem("Check the installation, bottle and display settings, then refresh.")
    static let ambiguous = Problem(
        "No unique settings file in the bottle’s Windows user folders. Check the game’s profile and folder mappings."
    )
    static let unsafe = Problem(
        "This settings file is linked, shared through a hard link, or outside the expected folder.")

    static func find(_ format: DisplayFormat, bottle: URL, home: URL = Settings.home) throws -> Self {
        let root = bottle.canonical
        guard !bottle.linked, root.directory, root.appending(path: "cxbottle.conf").file else {
            throw offline
        }
        if format == .retina {
            let file = root.appending(path: format.relative)
            guard file.file, !file.linked, file.path == file.canonical.path else { throw offline }
            return Self(file: file, format: format, shared: true)
        }
        let users = root.appending(path: "drive_c/users")
        guard users.canonical.path == users.path else { throw unsafe }
        let documents = home.canonical.appending(path: "Documents")
        var targets = [Self]()
        for candidate in users.children
        where !["public", "default", "default user", "all users"].contains(
            candidate.lastPathComponent.lowercased())
        {
            guard !candidate.linked else { throw unsafe }
            let user = candidate.canonical
            guard user.directory, user.deletingLastPathComponent().path == users.path else { continue }
            let base: URL
            if format == .elden {
                base = user
            } else {
                let docs = user.appending(path: "Documents")
                base = docs.canonical
                guard base.path == docs.path || base.path == documents.path else { throw unsafe }
            }
            let file = base.appending(path: format.relative)
            guard file.exists || file.linked else { continue }
            guard file.file, !file.linked, file.canonical.path == file.path else { throw unsafe }
            targets.append(Self(file: file, format: format, shared: base.path == documents.path))
        }
        guard targets.count == 1, let item = targets.first else { throw ambiguous }
        return item
    }

    func read() throws -> Data {
        // Take a bounded snapshot from one descriptor. A mapped view could change under
        // the comparison if a launcher wrote to the same inode during the review.
        guard file.canonical.path == file.path else { throw Self.unsafe }
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw Self.unsafe }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var attributes = stat()
        let limit = format == .retina ? 8 << 20 : 512 << 10
        guard fstat(fd, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
            attributes.st_nlink == 1, attributes.st_size > 0, attributes.st_size <= limit,
            let bytes = try handle.read(upToCount: Int(attributes.st_size) + 1),
            bytes.count == attributes.st_size
        else { throw Self.unsafe }
        return bytes
    }
}

// One reversible change per physical profile. Never persist a registry dump, account names,
// executable paths or unrelated game settings.
private struct DisplayBackup: Codable, Equatable {
    let owner: String
    let before: DisplayValue
    let after: DisplayValue
}

struct DisplayStore {
    let root: URL
    private static let stale = Problem(
        "Display settings changed. Refresh and check the new values before continuing.")
    private static let damaged = Problem(
        "The display backup is unreadable or belongs to a different profile. Changes are disabled.")
    private func backupFile(_ target: DisplayTarget) -> URL { root.appending(path: target.owner + ".json") }
    private func record(_ target: DisplayTarget) throws -> (DisplayBackup?, Data) {
        let url = backupFile(target)
        guard !root.linked, root.canonical.path == root.path, !url.linked else { throw Self.damaged }
        guard url.exists else { return (nil, Data()) }
        guard let bytes = RuntimeCatalog.read(url, limit: 16 << 10),
            let row = try? JSONDecoder().decode(DisplayBackup.self, from: bytes),
            row.owner == target.owner, row.before.valid(for: target.format),
            row.after.valid(for: target.format)
        else { throw Self.damaged }
        return (row, Data(SHA256.hash(data: bytes)))
    }

    func inspect(_ target: DisplayTarget, scope: DisplayScope) throws -> DisplayReview {
        let bytes = try target.read()
        let doc: DisplayDocument
        do { doc = try DisplayDocument(bytes, format: target.format) } catch {
            if scope == .bottle {
                throw Problem("No recognized Mac driver section. Review High Resolution Mode in CrossOver.")
            }
            throw error
        }
        var result = DisplayReview(scope: scope, source: target.format.source)
        result.current = doc.value
        result.owner = target.owner
        result.shared = target.shared
        result.digest = Data(SHA256.hash(data: bytes))
        let (previous, digest) = try record(target)
        result.backupDigest = digest
        if let previous {
            if previous.after == doc.value {
                result.previous = previous.before
            } else {
                result.previousChanged = true
            }
        }
        return result
    }

    func apply(
        _ value: DisplayValue, to target: DisplayTarget, reviewed: DisplayReview,
        recheck: () throws -> Void
    ) throws {
        let fm = FileManager.default
        guard reviewed.blocked == nil, reviewed.owner == target.owner, let original = reviewed.current,
            value != original, value.valid(for: target.format),
            value != .retina(nil) || reviewed.previous == .retina(nil),
            (reviewed.scope == .bottle) == (target.format == .retina)
        else { throw Self.stale }
        guard !root.linked else { throw Self.damaged }
        if !root.exists {
            try fm.createDirectory(
                at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        guard root.directory, root.canonical.path == root.path else { throw Self.damaged }
        let fd = open(root.appending(path: ".lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        try lockForUpdate(
            fd, unavailable: "Display backups unavailable.", busy: "Another display edit is in progress.")
        defer { finishUpdate(fd) }
        let file = target.file
        let handle = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        try lockForUpdate(
            handle, unavailable: "Display file unavailable.", busy: "The display file is in use.")
        defer { finishUpdate(handle) }
        let bytes = try target.read()
        guard Data(SHA256.hash(data: bytes)) == reviewed.digest,
            try record(target).1 == reviewed.backupDigest
        else { throw Self.stale }
        let doc = try DisplayDocument(bytes, format: target.format)
        guard doc.value == original, try doc.encoded(original) == bytes else { throw DisplayDocument.invalid }
        let replacement = try doc.encoded(value)
        guard
            try value == .retina(nil)
                || DisplayDocument(replacement, format: target.format).encoded(original) == bytes
        else { throw DisplayDocument.invalid }

        let backup = backupFile(target)
        let previous = backup.exists ? try Data(contentsOf: backup) : nil
        let row = DisplayBackup(owner: target.owner, before: original, after: value)
        let json = try JSONEncoder().encode(row)
        let temp = file.deletingLastPathComponent().appending(path: ".GameLayers-\(UUID().uuidString).tmp")
        try fm.copyItem(at: file, to: temp)
        var cleanup = true
        defer { if cleanup { try? fm.removeItem(at: temp) } }
        guard temp.file, !temp.linked, try Data(contentsOf: temp) == bytes else { throw Self.stale }
        let staged = open(temp.path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard staged >= 0 else { throw DisplayTarget.unsafe }
        let out = FileHandle(fileDescriptor: staged, closeOnDealloc: true)
        var attributes = stat()
        guard fstat(staged, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
            attributes.st_nlink == 1
        else { throw DisplayTarget.unsafe }
        try out.truncate(atOffset: 0)
        try out.write(contentsOf: replacement)
        try out.synchronize()
        try out.close()
        guard try Data(contentsOf: temp) == replacement else { throw Self.stale }

        try recheck()
        guard try target.read() == bytes, try record(target).1 == reviewed.backupDigest else {
            throw Self.stale
        }
        do {
            try json.write(to: backup, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            guard try record(target).0 == row else { throw Self.damaged }
            // Keep the exact old file until we verify both sides of the atomic exchange.
            guard try target.read() == bytes, renamex_np(temp.path, file.path, UInt32(RENAME_SWAP)) == 0
            else {
                throw Problem("Couldn’t exchange the display file. Verify write access and volume support.")
            }
            guard (try? Data(contentsOf: temp)) == bytes, (try? target.read()) == replacement else {
                if (try? target.read()) != replacement
                    || renamex_np(temp.path, file.path, UInt32(RENAME_SWAP)) != 0
                {
                    cleanup = false
                    throw Problem(
                        "The file changed during the exchange. The prior file was retained beside it as \(temp.lastPathComponent)."
                    )
                }
                throw Self.stale
            }
        } catch {
            if cleanup {
                if let previous {
                    try previous.write(to: backup, options: .atomic)
                } else if backup.file {
                    try fm.removeItem(at: backup)
                }
            }
            throw error
        }
    }
}

extension LibraryService {
    var displayStore: DisplayStore {
        DisplayStore(
            root: management.root.deletingLastPathComponent().canonical.appending(path: "Display Backups"))
    }

    static func displayBlock(_ game: Game, scope: DisplayScope, processes: Set<String>) -> String? {
        if game.running || processes.contains(game.exe.lowercased()) || Processes.busy(processes) {
            return "Quit the game, Windows Steam and EA, then refresh before editing."
        }
        if scope == .bottle
            && processes.contains(where: {
                $0.hasPrefix("wineserver") || $0.hasPrefix("wine64") || $0 == "wine" || $0 == "wine-preloader"
                    || $0 == "crossover" || $0.hasSuffix(".exe")
            })
        {
            return "Quit CrossOver and all Wine sessions before changing bottle HiDPI, then refresh."
        }
        return nil
    }

    private func liveBlock(_ game: Game, scope: DisplayScope) throws -> String? {
        let list = try Processes.list()
        if let reason = Self.displayBlock(game, scope: scope, processes: Set(list.map(\.name))) {
            return reason
        }
        if let exe = game.executable, scope == .game,
            LiveRenderer.inspect(executable: exe, processes: list).state != .idle
        {
            return "The game may still be running. Quit it and refresh."
        }
        return nil
    }

    private func displayTarget(_ game: Game, scope: DisplayScope) throws -> DisplayTarget {
        guard game.present, let exe = game.executable, exe.file, exe.pathExtension.lowercased() == "exe",
            game.bottle.root.appending(path: "drive_c").directory
        else { throw DisplayTarget.offline }
        if scope == .bottle { return try DisplayTarget.find(.retina, bottle: game.bottle.root) }
        guard let format = DisplayFormat.resolve(game.steamID, exe: exe) else {
            throw Problem(
                "No supported display profile for this game. Use the in-game settings or review Bottle HiDPI."
            )
        }
        return try DisplayTarget.find(format, bottle: game.bottle.root)
    }

    private func inspectDisplay(_ game: Game, scope: DisplayScope, inventory: Inventory) throws
        -> DisplayReview
    {
        let target = try displayTarget(game, scope: scope)
        var review = try displayStore.inspect(target, scope: scope)
        review.selection = fingerprint([
            game.id, game.build, game.executable?.path ?? "", game.bottle.root.path,
        ])
        review.bottleCount = inventory.games.filter { $0.bottle.id == game.bottle.id }.count
        review.blocked = try liveBlock(game, scope: scope)
        return review
    }

    package func displayReview(_ game: Game, scope: DisplayScope) throws -> DisplayReview {
        let inventory = try scan()
        let current = try fresh(game, in: inventory)
        return try inspectDisplay(current, scope: scope, inventory: inventory)
    }

    package func applyDisplay(_ value: DisplayValue, for selected: Game, reviewed: DisplayReview) throws {
        let inventory = try scan()
        let game = try fresh(selected, in: inventory)
        let state = try inspectDisplay(game, scope: reviewed.scope, inventory: inventory)
        if let reason = state.blocked { throw Problem(reason) }
        guard state == reviewed else {
            throw Problem("The display review is out of date. Refresh and try again.")
        }
        let target = try displayTarget(game, scope: reviewed.scope)
        try displayStore.apply(value, to: target, reviewed: state) {
            guard try self.displayTarget(game, scope: state.scope) == target,
                try self.liveBlock(game, scope: state.scope) == nil
            else { throw Problem("The game, bottle or running processes changed. Refresh first.") }
        }
    }
}
