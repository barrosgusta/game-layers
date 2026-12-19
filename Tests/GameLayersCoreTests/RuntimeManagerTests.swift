import Foundation
import Testing

@testable import GameLayersCore

private func feed(_ items: String) -> Data {
    Data(
        """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel><title>CrossOver Mac Changelog</title>\(items)</channel></rss>
        """.utf8)
}

private func offer(_ version: String, build: String, extra: String = "") -> String {
    """
    <item>\(extra)<description><![CDATA[<p>Example</p>]]></description>
    <enclosure sparkle:version="\(build)" sparkle:shortVersionString="\(version)"/>
    </item>
    """
}

@Test func macFeedIgnoresPreviewChannelsAndSortsBuildsNumerically() throws {
    let release = try CrossOverRelease.parse(
        feed(
            offer(
                "26.10.0", build: "26.10.0.40",
                extra: "<sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>")
                + offer("28.0.0", build: "28.0.0.5", extra: "<sparkle:channel>beta</sparkle:channel>")
                + offer("26.10.0", build: "26.10.0.9") + offer("26.9.0", build: "26.9.0.200")))
    #expect(release.version == "26.10.0")
    #expect(release.requiresNewerSystem)
    #expect(release.status(version: "26.10", build: "26.10.0.40") == .same)
    #expect(release.status(version: "26.10", build: "26.10.0.9") == .rebuild)
    #expect(release.status(version: "26.10", build: nil) == .unknown)
    #expect(release.status(version: "26.10b1", build: nil) == .unknown)
    #expect(release.status(version: "26.9", build: nil) == .update)
    #expect(release.status(version: "27.0", build: nil) == .ahead)
    #expect(release.status(version: "26.10", build: "25.0.0.1") == .unknown)
}

@Test func unsupportedOrMalformedFeedsStayUnknown() {
    let valid = offer("26.0.0", build: "26.0.0.3")
    let unsafe = Data("<!DOCTYPE rss [<!ENTITY id 'bad'>]>".utf8) + feed(valid)
    for data in [
        unsafe, Data(repeating: 1, count: (1 << 20) + 1), feed(valid + "<item>"),
        feed(offer("26.0-beta", build: "26.0.0.3")), feed(offer("26.0.0", build: "28.0.0.3")),
        Data("<rss><channel>\(valid)</channel></rss>".utf8), feed(""),
    ] {
        #expect(throws: Problem.self) { try CrossOverRelease.parse(data) }
    }
    for number in ["-1.2", "2..1", ".0", "21474836489999999.2", "3", "4.0/secret", "3.1b4"] {
        #expect(ReleaseNumber(number) == nil)
    }
}

extension Fixture {
    fileprivate var apps: URL { base.appending(path: "Apps") }
    fileprivate var runtimes: URL { base.appending(path: "Runtimes") }
    fileprivate var storage: URL { base.appending(path: "Local") }
    fileprivate var mainApp: URL { apps.appending(path: "Private Name.app") }
    fileprivate var secondApp: URL { runtimes.appending(path: "Extra.app") }
    fileprivate var runtimeStore: RuntimeStore { RuntimeStore(root: storage) }
    fileprivate func makeBundle(
        _ app: URL, version: String = "26.3", minimum: String = "14.0", metal: String? = "beta"
    ) throws {
        let plist = [
            "CFBundleIdentifier": "com.codeweavers.CrossOver", "CFBundleShortVersionString": version,
            "CFBundleVersion": version + ".0.11", "LSMinimumSystemVersion": minimum,
        ]
        try write(app.appending(path: "Contents/Info.plist"), "")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        let root = app.appending(path: "Contents/SharedSupport/CrossOver")
        try write(root.appending(path: RuntimePart.wine.path), "wine-11.0\0")
        try write(root.appending(path: RuntimePart.dxvk.path), "cxaddon-1.10.3\0")
        if let metal {
            let file = root.appending(path: RuntimePart.metal.path)
            try write(file, metal)
            try write(
                file.deletingLastPathComponent().appending(path: "Resources/Info.plist"),
                "<plist><dict><key>CFBundleShortVersionString</key><string>4.0b4</string></dict></plist>")
        }
    }
    fileprivate func manager() throws -> LibraryService {
        let file = storage.appending(path: "Library.json")
        try settings.save(to: file)
        return LibraryService(
            settingsFile: file, runtimeLocations: RuntimeLocations(applications: [apps], runtimes: runtimes))
    }
}

