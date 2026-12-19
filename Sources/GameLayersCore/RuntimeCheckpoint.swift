import Foundation

package struct RuntimeDifference: Identifiable, Sendable {
    package let id: RuntimePart
    package let before: RuntimeBuild?
    package let after: RuntimeBuild?
    package var changed: Bool { before != after }
    package var binaryChanged: Bool {
        guard let a = before?.digest, let b = after?.digest else { return false }
        return a != b
    }

    package static func compare(_ old: RuntimeRecord?, _ new: RuntimeRecord?) -> [Self] {
        RuntimePart.allCases.compactMap { part in
            let a = old?.parts[part]
            let b = new?.parts[part]
            guard a != nil || b != nil else { return nil }
            return Self(id: part, before: a, after: b)
        }
    }
}

/// Location keys distinguish parallel installs, even when they report the same marketing version.
/// Paths, bundle names, game titles, launch options and play notes are never serialized here.
struct RuntimeCheckpoint: Codable, Equatable, Sendable {
    let schema: Int
    let date: Date
    let records: [String: RuntimeRecord]

    init(_ items: [RuntimeInstallation], date: Date = Date()) {
        self.schema = 1
        self.date = date
        self.records = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.record) })
    }

    var valid: Bool {
        func hash(_ value: String) -> Bool {
            value.utf8.count == 64
                && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard schema == 1, date.timeIntervalSinceReferenceDate.isFinite, !records.isEmpty else {
            return false
        }
        for (id, record) in records {
            guard hash(id), record.complete else { return false }
            switch record.source {
            case .candidate: return false
            case .local: guard record.parts[.proxy] != nil else { return false }
            case .standalone: guard record.parts[.wine] != nil else { return false }
            case .sidecar: guard record.parts[.x87] != nil else { return false }
            default: guard record.app != nil else { return false }
            }
            for build in record.parts.values {
                if let value = build.version, DiagnosticReport.version(value) == nil { return false }
                if let value = build.build, DiagnosticReport.version(value) == nil { return false }
                if let value = build.minimum, ReleaseNumber(value) == nil { return false }
                if let value = build.digest, !hash(value) { return false }
            }
        }
        return true
    }
}

struct RuntimeStore: Sendable {
    let root: URL
    var file: URL { root.appending(path: "RuntimeCheckpoint.json") }
    private let limit = 2 << 20

    func load() throws -> RuntimeCheckpoint? {
        try require(
            root.canonical.path == root.path && !root.linked && !file.linked,
            "Unexpected runtime checkpoint location.")
        guard file.exists else { return nil }
        guard let data = RuntimeCatalog.read(file, limit: limit),
            let saved = try? JSONDecoder().decode(RuntimeCheckpoint.self, from: data), saved.valid
        else {
            throw Problem("Unreadable runtime checkpoint.")
        }
        return saved
    }

    func update(_ value: RuntimeCheckpoint?, previous: RuntimeCheckpoint?) throws {
        let manager = FileManager.default
        try require(!root.linked && root.canonical.path == root.path, "Unexpected runtime checkpoint folder.")
        try manager.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw Problem("Cannot open the checkpoint folder.") }
        defer { close(fd) }
        try require(flock(fd, LOCK_EX | LOCK_NB) == 0, "Another update is in progress.")
        let existing = try load()
        try require(existing == previous, "The checkpoint changed. Refresh before continuing.")
        if let value {
            try require(value.valid, "Couldn’t verify all runtime components.")
            let data = try JSONEncoder().encode(value)
            try require(data.count <= limit, "The runtime inventory is too large.")
            try data.write(to: file, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } else {
            try require(previous != nil, "No checkpoint to remove.")
            try manager.removeItem(at: file)
        }
        let reread = try load()
        try require(reread == value, "Couldn’t verify the checkpoint. Refresh to check its status.")
    }
}
