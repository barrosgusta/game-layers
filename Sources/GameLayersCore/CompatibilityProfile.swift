import Foundation

/// Only explicit reports describe gameplay. Logs, the live inspector and published tests are separate evidence.
package struct CompatibilityProfile: Sendable {
    package enum Status: Equatable, Sendable {
        case unavailable, unreadable, untested, changed, knownGood
        case tested(PlayOutcome)

        package var title: String {
            switch self {
            case .unavailable: "Configuration unavailable"
            case .unreadable: "Test history unavailable"
            case .untested: "No local test recorded"
            case .changed: "Retest recommended"
            case .knownGood: "Marked known good"
            case .tested(let outcome): outcome.rawValue
            }
        }
    }

    package struct Guidance: Sendable {
        package let heading: String
        package let explanation: String
        package let date: Date?
        package let rows: [ConfigurationRow]
    }

    package struct PublishedTest: Sendable {
        package let title: String
        package let details: String
        package let source: URL

        static func lookup(app: String?, build: String, exe: String) -> Self? {
            guard app == "1328660", build == "10351285", exe.lowercased() == "nfs11remastered.exe",
                let source = URL(
                    string:
                        "https://github.com/barrosgusta/d3dmetal-stagein-fix/blob/v0.1.0-beta.1/docs/architecture.md#hot-pursuit-gameplay-test"
                )
            else { return nil }
            return Self(
                title: "Steam build 10351285 · CrossOver 26.3 · D3DMetal 4 beta 4",
                details:
                    "A short drive with the shared Stage-In adapter confirmed rendering and DualSense input. The game reported an access violation on quit. Your launcher and runtime may differ.",
                source: source)
        }
    }

    let current: GameConfiguration?
    let baseline: KnownGood?
    let graphics: RuntimeSummary
    package let tests: [PlayTest]
    package let readError: Bool
    package let sessions: [PlaySession]?
    package let published: PublishedTest?

    package var canRecord: Bool { !readError && current != nil }

    package var currentTest: PlayTest? {
        guard let current else { return nil }
        return tests.first { $0.configuration == current }
    }

    package var status: Status {
        guard current != nil else { return .unavailable }
        if readError { return .unreadable }
        if let currentTest { return .tested(currentTest.outcome) }
        if let baseline, baseline.configuration == current { return .knownGood }
        return tests.isEmpty && baseline == nil ? .untested : .changed
    }

    package func rows(for test: PlayTest) -> [ConfigurationRow] {
        current?.rows(since: test.configuration) ?? []
    }

    // Review only the latest result for each setup. A failure supersedes an earlier success.
    // Never transfer advice across Steam builds, executable paths or bottle locations.
    private var reference: (configuration: GameConfiguration, date: Date, source: String)? {
        guard let current, !readError else { return nil }
        func comparable(_ other: GameConfiguration) -> Bool {
            other.values[.location] == current.values[.location]
                && other.values[.build] == current.values[.build]
        }
        if let test = currentTest, test.outcome == .played {
            return (test.configuration, test.date, "Successful play test")
        }
        if let baseline, baseline.configuration == current, currentTest == nil {
            return (baseline.configuration, baseline.date, "Known Good")
        }
        var seen = Set<GameConfiguration>()
        for test in tests where comparable(test.configuration) {
            guard seen.insert(test.configuration).inserted else { continue }
            if test.outcome == .played { return (test.configuration, test.date, "Successful play test") }
        }
        if let baseline, comparable(baseline.configuration), !seen.contains(baseline.configuration) {
            return (baseline.configuration, baseline.date, "Known Good")
        }
        return nil
    }

    package var guidance: Guidance {
        func help(_ heading: String, _ explanation: String) -> Guidance {
            Guidance(heading: heading, explanation: explanation, date: nil, rows: [])
        }
        guard let current else {
            return help(
                "Check the installation",
                "Verify the drive, game executable and build in Findings before recording a test.")
        }
        if readError {
            return help(
                "Review the profile file",
                "Existing data could not be read safely. The app will leave it untouched.")
        }
        let fields: [ConfigurationField] = [
            .renderer, .msync, .crossOver, .wine, .sidecar, .metal, .dxmt, .dxvk,
        ]
        if let reference {
            let same = reference.configuration == current
            let advice: String
            if graphics.warning {
                advice = "Check the loaded modules in Findings before relying on the configured layer."
            } else if same {
                advice =
                    "Keep the tested layer and MSync setting as your starting point. Installed versions may differ from the runtime the game used."
            } else {
                advice =
                    "Compare with this working setup for the same installation. Retest one difference at a time before changing a shared bottle."
            }
            let rows = current.rows(since: reference.configuration).filter { row in
                guard fields.contains(row.id), let value = reference.configuration.values[row.id],
                    value != "Unknown"
                else { return false }
                if row.id == .sidecar {
                    return reference.configuration.values[.renderer] == Renderer.d9mt.rawValue
                }
                if [.metal, .dxvk, .dxmt].contains(row.id) {
                    return row.id.rawValue == reference.configuration.values[.renderer]
                }
                return true
            }
            return Guidance(heading: reference.source, explanation: advice, date: reference.date, rows: rows)
        }
        if graphics.warning {
            return help(
                "Check the loaded libraries",
                "Resolve the mixed or conflicting evidence in Findings before picking a layer.")
        }
        if let test = currentTest {
            switch test.outcome {
            case .failed:
                return help(
                    "Check the launch path",
                    "Review installation checks, launch options and overrides in Findings before switching renderers."
                )
            case .menu:
                return help(
                    "Test beyond the menu",
                    "Try a short playable section, check input and graphics, then quit normally.")
            case .limited:
                let steps = PlayIssue.allCases.filter(test.issues.contains).prefix(2).map(\.suggestion)
                return help("Isolate the reported issues", steps.joined(separator: " "))
            case .played: break
            }
        }
        if !tests.isEmpty || baseline != nil {
            return help(
                "Test the current setup",
                "No successful result applies to this setup. Review past tests and Known Good before choosing settings."
            )
        }
        if published != nil {
            return help(
                "Check the launch path",
                "Confirm the launcher for the signed-in Steam account. Compare the published setup below and check driving, input and quit separately."
            )
        }
        switch current.values[.renderer].flatMap(Renderer.init(rawValue:)) {
        case .d9mt:
            return help(
                "Verify the local D3D9 setup",
                "Keep the proxy and companion files together. Check the loaded Wine and D9MT libraries during gameplay before trying another bottle setting."
            )
        case .azimuth, .auto, .other:
            return help(
                "Identify the loaded libraries",
                "Open the game normally and inspect the rendering process during play before choosing a graphics layer."
            )
        default:
            return help(
                "Establish a starting point",
                "Try the current bottle settings first. Check gameplay, controls and a normal quit, then record the result."
            )
        }
    }

    package var sessionSummary: String {
        guard let sessions else { return "Session history could not be read." }
        guard !sessions.isEmpty else {
            return "No completed observations. Enable Monitor in Background to collect sessions."
        }
        let codes = sessions.compactMap { DiagnosticReport.exitCode($0.code) }
        let clean = codes.filter { $0 == "0x00000000" }.count
        return
            "\(sessions.count) observed · \(clean) clean · \(codes.count - clean) nonzero · \(sessions.count - codes.count) unknown"
    }

    package var latestRuntime: String? {
        guard let latest = sessions?.first else { return nil }
        var parts = latest.layers.map(\.rawValue)
        if let wine = DiagnosticReport.version(latest.wine) { parts.append("Wine " + wine) }
        if let metal = DiagnosticReport.version(latest.metal) {
            if let index = parts.firstIndex(of: Renderer.d3dMetal.rawValue) {
                parts[index] += " " + metal
            } else {
                parts.append("D3DMetal " + metal)
            }
        }
        return parts.isEmpty ? "Unknown" : parts.joined(separator: " · ")
    }
}

extension LibraryService {
    package func latestTest(for game: Game) throws -> PlayTest? {
        try profiles.load(game.id).first
    }
}

extension PlayIssue {
    fileprivate var suggestion: String {
        switch self {
        case .controls: "Check input in both the menu and gameplay."
        case .graphics: "Compare the same scene and check the loaded graphics libraries."
        case .display: "Compare saved resolution and window mode with the in-game display."
        case .audio: "Check the selected output and test sound in the same scene."
        case .performance: "Repeat the same section after initial shader compilation."
        case .crash: "Check Recent Exits for repeated codes and when the game stopped."
        case .exit: "Quit normally and check the game’s exit code separately."
        case .other: "Review your test notes and change one setting at a time."
        }
    }
}
