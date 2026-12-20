import Foundation

package struct RuntimeRisk: Identifiable, Sendable {
    package let id: String
    package let title: String
    package let layer: Renderer
    package let notes: [String]
    package let urgent: Bool

    static func assess(
        _ game: Game, siblings: Int, saved: Bool, tested: Bool, incomplete: Bool,
        options: SteamEvidence?, candidate: RuntimeRecord?, changes: [RuntimeDifference]
    ) -> Self {
        var notes = [String]()
        var urgent = false
        if game.running {
            notes.append("Quit the game before changing runtimes.")
            urgent = true
        }
        if !game.present || game.executable?.file != true {
            notes.append("Reconnect the game or resolve its executable to check local dependencies.")
            urgent = true
        }
        let component: RuntimePart?
        switch game.renderer {
        case .d3dMetal: component = .metal
        case .dxvk: component = .dxvk
        case .dxmt: component = .dxmt
        case .d9mt:
            component = nil
            notes.append(
                "Preserve the local D3D9 proxy and any bridge. Verify the Wine and x87 setup separately.")
        case .wine: component = .wine
        case .auto, .other, .azimuth:
            component = nil
            notes.append("Check which modules load during play before choosing a runtime.")
        }
        if let component, let candidate {
            if candidate.parts[component]?.digest == nil {
                notes.append("The candidate’s \(component.rawValue) component is missing or unverified.")
                urgent = true
            } else if changes.contains(where: { $0.id == component && $0.changed }) {
                notes.append("\(component.rawValue) differs. Test graphics and a normal quit on a copy.")
                if component == .metal && !game.snapshots.isEmpty {
                    notes.append("Existing shader backups may be blocked after a runtime change.")
                }
            }
        }
        if game.launcher != nil {
            notes.append(
                "Keep the managed launcher and its pinned helpers together. Run Checks before and after the change."
            )
            urgent = true
        } else if let options, options.configured > 0 {
            notes.append("Verify custom launch options for the signed-in Steam account.")
        }
        if options?.incomplete == true {
            notes.append("Steam launch settings could only be checked in part.")
        }
        if game.renderer != .d9mt
            && ["dxgi.dll", "d3d9.dll", "d3d11.dll", "d3d12.dll"].contains(where: {
                game.folder.appending(path: $0).file
            })
        {
            notes.append("A local graphics DLL could override the bundled layer. Check Findings first.")
        }
        if game.cache != nil && game.bytes > 0 && game.snapshots.isEmpty {
            notes.append("No visible shader backup. Check backup storage and preserve the cache.")
        } else if !game.snapshots.isEmpty && game.snapshots.allSatisfy({ $0.compatibility != .match }) {
            notes.append("No visible shader backup has a verified match.")
        }
        if saved || tested {
            notes.append(
                saved
                    ? "Compare Known Good after switching and repeat your play test."
                    : "Repeat the recorded play test after switching.")
        }
        if incomplete { notes.append("Local test history or Known Good couldn’t be read.") }
        if siblings > 1 { notes.append("This bottle contains \(siblings) games. Test changes on a copy.") }
        if notes.isEmpty {
            notes.append("Record a play test, including controls and quit, before switching.")
        }
        return Self(id: game.id, title: game.title, layer: game.renderer, notes: notes, urgent: urgent)
    }
}

package struct RuntimeReview: Sendable {
    package let date: Date
    package let installations: [RuntimeInstallation]
    package let risks: [RuntimeRisk]
    package let warnings: [String]
    package let candidate: RuntimeInstallation?
    package let comparedID: String?
    package let checkpointError: Bool
    let checkpoint: RuntimeCheckpoint?
    let incomplete: Bool

    package var apps: [RuntimeInstallation] { installations.filter { $0.record.app != nil } }
    package var checkpointDate: Date? { checkpoint?.date }
    package var canSave: Bool {
        !checkpointError && !incomplete && !installations.isEmpty
            && installations.allSatisfy { $0.record.complete }
    }
    package var changes: [String] {
        guard let checkpoint else { return [] }
        var messages = [String]()
        let present = Set(installations.map(\.id))
        for item in installations {
            guard let previous = checkpoint.records[item.id] else {
                messages.append(item.name + " · Newly detected")
                continue
            }
            for row in RuntimeDifference.compare(previous, item.record) where row.changed {
                let detail: String
                if row.before?.label == row.after?.label && row.before?.minimum != row.after?.minimum {
                    detail =
                        "Minimum macOS " + (row.before?.minimum ?? "Unknown") + " → "
                        + (row.after?.minimum ?? "Unknown")
                } else if row.before?.label == row.after?.label && row.before?.linked != row.after?.linked {
                    detail = "File link changed · " + (row.after?.label ?? "Unknown")
                } else if row.binaryChanged && row.before?.label == row.after?.label {
                    detail = "Binary changed · \(row.after?.label ?? "Unknown")"
                } else {
                    detail = (row.before?.label ?? "Undetected") + " → " + (row.after?.label ?? "Undetected")
                }
                messages.append(item.name + " · " + row.id.rawValue + " · " + detail)
            }
        }
        for key in checkpoint.records.keys.sorted() where !present.contains(key) {
            if let record = checkpoint.records[key] {
                messages.append(
                    record.source.rawValue + " · " + (record.app?.label ?? String(key.prefix(8)))
                        + " · No longer detected. Check for a move or offline drive.")
            }
        }
        return messages
    }

    package var comparison: [RuntimeDifference] {
        guard let candidate, let selected = apps.first(where: { $0.id == comparedID }) else { return [] }
        return RuntimeDifference.compare(selected.record, candidate.record)
    }
}

