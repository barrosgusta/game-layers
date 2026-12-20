import Foundation
import Testing

@testable import GameLayersCore

private let exe = URL(fileURLWithPath: "/Games/Example/Game.exe")
private let shared = "/CrossOver/lib64/apple_gptk/external/libd3dshared.dylib"

@Test func processNamesHandleWindowsPathsAndSpaces() throws {
    let process = try #require(ProcessEntry(#" 501   32 C:\Arcade\Example Game.exe"#))
    #expect(process.uid == 501 && process.pid == 32)
    #expect(process.name == "example game.exe")
    #expect(ProcessEntry("no PID") == nil)
}

@Test func exactExecutableAndOwnerRequired() throws {
    let process = try #require(ProcessEntry(#"501 32 C:\Example\Game.exe"#))
    let helper = try #require(ProcessEntry("501 88 /bin/Launcher.exe"))
    let otherUser = try #require(ProcessEntry("502 91 /bin/Game.exe"))
    let entries = [process, helper, otherUser]
    let result = LiveRenderer.inspect(executable: exe, processes: entries, user: 501) { pid in
        #expect(pid == 32)
        return ["/Games/Other/Game.exe", "/lib/dxvk/x86_64-windows/d3d11.dll"]
    }
    #expect(result.state == .idle)
    #expect(result.layers.isEmpty)
    #expect(
        LiveRenderer.inspect(executable: exe, processes: entries, user: 501) { _ in nil }.state
            == .unavailable)
}

@Test func multipleMatchingProcessesAreAmbiguous() throws {
    let matches = ["501 32 Game.exe", "501 88 /bin/wine64-preloader"].compactMap { ProcessEntry($0[...]) }
    let result = LiveRenderer.inspect(executable: exe, processes: matches, user: 501) { _ in [exe.path] }
    #expect(result.state == .ambiguous)
    #expect(result.layers.isEmpty)
}

@Test func genericBridgeAndCacheAreInsufficient() {
    let report = LiveRenderer.classify(
        pid: 22,
        files: [
            shared, "/game/d3d9.dll", "/game/dxgi.dll", "/lib/dxmt/x86_64-unix/winemetal.so",
            "/cache/dxmt/Game.exe/shaders.db",
        ], executable: exe)
    #expect(report.layers.isEmpty)
}

@Test func sharedModulesDoNotOverrideD3DDrivers() {
    let dxvk = LiveRenderer.classify(
        pid: 11,
        files: [
            shared, "/lib/dxvk/x86_64-windows/d3d11.dll",
            "/lib/wine/x86_64-windows/wined3d.dll",
        ], executable: exe)
    #expect(dxvk.layers == [.dxvk])
    let d9mt = LiveRenderer.classify(
        pid: 12, files: ["/lib/wine/d9mtmetal.so", "/lib/dxmt/i386-windows/winemetal.dll"], executable: exe)
    #expect(d9mt.layers == [.d9mt])
    let dxmt = LiveRenderer.classify(
        pid: 13, files: [shared, "/lib/dxmt/i386-windows/d3d11.dll"], executable: exe)
    #expect(dxmt.layers == [.dxmt])
    let wine = LiveRenderer.classify(
        pid: 14, files: [shared, "/lib/wine/x86_64-windows/wined3d.dll"], executable: exe)
    #expect(wine.layers == [.wine])
}

@Test func observedLayersKeepConflictingEvidence() {
    let report = LiveRenderer.classify(
        pid: 11,
        files: [
            "/lib/apple_gptk/wine/x86_64-windows/d3d12.dll",
            "/lib/dxmt/x86_64-windows/d3d11.dll",
        ], executable: exe)
    #expect(report.layers == [.d3dMetal, .dxmt])
}

@Test func temporaryRuntimeMetadata() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let resources = folder.appending(path: "Resources")
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "ntdll.so")
    try Data("prefixwine-11.0-8726-g2e2f5fca349\0".utf8).write(to: file)
    #expect(RuntimeCatalog.wineVersion(file) == "11.0-8726-g2e2f5fca349")
    try Data("wine-10.0-bogus\0".utf8).write(to: file)
    #expect(RuntimeCatalog.wineVersion(file) == nil)
    let plist = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleVersion": "4.0b4"], format: .binary, options: 0)
    try plist.write(to: resources.appending(path: "version.plist"))
    #expect(RuntimeCatalog.metalVersion(folder) == "4.0b4")
    try Data("D9MT_ASYNC\0D9MT_PSO_PREWARM\0".utf8).write(to: file)
    #expect(RuntimeCatalog.isD9MT(file))
    try Data("D9MT_ASYNC\0".utf8).write(to: file)
    #expect(!RuntimeCatalog.isD9MT(file))
}

@Test func largeMappingScanIncludesModulesBeyondOriginalLimit() throws {
    let metal = "/Runtime/D3DMetal.framework/D3DMetal"
    let paths = LiveRenderer.collect { index in
        if index == 40553 { return .end }
        let file = index == 1 ? exe.path : index == 40552 ? metal : nil
        return .mapping(index, 1, file)
    }
    let files = try #require(paths)
    #expect(files == [exe.path, metal])
    #expect(LiveRenderer.classify(pid: 10, files: files, executable: exe).layers == [.d3dMetal])
}

@Test func incompleteRegionScansNeverReturnPartialEvidence() {
    for invalid in [
        LiveRenderer.Region.failed, .mapping(0, 1, nil), .mapping(2, 0, nil),
        .mapping(.max, 1, nil),
    ] {
        let files = LiveRenderer.collect { $0 == 0 ? .mapping(0, 1, exe.path) : invalid }
        #expect(files == nil)
    }
    #expect(LiveRenderer.collect { _ in .end } == nil)
    #expect(LiveRenderer.collect { .mapping($0, 1, nil) } == nil)
}
