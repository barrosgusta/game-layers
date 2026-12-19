import Foundation
import Testing

@testable import GameLayersCore

private let race =
    "[Display]\r\nDisplayMode=1\r\nVSync=0\r\nWidth=1920\r\nHeight=1080\r\n[Graphics]\r\nValue=private-option\r\n"
private let frost =
    "GstRender.FullscreenMode 1\nGstRender.ResolutionScale 0.650000\nGstRender.ResolutionHeight 900\nGstRender.ResolutionWidth 1600\nGstRender.VSyncEnabled 1\n"
private let registry =
    "WINE REGISTRY Version 2\n\n[Software\\\\Wine\\\\Mac Driver] 123\n#time=123\n\"RetinaMode\"=\"y\"\n\n[Other]\n\"RetinaMode\"=\"n\"\n\"Private\"=\"user-text\"\n"
private let rpg = """
    <?xml version="1.0" encoding="UTF-16" ?>
    <config><ScreenMode>BORDERLESS</ScreenMode>
    <Resolution-WindowScreenWidth>800</Resolution-WindowScreenWidth>
    <Resolution-WindowScreenHeight>450</Resolution-WindowScreenHeight>
    <Resolution-FullScreenWidth>1280</Resolution-FullScreenWidth>
    <Resolution-FullScreenHeight>720</Resolution-FullScreenHeight>
    <Resolution-BorderlessScreenWidth>1920</Resolution-BorderlessScreenWidth>
    <Resolution-BorderlessScreenHeight>1080</Resolution-BorderlessScreenHeight>
    <QualitySetting>CUSTOM</QualitySetting></config>
    """
private let western = """
    <?xml version="1.0" encoding="UTF-8"?>
    <settings><video>
    <screenWidth value="3840" />
    <screenHeight value="2160" />
    <screenWidthWindowed value="1600" />
    <screenHeightWindowed value="900" />
    <windowed value="0" />
    <vSync value="1" />
    <outputIndex value="7" />
    </video></settings>
    """

extension DisplayDocument {
    fileprivate func profile() throws -> DisplayProfile {
        guard case .game(let item) = value else { throw Self.invalid }
        return item
    }
}

extension Fixture {
    fileprivate var player: URL { bottle.appending(path: "drive_c/users/Player") }
    fileprivate var documents: URL { player.appending(path: "Documents") }
    fileprivate var displays: DisplayStore { DisplayStore(root: base.appending(path: "Display Backups")) }
    fileprivate func target() throws -> DisplayTarget {
        try write(documents.appending(path: DisplayFormat.hotPursuit.relative), race)
        return try DisplayTarget.find(.hotPursuit, bottle: bottle)
    }
}

@Test func pixelBoundsRejectInvalidInput() throws {
    for value in ["-10", "+720", "0", "1", "800 ", "99999", "０９００", "123.0", "0128", "1080\n", "10_80"] {
        #expect(RenderSize("1920", value) == nil)
    }
    #expect(RenderSize("640", "360") != nil && RenderSize("8192", "4320") != nil)
    #expect(RenderSize("639", "360") == nil && RenderSize("1024", "359") == nil)
    #expect(RenderSize("8192", "8192") == nil && RenderSize("9000", "1024") == nil)
}

@Test func hotPursuitKeepsLineEndingsBOMAndPrivateFields() throws {
    let original = Data([239, 187, 191]) + Data(race.utf8)
    let doc = try DisplayDocument(original, format: .hotPursuit)
    var profile = try doc.profile()
    #expect(profile.mode == .borderless)
    profile.mode = .windowed
    profile.sync = .on
    profile.size = try #require(RenderSize("2560", "1440"))
    let result = try doc.encoded(.game(profile))
    #expect(
        result == Data([239, 187, 191])
            + Data(
                race.replacingOccurrences(of: "DisplayMode=1", with: "DisplayMode=2")
                    .replacingOccurrences(of: "VSync=0", with: "VSync=1").replacingOccurrences(
                        of: "1920", with: "2560"
                    )
                    .replacingOccurrences(of: "1080", with: "1440").utf8))
    #expect(try DisplayDocument(result, format: .hotPursuit).encoded(doc.value) == original)
}

