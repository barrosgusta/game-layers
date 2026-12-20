import Foundation
import Testing

@testable import GameLayersCore

@Test func disposableBuildFolderNeverReachesGame() throws {
    let f = try Fixture()
    let build = f.base.appending(path: "build")
    let temporary = f.base.appending(path: "per-user")
    for folder in [build, temporary] {
        try f.fm.createDirectory(at: folder, withIntermediateDirectories: false)
    }
    let inherited = [
        "TMPDIR": build.path, "TMP": build.path, "TEMP": build.path,
        "CLANG_MODULE_CACHE_PATH": build.path, "SWIFTPM_MODULECACHE_OVERRIDE": build.path,
        "HOME": "keep", "PATH": "keep",
    ]
    for _ in 0..<2 {
        let checked = try LaunchEnvironment(directory: temporary)
        let env = checked.process(inheriting: inherited)
        #expect(env["HOME"] == "keep" && env["PATH"] == "keep")
        #expect(!env.values.contains(build.path))
        #expect(checked.overrides.count == 3)
        for key in ["TMPDIR", "TMP", "TEMP"] {
            #expect(checked.overrides[key] == temporary.path + "/")
            #expect(env[key] == checked.overrides[key])
        }
        #expect(try f.fm.contentsOfDirectory(atPath: temporary.path).isEmpty)
        if build.exists { try f.fm.removeItem(at: build) }
    }
    try f.fm.removeItem(at: temporary)
    #expect(throws: Problem.self) { try LaunchEnvironment(directory: temporary) }
    #expect(!temporary.exists)
}

@Test func unsafeTemporaryFoldersBlockLaunchWithoutRevealingPaths() throws {
    let f = try Fixture()
    let file = f.base.appending(path: "private-name")
    let linked = f.base.appending(path: "link")
    try f.write(file, "preserve")
    try f.fm.createSymbolicLink(at: linked, withDestinationURL: f.folder)
    let restricted = f.base.appending(path: "restricted")
    try f.fm.createDirectory(at: restricted, withIntermediateDirectories: false)
    try f.fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: restricted.path)
    defer { try? f.fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: restricted.path) }
    for url in [nil, file, linked, restricted] {
        do {
            _ = try LaunchEnvironment(directory: url)
            Issue.record("Unsafe launch allowed")
        } catch let error as Problem {
            #expect(error.localizedDescription.contains("temporary folder"))
            #expect(!error.localizedDescription.contains(f.base.path))
        }
    }
    #expect(file.text() == "preserve")
    #expect(linked.linked)
}
