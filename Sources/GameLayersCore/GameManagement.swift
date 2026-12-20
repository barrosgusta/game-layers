import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The app keeps a resized, orientation-corrected image, with no source URL or metadata.
package struct BannerImage: Sendable {
    let data: Data
    var key: String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    package var image: CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func prepare(_ file: URL) throws -> Self {
        let badImage = Problem("Choose a single JPEG, PNG or HEIC image up to 16 MiB and 60 megapixels.")
        guard file.isFileURL, !file.linked, let bytes = RuntimeCatalog.read(file, limit: 16 << 20),
            let source = CGImageSourceCreateWithData(bytes as CFData, nil),
            let type = CGImageSourceGetType(source) as String?,
            [UTType.jpeg, .png, .heic].contains(where: { $0.identifier == type }),
            CGImageSourceGetCount(source) == 1,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, width <= 60_000_000 / height,
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2400,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ] as CFDictionary)
        else { throw badImage }
        // Composite transparent pixels on the same dark background as the game banner.
        let w = image.width
        let h = image.height
        guard
            let canvas = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw badImage }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        canvas.setFillColor(red: 0.05, green: 0.09, blue: 0.19, alpha: 1)
        canvas.fill(rect)
        canvas.draw(image, in: rect)
        let data = NSMutableData()
        guard let pixels = canvas.makeImage(),
            let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw badImage }
        CGImageDestinationAddImage(
            target, pixels, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(target), data.length <= 8 << 20 else { throw badImage }
        return Self(data: data as Data)
    }
}

package enum BannerChange: Sendable {
    case keep
    case replace(BannerImage)
    case reset
}

