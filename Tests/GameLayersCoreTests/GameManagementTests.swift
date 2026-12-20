import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import GameLayersCore

extension Fixture {
    fileprivate var preferences: URL { base.appending(path: "Local/Library.json") }
    fileprivate var storeForGames: ManagementStore {
        ManagementStore(root: base.appending(path: "Local/Game Management"))
    }
    fileprivate var app: URL { base.appending(path: "Example Shortcut.app") }
    fileprivate var helper: URL { app.appending(path: "Contents/MacOS/Menu Helper") }
    fileprivate func serviceForGames() throws -> LibraryService {
        try settings.save(to: preferences)
        return LibraryService(settingsFile: preferences)
    }
    fileprivate func shortcut(bottle: String = "Play", target: String = "steam://rungameid/56789") throws {
        try write(helper, "fixture file only")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let info = [
            "CFBundlePackageType": "APPL", "CFBundleExecutable": "Menu Helper",
            "CFBundleIdentifier": "com.codeweavers.fixture", "CXHelperAppBottleName": bottle,
            "CrossOverHelperCommand": target,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
    }
    fileprivate func image(_ name: String = "Private Photo.png", red: CGFloat = 0.5) throws -> URL {
        let file = base.appending(path: name)
        let context = try #require(
            CGContext(
                data: nil, width: 3200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        )
        context.setFillColor(red: red, green: 0.3, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 3200, height: 800))
        let target = try #require(
            CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(
            target, try #require(context.makeImage()),
            [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: "Private caption"]]
                as CFDictionary)
        #expect(CGImageDestinationFinalize(target))
        return file
    }
}

@Test func favoritesStaySeparateAcrossBottlesAndPreserveLibrarySettings() async throws {
    let f = try Fixture()
    let second = f.base.appending(path: "Bottles/Practice")
    try f.fm.copyItem(at: f.bottle, to: second)
    let service = try f.serviceForGames()
    let original = try Data(contentsOf: f.preferences)
    let games = try await service.scan().games
    #expect(games.count == 2)
    let favorite = try #require(games.first)
    let other = try #require(games.last)
    #expect(favorite.steamID == other.steamID && favorite.id != other.id)
    _ = try await service.manage(favorite, favorite: true, shortcut: nil, banner: .keep)
    let reopened = try await LibraryService(settingsFile: f.preferences).scan()
    #expect(reopened.games.filter { $0.management.favorite }.map(\.id) == [favorite.id])
    #expect(try Data(contentsOf: f.preferences) == original)
    await #expect(throws: Problem.self) {
        try await service.manage(favorite, favorite: false, shortcut: nil, banner: .keep)
    }
    let saved = try #require(reopened.games.first { $0.id == favorite.id })
    _ = try await service.manage(saved, favorite: false, shortcut: nil, banner: .keep)
    #expect(!f.storeForGames.file(saved.id).exists)
}

@Test func combinedFiltersMatchAcrossFieldsAndIncludeObservedRunningGames() throws {
    let f = try Fixture()
    var game = try f.one()
    game.management.favorite = true
    game.management.artworkKey = "sample"
    game.snapshots = [Snapshot(id: "backup", time: "today", bytes: 40, compatibility: .match)]
    var filters = LibraryFilters()
    filters.favorites = true
    filters.artwork = true
    filters.backups = true
    filters.source = .steam
    filters.bottle = game.bottle.name
    filters.layer = game.renderer
    filters.status = .running
    let query = "  d3dmetal   example  56789 Play game.exe "
    #expect(filters.apply([game], query: query, running: []).isEmpty)
    #expect(filters.apply([game], query: query, running: [game.id]).count == 1)
    filters.status = .installed
    #expect(filters.apply([game], query: "example other", running: []).isEmpty)
    #expect(filters.apply([game], query: "", running: []).count == 1)
    filters.shortcuts = true
    #expect(filters.apply([game], query: "", running: []).isEmpty)
    filters.shortcuts = false
    filters.source = .custom
    #expect(filters.apply([game], query: "", running: []).isEmpty)
    filters.source = .all
    filters.layer = .dxmt
    #expect(filters.apply([game], query: "", running: []).isEmpty)
    filters.layer = nil
    filters.bottle = "Another"
    #expect(filters.apply([game], query: "", running: []).isEmpty)
}