@Test func frostbiteProfilesKeepRenderScaleAndIndependentModes() throws {
    for format in [DisplayFormat.heat, .unbound] {
        let doc = try DisplayDocument(Data(frost.utf8), format: format)
        var profile = try doc.profile()
        #expect(profile.mode == .windowed && profile.sync == .on)
        for mode in WindowMode.allCases {
            profile.mode = mode
            profile.sync = .off
            let result = try doc.encoded(.game(profile))
            let text = String(decoding: result, as: UTF8.self)
            #expect(text.contains("GstRender.ResolutionScale 0.650000\n"))
            #expect(text.contains("GstRender.FullscreenMode " + format.code(for: mode)))
            #expect(try DisplayDocument(result, format: format).encoded(doc.value) == Data(frost.utf8))
        }
    }
}

@Test func xmlOverridesChangeOnlyTheRequestedSizeSlot() throws {
    for prefix in [Data(), Data([255, 254])] {
        let bytes = prefix + (try #require(rpg.data(using: .utf16LittleEndian)))
        let doc = try DisplayDocument(bytes, format: .elden)
        var profile = try doc.profile()
        #expect(profile.sync == nil && profile.size.label == "1920 × 1080")
        profile.mode = .windowed
        #expect(profile.size.label == "800 × 450")
        profile.size = try #require(RenderSize("1600", "900"))
        let result = try doc.encoded(.game(profile))
        let changed = try #require(String(data: result.dropFirst(prefix.count), encoding: .utf16LittleEndian))
        #expect(changed.contains("<ScreenMode>WINDOW</ScreenMode>"))
        #expect(changed.contains("BorderlessScreenWidth>1920<"))
        #expect(changed.contains("FullScreenHeight>720<"))
        #expect(try DisplayDocument(result, format: .elden).encoded(doc.value) == bytes)
        profile.sync = .off
        #expect(throws: Problem.self) { try doc.encoded(.game(profile)) }
    }
    let xml = try DisplayDocument(Data(western.utf8), format: .redDead)
    var profile = try xml.profile()
    profile.mode = .windowed
    #expect(profile.size.label == "1600 × 900")
    profile.sync = .half
    profile.size = try #require(RenderSize("1280", "720"))
    let result = try xml.encoded(.game(profile))
    let text = String(decoding: result, as: UTF8.self)
    #expect(
        text.contains(#"<screenWidth value="3840" />"#)
            && text.contains(#"<screenWidthWindowed value="1280" />"#))
    #expect(text.contains(#"<vSync value="2" />"#))
    #expect(try DisplayDocument(result, format: .redDead).encoded(xml.value) == Data(western.utf8))
}

@Test func unsupportedOrAmbiguousDisplayFilesAreReadOnly() {
    for bad in [
        race.replacingOccurrences(of: "VSync=0", with: "VSync=0\r\nVSync=2"),
        race.replacingOccurrences(of: "DisplayMode=1", with: "DisplayMode=5"),
        race.replacingOccurrences(of: "Height=1080", with: "Height=1080; other"),
        race.replacingOccurrences(of: "[Display]", with: "[Sound]"), race + "[Display]\r\n", race + "\0",
    ] {
        #expect(throws: Problem.self) { try DisplayDocument(Data(bad.utf8), format: .hotPursuit) }
    }
    for bad in [
        western + western, "<!DOCTYPE doc>" + western, western.replacingOccurrences(of: "</video>", with: ""),
        western.replacingOccurrences(of: "<windowed", with: "<windowed/><windowed"),
    ] {
        #expect(throws: Problem.self) { try DisplayDocument(Data(bad.utf8), format: .redDead) }
    }
    for bad in [
        "", "invalid", registry.replacingOccurrences(of: "\"y\"", with: "\"maybe\""),
        registry.replacingOccurrences(of: "[Other]", with: ""),
        registry.replacingOccurrences(of: "Mac Driver", with: "Other"),
    ] {
        #expect(throws: Problem.self) { try DisplayDocument(Data(bad.utf8), format: .retina) }
    }
}

@Test func explicitBottleHiDPIBackupAndRestoreAreScoped() throws {
    let f = try Fixture()
    let file = f.bottle.appending(path: "user.reg")
    try f.write(file, registry)
    let target = try DisplayTarget.find(.retina, bottle: f.bottle)
    let store = f.displays
    let review = try store.inspect(target, scope: .bottle)
    #expect(review.current == .retina(true))
    try store.apply(.retina(false), to: target, reviewed: review) {}
    #expect(file.text() == registry.replacingOccurrences(of: "\"y\"", with: "\"n\""))
    #expect(Bottle(root: f.bottle).highResolution == false)
    let backup = try #require(store.root.children.first(where: { $0.pathExtension == "json" }))
    #expect(!backup.text().contains("user-text") && !backup.text().contains(f.base.path))
    let changed = try store.inspect(target, scope: .bottle)
    #expect(changed.previous == .retina(true))
    try store.apply(try #require(changed.previous), to: target, reviewed: changed) {}
    #expect(file.text() == registry)
    #expect(try store.inspect(target, scope: .bottle).previous == .retina(false))
}

@Test func displayReceiptPreservesUnrelatedEditsAndRejectsConflictingOnes() throws {
    let f = try Fixture()
    let target = try f.target()
    let store = f.displays
    let initial = try store.inspect(target, scope: .game)
    guard case .game(var edited) = initial.current else { throw DisplayDocument.invalid }
    edited.sync = .on
    try store.apply(.game(edited), to: target, reviewed: initial) {}
    #expect(throws: Problem.self) { try store.apply(.game(edited), to: target, reviewed: initial) {} }
    let url = try #require(store.root.children.first(where: { $0.pathExtension == "json" }))
    #expect(!url.text().contains("private-option") && !url.text().contains("Player"))
    try f.write(
        target.file, target.file.text().replacingOccurrences(of: "private-option", with: "new-option"))
    let changed = try store.inspect(target, scope: .game)
    try store.apply(try #require(changed.previous), to: target, reviewed: changed) {}
    #expect(target.file.text() == race.replacingOccurrences(of: "private-option", with: "new-option"))
    try f.write(target.file, race.replacingOccurrences(of: "Height=1080", with: "Height=720"))
    let conflict = try store.inspect(target, scope: .game)
    #expect(conflict.previous == nil && conflict.previousChanged)
    try f.write(url, "corrupt")
    #expect(throws: Problem.self) { try store.inspect(target, scope: .game) }
    #expect(throws: Problem.self) { try store.apply(.game(edited), to: target, reviewed: conflict) {} }
    #expect(url.text() == "corrupt")
}

@Test func recheckCatchesConcurrentDisplayEditsAndRunningProcesses() throws {
    let f = try Fixture()
    let target = try f.target()
    let store = f.displays
    let initial = try store.inspect(target, scope: .game)
    guard case .game(var edited) = initial.current else { throw DisplayDocument.invalid }
    edited.mode = .fullscreen
    let next = DisplayValue.game(edited)
    #expect(throws: Problem.self) {
        try store.apply(next, to: target, reviewed: initial) { throw Problem("Busy") }
    }
    #expect(target.file.text() == race)
    #expect(throws: Problem.self) {
        try store.apply(next, to: target, reviewed: initial) { try f.write(target.file, race + "New=1\r\n") }
    }
    #expect(target.file.text() == race + "New=1\r\n")
    #expect(store.root.children.isEmpty)
    let game = try f.one()
    for process in ["game.exe", "steam.exe", "eadesktop.exe"] {
        #expect(LibraryService.displayBlock(game, scope: .game, processes: [process]) != nil)
    }
    for process in ["wine64-preloader", "wineserver", "crossover", "another.exe"] {
        #expect(LibraryService.displayBlock(game, scope: .bottle, processes: [process]) != nil)
    }
    #expect(LibraryService.displayBlock(game, scope: .bottle, processes: []) == nil)
}

@Test func displayRejectsSymlinksHardlinksAndMultipleProfiles() throws {
    let f = try Fixture()
    let target = try f.target()
    let link = f.base.appending(path: "also-used")
    try f.fm.linkItem(at: target.file, to: link)
    #expect(throws: Problem.self) { try target.read() }
    try f.fm.removeItem(at: target.file)
    try f.fm.createSymbolicLink(at: target.file, withDestinationURL: link)
    #expect(throws: Problem.self) { try DisplayTarget.find(.hotPursuit, bottle: f.bottle) }
    try f.fm.removeItem(at: target.file)
    try f.write(target.file, race)
    try f.write(
        f.bottle.appending(path: "drive_c/users/Other/Documents/" + DisplayFormat.hotPursuit.relative), race)
    #expect(throws: Problem.self) { try DisplayTarget.find(.hotPursuit, bottle: f.bottle) }
    #expect(link.text() == race)
}

@Test func displayUsesMappedDocumentsAndCustomExecutableInSelectedBottle() throws {
    let f = try Fixture()
    let home = f.base.appending(path: "Home")
    let shared = home.appending(path: "Documents")
    try f.write(shared.appending(path: DisplayFormat.heat.relative), frost)
    try f.fm.createDirectory(at: f.player, withIntermediateDirectories: true)
    try f.fm.createSymbolicLink(at: f.documents, withDestinationURL: shared)
    #expect(try DisplayTarget.find(.heat, bottle: f.bottle, home: home).shared)
    #expect(throws: Problem.self) { try DisplayTarget.find(.heat, bottle: f.bottle, home: f.base) }
    let exe = f.folder.appending(path: "ELDENRING.EXE")
    #expect(DisplayFormat.resolve(nil, exe: exe) == .elden)
    #expect(DisplayFormat.resolve("12345", exe: exe) == nil)
    #expect(DisplayFormat.resolve(nil, exe: f.folder.appending(path: "unknown.exe")) == nil)
    #expect(throws: Problem.self) { try DisplayTarget.find(.elden, bottle: f.bottle, home: home) }
    let local = f.player.appending(path: DisplayFormat.elden.relative)
    try f.write(local, "fixture")
    #expect(try DisplayTarget.find(.elden, bottle: f.bottle, home: home).file.path == local.canonical.path)
}

@Test func inheritedHiDPIRestoresByRemovingOnlyTheInsertedKey() throws {
    let f = try Fixture()
    let file = f.bottle.appending(path: "user.reg")
    let inherited = registry.replacingOccurrences(
        of: "\"RetinaMode\"=\"y\"\n", with: "\"AllowSetGamma\"=dword:00000000\n")
    try f.write(file, inherited)
    let target = try DisplayTarget.find(.retina, bottle: f.bottle)
    let store = f.displays
    let before = try store.inspect(target, scope: .bottle)
    #expect(before.current == .retina(nil))
    try store.apply(.retina(true), to: target, reviewed: before) {}
    let enabled = try store.inspect(target, scope: .bottle)
    #expect(enabled.previous == .retina(nil) && enabled.current == .retina(true))
    #expect(file.text().contains("\"AllowSetGamma\"=dword:00000000"))
    try store.apply(.retina(nil), to: target, reviewed: enabled) {}
    #expect(file.text() == inherited)
    #expect(Bottle(root: f.bottle).inheritsResolution)
}
