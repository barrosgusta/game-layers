import Darwin
import Foundation

/// A build shell can disappear while a Wine server and its clients keep running.
/// Always use the account's macOS directory, even if the inherited folder still works.
package struct LaunchEnvironment: Sendable {
    let overrides: [String: String]

    static var userDirectory: URL? {
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, bytes.count)
        guard length > 1, length <= bytes.count, bytes[0] == 47 else { return nil }
        let path = String(decoding: bytes.prefix(length - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static func variables(_ directory: URL) -> [String: String] {
        let path = directory.path + "/"
        return ["TMPDIR": path, "TMP": path, "TEMP": path]
    }

    /// Run once, before SwiftUI or background tasks start. Never modify the login environment.
    package static func prepareApplication() {
        guard let directory = userDirectory else { return }
        for (key, value) in variables(directory) { setenv(key, value, 1) }
    }

    // Probe again at handoff. Directory permissions alone cannot detect a failed write.
    init(directory: URL? = userDirectory) throws {
        let failure = Problem(
            "macOS couldn’t provide a writable temporary folder. Check free space and folder access, then open Help → System Check and refresh."
        )
        guard let directory else { throw failure }
        let folder = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { throw failure }
        defer { close(folder) }
        var info = stat()
        guard fstat(folder, &info) == 0, info.st_uid == geteuid(),
            info.st_mode & S_IWUSR != 0, info.st_mode & S_IXUSR != 0
        else { throw failure }
        let name = ".game-layers-" + UUID().uuidString
        let file = openat(folder, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw failure }
        defer { close(file) }
        var byte: UInt8 = 0
        guard unlinkat(folder, name, 0) == 0, write(file, &byte, 1) == 1 else { throw failure }
        overrides = Self.variables(directory)
    }

    func process(inheriting base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String]
    {
        var result = base
        result.removeValue(forKey: "CLANG_MODULE_CACHE_PATH")
        result.removeValue(forKey: "SWIFTPM_MODULECACHE_OVERRIDE")
        return result.merging(overrides) { _, checked in checked }
    }
}
