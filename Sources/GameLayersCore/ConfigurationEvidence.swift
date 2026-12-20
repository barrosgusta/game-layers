import CryptoKit
import Foundation

func fingerprint(_ values: [String]) -> String {
    var hash = SHA256()
    for value in values {
        hash.update(data: Data("\(value.utf8.count):".utf8))
        hash.update(data: Data(value.utf8))
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

/// Only keep a count and an opaque comparison key. Steam can leave several profiles on disk.
struct SteamEvidence: Sendable {
    var profiles = 0
    var configured = 0
    var incomplete = false
    var dllOverrides = false
    var limiter = false
    var digest: String?

    static func read(_ steam: URL, app: String) -> Self {
        let root = steam.appending(path: "userdata")
        var result = Self()
        var keys = [String]()
        for user in root.children.sorted(by: { $0.path < $1.path })
        where !user.lastPathComponent.isEmpty
            && user.lastPathComponent.utf8.allSatisfy({ (48...57).contains($0) })
        {
            result.profiles += 1
            let file = user.appending(path: "config/localconfig.vdf")
            guard !root.linked, user.directory, user.appending(path: "config").directory, !file.linked,
                let data = RuntimeCatalog.read(file, limit: 8 << 20),
                let text = String(data: data, encoding: .utf8),
                let value = option(text, app: app)
            else {
                result.incomplete = true
                continue
            }
            if !value.isEmpty { result.configured += 1 }
            if value.localizedCaseInsensitiveContains("WINEDLLOVERRIDES=") { result.dllOverrides = true }
            if FPSReview.containsControl(value) { result.limiter = true }
            keys.append(value)
        }
        if !result.incomplete && !keys.isEmpty { result.digest = fingerprint(keys) }
        return result
    }

    // Read the Steam apps tree only. Controller mappings can contain the very same numeric key.
    // An empty string means no option was found. Malformed or duplicate data stays unknown.
    static func option(_ text: String, app: String) -> String? {
        launchSlot(text, app: app)?.raw
    }

    struct LaunchSlot {
        var raw = ""
        var value: Range<Int>?
        var keyStart: Int?
        var close: Int?
    }

    // UTF-8 byte offsets keep unrelated tokens, comments and line endings intact.
    static func launchSlot(_ text: String, app: String) -> LaunchSlot? {
        let target = ["userlocalconfigstore", "software", "valve", "steam", "apps"]
        var stack = [String]()
        var pending: String?
        var sawApps = false
        var sawGame = false
        var slot = LaunchSlot()
        var keyStart = 0
        let bytes = Array(text.utf8)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            switch byte {
            case 9, 10, 13, 32: continue
            case 47:
                guard index < bytes.count, bytes[index] == 47 else { return nil }
                while index < bytes.count && bytes[index] != 10 { index += 1 }
            case 123:  // {
                guard let key = pending, stack.count < 64 else { return nil }
                if key == "launchoptions", stack == target + [app] { return nil }
                stack.append(key)
                pending = nil
                if stack == target {
                    guard !sawApps else { return nil }
                    sawApps = true
                } else if stack == target + [app] {
                    guard !sawGame else { return nil }
                    sawGame = true
                }
            case 125:  // }
                if stack == target + [app] { slot.close = index - 1 }
                guard pending == nil, stack.popLast() != nil else { return nil }
            case 34:  // quoted token
                let start = index
                while index < bytes.count && bytes[index] != 34 {
                    if bytes[index] == 92 { index += 1 }
                    index += 1
                }
                guard index < bytes.count else { return nil }
                let token = bytes[start..<index]
                index += 1
                if let key = pending {
                    if (stack == target && key == app) || stack + [key] == target { return nil }
                    if key == "launchoptions", stack == target + [app] {
                        guard slot.value == nil else { return nil }
                        slot.value = start..<(index - 1)
                        slot.keyStart = keyStart
                        slot.raw = String(decoding: token, as: UTF8.self)
                    }
                    pending = nil
                } else {
                    keyStart = start - 1
                    pending = String(decoding: token, as: UTF8.self).lowercased()
                }
            default: return nil
            }
        }
        guard sawApps, stack.isEmpty, pending == nil else { return nil }
        return slot
    }
}

struct OverrideEvidence: Sendable {
    var proxies = [String]()
    var files = [String]()
    var rules = [String]()
    var incomplete = false

    static func read(_ game: Game) -> Self {
        var result = Self()
        let names = [
            "d3d8", "d3d9", "d3d10", "d3d10core", "d3d11", "d3d12", "d3d12core", "dxgi",
            "dinput8", "d9mtmetal", "winmm", "version", "xinput1_3", "dsound", "opengl32", "vulkan-1",
        ]
        for name in names.map({ $0 + ".dll" }) + ["dxvk.conf", "dxmt.conf", "d9mt.ini"] {
            let file = game.folder.appending(path: name)
            guard file.exists || file.linked else { continue }
            if name.hasSuffix(".dll") { result.proxies.append(name) }
            guard file.file, let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                size <= 128 << 20, let hash = try? file.digest()
            else {
                result.incomplete = true
                continue
            }
            result.files.append(name + ":" + hash)
        }
        let root = game.bottle.root
        let conf = root.appending(path: "cxbottle.conf").text()
        for row in conf.split(whereSeparator: \.isNewline)
        where row.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("\"winedlloverrides\"") {
            result.rules.append(fingerprint([String(row)]))
        }
        let reg = root.appending(path: "user.reg")
        if reg.exists || reg.linked {
            guard let bytes = RuntimeCatalog.read(reg, limit: 16 << 20),
                let text = String(data: bytes, encoding: .utf8)
            else {
                result.incomplete = true
                return result
            }
            let global = #"software\\wine\\dlloverrides"#
            let local = #"software\\wine\\appdefaults\\"# + game.exe.lowercased() + #"\\dlloverrides"#
            var section = ""
            for row in text.split(whereSeparator: \.isNewline) {
                if row.hasPrefix("[") {
                    section = row.dropFirst().prefix { $0 != "]" }.lowercased()
                } else if section == global || section == local, row.hasPrefix("\"") {
                    let key = row.dropFirst().prefix { $0 != "\"" }.lowercased()
                        .trimmingCharacters(in: CharacterSet(charactersIn: "*"))
                    if names.contains(key) || names.contains(where: { key == $0 + ".dll" }) {
                        result.rules.append(fingerprint([section, String(row)]))
                    }
                }
            }
        }
        return result
    }
}
