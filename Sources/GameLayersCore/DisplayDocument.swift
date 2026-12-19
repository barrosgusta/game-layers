import Foundation

package enum WindowMode: String, Codable, Sendable, CaseIterable {
    case fullscreen = "Fullscreen"
    case windowed = "Windowed"
    case borderless = "Borderless"
}

package enum VerticalSync: String, Codable, Sendable, CaseIterable {
    case off = "Off"
    case on = "On"
    case half = "Half rate"
}

package struct RenderSize: Equatable, Codable, Hashable, Sendable {
    package let width: Int
    package let height: Int
    package var label: String { "\(width) × \(height)" }

    package init?(_ width: String, _ height: String) {
        func pixels(_ text: String) -> Int? {
            guard (3...4).contains(text.utf8.count), text.first != "0",
                text.utf8.allSatisfy({ (48...57).contains($0) })
            else { return nil }
            return Int(text)
        }
        guard let x = pixels(width), let y = pixels(height),
            (640...8192).contains(x), (360...8192).contains(y), x * y <= 8192 * 4320
        else { return nil }
        self.width = x
        self.height = y
    }
}

package enum DisplayFormat: String, Codable, Sendable {
    case hotPursuit = "1328660"
    case heat = "1222680"
    case unbound = "1846380"
    case elden = "1245620"
    case redDead = "1174180"
    case retina = "bottle"

    static func resolve(_ appID: String?, exe: URL?) -> Self? {
        if let appID {
            guard let format = Self(rawValue: appID), format != .retina else { return nil }
            return format
        }
        switch exe?.lastPathComponent.lowercased() {
        case "eldenring.exe": return .elden
        case "nfs11remastered.exe": return .hotPursuit
        case "needforspeedheat.exe": return .heat
        case "needforspeedunbound.exe": return .unbound
        case "rdr2.exe": return .redDead
        default: return nil
        }
    }

    var relative: String {
        switch self {
        case .hotPursuit: "Criterion Games/Need for Speed(TM) Hot Pursuit Remastered/config.NFS11Save"
        case .heat: "Need for Speed Heat/settings/PROFILEOPTIONS_profile"
        case .unbound: "Need For Speed(TM) Unbound/settings/PROFILEOPTIONS_profile"
        case .redDead: "Rockstar Games/Red Dead Redemption 2/Settings/system.xml"
        case .elden: "AppData/Roaming/EldenRing/GraphicsConfig.xml"
        case .retina: "user.reg"
        }
    }
    package var source: String { (relative as NSString).lastPathComponent }
    package func code(for mode: WindowMode) -> String {
        switch self {
        case .elden:
            switch mode {
            case .fullscreen: "FULLSCREEN"
            case .windowed: "WINDOW"
            case .borderless: "BORDERLESS"
            }
        case .hotPursuit:
            switch mode {
            case .fullscreen: "0"
            case .borderless: "1"
            case .windowed: "2"
            }
        default:
            switch mode {
            case .fullscreen: "0"
            case .windowed: "1"
            case .borderless: "2"
            }
        }
    }

    func slot(_ mode: WindowMode) -> WindowMode {
        switch self {
        case .elden: mode
        case .redDead where mode == .windowed: .windowed
        default: .fullscreen
        }
    }
    var slots: [WindowMode] { WindowMode.allCases.filter { slot($0) == $0 } }

    fileprivate var keys: (mode: String, sync: String?) {
        switch self {
        case .hotPursuit: ("DisplayMode", "VSync")
        case .heat, .unbound: ("GstRender.FullscreenMode", "GstRender.VSyncEnabled")
        case .elden: ("ScreenMode", nil)
        case .redDead: ("windowed", "vSync")
        case .retina: ("RetinaMode", nil)
        }
    }
    fileprivate func keys(for mode: WindowMode) -> (String, String) {
        switch self {
        case .elden:
            let name =
                mode == .fullscreen ? "FullScreen" : mode == .windowed ? "WindowScreen" : "BorderlessScreen"
            return ("Resolution-\(name)Width", "Resolution-\(name)Height")
        case .redDead:
            let suffix = mode == .windowed ? "Windowed" : ""
            return ("screenWidth" + suffix, "screenHeight" + suffix)
        case .heat, .unbound: return ("GstRender.ResolutionWidth", "GstRender.ResolutionHeight")
        default: return ("Width", "Height")
        }
    }
}