@Test func unknownExecutablesAndOfflineEntriesAreDifferentFilters() throws {
    let f = try Fixture()
    try f.write(f.folder.appending(path: "other.exe"), "another")
    f.settings.custom = [
        Entry(
            id: "offline", title: "Offline Demo", executable: f.base.appending(path: "gone.exe").path,
            bottle: "Play")
    ]
    let games = f.scan().games
    var filters = LibraryFilters()
    filters.status = .offline
    filters.source = .custom
    #expect(filters.apply(games, query: "", running: []).map(\.id) == ["offline"])
    filters.status = .unresolved
    filters.source = .all
    #expect(filters.apply(games, query: "", running: []).map(\.steamID) == ["56789"])
    filters.status = .installed
    #expect(filters.apply(games, query: "", running: []).isEmpty)
}

@Test func bannerIsResizedCopiedAndDetachedFromSourceMetadata() async throws {
    let f = try Fixture()
    let service = try f.serviceForGames()
    let source = try f.image()
    let original = try source.digest()
    let image = try await service.prepareArtwork(source)
    #expect(image.image?.width == 2400 && image.image?.height == 600)
    #expect(image.data.range(of: Data("Private caption".utf8)) == nil)
    let game = try #require(try await service.scan().games.first)
    let prefs = try await service.manage(game, favorite: true, shortcut: nil, banner: .replace(image))
    #expect(try source.digest() == original)
    try f.fm.removeItem(at: source)
    let saved = try #require(try await service.scan().games.first)
    let read = await service.artwork(for: saved)
    #expect(read?.key == prefs.artworkKey)
    let file = f.storeForGames.file(game.id)
    #expect(!file.text().contains("Private Photo") && !file.text().contains(game.title))
    let first = f.storeForGames.image(game.id, key: image.key)
    #expect(try f.fm.attributesOfItem(atPath: first.path)[.posixPermissions] as? Int == 0o600)
    let replacement = try await service.prepareArtwork(f.image(red: 0.8))
    _ = try await service.manage(saved, favorite: true, shortcut: nil, banner: .replace(replacement))
    #expect(!first.exists)
    let current = try #require(try await service.scan().games.first)
    _ = try await service.manage(current, favorite: true, shortcut: nil, banner: .reset)
    #expect(!f.storeForGames.image(game.id, key: replacement.key).exists)
    #expect(try f.storeForGames.load(game.id).favorite)
}

@Test func badArtworkCannotReplaceAnExistingImageOrFollowLinks() throws {
    let f = try Fixture()
    let game = try f.one()
    let original = try f.image()
    let image = try BannerImage.prepare(original)
    let store = f.storeForGames
    let prefs = try store.save(
        game.id, previous: GameManagement(), favorite: false, shortcut: nil, banner: .replace(image))
    let fake = f.base.appending(path: "fake.png")
    try f.write(fake, "not an image")
    #expect(throws: Problem.self) { try BannerImage.prepare(fake) }
    let link = f.base.appending(path: "link.jpg")
    try f.fm.createSymbolicLink(at: link, withDestinationURL: original)
    #expect(throws: Problem.self) { try BannerImage.prepare(link) }
    let jpg = store.image(game.id, key: image.key)
    try f.write(jpg, "changed")
    #expect(store.artwork(game.id, key: image.key) == nil)
    try f.fm.removeItem(at: jpg)
    try f.fm.createSymbolicLink(at: jpg, withDestinationURL: original)
    #expect(throws: Problem.self) {
        try store.save(game.id, previous: prefs, favorite: false, shortcut: nil, banner: .replace(image))
    }
    #expect(try BannerImage.prepare(original).key == image.key)
}

@Test func shortcutValidationRoundTripAndUnlinkLeaveOriginalAlone() async throws {
    let f = try Fixture()
    try f.shortcut()
    let service = try f.serviceForGames()
    let game = try #require(try await service.scan().games.first)
    let start = try f.helper.digest()
    let target = try await service.link(f.app, for: game)
    #expect(!f.storeForGames.file(game.id).exists)
    _ = try await service.manage(game, favorite: true, shortcut: target, banner: .keep)
    let saved = try #require(try await service.scan().games.first)
    let launch = try await service.prepareLaunch(for: saved)
    #expect(launch.url.path == f.app.path)
    #expect(launch.environment == (try LaunchEnvironment()).overrides)
    let text = f.storeForGames.file(game.id).text()
    #expect(!text.contains("rungameid"))
    let report = DiagnosticReport.markdown(
        game: saved, live: nil, history: [], appVersion: "0.8.0", backupsOnline: true)
    #expect(!report.contains(f.app.lastPathComponent) && !report.contains(f.base.path))
    var filters = LibraryFilters()
    filters.shortcuts = true
    #expect(filters.apply([saved], query: "", running: []).count == 1)
    _ = try await service.manage(saved, favorite: true, shortcut: nil, banner: .keep)
    await #expect(throws: Problem.self) { try await service.launchTarget(for: saved) }
    #expect(try f.helper.digest() == start)
}

