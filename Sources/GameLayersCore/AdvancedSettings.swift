import Foundation

package enum AdvancedScope: String, CaseIterable, Sendable, Codable {
    case graphics = "Graphics"
    case environment = "Environment"
    case libraries = "DLL Overrides"
    case launch = "Steam Options"

    package var bottleWide: Bool { self == .graphics || self == .environment }

    package var fields: [AdvancedField] {
        switch self {
        case .graphics:
            return [
                AdvancedField(
                    "CX_GRAPHICS_BACKEND", "Graphics layer", ["auto", "d3dmetal", "dxmt", "dxvk", "wined3d"]),
                AdvancedField("WINEMSYNC", "MSync", ["1", "0"]),
            ]
        case .environment:
            return [
                AdvancedField("MTL_HUD_ENABLED", "Metal HUD", ["1", "0"]),
                AdvancedField("DXVK_HUD", "DXVK HUD", ["fps", "devinfo,fps", "full", "0"]),
                AdvancedField("DXVK_LOG_LEVEL", "DXVK logging", ["none", "error", "warn", "info", "debug"]),
                AdvancedField("D3DM_ENABLE_METALFX", "D3DMetal MetalFX", ["1", "0"]),
                AdvancedField("DXMT_ENABLE_NVEXT", "DXMT NV extensions", ["1", "0"]),
                AdvancedField("D3DM_MAX_FPS", "D3DMetal FPS", []),
                AdvancedField("DXVK_FRAME_RATE", "DXVK FPS", []),
            ]
        case .libraries:
            return [
                "d3d8", "d3d9", "d3d10core", "d3d11", "d3d12", "dxgi", "dinput8", "dsound", "winmm",
                "version", "xinput1_3", "opengl32",
            ].map {
                AdvancedField(
                    $0, $0 + ".dll", ["native,builtin", "builtin,native", "native", "builtin", "disabled"])
            }
        case .launch: return [AdvancedField("LaunchOptions", "Launch options", [])]
        }
    }
}

package struct AdvancedField: Identifiable, Sendable, Equatable {
    package let id: String
    package let name: String
    package let options: [String]
    init(_ key: String, _ name: String, _ options: [String]) {
        id = key
        self.name = name
        self.options = options
    }
    package var rate: Bool { id == "D3DM_MAX_FPS" || id == "DXVK_FRAME_RATE" }
    package func label(_ value: String?) -> String {
        guard let value, !value.isEmpty else {
            return id == "LaunchOptions" ? "None" : "Inherit"
        }
        if id == "CX_GRAPHICS_BACKEND" { return Renderer(value).rawValue }
        if rate { return value + " FPS" }
        switch value {
        case "1": return "On"
        case "0": return "Off"
        case "native,builtin": return "Native then built-in"
        case "builtin,native": return "Built-in then native"
        case "native": return "Native only"
        case "builtin": return "Built-in only"
        case "disabled": return "Disabled"
        case "fps": return "FPS"
        case "devinfo,fps": return "Device and FPS"
        default: return id == "LaunchOptions" ? value : value.capitalized
        }
    }

    package func valid(_ value: String) -> Bool {
        if id == "LaunchOptions" { return Self.safeOptions(value) }
        if rate { return FPSProfile.parse(value) != nil }
        return options.contains(value)
    }

    // Only simple, known game arguments may reach either the editor or the undo record.
    // Never interpret a renderer preference or Steam launch string as an executable.
    package static let flags = [
        "-windowed", "-fullscreen", "-borderless", "-noborder", "-novid", "-nointro", "-dx11", "-dx12",
        "-d3d11", "-d3d12", "-vulkan", "-nosplash", "-skipintro", "-nomemrestrict", "-norestrictions",
    ]
    package static func safeOptions(_ value: String) -> Bool {
        if value.isEmpty { return true }
        guard value.utf8.count <= 256, value.utf8.allSatisfy({ (32...126).contains($0) }),
            value.first != " ", value.last != " "
        else { return false }
        var words = value.lowercased().split(separator: " ").makeIterator()
        var seen = Set<String>()
        while let word = words.next() {
            let flag = String(word)
            let group: String
            switch flag {
            case "-fullscreen", "-windowed": group = "mode"
            case "-dx11", "-dx12", "-d3d11", "-d3d12", "-vulkan": group = "api"
            case "-borderless", "-noborder": group = "border"
            case "-w", "-width", "-h", "-height", "-refresh", "-freq":
                let refresh = flag == "-refresh" || flag == "-freq"
                group = refresh ? "refresh" : flag.hasPrefix("-w") ? "width" : "height"
                guard let argument = words.next(), argument.first != "0",
                    argument.utf8.allSatisfy({ (48...57).contains($0) }),
                    let n = Int(argument), (refresh ? 24...1000 : 360...8192).contains(n)
                else { return false }
            default:
                guard flags.contains(flag) else { return false }
                group = flag
            }
            guard seen.insert(group).inserted else { return false }
        }
        return !(seen.contains("border") && value.lowercased().contains("-fullscreen"))
    }
}

package struct AdvancedChange: Identifiable, Equatable, Sendable {
    package let id: String
    package let before: String
    package let after: String
}

package struct SteamProfileChoice: Identifiable, Equatable, Sendable {
    package let id: String
    package let name: String
}

package struct AdvancedReview: Equatable, Sendable {
    package let scope: AdvancedScope
    package var profiles: [SteamProfileChoice] = []
    package var profileID: String?
    package var fields: [AdvancedField] = []
    package var current: [String: String] = [:]
    package var previous: [String: String]?
    package var notes: [String] = []
    package var blocked: String?
    package var affected = 0
    var owner = ""
    var selection = ""
    var digest = Data()
    var backupDigest = Data()
    // A process change alone must not invalidate a draft or a restore preview.
    package func sameReview(as other: Self) -> Bool {
        var copy = self
        copy.blocked = other.blocked
        return copy == other
    }

    package func changes(to values: [String: String]) -> [AdvancedChange] {
        fields.compactMap { field in
            guard current[field.id] != values[field.id] else { return nil }
            return AdvancedChange(
                id: field.name, before: field.label(current[field.id]), after: field.label(values[field.id]))
        }
    }
    package func valid(_ values: [String: String]) -> Bool {
        values.allSatisfy { key, value in fields.contains { $0.id == key && $0.valid(value) } }
    }
}