@Test func separateInstallsAndIdenticalVersionBinaryChanges() async throws {
    let f = try Fixture()
    try f.makeBundle(f.mainApp)
    try f.makeBundle(f.secondApp, metal: "another binary")
    let service = try f.manager()
    let report = try await service.runtimeReview()
    #expect(report.apps.count == 2 && report.canSave)
    let first = try #require(report.apps.first)
    let second = try #require(report.apps.last)
    #expect(first.record.parts[.metal]?.version == "4.0b4")
    #expect(first.record.parts[.dxvk]?.version == "1.10.3")
    let compared = try await service.runtimeReview(installedID: second.id, with: first.id)
    #expect(compared.comparison.filter(\.changed).map(\.id) == [.metal])
    #expect(compared.comparison.contains { $0.binaryChanged })
    #expect(compared.warnings.contains { $0.contains("D3DMetal differs") })
    #expect(compared.risks.first?.notes.contains { $0.contains("D3DMetal differs") } == true)
    #expect(!f.runtimeStore.file.exists)
    await #expect(throws: Problem.self) {
        try await service.runtimeReview(comparing: f.mainApp, with: first.id)
    }
    await #expect(throws: Problem.self) { try await service.runtimeReview(comparing: f.folder) }
    await #expect(throws: Problem.self) { try await service.runtimeReview(installedID: "missing") }
}

@Test func previewWarnsAboutDowngradeOSAndMissingComponents() async throws {
    let f = try Fixture()
    try f.makeBundle(f.mainApp)
    let other = f.base.appending(path: "Candidate.app")
    try f.makeBundle(other, version: "25.0", minimum: "99.0", metal: nil)
    let report = try await f.manager().runtimeReview(comparing: other)
    #expect(report.apps.count == 1)
    #expect(report.warnings.contains { $0.contains("older CrossOver") })
    #expect(report.warnings.contains { $0.contains("macOS 99.0") })
    #expect(report.warnings.contains { $0.contains("D3DMetal was not found") })
    #expect(report.risks.first?.urgent == true)
    #expect(!f.runtimeStore.file.exists)
}

@Test func localCheckpointTracksChangesWithoutSavingNamesPathsOrPlayData() async throws {
    let f = try Fixture()
    try f.makeBundle(f.mainApp)
    let service = try f.manager()
    let initial = try await service.runtimeReview()
    let saved = try await service.saveCheckpoint(reviewed: initial)
    #expect(saved.changes.isEmpty && saved.checkpointDate != nil)
    let text = f.runtimeStore.file.text()
    for secret in [f.base.path, "Private Name", "Example Game", "LaunchOptions", "56789.acf", "ntdll.so"] {
        #expect(!text.contains(secret))
    }
    let attrs = try f.fm.attributesOfItem(atPath: f.runtimeStore.file.path)
    #expect(attrs[.posixPermissions] as? Int == 0o600)
    await #expect(throws: Problem.self) { try await service.saveCheckpoint(reviewed: initial) }
    try f.makeBundle(f.mainApp, metal: "replaced")
    await #expect(throws: Problem.self) { try await service.saveCheckpoint(reviewed: saved) }
    let changed = try await service.runtimeReview()
    #expect(changed.changes.contains { $0.contains("Binary changed") })
    let replacement = try await service.saveCheckpoint(reviewed: changed)
    #expect(replacement.changes.isEmpty)
    await #expect(throws: Problem.self) { try await service.saveCheckpoint(reviewed: saved, remove: true) }
    try f.fm.moveItem(at: f.mainApp, to: f.apps.appending(path: "Moved.app"))
    let moved = try await service.runtimeReview()
    #expect(moved.changes.count == 2)
    #expect(moved.changes.contains { $0.contains("No longer detected") })
    #expect(moved.changes.contains { $0.contains("Newly detected") })
    let removed = try await service.saveCheckpoint(reviewed: moved, remove: true)
    #expect(removed.checkpointDate == nil && !f.runtimeStore.file.exists)
}

