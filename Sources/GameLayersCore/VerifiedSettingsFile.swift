import CryptoKit
import Darwin
import Foundation

/// A bounded snapshot and a reversible, single-file commit for local settings editors.
/// The caller defines which values can change and what to save for recovery.
struct VerifiedSettingsFile {
    let file: URL
    let limit: Int
    static let unsafe = Problem("Choose a regular settings file without symbolic or hard links.")
    private static let stale = Problem("The settings or their backup changed. Refresh and review again.")
    private static let damaged = Problem("Check the local settings backup location.")

    func read() throws -> Data {
        // Take a bounded snapshot from one descriptor. A mapped view could change under
        // the comparison if a launcher wrote to the same inode during the review.
        guard file.canonical.path == file.path else { throw Self.unsafe }
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw Self.unsafe }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
            attributes.st_nlink == 1, attributes.st_size > 0, attributes.st_size <= limit,
            let bytes = try handle.read(upToCount: Int(attributes.st_size) + 1),
            bytes.count == attributes.st_size
        else { throw Self.unsafe }
        return bytes
    }

    func commit(
        root: URL, backup: URL, digest: Data, backupDigest: Data,
        prepare: (Data) throws -> (Data, Data), recheck: () throws -> Void
    ) throws {
        let fm = FileManager.default
        func readBackup() throws -> Data? {
            guard !backup.linked else { throw Self.damaged }
            if !backup.exists { return nil }
            return try VerifiedSettingsFile(file: backup, limit: 64 << 10).read()
        }
        func backupUnchanged() throws -> Bool {
            let fingerprint = try readBackup().map { Data(SHA256.hash(data: $0)) } ?? Data()
            return fingerprint == backupDigest
        }
        guard backup.deletingLastPathComponent().path == root.path, !root.linked else { throw Self.damaged }
        if !root.exists {
            try fm.createDirectory(
                at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        guard root.directory, root.canonical.path == root.path else { throw Self.damaged }
        let fd = open(root.appending(path: ".lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        try lockForUpdate(
            fd, unavailable: "Settings backups unavailable.", busy: "Another settings edit is in progress.")
        defer { finishUpdate(fd) }
        let handle = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        try lockForUpdate(
            handle, unavailable: "Settings file unavailable.", busy: "The settings file is in use.")
        defer { finishUpdate(handle) }
        let bytes = try read()
        guard Data(SHA256.hash(data: bytes)) == digest,
            try backupUnchanged()
        else { throw Self.stale }
        let (replacement, json) = try prepare(bytes)
        guard !replacement.isEmpty, replacement.count <= limit, replacement != bytes,
            !json.isEmpty, json.count <= 64 << 10
        else { throw Self.stale }
        let previous = try readBackup()
        let temp = file.deletingLastPathComponent().appending(path: ".GameLayers-\(UUID().uuidString).tmp")
        try fm.copyItem(at: file, to: temp)
        var cleanup = true
        defer { if cleanup { try? fm.removeItem(at: temp) } }
        guard temp.file, !temp.linked, try Data(contentsOf: temp) == bytes else { throw Self.stale }
        let staged = open(temp.path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard staged >= 0 else { throw Self.unsafe }
        let out = FileHandle(fileDescriptor: staged, closeOnDealloc: true)
        var attributes = stat()
        guard fstat(staged, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
            attributes.st_nlink == 1
        else { throw Self.unsafe }
        try out.truncate(atOffset: 0)
        try out.write(contentsOf: replacement)
        try out.synchronize()
        try out.close()
        guard try Data(contentsOf: temp) == replacement else { throw Self.stale }

        try recheck()
        guard try read() == bytes, try backupUnchanged() else {
            throw Self.stale
        }
        do {
            try json.write(to: backup, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            guard try readBackup() == json else { throw Self.damaged }
            // Keep the exact old file until we verify both sides of the atomic exchange.
            guard try read() == bytes, renamex_np(temp.path, file.path, UInt32(RENAME_SWAP)) == 0
            else {
                throw Problem("Couldn’t exchange the settings file. Verify write access and volume support.")
            }
            guard (try? Data(contentsOf: temp)) == bytes, (try? read()) == replacement else {
                if (try? read()) != replacement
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
