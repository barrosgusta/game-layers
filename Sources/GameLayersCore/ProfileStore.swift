import Foundation

package enum PlayOutcome: String, CaseIterable, Codable, Sendable {
    case played = "Played successfully"
    case limited = "Played with issues"
    case menu = "Reached the menu only"
    case failed = "Failed to launch"
}

package enum PlayIssue: String, CaseIterable, Codable, Sendable {
    case graphics = "Graphics"
    case controls = "Controls"
    case display = "Display"
    case audio = "Audio"
    case performance = "Performance"
    case crash = "Crash"
    case exit = "Exit"
    case other = "Other"
}

package struct PlayTest: Codable, Equatable, Identifiable, Sendable {
    package let id: UUID
    package let date: Date
    package let outcome: PlayOutcome
    package let issues: Set<PlayIssue>
    package let notes: String
    let configuration: GameConfiguration

    package var issueList: String {
        PlayIssue.allCases.filter(issues.contains).map(\.rawValue).joined(separator: ", ")
    }

    package var setup: String {
        let values = configuration.values
        return [
            values[.build].map { "Build " + $0 }, values[.renderer], values[.msync].map { "MSync " + $0 },
        ]
        .compactMap { $0 }.joined(separator: " · ")
    }

    func validate() throws {
        try require(
            date.timeIntervalSinceReferenceDate.isFinite && configuration.values[.location] != nil,
            "Invalid test configuration.")
        try require(notes.count <= KnownGood.noteLimit && notes.utf8.count <= 8192, "Shorten the notes.")
        try require(outcome != .played || issues.isEmpty, "Choose Played with issues to record a limitation.")
        try require(outcome != .limited || !issues.isEmpty, "Select at least one issue.")
    }
}

package enum ProfileChange: Sendable {
    case record(PlayOutcome, Set<PlayIssue>, String)
    case remove(UUID)
}

/// Keep manual test results separate from both the reference snapshot and the observation log.
struct ProfileStore: Sendable {
    private struct Journal: Codable {
        let schema: Int
        let owner: String
        let tests: [PlayTest]
    }

    let root: URL
    private let byteLimit = 2 << 20

    func file(_ gameID: String) -> URL { root.appending(path: fingerprint([gameID]) + ".json") }

    func load(_ gameID: String) throws -> [PlayTest] {
        let url = file(gameID)
        try require(!root.linked && !url.linked, "Unexpected profile link.")
        guard url.exists else { return [] }
        guard let data = RuntimeCatalog.read(url, limit: byteLimit),
            let saved = try? JSONDecoder().decode(Journal.self, from: data),
            saved.schema == 1, saved.owner == fingerprint([gameID]),
            Set(saved.tests.map(\.id)).count == saved.tests.count
        else { throw Problem("Unreadable or mismatched profile.") }
        for test in saved.tests { try test.validate() }
        return saved.tests
    }

    func update(
        _ gameID: String, configuration: GameConfiguration, previous: [PlayTest],
        change: ProfileChange
    ) throws {
        let manager = FileManager.default
        try require(!root.linked && root.canonical.path == root.path, "Unexpected profile folder.")
        try manager.createDirectory(
            at: root, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw Problem("Cannot open the profile folder.") }
        defer { close(fd) }
        try require(flock(fd, LOCK_EX | LOCK_NB) == 0, "Another profile update is in progress.")
        var tests = try load(gameID)
        try require(tests == previous, "The test history changed. Refresh and review the profile.")
        switch change {
        case .record(let outcome, let issues, let notes):
            let entry = PlayTest(
                id: UUID(), date: Date(), outcome: outcome, issues: issues,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines), configuration: configuration)
            try entry.validate()
            tests.insert(entry, at: 0)
        case .remove(let id):
            guard let index = tests.firstIndex(where: { $0.id == id }) else {
                throw Problem("This test is no longer available.")
            }
            tests.remove(at: index)
        }
        let url = file(gameID)
        if tests.isEmpty {
            try manager.removeItem(at: url)
        } else {
            let data = try JSONEncoder().encode(
                Journal(schema: 1, owner: fingerprint([gameID]), tests: tests))
            try require(
                data.count <= byteLimit, "Test history is full. Remove an older result to make space.")
            try data.write(to: url, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        let saved = try load(gameID)
        try require(saved == tests, "Couldn’t verify the history. Refresh the profile.")
    }
}
