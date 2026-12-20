import Foundation

/// A client can block a launch while saving or clearing a preference is still safe.
package enum FPSBlocker: Equatable, Sendable {
    case game, limiter, steam, ea, bothClients, bottle, steamOptions, bothSettings

    package var isRunning: Bool {
        switch self {
        case .game, .limiter, .steam, .ea, .bothClients: true
        case .bottle, .steamOptions, .bothSettings: false
        }
    }

    static func running(exe: String, steam: Bool, processes: Set<String>) -> Self? {
        if processes.contains(exe.lowercased()) { return .game }
        if !processes.isDisjoint(with: ["framepacer.exe", "framepacer", "rtss.exe", "dynamicfpslimiter.exe"])
        {
            return .limiter
        }
        guard steam else { return nil }
        let ea = Processes.eaRunning(processes)
        if processes.contains("steam.exe") { return ea ? .bothClients : .steam }
        return ea ? .ea : nil
    }

    package var title: String {
        switch self {
        case .game: "Quit the game to launch with a limit"
        case .limiter: "Quit the other frame limiter"
        case .steam: "Quit Windows Steam to launch"
        case .ea: "Quit the EA app to launch"
        case .bothClients: "Quit Windows Steam and EA to launch"
        case .bottle: "Check the bottle’s FPS settings"
        case .steamOptions: "Check Steam launch options"
        case .bothSettings: "Check the bottle and Steam launch options"
        }
    }

    package var guidance: String {
        switch self {
        case .game: "Save your progress and exit the game normally."
        case .limiter: "Another limiter is running and may override this target."
        case .steam: "Choose Steam → Exit in Windows Steam. An open client can ignore the new limit."
        case .ea: "Exit the EA app completely, including its system tray icon."
        case .bothClients: "Choose Steam → Exit in Windows Steam, then exit the EA app from its menu."
        case .bottle, .steamOptions, .bothSettings:
            "Another setting may control frame pacing. Review it in Advanced Configuration, then check again."
        }
    }
}

package struct FPSDraft: Equatable, Sendable {
    package enum Step: Equatable {
        case off, turnOff, unavailable, invalid, chooseRuntime, save
        case blocked(FPSBlocker)
        case launch
    }

    package var choice: Int
    package var custom: String
    package var routeID: String
    package var lowLatency: Bool

    package init(saved: FPSProfile?) {
        let fps = saved?.limit ?? 0
        choice = fps == 0 || FPSProfile.presets.contains(fps) ? fps : -1
        custom = saved.map { String($0.limit) } ?? ""
        routeID = saved?.route ?? ""
        lowLatency = saved?.lowLatency == true
    }

    package var limit: Int? { choice == -1 ? FPSProfile.parse(custom) : choice > 0 ? choice : nil }

    package mutating func reconcile(_ review: FPSReview) {
        // A process check must not reset a runtime the user just chose.
        if !review.routes.contains(where: { $0.id == routeID }) {
            routeID = review.routes.count == 1 ? review.routes[0].id : ""
        }
    }

    package func profile(in review: FPSReview) -> FPSProfile? {
        guard let limit, let route = review.routes.first(where: { $0.id == routeID }) else { return nil }
        return route.profile(limit, lowLatency: lowLatency)
    }

    package func step(in review: FPSReview, saved: FPSProfile?, observed: Bool = false) -> Step {
        if choice == 0 { return saved == nil ? .off : .turnOff }
        if review.unavailable != nil { return .unavailable }
        guard limit != nil else { return .invalid }
        guard let profile = profile(in: review) else { return .chooseRuntime }
        guard profile == saved else { return .save }
        if let blocker = review.blocker { return .blocked(blocker) }
        return observed ? .blocked(.game) : .launch
    }
}