package struct DisplayProfile: Equatable, Sendable, Codable {
    package let format: DisplayFormat
    package var mode: WindowMode
    package var sync: VerticalSync?
    private var sizes: [WindowMode: RenderSize]
    // Parsing and backup validation require a size for every slot used by this format.
    package var size: RenderSize {
        get { sizes[format.slot(mode)]! }
        set { sizes[format.slot(mode)] = newValue }
    }
    package var summary: String {
        size.label + " · " + mode.rawValue + (sync.map { " · VSync " + $0.rawValue.lowercased() } ?? "")
    }
    package var valid: Bool {
        guard format != .retina, Set(sizes.keys) == Set(format.slots),
            (sync == nil) == (format.keys.sync == nil), sync != .half || format == .redDead
        else { return false }
        return sizes.values.allSatisfy { RenderSize(String($0.width), String($0.height)) != nil }
    }

    fileprivate init(format: DisplayFormat, tokens: [String: String]) throws {
        self.format = format
        guard
            let mode = WindowMode.allCases.first(where: { format.code(for: $0) == tokens[format.keys.mode] })
        else { throw DisplayDocument.invalid }
        self.mode = mode
        if let key = format.keys.sync {
            switch tokens[key] {
            case "1": sync = .on
            case "0": sync = .off
            case "2" where format == .redDead: sync = .half
            default: throw DisplayDocument.invalid
            }
        }
        sizes = [:]
        for slot in format.slots {
            let (w, h) = format.keys(for: slot)
            guard let size = RenderSize(tokens[w] ?? "", tokens[h] ?? "") else {
                throw DisplayDocument.invalid
            }
            sizes[slot] = size
        }
    }
    fileprivate var tokens: [String: String] {
        var result = [format.keys.mode: format.code(for: mode)]
        if let sync, let key = format.keys.sync { result[key] = sync == .on ? "1" : sync == .off ? "0" : "2" }
        for (slot, size) in sizes {
            let (w, h) = format.keys(for: slot)
            result[w] = String(size.width)
            result[h] = String(size.height)
        }
        return result
    }
}

package enum DisplayValue: Equatable, Sendable, Codable {
    case game(DisplayProfile)
    case retina(Bool?)
    package var summary: String {
        switch self {
        case .retina(let enabled): enabled.map { $0 ? "HiDPI on" : "HiDPI off" } ?? "HiDPI default"
        case .game(let profile): profile.summary
        }
    }
    func valid(for format: DisplayFormat) -> Bool {
        switch self {
        case .retina: format == .retina
        case .game(let profile): profile.format == format && profile.valid
        }
    }
}

// Patch only the recognized scalar tokens. Keep the original encoding, whitespace, comments,
// line endings, inactive resolutions and every unrelated game or registry setting.
struct DisplayDocument {
    static let invalid = Problem(
        "Unrecognized, incomplete or ambiguous display settings. Check the saved settings in the game or CrossOver."
    )
    let format: DisplayFormat
    let value: DisplayValue
    private let text: String
    private let encoding: String.Encoding
    private let prefix: Data
    private let ranges: [String: NSRange]

