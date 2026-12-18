import Foundation
import Testing

@testable import GameLayersCore

@Test func fingerprintMismatchAlwaysPreventsRestore() throws {
    let f = try Fixture()
    let game = try f.one()
    let snapshot = try f.store.backup(game) {}
    let data = try Data(contentsOf: snapshot.appending(path: "snapshot.json"))
    let record = try JSONDecoder().decode(CacheStore.Record.self, from: data)
    #expect(record.compatibility(game, current: f.store.environment(game)) == .match)
    try f.write(f.cache.appending(path: "shaders.cache/foo"), "new")
    for changed in [
        CacheEnvironment(gpu: "different", runtime: "runtime"),
        CacheEnvironment(gpu: "gpu", runtime: "different"),
    ] {
        var store = f.store
        store.environment = { _ in changed }
        #expect(record.compatibility(game, current: changed).blocked)
        #expect(throws: Problem.self) {
            try store.restore(game, id: snapshot.lastPathComponent, allowUnverified: true) {}
        }
        #expect(f.cache.appending(path: "shaders.cache/foo").text() == "new")
        #expect(try f.one().snapshots.count == 1)
    }
}

@Test func incompleteMetadataRequiresExplicitReview() throws {
    let f = try Fixture()
    let game = try f.one()
    let snapshot = try f.store.backup(game) {}
    let meta = snapshot.appending(path: "snapshot.json")
    var record = try JSONDecoder().decode(CacheStore.Record.self, from: Data(contentsOf: meta))
    #expect(record.compatibility(game, current: CacheEnvironment(gpu: nil, runtime: "runtime")).needsReview)
    record.environment = nil
    record.system = nil
    record.layer = nil
    record.sourceID = nil
    try JSONEncoder().encode(record).write(to: meta)
    let item = try #require(f.one().snapshots.first)
    #expect(item.compatibility.needsReview)
    try f.write(f.cache.appending(path: "shaders.cache/foo"), "new")
    #expect(throws: Problem.self) { try f.store.restore(game, id: item.id) {} }
    _ = try f.store.restore(game, id: item.id, allowUnverified: true) {}
    #expect(f.cache.appending(path: "shaders.cache/foo").text() == "initial")
    #expect(try f.one().snapshots.count == 2)
}

@Test func d9mtFingerprintChangesWithEitherLocalBinary() throws {
    let f = try Fixture()
    let proxy = f.folder.appending(path: "d3d9.dll")
    let bridge = f.folder.appending(path: "d9mtmetal.dll")
    try f.write(proxy, "one")
    try f.write(bridge, "original")
    let game = try f.one()
    let first = try #require(CacheEnvironment.current(game).runtime)
    try f.write(proxy, "two")
    let next = try #require(CacheEnvironment.current(game).runtime)
    #expect(first != next)
    try f.write(bridge, "revised")
    #expect(next != CacheEnvironment.current(game).runtime)
}

@Test func unchangedBackupAvoidsDuplicatesAndRepairsCorruptCoverage() throws {
    let f = try Fixture()
    let game = try f.one()
    let first = try f.store.backup(game) {}
    let repeatCopy = try f.store.backup(game) {}
    #expect(first.canonical.path == repeatCopy.canonical.path)
    #expect(try f.one().snapshots.count == 1)
    try f.write(first.appending(path: "data/shaders.cache/foo"), "corrupt")
    let next = try f.store.backup(game) {}
    #expect(next.lastPathComponent != first.lastPathComponent)
    #expect(next.appending(path: "data/shaders.cache/foo").text() == "initial")
    var changed = f.store
    changed.environment = { _ in CacheEnvironment(gpu: "gpu", runtime: "runtime2") }
    let other = try changed.backup(game) {}
    #expect(other.lastPathComponent != next.lastPathComponent)
    #expect(try f.one().snapshots.count == 3)
}

@Test func changingRuntimeDuringBackupLeavesNoSnapshot() throws {
    let f = try Fixture()
    let game = try f.one()
    var store = f.store
    var runtime = "one"
    store.environment = { _ in CacheEnvironment(gpu: "gpu", runtime: runtime) }
    var calls = 0
    #expect(throws: Problem.self) {
        try store.backup(game) {
            calls += 1
            if calls == 2 { runtime = "two" }
        }
    }
    #expect(try f.one().snapshots.isEmpty)
}
