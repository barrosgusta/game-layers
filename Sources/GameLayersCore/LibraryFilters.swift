import Foundation

package struct LibraryFilters: Hashable, Sendable {
    package enum Source: String, CaseIterable, Sendable {
        case all = "All Sources"
        case steam = "Steam"
        case custom = "Custom"
        case crossOver = "CrossOver"
        case macOS = "macOS Apps"
        case macNativeGames = "MacNativeGames"
        case wine = "Wine"
    }
    package enum Status: String, CaseIterable, Sendable {
        case all = "Any Status"
        case installed = "Installed"
        case offline = "Offline"
        case running = "Running"
        case unresolved = "Needs Executable"
    }

    package var favorites = false
    package var backups = false
    package var artwork = false
    package var shortcuts = false
    package var source = Source.all
    package var status = Status.all
    package var layer: Renderer?
    package var bottle: String?
    package init() {}

    package var labels: [String] {
        [
            favorites ? "Favorites" : nil, source == .all ? nil : source.rawValue,
            status == .all ? nil : status.rawValue, layer?.rawValue, bottle,
            backups ? "Has Backups" : nil, artwork ? "Custom Artwork" : nil,
            shortcuts ? "Linked Shortcut" : nil,
        ].compactMap { $0 }
    }

    package func apply(_ games: [Game], query: String, running: Set<String>) -> [Game] {
        let words = query.split(whereSeparator: \.isWhitespace)
        if words.isEmpty && self == LibraryFilters() { return games }
        return games.filter { game in
            if favorites && !game.management.favorite { return false }
            if backups && game.snapshots.isEmpty { return false }
            if artwork && !game.management.hasArtwork { return false }
            if shortcuts && game.management.shortcut == nil { return false }
            if let layer, game.application != nil || game.renderer != layer { return false }
            if let bottle, !game.isCrossOver || game.bottle.name != bottle { return false }
            switch source {
            case .all: break
            case .custom: guard game.isCustom else { return false }
            case .steam: guard game.steamID != nil else { return false }
            case .crossOver: guard game.isCrossOver else { return false }
            case .macOS: guard game.application != nil else { return false }
            case .macNativeGames: guard game.application?.isMNG == true else { return false }
            case .wine: guard game.bottle.isWine else { return false }
            }
            switch status {
            case .installed: guard game.present && game.executable != nil else { return false }
            case .offline: guard !game.present else { return false }
            case .running: guard game.running || running.contains(game.id) else { return false }
            case .unresolved: guard game.present && game.executable == nil else { return false }
            case .all: break
            }
            guard !words.isEmpty else { return true }
            let haystack = [
                game.title, game.exe, game.bottle.name, game.application == nil ? game.renderer.rawValue : "",
                game.steamID ?? "", game.sourceName, game.environmentName,
            ]
            .joined(separator: " ")
            return words.allSatisfy { haystack.localizedStandardContains(String($0)) }
        }
    }
}
