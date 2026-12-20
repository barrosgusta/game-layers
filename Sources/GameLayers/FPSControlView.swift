import AppKit
import GameLayersCore
import SwiftUI

struct PerformancePanel: View {
    let game: Game
    let model: LibraryModel
    private var saved: FPSProfile? { game.management.fps }

    var body: some View {
        SectionCard(title: "Performance", symbol: "gauge.with.dots.needle.50percent") {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(saved.map { "\($0.limit) FPS" } ?? "Limit off").font(.headline).monospacedDigit()
                    Text(saved.map { $0.layer.rawValue + " · Saved target" } ?? "Game Layers launches")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(saved == nil ? "FPS Control…" : "Review & Launch…") { model.sheet = .fps(game) }
                    .disabled(model.busy || game.management.unreadable)
                    .help("Review FPS settings (⇧⌘L)")
            }
            if let saved {
                if let report = model.report(for: game), case .matched = report.state,
                    !report.layers.isEmpty && !report.layers.contains(saved.layer)
                {
                    Label(
                        "Loaded libraries differ from the saved layer.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.callout)
                } else if let report = model.report(for: game), case .matched = report.state {
                    Text("Game running. Actual FPS unverified.").font(.callout).foregroundStyle(.secondary)
                } else if let last = model.lastLimitedLaunch, last.id == game.id && last.profile == saved {
                    Text(
                        "Requested at \(last.date.formatted(date: .omitted, time: .shortened)). Actual FPS unverified."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("Use Launch with Limit here. Ordinary shortcuts skip this request.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct FPSControlView: View {
    @State private var game: Game
    let model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var review: FPSReview?
    @State private var draft: FPSDraft
    @State private var details = false
    @State private var working = false
    @State private var confirm = false
    @State private var failure: String?
    @State private var quitPrompt: FPSQuitTarget?
    @State private var pendingQuit: FPSQuitTarget?
    @State private var quitIssue: String?
    @State private var checkToken: UUID?
    @State private var checked: Date?
    @FocusState private var editingLimit: Bool

    init(game: Game, model: LibraryModel) {
        _game = State(initialValue: game)
        self.model = model
        _draft = State(initialValue: FPSDraft(saved: game.management.fps))
    }

    private var saved: FPSProfile? { game.management.fps }
    private var route: FPSRoute? { review?.routes.first { $0.id == draft.routeID } }
    private var profile: FPSProfile? { review.flatMap { draft.profile(in: $0) } }
    private var observed: Bool {
        if let report = model.report(for: game), case .matched = report.state { return true }
        return model.activity.running[game.id] != nil
    }
    private var step: FPSDraft.Step? {
        review.map { draft.step(in: $0, saved: saved, observed: observed) }
    }
    private var destination: String {
        if let id = game.steamID { return "Steam · App ID " + id }
        return game.exe + " · Direct launch"
    }
    private var sessionNote: String {
        if game.steamID != nil {
            return
                "Other games may inherit the limit. Exit Steam and any running EA client before switching games."
        }
        return
            "Starts the executable directly in CrossOver. Shortcut arguments and custom launchers are skipped."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                GuideHeading(
                    title: "FPS Control", subtitle: game.title + " · " + game.bottle.name,
                    symbol: "gauge.with.dots.needle.50percent"
                ).lineLimit(2)
                Spacer(minLength: 0)
                if let saved {
                    Label("Saved · \(saved.limit) FPS", systemImage: "checkmark.circle")
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        .fixedSize().help("Saved target for this installation. Actual FPS is not measured.")
                }
            }
            editor
            if let review, draft.choice != 0, review.unavailable == nil {
                disclosure(review)
            }
            if let failure {
                status(
                    "Couldn’t complete the request", failure, icon: "exclamationmark.triangle.fill",
                    color: .red)
            } else if let step, let review {
                guidance(step, in: review)
            } else {
                ProgressView("Checking the installation…").controlSize(.small)
            }
            Divider()
            controls
        }
        .padding(24).frame(width: 555).disabled(working)
        .interactiveDismissDisabled(working)
        .task {
            await refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                await refresh(processesOnly: true)
            }
        }
        .onChange(of: phase) { _, current in
            if current == .active { Task { await refresh(processesOnly: true) } }
        }
        .task(id: checked) {
            guard checked != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            checked = nil
        }
        .onChange(of: draft.choice) { _, value in editingLimit = value == -1 }
        .task(id: pendingQuit) {
            if let target = pendingQuit { await requestQuit(target) }
        }
        .alert(
            "Quit \(quitPrompt?.client.name ?? "client")?",
            isPresented: Binding(get: { quitPrompt != nil }, set: { if !$0 { quitPrompt = nil } }),
            presenting: quitPrompt
        ) { target in
            Button("Cancel", role: .cancel) {}
            Button("Quit \(target.client.name)") {
                quitPrompt = nil
                quitIssue = nil
                pendingQuit = target
            }
        } message: { target in
            Text(
                "This asks \(target.client.name) to quit normally in the “\(game.bottle.name)” bottle. Check downloads and cloud sync first. The game won’t launch automatically."
            )
        }
        .alert("Launch with this FPS limit?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Launch") { launch() }
        } message: {
            if let profile, let route {
                Text(
                    "\(game.title) · \(profile.limit) FPS · \(profile.layer.rawValue)\n\(destination) · \(game.bottle.name)\n\(route.target)\n\(route.applicationPath)\n\n\(sessionNote)"
                )
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Target FPS").font(.headline)
                Spacer()
                if let limit = draft.limit {
                    Text(String(format: "%.2f ms per frame", 1000.0 / Double(limit)))
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Picker("Target FPS", selection: $draft.choice) {
                Text("Off").tag(0)
                ForEach(FPSProfile.presets, id: \.self) { Text(String($0)).tag($0) }
                Text("Custom").tag(-1)
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Frame rate in FPS")
            if draft.choice == -1 {
                HStack {
                    TextField("FPS", text: $draft.custom).frame(width: 82)
                        .focused($editingLimit).accessibilityLabel("Custom FPS")
                    Text("10–360 FPS · Whole numbers only").font(.callout).foregroundStyle(.secondary)
                }
            }
            if let review, draft.choice != 0, !review.routes.isEmpty {
                Divider()
                if review.routes.count > 1 {
                    Picker("Launch with", selection: $draft.routeID) {
                        Text("Choose a runtime").tag("")
                        ForEach(review.routes) { item in
                            Text(item.name + " · " + item.layer.rawValue).tag(item.id)
                                .help(item.applicationPath)
                        }
                    }
                } else if let route {
                    HStack {
                        Label(route.layer.rawValue, systemImage: "square.3.layers.3d").fontWeight(.medium)
                        Spacer()
                        Text(route.name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            .help(route.applicationPath)
                    }
                }
                if route?.supportsLatency == true {
                    Toggle("Low latency · Request one queued frame", isOn: $draft.lowLatency)
                        .help("Leave off for the layer’s default queue depth.")
                }
            }
        }.padding(16).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    private func disclosure(_ review: FPSReview) -> some View {
        DisclosureGroup(isExpanded: $details) {
            let content = VStack(alignment: .leading, spacing: 7) {
                Text(destination).fontWeight(.medium)
                if let setting = profile?.setting {
                    Text(setting).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                }
                ForEach(review.warnings, id: \.self) { message in
                    Label(message, systemImage: "info.circle")
                }
                if let route {
                    Text(
                        route.layer == .dxmt || route.layer == .d3dMetal
                            ? "Experimental limit. Timing depends on VSync and display refresh. Actual FPS is unverified."
                            : "Game Layers requests the target but doesn’t measure FPS.")
                }
            }.font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }.frame(maxHeight: 148)
        } label: {
            HStack {
                Text("Launch details").fontWeight(.medium)
                Spacer()
                if !review.warnings.isEmpty {
                    Text(review.warnings.count == 1 ? "1 note" : "\(review.warnings.count) notes")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.contentShape(Rectangle())
        }
    }

    @ViewBuilder private func guidance(_ step: FPSDraft.Step, in review: FPSReview) -> some View {
        switch step {
        case .off:
            if let issue = review.unavailable {
                status("FPS Control unavailable", issue, icon: "info.circle", color: .orange)
            } else {
                status("No limit saved", "Choose a target to use when launching from FPS Control.")
            }
        case .turnOff:
            status(
                "Remove the saved limit",
                "Game and bottle settings stay unchanged. A running session keeps its current limit.")
        case .invalid:
            status(
                "Enter a whole number from 10 to 360", "Choose a preset or enter a valid custom target.",
                icon: "exclamationmark.circle", color: .orange)
        case .chooseRuntime:
            status("Choose a runtime", "Select the CrossOver app and graphics layer for this launch.")
        case .unavailable:
            status(
                "FPS Control unavailable", review.unavailable ?? "", icon: "exclamationmark.triangle",
                color: .orange)
        case .save:
            let stale = saved.map { original in !review.routes.contains { $0.id == original.route } } ?? false
            let title = stale ? "Review the new configuration" : "Save the new target"
            let hint =
                review.blocker.map { "You can save now. \($0.title)." }
                ?? "Saving updates this game’s preference. You’ll confirm the launch separately."
            status(title, hint, icon: "square.and.arrow.down", clients: observed ? [] : review.quitTargets)
        case .blocked(let blocker):
            if !blocker.clients.isEmpty && (observed || review.anotherGameRunning) {
                status(
                    "A game is still running",
                    "Save your progress and exit the game before quitting a client.",
                    icon: "pause.circle.fill", color: .orange)
            } else {
                let unavailable = blocker.clients.filter { client in
                    !review.quitTargets.contains { $0.client == client }
                }
                let hint =
                    if !unavailable.isEmpty {
                        "Couldn’t verify \(unavailable.map(\.name).joined(separator: " or ")) in this bottle. Exit manually or choose Check Again."
                    } else if !review.quitTargets.isEmpty {
                        "Wait for downloads and cloud sync to finish before quitting."
                    } else {
                        blocker.guidance
                    }
                status(
                    blocker.title, hint, icon: "pause.circle.fill", color: .orange,
                    clients: review.quitTargets)
            }
        case .launch:
            status("Ready to launch", sessionNote, icon: "checkmark.circle.fill", color: .green)
        }
    }

    private func status(
        _ title: String, _ text: String, icon: String = "info.circle", color: Color = .accentColor,
        clients: [FPSQuitTarget] = []
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.semibold)
                    Text(clients.isEmpty ? text : quitIssue ?? text)
                        .font(.callout).foregroundStyle(.secondary)
                }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
                if !clients.isEmpty {
                    HStack {
                        ForEach(clients) { target in
                            Button("Quit \(target.client.name)…") {
                                checkToken = nil
                                quitPrompt = target
                            }
                            .fixedSize()
                            .help("Request a normal quit in the selected bottle")
                            .disabled(model.busy || pendingQuit != nil)
                        }
                        if let pendingQuit {
                            ProgressView().controlSize(.small)
                            Text("Waiting for \(pendingQuit.client.name) to quit…").font(.callout)
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    private func requestQuit(_ target: FPSQuitTarget) async {
        defer { if pendingQuit == target { pendingQuit = nil } }
        do {
            guard !observed, !model.busy, !working, review?.quitTargets.contains(target) == true,
                let app = NSRunningApplication(processIdentifier: target.pid)
            else {
                throw Problem("The client changed. Check running apps and try again.")
            }
            try await model.service.verifyQuit(target, for: game)
            guard !Task.isCancelled, pendingQuit == target else { return }
            guard !observed, !model.busy, !working, app.isFinishedLaunching, !app.isTerminated,
                app.processIdentifier == target.pid, target.isCurrent, app.terminate()
            else {
                throw Problem("Couldn’t request a normal quit. Exit \(target.client.name) from its own menu.")
            }
            // A successful request can be declined or delayed. Only a fresh process
            // check can clear the launch blocker, even if this sheet is dismissed.
            try await Task.sleep(for: .seconds(15))
            guard pendingQuit == target, target.isCurrent else { return }
            quitIssue =
                "\(target.client.name) is still running. Check for a prompt or exit from its own menu."
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, pendingQuit == target else { return }
            quitIssue = LibraryModel.managementError(error)
        }
        await refresh()
    }

    private var launchButton: some View {
        Button("Launch with Limit…", systemImage: step == .launch ? "play.fill" : "lock.fill") {
            confirm = true
        }.disabled(step != .launch || model.busy || failure != nil)
    }

    private var controls: some View {
        HStack {
            Button("Check Again", systemImage: "arrow.clockwise") { Task { await refresh(manual: true) } }
                .help("Recheck running apps and settings without discarding your edits")
            if let checked {
                Text("Checked \(checked.formatted(date: .omitted, time: .standard))").monospacedDigit()
                    .font(.caption).foregroundStyle(.secondary)
            } else if case .blocked(let reason) = step, reason.isRunning {
                Text("Checking automatically").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            switch step {
            case .turnOff, .save:
                Button(step == .turnOff ? "Turn Off" : "Save Limit") { save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent).disabled(model.busy || failure != nil)
            case .launch:
                launchButton.buttonStyle(.borderedProminent)
            case .blocked:
                launchButton
            default:
                EmptyView()
            }
        }
    }

    // A background check leaves controls enabled and preserves valid edits. A manual
    // refresh, save or launch supersedes older checks, including ones already in flight.
    private func refresh(processesOnly: Bool = false, manual: Bool = false) async {
        guard !working, !confirm, quitPrompt == nil else { return }
        if processesOnly {
            guard checkToken == nil, draft.choice != 0, let review, review.unavailable == nil,
                review.blocker?.isRunning != false, failure == nil
            else { return }
        }
        let token = UUID()
        checkToken = token
        defer { if checkToken == token { checkToken = nil } }
        do {
            if processesOnly {
                guard let review else { return }
                let changed = try await model.service.fpsNeedsRefresh(game, reviewed: review)
                guard !Task.isCancelled, token == checkToken, !confirm, changed else {
                    return
                }
            }
            let state = try await model.service.fpsReview(game)
            guard !Task.isCancelled, token == checkToken, !confirm else { return }
            if state != review {
                if let pendingQuit, !state.quitTargets.contains(pendingQuit) { self.pendingQuit = nil }
                if review?.quitTargets != state.quitTargets { quitIssue = nil }
                draft.reconcile(state)
                review = state
            }
            failure = nil
            checked = manual ? Date() : nil
        } catch {
            guard !Task.isCancelled, token == checkToken, !confirm else { return }
            review = nil
            pendingQuit = nil
            quitIssue = nil
            failure = LibraryModel.managementError(error)
        }
    }

    private func save() {
        guard step == .save || step == .turnOff, !working, !model.busy else { return }
        let value = profile
        checkToken = nil
        working = true
        model.busy = true
        Task {
            do {
                let updated = try await model.service.saveFPS(value, for: game)
                if let i = model.inventory.games.firstIndex(where: { $0.id == game.id }) {
                    model.inventory.games[i].management = updated
                }
                model.lastLimitedLaunch = nil
                game.management = updated
                working = false
                model.busy = false
                if value == nil { dismiss() } else { await refresh() }
            } catch {
                failure = LibraryModel.managementError(error)
                working = false
                model.busy = false
            }
        }
    }

    private func launch() {
        guard step == .launch, !working, !model.busy, let review, let profile else { return }
        checkToken = nil
        working = true
        model.busy = true
        Task {
            defer {
                working = false
                model.busy = false
            }
            do {
                try await model.service.launchLimited(game, reviewed: review)
                model.lastLimitedLaunch = (game.id, profile, Date())
                dismiss()
            } catch { failure = LibraryModel.managementError(error) }
        }
    }
}
