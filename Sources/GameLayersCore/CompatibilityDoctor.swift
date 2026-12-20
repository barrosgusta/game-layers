import Foundation

package struct Finding: Sendable {
    package enum Priority: Int, Sendable { case attention, review, information }
    package let priority: Priority
    package let title: String
    package let evidence: String
    package let action: String
}

package struct DoctorReport: Sendable {
    let gameID: String
    let configuration: GameConfiguration?
    package let date: Date
    package let findings: [Finding]
    package let profile: CompatibilityProfile
    package let checks: [Check]
    package let baseline: KnownGood?
    package let snapshotError: String?

    package var rows: [ConfigurationRow] { configuration?.rows(since: baseline?.configuration) ?? [] }
    package var canSave: Bool { configuration != nil && snapshotError == nil }
    package var changes: [ConfigurationRow] { rows.filter(\.changed) }
}

struct CompatibilityDoctor {
    let game: Game
    let checks: [Check]
    let live: LiveReport?
    let overrides: OverrideEvidence
    let steam: SteamEvidence?
    let gameLink: StorageLink.Link?
    let backupLink: StorageLink.Link?
    var launches: [RockstarLaunch] = []

    func findings(changes: [ConfigurationRow]) -> [Finding] {
        var items = [Finding]()
        func add(_ priority: Finding.Priority, _ title: String, _ evidence: String, _ action: String) {
            items.append(Finding(priority: priority, title: title, evidence: evidence, action: action))
        }
        if !game.present || game.executable == nil {
            let missing = !game.present
            add(
                .attention, missing ? "Installation unavailable" : "Executable unresolved",
                missing
                    ? "The game folder or executable is missing." : "No unique game executable was found.",
                missing
                    ? "Reconnect the game drive and refresh the library."
                    : "Use Edit Entry to choose the executable that renders the game.")
        }
        for check in checks where !check.passed {
            switch check.title {
            case "Game executable": break
            case "Backup location connected":
                add(
                    .review, "Backup location offline", "Shader backups could not be checked.",
                    "Reconnect the drive or check the backup folder in Settings.")
            default:
                add(
                    .attention, "Check installation files", check.title + " could not be verified.",
                    "Check the bottle and game files in the inspector, then refresh.")
            }
        }
        if let latest = launches.first, launches.contains(where: { $0.outcome == .timeout }) {
            if latest.outcome == .timeout {
                add(
                    .attention, "Rockstar Launcher timed out",
                    "The last matching launch went 60 seconds without a game window. This alone can’t confirm a crash.",
                    "Check the temporary folder in System Check. After saving your work, quit the game, Steam and CrossOver fully before retrying."
                )
            } else {
                add(
                    .information, "Earlier Rockstar Launcher timeout",
                    latest.outcome == .window
                        ? "A later launch detected a window. This could be a startup dialog."
                        : "The latest launch has no confirmed window result.",
                    "See Advanced Diagnostics → Recent Exits for the timeline.")
            }
        }
        if let gameLink {
            add(
                gameLink == .slow ? .review : .information, "Game drive",
                "Negotiated link · " + gameLink.rawValue,
                gameLink == .slow
                    ? "Check the cable, port and hub before investigating loading delays."
                    : "Link speed alone cannot predict loading times.")
        }
        if backupLink == .slow {
            add(
                .review, "Slow backup link", "The backup drive negotiated USB 2.0 or slower.",
                "Check the drive connection before copying large caches.")
        }
        let summary = RuntimeSummary(game: game, report: live)
        if game.present && game.executable != nil {
            let advice: String
            switch summary.status {
            case .mixed, .mismatch:
                advice =
                    "Check mapped files in the inspector. A loaded module cannot establish which renderer drew a frame."
            case .ambiguous:
                advice = "Check for duplicate entries or multiple running copies before refreshing."
            default: advice = summary.explanation
            }
            add(
                summary.warning ? .review : .information,
                summary.status == .mismatch ? "Graphics mismatch" : "Graphics libraries",
                "Configured · \(game.renderer.rawValue)   Loaded · \(summary.value)", advice)
        }
        if !overrides.proxies.isEmpty {
            add(
                .review, "Local proxy candidates", overrides.proxies.joined(separator: ", "),
                "Check the mod or graphics layer that supplied these DLLs. Their presence alone does not establish load order."
            )
        }
        if !overrides.rules.isEmpty || steam?.dllOverrides == true {
            let sources = [
                overrides.rules.isEmpty ? nil : "Bottle or Wine registry",
                steam?.dllOverrides == true ? "Steam launch options" : nil,
            ].compactMap { $0 }
            add(
                .review, "DLL overrides", sources.joined(separator: " and "),
                "Compare the load order with the intended layer and the game’s mod requirements.")
        }
        if overrides.incomplete {
            add(
                .review, "Incomplete override scan", "Some local files or Wine settings could not be read.",
                "Check file access before comparing the configuration.")
        }
        if let steam {
            let unknown = steam.incomplete || steam.profiles == 0
            let profiles = "\(steam.profiles) local " + (steam.profiles == 1 ? "profile" : "profiles")
            let detail = unknown ? "Launch settings incomplete" : "\(steam.configured) with launch options"
            add(
                unknown ? .review : .information, "Steam launch settings", profiles + " · " + detail,
                "The active profile is unknown. Check Launch Options in Steam for the account you use.")
        }
        if !game.display.isEmpty {
            add(
                .information, "Saved display settings", game.display,
                "Check the resolution and window mode in the game if it opens offscreen.")
        } else if ["1328660", "1222680", "1846380"].contains(game.steamID) {
            add(
                .information, "Display settings unknown", "No readable resolution was found.",
                "Check the saved profile and access to Documents.")
        }
        let blocked = game.snapshots.filter { $0.compatibility.blocked }
        if let first = blocked.first {
            add(
                .attention, "Incompatible shader backups",
                "\(blocked.count) blocked · " + first.compatibility.explanation,
                "Review the backup dates in Shader Cache. Keep a separate backup for the current setup.")
        }
        let uncertain = game.snapshots.filter { $0.compatibility.needsReview }
        if let first = uncertain.first {
            add(
                .review, "Unverified shader backups",
                "\(uncertain.count) to review · " + first.compatibility.explanation,
                "Confirm the game build, GPU and runtime before considering a restore.")
        }
        if game.restriction != nil {
            add(
                .review, "Cache access restricted", "The cache is shared or could not be inspected safely.",
                "Review the restriction under Shader Cache before managing backups.")
        }
        if let pattern = Session.pattern(in: game.sessions) {
            add(
                .review, "Repeated game exits", pattern,
                "Review Recent Exits for timing and sources. A repeated code cannot identify the cause.")
        } else if let latest = game.sessions.first, !latest.clean {
            add(
                .review, "Last recorded exit", "Game exit code " + latest.code,
                "Check Recent Exits and compare with what happened in the game.")
        }
        let unknown = changes.filter { $0.current == "Unknown" || $0.before == "Unknown" }
        if !unknown.isEmpty {
            add(
                .review, "Evidence availability changed", unknown.map(\.id.rawValue).joined(separator: ", "),
                "An unknown value can reflect missing access or incomplete metadata. Check the installation and refresh."
            )
        }
        let comparable = changes.filter { $0.current != "Unknown" && $0.before != "Unknown" }
        let runtime = comparable.filter { $0.id.isRuntime || $0.id == .system }
        if !runtime.isEmpty {
            add(
                .review, "Runtime environment changed", runtime.map(\.id.rawValue).joined(separator: ", "),
                "Compare versions in Known Good. Installed versions may differ from loaded libraries.")
        }
        if comparable.count > runtime.count {
            add(
                .review, "Configuration changed",
                comparable.filter { !$0.id.isRuntime && $0.id != .system }.map(\.id.rawValue).joined(
                    separator: ", "),
                "Review the differences in Known Good before replacing your snapshot.")
        }
        return items.sorted { $0.priority.rawValue < $1.priority.rawValue }
    }
}