@Test func invalidUnrelatedAndChangedShortcutsAreRejected() async throws {
    let f = try Fixture()
    let service = try f.serviceForGames()
    let game = try #require(try await service.scan().games.first)
    try f.shortcut(bottle: "Other")
    #expect(throws: Problem.self) { try GameShortcut.inspect(f.app, for: game) }
    try f.shortcut(target: "steam://rungameid/123")
    #expect(throws: Problem.self) { try GameShortcut.inspect(f.app, for: game) }
    #expect(throws: Problem.self) { try GameShortcut.inspect(f.folder, for: game) }
    try f.shortcut()
    let approved = try await service.link(f.app, for: game)
    try f.shortcut(target: "changed")
    await #expect(throws: Problem.self) {
        try await service.manage(game, favorite: false, shortcut: approved, banner: .keep)
    }
    try f.shortcut()
    _ = try await service.manage(game, favorite: false, shortcut: approved, banner: .keep)
    let saved = try #require(try await service.scan().games.first)
    try f.write(f.helper, "replacement")
    await #expect(throws: Problem.self) { try await service.launchTarget(for: saved) }
    try f.fm.removeItem(at: f.helper)
    try f.fm.createSymbolicLink(at: f.helper, withDestinationURL: URL(fileURLWithPath: "/bin/true"))
    #expect(throws: Problem.self) { try GameShortcut.inspect(f.app, for: game) }
    try f.fm.removeItem(at: f.helper)
    try f.shortcut()
    try f.fm.removeItem(at: f.folder.appending(path: "Game.exe"))
    await #expect(throws: Problem.self) { try await service.launchTarget(for: saved) }
}

@Test func corruptGamePreferencesAreIsolatedFromTheLibrary() async throws {
    let f = try Fixture()
    let service = try f.serviceForGames()
    let game = try #require(try await service.scan().games.first)
    let file = f.storeForGames.file(game.id)
    try f.write(file, "invalid preferences")
    let saved = try #require(try await service.scan().games.first)
    #expect(saved.management.unreadable)
    await #expect(throws: Problem.self) {
        try await service.manage(saved, favorite: true, shortcut: nil, banner: .keep)
    }
    #expect(file.text() == "invalid preferences")
    try f.fm.removeItem(at: file)
    try f.fm.createSymbolicLink(at: file, withDestinationURL: f.preferences)
    #expect(throws: Problem.self) { try f.storeForGames.load(saved.id) }
}

@Test func removingCustomEntryClearsOwnedCopiesAndKeepsSourceFiles() async throws {
    let f = try Fixture()
    let exe = f.base.appending(path: "Another Game/Another.exe")
    try f.write(exe, "fixture")
    f.settings.custom = [Entry(id: "my-game", title: "Another", executable: exe.path, bottle: "Play")]
    let service = try f.serviceForGames()
    let initial = try await service.scan()
    let other = try #require(initial.games.first { !$0.isCustom })
    await #expect(throws: Problem.self) { try await service.removeEntry(other, previous: initial.settings) }
    let game = try #require(initial.games.first { $0.isCustom })
    try f.shortcut(target: "sample")
    let app = try await service.link(f.app, for: game)
    let source = try f.image()
    let banner = try await service.prepareArtwork(source)
    _ = try await service.manage(game, favorite: true, shortcut: app, banner: .replace(banner))
    let current = try #require(try await service.scan().games.first { $0.isCustom })
    let result = try await service.removeEntry(current, previous: initial.settings)
    #expect(result.games.count == 1 && result.games.first?.id == other.id)
    #expect(source.file && f.helper.file && exe.file)
    #expect(!f.storeForGames.file(game.id).exists)
    #expect(!f.storeForGames.image(game.id, key: banner.key).exists)
}

@Test func updateLockExcludesConcurrentWritersAndReleasesWithDuplicateOpen() throws {
    let f = try Fixture()
    func acquire() throws -> Int32 {
        let fd = open(f.base.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        try lockForUpdate(fd, unavailable: "No folder", busy: "Busy")
        return fd
    }
    let duplicate: Int32
    do {
        let first = try acquire()
        defer { finishUpdate(first) }
        duplicate = dup(first)
        try #require(duplicate >= 0)
        #expect(throws: Problem.self) {
            let second = try acquire()
            finishUpdate(second)
        }
    }
    defer { close(duplicate) }
    let next = try acquire()
    finishUpdate(next)
}
