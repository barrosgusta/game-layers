import Foundation

/// Shared by the library and inspector. Configuration alone is never live evidence.
package struct RuntimeSummary: Equatable, Sendable {
    package enum Status: Equatable, Sendable {
        case checking, idle, unavailable, ambiguous, unknown, detected, mixed, mismatch
    }
    package let status: Status
    package let value: String
    package let explanation: String
    package var warning: Bool { [.ambiguous, .mixed, .mismatch].contains(status) }

    package init(game: Game, report: LiveReport?) {
        switch report?.state {
        case nil:
            status = .checking
            value = "Checking…"
            explanation = "Looking for the game process."
        case .idle:
            status = .idle
            value = "Idle"
            explanation = "Open the game to see which graphics libraries load."
        case .unavailable:
            status = .unavailable
            value = "Unavailable"
            if game.executable == nil {
                explanation = "Choose the game executable."
            } else if !game.present {
                explanation = "Reconnect the game drive."
            } else {
                explanation = "Couldn’t verify the process. Refresh to try again."
            }
        case .ambiguous:
            status = .ambiguous
            value = "Multiple matches"
            explanation = "Multiple entries or processes match the executable."
        case .matched:
            let layers = report?.layers ?? []
            value = layers.isEmpty ? "Unknown" : layers.map(\.rawValue).joined(separator: " + ")
            if layers.isEmpty {
                status = .unknown
                explanation = "The process is running with no recognized graphics library."
            } else if layers.count > 1 {
                status = .mixed
                explanation = "Several libraries are loaded. The active renderer is uncertain."
            } else if layers.first != game.renderer && ![.auto, .other, .azimuth].contains(game.renderer) {
                status = .mismatch
                explanation = "The loaded library differs from the configured layer."
            } else {
                status = .detected
                explanation = "Matched the running executable and its loaded graphics library."
            }
        }
    }
}