extension LibraryService {
    package func diagnose(_ selected: Game) throws -> DoctorReport {
        let inventory = try scan()
        let saved: KnownGood?
        let errorMessage: String?
        do {
            saved = try knownGood.load(selected.id)
            errorMessage = nil
        } catch {
            saved = nil
            errorMessage = "Couldn’t read the local snapshot. Its file will be left untouched."
        }
        guard let game = inventory.games.first(where: { $0.id == selected.id }), game.isCrossOver,
            game.bottle.root == selected.bottle.root, game.executable == selected.executable
        else {
            throw Problem(
                "The installation changed or is offline. Reconnect the drive and refresh the library.")
        }
        let checks = Self.installationChecks(game, backupsOnline: inventory.backupsOnline)
        let available =
            game.present && game.executable?.file == true
            && game.bottle.root.appending(path: "drive_c").directory
        let shared = inventory.games.contains { $0.id != game.id && $0.executable == game.executable }
        let live =
            available
            ? RuntimeInspector.sample(game, sharedExecutable: shared) : LiveReport(state: .unavailable)
        let steam = game.steam.flatMap { root in game.steamID.map { SteamEvidence.read(root, app: $0) } }
        let overrides = available ? OverrideEvidence.read(game) : OverrideEvidence()
        let link = available ? StorageLink.detect(game.folder) : nil
        let backup =
            game.cache != nil && inventory.backupsOnline
            ? StorageLink.detect(inventory.settings.backupRoot) : nil
        let doctor = CompatibilityDoctor(
            game: game, checks: checks, live: live, overrides: overrides,
            steam: steam, gameLink: link, backupLink: backup, launches: RockstarHistory.recent(for: game))
        let verifiable = available && (game.steamID == nil || DiagnosticReport.number(game.build) != nil)
        let configuration =
            verifiable
            ? GameConfiguration.capture(
                game, installed: RuntimeCatalog.inventory(for: game),
                steam: steam, overrides: overrides, link: link,
                environment: game.cache == nil ? nil : CacheEnvironment.current(game)) : nil
        let changes = configuration?.rows(since: saved?.configuration).filter(\.changed) ?? []
        let tests = try? profiles.load(game.id)
        let history = try? sessionFile.read()
        let profile = CompatibilityProfile(
            current: configuration, baseline: saved, graphics: RuntimeSummary(game: game, report: live),
            tests: tests ?? [], readError: tests == nil,
            sessions: history.map { Array(($0.rows[game.historyKey] ?? []).prefix(20)) },
            published: .lookup(app: game.steamID, build: game.build, exe: game.exe))
        return DoctorReport(
            gameID: game.id, configuration: configuration, date: Date(),
            findings: doctor.findings(changes: changes), profile: profile, checks: checks, baseline: saved,
            snapshotError: errorMessage)
    }

    package func updateProfile(for game: Game, reviewed: DoctorReport, change: ProfileChange) throws
        -> DoctorReport
    {
        try require(
            reviewed.gameID == game.id && reviewed.profile.canRecord, "Refresh the profile before continuing."
        )
        let current = try diagnose(game)
        guard current.profile.canRecord, let configuration = current.configuration,
            configuration == reviewed.configuration
        else { throw Problem("The configuration changed. Refresh and review the profile again.") }
        try profiles.update(
            game.id, configuration: configuration, previous: reviewed.profile.tests, change: change)
        return try diagnose(game)
    }

    package func updateKnownGood(for game: Game, reviewed: DoctorReport, notes: String?) throws
        -> DoctorReport
    {
        try require(reviewed.gameID == game.id && reviewed.canSave, "Refresh the Doctor before continuing.")
        let current = try diagnose(game)
        guard current.canSave, let configuration = current.configuration,
            configuration == reviewed.configuration
        else {
            throw Problem("The configuration changed. Refresh the Doctor and review it again.")
        }
        try knownGood.update(game.id, configuration: configuration, notes: notes, previous: reviewed.baseline)
        return try diagnose(game)
    }
}
