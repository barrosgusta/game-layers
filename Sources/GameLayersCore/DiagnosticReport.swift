import Foundation

// Build a new document from a short allowlist. Never redact a dump after the fact.
package enum DiagnosticReport {
    private static func validated(_ text: String?, pattern: String) -> String? {
        guard let text, text.utf8.count <= 64,
            text.range(of: pattern, options: .regularExpression) == text.startIndex..<text.endIndex
        else { return nil }
        return text
    }

    static func version(_ text: String?) -> String? {
        validated(
            text,
            pattern:
                #"^(?:Loaded|[0-9]+(?:\.[0-9]+){1,5}(?:b[0-9]{1,3})?(?:-\d+)*(?:-g[0-9a-f]+)?)(?: · x87-capable)?$"#
        )
    }

    static func exitCode(_ text: String?) -> String? {
        validated(text, pattern: #"^0x[0-9A-Fa-f]{8}$"#)
    }

    static func number(_ text: String?) -> String? {
        validated(text, pattern: #"^[0-9]{1,12}$"#)
    }

    private static func layers(_ values: [Renderer], wine: String?, metal: String?) -> String {
        var parts = values.map(\.rawValue)
        if parts.isEmpty { parts.append("Layer unknown") }
        if let value = version(wine) { parts.append("Wine " + value) }
        if let value = version(metal) {
            if let index = parts.firstIndex(of: Renderer.d3dMetal.rawValue) {
                parts[index] += " " + value
            } else {
                parts.append("D3DMetal " + value)
            }
        }
        return parts.joined(separator: ", ")
    }

    package static func markdown(
        game: Game, live: LiveReport?, history: [PlaySession],
        appVersion: String?, backupsOnline: Bool
    ) -> String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let app = version(appVersion) ?? "unknown"
        let source = number(game.steamID).map { "Steam app " + $0 } ?? "Custom entry"
        var lines = [
            "## Game Layers diagnostics", "",
            "- Game Layers \(app) · macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
            "- Installation · " + (game.present ? "available" : "offline"),
        ]
        if let application = game.application {
            lines.append("- " + game.sourceName + (application.version.map { " · " + $0 } ?? ""))
            if let available = application.workFolderAvailable {
                lines.append("- Work folder · " + (available ? "available" : "offline"))
            }
            if case .matched = live?.state { lines.append("- App process matched") }
            lines.append("- Completed observations · \(history.count)")
            return lines.joined(separator: "\n") + "\n"
        }
        lines.append(
            "- " + (game.bottle.isWine ? "Wine · " : "") + source
                + (number(game.build).map { " · build " + $0 } ?? ""))
        if game.isCrossOver {
            lines.append("- Configured layer · \(game.renderer.rawValue)")
            lines.append("- Bottle preference · \(game.bottle.preference.rawValue)")
            lines.append("- MSync · " + (game.bottle.msync ? "enabled" : "disabled"))
        }
        if let live, case .matched = live.state {
            lines.append("- Loaded · " + layers(live.layers, wine: live.wine, metal: live.metal))
        } else {
            lines.append("- Loaded · no confirmed match")
        }
        if game.cache != nil {
            lines.append("- Shader cache · \(game.bytes) bytes")
            let blocked = game.snapshots.filter { $0.compatibility.blocked }.count
            let uncertain = game.snapshots.filter { $0.compatibility.needsReview }.count
            lines.append(
                backupsOnline
                    ? "- Backups · \(game.snapshots.count) total, \(blocked) incompatible, \(uncertain) unverified"
                    : "- Backups · offline")
        }
        lines += ["", "### Observed sessions", ""]
        if history.isEmpty { lines.append("No completed observations.") }
        for session in history.prefix(5) {
            let code = exitCode(session.code) ?? "exit unknown"
            let runtime = layers(session.layers, wine: session.wine, metal: session.metal)
            lines.append("- \(session.duration)s · \(runtime) · \(code)")
        }
        let codes = game.sessions.prefix(5).compactMap { exitCode($0.code) }
        if !codes.isEmpty { lines += ["", "### Recent log exits", "", codes.joined(separator: ", ")] }
        return lines.joined(separator: "\n") + "\n"
    }
}