extension LibraryService {
    package func runtimeReview(
        comparing url: URL? = nil, installedID: String? = nil, with selected: String? = nil
    ) throws -> RuntimeReview {
        var inventory = try scan()
        inventory.games.removeAll { !$0.isCrossOver }
        let items = RuntimeInstallation.scan(
            games: inventory.games, applications: runtimeLocations.applications,
            runtimes: runtimeLocations.runtimes)
        var candidate = try url.map { url in
            guard let app = RuntimeInstallation.bundle(url, source: .candidate),
                app.record.app?.version != nil, app.record.parts[.wine]?.digest != nil
            else {
                throw Problem("Choose an unpacked CrossOver app with readable version and Wine files.")
            }
            return app
        }
        if let installedID {
            candidate = items.first { $0.id == installedID && $0.record.app != nil }
            try require(candidate != nil, "The comparison app is unavailable. Refresh and try again.")
        }
        return try review(inventory, items: items, selected: selected, candidate: candidate)
    }

    func review(
        _ inventory: Inventory, items: [RuntimeInstallation], selected: String? = nil,
        candidate: RuntimeInstallation? = nil
    ) throws -> RuntimeReview {
        let apps = items.filter { $0.record.app != nil }
        let current = selected == nil ? apps.first : apps.first { $0.id == selected }
        if selected != nil && current == nil { throw Problem("The selected app changed. Refresh the list.") }
        if let candidate {
            try require(
                current != nil && candidate.id != current?.id,
                "Choose a different CrossOver app to compare with the selected installation.")
        }
        let diff = RuntimeDifference.compare(current?.record, candidate?.record)
        var warnings = [String]()
        if inventory.clientsRunning || inventory.games.contains(where: \.running) {
            warnings.append("A game or client may be running. Quit it before replacing any runtime.")
        }
        let incomplete = !inventory.warnings.isEmpty || inventory.games.contains { !$0.present }
        if incomplete {
            warnings.append(
                "Some installations may be offline. Reconnect them and refresh before saving a checkpoint.")
        }
        if apps.count > 1 {
            warnings.append("Multiple CrossOver copies detected. Confirm which app each launcher uses.")
        }
        for item in items {
            let links = RuntimePart.allCases.filter { item.record.parts[$0]?.linked == true }
            if !links.isEmpty {
                warnings.append(
                    item.name + " uses linked components (" + links.map(\.rawValue).joined(separator: ", ")
                        + "). Check the targets before replacing a shared app or folder.")
            }
        }
        if !inventory.backupsOnline {
            warnings.append("Backup storage is offline. Reconnect it before changing runtimes.")
        }
        if let candidate {
            if let minimum = candidate.record.app?.minimum, ReleaseNumber.requiresNewerSystem(minimum) {
                warnings.append(
                    "The candidate requires macOS " + minimum
                        + " or later. Check system compatibility before switching.")
            }
            if let app = current?.record.app, let version = candidate.record.app?.version,
                let build = candidate.record.app?.build,
                CrossOverRelease(version: version, build: build, minimum: nil).status(
                    version: app.version, build: app.build) == .ahead
            {
                warnings.append("This candidate is an older CrossOver version or build.")
            }
            if !candidate.record.complete || current?.record.complete == false {
                warnings.append("Some components couldn’t be verified. Treat this comparison as incomplete.")
            }
            if diff.contains(where: { $0.id == .metal && $0.changed }) {
                warnings.append(
                    "D3DMetal differs. Keep the current framework with its app and verify any custom fixes before switching."
                )
            }
            if diff.contains(where: { $0.id == .wine && $0.changed }) {
                warnings.append(
                    "Wine differs. Test bottle upgrades on a separate copy before opening a working bottle.")
            }
            for row in diff where row.after == nil {
                warnings.append("\(row.id.rawValue) was not found in the candidate’s standard layout.")
            }
        } else if current?.record.parts[.metal]?.version?.contains("b") == true {
            warnings.append("This app includes a D3DMetal beta. A stock CrossOver update may replace it.")
        }
        let byBottle = Dictionary(grouping: inventory.games, by: { $0.bottle.id })
        let risks = inventory.games.map { game in
            let saved: Bool
            let tested: Bool
            var partial = false
            do { saved = try knownGood.load(game.id) != nil } catch {
                saved = false
                partial = true
            }
            do { tested = try !profiles.load(game.id).isEmpty } catch {
                tested = false
                partial = true
            }
            let options = game.steam.flatMap { root in game.steamID.map { SteamEvidence.read(root, app: $0) }
            }
            return RuntimeRisk.assess(
                game, siblings: byBottle[game.bottle.id]?.count ?? 0, saved: saved,
                tested: tested, incomplete: partial, options: options,
                candidate: candidate?.record, changes: diff)
        }.sorted { $0.urgent && !$1.urgent }
        let saved: RuntimeCheckpoint?
        var checkpointError = false
        do { saved = try runtimeStore.load() } catch {
            saved = nil
            checkpointError = true
        }
        return RuntimeReview(
            date: Date(), installations: items, risks: risks, warnings: warnings,
            candidate: candidate, comparedID: current?.id, checkpointError: checkpointError,
            checkpoint: saved, incomplete: incomplete)
    }

    package func saveCheckpoint(reviewed: RuntimeReview, remove: Bool = false) throws -> RuntimeReview {
        let fresh = try runtimeReview()
        try require(
            !fresh.checkpointError && !reviewed.checkpointError,
            "The checkpoint is unreadable. Its file will be left untouched.")
        if !remove {
            try require(
                reviewed.canSave && fresh.canSave && reviewed.installations == fresh.installations,
                "Runtime files changed or are unavailable. Refresh before saving.")
        }
        try runtimeStore.update(
            remove ? nil : RuntimeCheckpoint(fresh.installations), previous: reviewed.checkpoint)
        return try runtimeReview()
    }
}