/// Store only the selected bundle path and verification keys. Never copy or interpret shell commands.
package struct GameShortcut: Codable, Equatable, Sendable {
    let path: String
    let installation: String
    let signature: String
    package var name: String { URL(fileURLWithPath: path).lastPathComponent }

    static func inspect(_ app: URL, for game: Game) throws -> Self {
        try game.requireCrossOver()
        let invalid = Problem("Choose an existing CrossOver game shortcut (.app) for this bottle.")
        let plist = app.appending(path: "Contents/Info.plist")
        let binary = app.appending(path: "Contents/MacOS/Menu Helper")
        guard app.isFileURL, app.pathExtension.lowercased() == "app", app.directory,
            app.canonical.path == app.path, plist.canonical.path == plist.path,
            binary.canonical.path == binary.path, binary.file,
            FileManager.default.isExecutableFile(atPath: binary.path),
            let size = try? binary.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0,
            size <= 64 << 20,
            let info = RuntimeCatalog.propertyList(plist),
            info["CFBundlePackageType"] as? String == "APPL",
            info["CFBundleExecutable"] as? String == "Menu Helper",
            let identifier = info["CFBundleIdentifier"] as? String, identifier.hasPrefix("com.codeweavers."),
            let bottle = info["CXHelperAppBottleName"] as? String,
            let target = info["CrossOverHelperCommand"] as? String, !target.isEmpty
        else { throw invalid }
        try require(bottle == game.bottle.name, "This shortcut belongs to a different CrossOver bottle.")
        if let steam = game.steamID {
            let ids = target.groups(#"(?i)(?:steam://(?:rungameid|run)/|-applaunch\s+)([0-9]+)"#)
            try require(ids.allSatisfy { $0.first == steam }, "This shortcut names another Steam game.")
        }
        guard game.present, let exe = game.executable, exe.file,
            game.bottle.root.appending(path: "drive_c").directory
        else {
            throw Problem("Reconnect the game and choose its executable before linking a shortcut.")
        }
        let location = fingerprint([game.id, game.bottle.root.canonical.path, exe.canonical.path])
        return Self(
            path: app.path, installation: location,
            signature: try fingerprint([plist.digest(), binary.digest()]))
    }

    func verified(for game: Game) throws -> URL {
        let url = URL(fileURLWithPath: path)
        let current = try? Self.inspect(url, for: game)
        try require(
            current == self, "The shortcut or installation changed. Choose the app again in Manage Game.")
        return url
    }
}

package struct GameManagement: Sendable, Equatable {
    package var fps: FPSProfile?
    package var favorite = false
    package var shortcut: GameShortcut?
    package var artworkKey: String?
    package var hasArtwork: Bool { artworkKey != nil }
    package var unreadable = false
    package init() {}
}

struct ManagementStore: Sendable {
    private struct Record: Codable {
        let schema: Int
        let owner: String
        let favorite: Bool
        let shortcut: GameShortcut?
        let artwork: String?
        let fps: FPSProfile?
    }
    let root: URL

    func file(_ id: String) -> URL { root.appending(path: fingerprint([id]) + ".json") }
    func image(_ id: String, key: String) -> URL {
        root.appending(path: fingerprint([id]) + "-" + key + ".jpg")
    }

    func load(_ id: String) throws -> GameManagement {
        let url = file(id)
        let problem = Problem("Couldn’t read this game’s local preferences. They will be left untouched.")
        guard !root.linked, root.canonical.path == root.path, !url.linked else { throw problem }
        guard url.exists else { return GameManagement() }
        guard let data = RuntimeCatalog.read(url, limit: 64 << 10),
            let row = try? JSONDecoder().decode(Record.self, from: data), row.schema == 1,
            row.owner == fingerprint([id])
        else { throw problem }
        if let key = row.artwork {
            guard key.utf8.count == 64,
                key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { throw problem }
        }
        var result = GameManagement()
        if let fps = row.fps {
            guard fps.valid else { throw problem }
            result.fps = fps
        }
        result.favorite = row.favorite
        result.shortcut = row.shortcut
        result.artworkKey = row.artwork
        return result
    }

    func artwork(_ id: String, key: String) -> BannerImage? {
        guard (try? load(id).artworkKey) == key else { return nil }
        let url = image(id, key: key)
        guard !url.linked, let data = RuntimeCatalog.read(url, limit: 8 << 20) else { return nil }
        let banner = BannerImage(data: data)
        return banner.key == key ? banner : nil
    }

    func save(
        _ id: String, previous: GameManagement, favorite: Bool, shortcut: GameShortcut?,
        banner: BannerChange, limit: FPSChange = .keep
    ) throws -> GameManagement {
        let fm = FileManager.default
        try require(!root.linked && root.canonical.path == root.path, "Unexpected game preferences location.")
        try fm.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        try lockForUpdate(
            fd, unavailable: "Cannot open game preferences.", busy: "Another game update is in progress.")
        defer { finishUpdate(fd) }
        let saved = try load(id)
        try require(saved == previous, "This game changed. Refresh your library and try again.")
        var next = saved
        if case .set(let profile) = limit {
            try require(profile?.valid != false, "Review the FPS limit.")
            next.fps = profile
        }
        next.favorite = favorite
        next.shortcut = shortcut
        let url = file(id)
        switch banner {
        case .keep: break
        case .reset: next.artworkKey = nil
        case .replace(let value):
            let key = value.key
            let photo = image(id, key: key)
            try require(!photo.linked, "Unexpected artwork link.")
            try value.data.write(to: photo, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: photo.path)
            try require(try photo.digest() == key, "Couldn’t verify the saved image.")
            next.artworkKey = key
        }
        if next == GameManagement() {
            if url.exists { try fm.removeItem(at: url) }
        } else {
            let data = try JSONEncoder().encode(
                Record(
                    schema: 1, owner: fingerprint([id]), favorite: favorite,
                    shortcut: shortcut, artwork: next.artworkKey, fps: next.fps))
            try require(data.count <= 64 << 10, "The selected shortcut path is too long.")
            try data.write(to: url, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        let verified = try load(id)
        try require(verified == next, "Couldn’t verify the preferences. Refresh your library.")
        if let old = saved.artworkKey, old != next.artworkKey {
            let previousFile = image(id, key: old)
            if previousFile.file && !previousFile.linked { try fm.removeItem(at: previousFile) }
        }
        return verified
    }
}

extension LibraryService {
    package func prepareArtwork(_ file: URL) throws -> BannerImage { try BannerImage.prepare(file) }
    package func artwork(for game: Game) -> BannerImage? {
        guard let key = game.management.artworkKey else { return nil }
        return management.artwork(game.id, key: key)
    }
    package func link(_ app: URL, for game: Game) throws -> GameShortcut {
        try GameShortcut.inspect(app, for: game)
    }

    package func manage(_ game: Game, favorite: Bool, shortcut: GameShortcut?, banner: BannerChange) throws
        -> GameManagement
    {
        let current = try fresh(game, in: scan())
        if shortcut != nil { try current.requireCrossOver() }
        if let shortcut, shortcut != game.management.shortcut {
            _ = try shortcut.verified(for: current)
        }
        return try management.save(
            game.id, previous: game.management, favorite: favorite, shortcut: shortcut, banner: banner)
    }

    package func removeEntry(_ game: Game, previous: Settings) throws -> Inventory {
        if let app = game.application {
            var settings = previous
            settings.applications?.removeAll { $0 == app.bundle.path }
            settings.hiddenApplications = Array(Set((previous.hiddenApplications ?? []) + [game.id])).sorted()
            return try update(settings, previous: previous)
        }
        guard game.isCustom, previous.custom.contains(where: { $0.id == game.id }) else {
            throw Problem("Only a custom library entry can be removed.")
        }
        var settings = previous
        settings.custom.removeAll { $0.id == game.id }
        var result = try update(settings, previous: previous)
        // Keep a concurrently edited or damaged record rather than deleting unseen data.
        if game.management != GameManagement() {
            do {
                _ = try management.save(
                    game.id, previous: game.management, favorite: false, shortcut: nil, banner: .reset,
                    limit: .set(nil))
            } catch {
                result.warnings.append(
                    "The entry was removed, but its local preferences couldn’t be cleared.")
            }
        }
        return result
    }

    package func prepareLaunch(for game: Game) throws -> (url: URL, environment: [String: String]) {
        let target = try launchTarget(for: game)
        return (target, try LaunchEnvironment().overrides)
    }

    func launchTarget(for game: Game) throws -> URL {
        let inventory = try scan()
        let current = try fresh(game, in: inventory)
        if let app = current.application {
            try require(
                current.present && !current.running && app.workFolderAvailable != false,
                "Check that the app and its work folder are available and the game is closed.")
            return app.bundle
        }
        try current.requireCrossOver()
        guard let shortcut = current.management.shortcut, shortcut == game.management.shortcut else {
            throw Problem("The linked shortcut changed. Refresh your library.")
        }
        try require(!current.running, "The game appears to be running already.")
        let url = try shortcut.verified(for: current)
        if current.launcher != nil { try HotPursuit.verify(current, settings: inventory.settings) }
        return url
    }
}