    init(_ bytes: Data, format: DisplayFormat) throws {
        self.format = format
        let utf16 = format == .elden && (bytes.starts(with: [255, 254]) || bytes.starts(with: [60, 0]))
        let codec: String.Encoding = utf16 ? .utf16LittleEndian : .utf8
        let bom = Data(
            bytes.prefix(bytes.starts(with: [255, 254]) ? 2 : bytes.starts(with: [239, 187, 191]) ? 3 : 0))
        guard !bytes.isEmpty, bytes.count <= (format == .retina ? 8 << 20 : 512 << 10),
            let input = String(data: bytes.dropFirst(bom.count), encoding: codec),
            !input.contains("\0"), input.data(using: codec) == bytes.dropFirst(bom.count)
        else { throw Self.invalid }
        text = input
        prefix = bom
        encoding = codec
        let raw = input as NSString
        let whole = NSRange(location: 0, length: raw.length)
        func matches(_ pattern: String, in range: NSRange) throws -> [NSTextCheckingResult] {
            try NSRegularExpression(pattern: pattern).matches(in: input, range: range)
        }
        func section(_ header: String) throws -> NSRange {
            let occurrences = try matches(
                "(?im)^" + NSRegularExpression.escapedPattern(for: header) + #"[^\r\n]*"#, in: whole)
            guard occurrences.count == 1 else { throw Self.invalid }
            let suffix = raw.substring(with: occurrences[0].range).dropFirst(header.count).trimmingCharacters(
                in: .whitespaces)
            guard suffix.isEmpty || (format == .retina && suffix.utf8.allSatisfy({ (48...57).contains($0) }))
            else { throw Self.invalid }
            let start = NSMaxRange(occurrences[0].range)
            let remaining = NSRange(location: start, length: raw.length - start)
            let end = try matches(#"(?m)^\["#, in: remaining).first?.range.location ?? raw.length
            return NSRange(location: start, length: end - start)
        }
        var scope = whole
        switch format {
        case .hotPursuit: scope = try section("[Display]")
        case .retina:
            guard input.hasPrefix("WINE REGISTRY Version 2\n") else { throw Self.invalid }
            scope = try section(#"[Software\\Wine\\Mac Driver]"#)
        case .elden, .redDead:
            let tag = format == .elden ? "config" : "video"
            guard !input.contains("<!"), input.contains("<" + tag + ">"), XMLParser(data: bytes).parse(),
                let start = input.range(of: "<" + tag + ">")?.upperBound,
                let end = input.range(of: "</" + tag + ">")?.lowerBound, start < end,
                input.components(separatedBy: "<" + tag + ">").count == 2
            else { throw Self.invalid }
            scope = NSRange(start..<end, in: input)
        default: break
        }

        var keys = [format.keys.mode]
        if let sync = format.keys.sync { keys.append(sync) }
        if format != .retina {
            for slot in format.slots {
                let (w, h) = format.keys(for: slot)
                keys += [w, h]
            }
        }
        var positions = [String: NSRange]()
        var tokens = [String: String]()
        for key in keys {
            let k = NSRegularExpression.escapedPattern(for: key)
            let head: String
            let rest: String
            switch format {
            case .hotPursuit:
                head = "(?im)^[ \\t]*" + k + #"\b"#
                rest = #"[ \t]*=[ \t]*([0-9]+)[ \t]*$"#
            case .heat, .unbound:
                head = "(?im)^[ \\t]*" + k + #"\b"#
                rest = #"[ \t]+([0-9]+)[ \t]*$"#
            case .redDead:
                head = "<" + k + #"\b"#
                rest = #"[ \t]+value="([0-9]+)"[ \t]*/>"#
            case .elden:
                head = "<" + k + #"\b"#
                rest = ">[ \\t]*([0-9A-Z]+)[ \\t]*</" + k + ">"
            case .retina:
                head = #"(?im)^[ \t]*"RetinaMode""#
                rest = #"[ \t]*=[ \t]*"([yn])"[ \t]*$"#
            }
            if format == .retina {
                let driver = raw.substring(with: scope)
                if !driver.localizedCaseInsensitiveContains("RetinaMode") {
                    // Existing Wine sections may inherit the default. Insert one line after
                    // the section metadata so that restore can remove exactly that line.
                    guard let line = try matches(#"^\n(?:#time=[a-fA-F0-9]+\n)?"#, in: scope).first,
                        driver.hasSuffix("\n")
                    else { throw Self.invalid }
                    positions[key] = NSRange(location: NSMaxRange(line.range), length: 0)
                    continue
                }
            }
            let hits = try matches(head + rest, in: scope)
            guard hits.count == 1, try matches(head, in: scope).count == 1 else { throw Self.invalid }
            let location = hits[0].range(at: 1)
            positions[key] = location
            tokens[key] = raw.substring(with: location)
        }
        ranges = positions
        if format == .retina {
            if let token = tokens["RetinaMode"] {
                guard ["y", "n"].contains(token) else { throw Self.invalid }
                value = .retina(token == "y")
            } else {
                value = .retina(nil)
            }
        } else {
            value = .game(try DisplayProfile(format: format, tokens: tokens))
        }
    }

    func encoded(_ next: DisplayValue) throws -> Data {
        guard next.valid(for: format) else { throw Self.invalid }
        let tokens: [String: String]
        switch next {
        case .game(let profile): tokens = profile.tokens
        case .retina(let enabled): tokens = ["RetinaMode": enabled == true ? "y" : "n"]
        }
        let result = NSMutableString(string: text)
        for (key, range) in ranges.sorted(by: { $0.value.location > $1.value.location }) {
            guard let token = tokens[key] else { throw Self.invalid }
            if format == .retina && range.length == 0 {
                if next != .retina(nil) {
                    result.insert("\"RetinaMode\"=\"\(token)\"\n", at: range.location)
                }
            } else if next == .retina(nil) {
                let line = result.lineRange(for: range)
                guard
                    ["\"RetinaMode\"=\"y\"\n", "\"RetinaMode\"=\"n\"\n"].contains(
                        result.substring(with: line))
                else { throw Self.invalid }
                result.deleteCharacters(in: line)
            } else {
                result.replaceCharacters(in: range, with: token)
            }
        }
        guard let body = (result as String).data(using: encoding) else { throw Self.invalid }
        let bytes = prefix + body
        guard try DisplayDocument(bytes, format: format).value == next else { throw Self.invalid }
        return bytes
    }
}