@Test func checkpointRejectsBrokenOrLinkedFilesAndOfflineLibrary() async throws {
    let f = try Fixture()
    try f.makeBundle(f.mainApp)
    let service = try f.manager()
    try f.write(f.runtimeStore.file, "malformed")
    let bad = try await service.runtimeReview()
    #expect(bad.checkpointError && !bad.canSave)
    await #expect(throws: Problem.self) { try await service.saveCheckpoint(reviewed: bad, remove: true) }
    #expect(f.runtimeStore.file.text() == "malformed")
    try f.fm.removeItem(at: f.runtimeStore.file)
    try f.fm.createSymbolicLink(at: f.runtimeStore.file, withDestinationURL: f.mainApp)
    #expect(throws: Problem.self) { try f.runtimeStore.load() }
    try f.fm.removeItem(at: f.runtimeStore.file)
    let good = try await service.runtimeReview()
    try f.fm.removeItem(at: f.bottle.appending(path: "dosdevices/d:"))
    let offline = try await service.runtimeReview()
    #expect(!offline.canSave)
    await #expect(throws: Problem.self) { try await service.saveCheckpoint(reviewed: good) }
    #expect(!f.runtimeStore.file.exists)
}

@Test func linkedWineComponentsAreScopedToRecognizedLocations() async throws {
    let f = try Fixture()
    try f.makeBundle(f.mainApp)
    let wine = f.runtimes.appending(path: "One/wine")
    try f.write(wine.appending(path: RuntimePart.wine.path), "wine-11.0\0")
    let link = wine.appending(path: "lib64")
    let framework = f.mainApp.appending(path: "Contents/SharedSupport/CrossOver/lib64")
    try f.fm.createSymbolicLink(at: link, withDestinationURL: framework)
    let service = try f.manager()
    let result = try await service.runtimeReview()
    #expect(result.installations.last?.record.parts[.metal]?.linked == true)
    #expect(result.canSave)
    #expect(result.warnings.contains { $0.contains("linked components") })
    try f.fm.removeItem(at: link)
    let outside = f.base.appending(path: "Outside")
    try f.write(outside.appending(path: RuntimePart.metal.path), "unrelated")
    try f.fm.createSymbolicLink(at: link, withDestinationURL: outside.appending(path: "lib64"))
    let external = try await service.runtimeReview()
    #expect(external.installations.last?.record.parts[.metal]?.digest == nil)
    #expect(!external.canSave)
    try f.fm.removeItem(at: link)
    try f.write(wine.appending(path: "bin/x87sidecar"), "helper")
    let sidecar = try await service.runtimeReview()
    #expect(sidecar.installations.last?.record.source == .sidecar)
    #expect(sidecar.canSave)
}

@Test func preflightKeepsSteamEvidenceAndKnownGoodSeparate() throws {
    let f = try Fixture()
    var game = try f.one()
    game.launcher = .original
    var options = SteamEvidence()
    options.profiles = 2
    options.configured = 1
    let result = RuntimeRisk.assess(
        game, siblings: 3, saved: true, tested: true, incomplete: false, options: options,
        candidate: nil, changes: [])
    #expect(result.urgent)
    #expect(result.notes.contains { $0.contains("pinned helpers") })
    #expect(result.notes.contains { $0.contains("Known Good") })
    #expect(result.notes.contains { $0.contains("3 games") })
    game.launcher = nil
    let other = RuntimeRisk.assess(
        game, siblings: 1, saved: false, tested: false, incomplete: false, options: options,
        candidate: nil, changes: [])
    #expect(other.notes.contains { $0.contains("signed-in Steam account") })
    #expect(!other.urgent)
}

@Test func localD9MTIsDeduplicatedAndSidecarChangesAreVisible() throws {
    let f = try Fixture()
    try f.write(f.folder.appending(path: "d3d9.dll"), "proxy")
    try f.write(f.folder.appending(path: "d9mtmetal.dll"), "bridge")
    let game = try f.one()
    let entries = RuntimeInstallation.scan(games: [game, game], applications: [], runtimes: f.runtimes)
    #expect(entries.count == 1)
    #expect(entries.first?.record.source == .local)
    let previous = entries.first?.record
    try f.fm.removeItem(at: f.folder.appending(path: "d9mtmetal.dll"))
    let changed = RuntimeInstallation.scan(games: [game], applications: [], runtimes: f.runtimes)
    #expect(
        RuntimeDifference.compare(previous, changed.first?.record).filter(\.changed).map(\.id) == [.bridge])
}
