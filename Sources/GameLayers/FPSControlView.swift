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
    @State private var review: FPSReview?
    @State private var routeID = ""
    @State private var choice: Int
    @State private var custom: String
    @State private var lowLatency: Bool
    @State private var working = false
    @State private var confirm = false
    @State private var failure: String?

    init(game: Game, model: LibraryModel) {
        _game = State(initialValue: game)
        self.model = model
        let fps = game.management.fps?.limit ?? 0
        _choice = State(initialValue: fps == 0 || FPSProfile.presets.contains(fps) ? fps : -1)
        _custom = State(initialValue: fps > 0 ? String(fps) : "")
        _lowLatency = State(initialValue: game.management.fps?.lowLatency == true)
    }

    private var route: FPSRoute? { review?.routes.first { $0.id == routeID } }
    private var limit: Int? { choice == -1 ? FPSProfile.parse(custom) : choice > 0 ? choice : nil }
    private var profile: FPSProfile? {
        guard let route, let limit else { return nil }
        return route.profile(limit, lowLatency: route.supportsLatency && lowLatency)
    }
    private var canSave: Bool {
        (choice == 0 || profile != nil) && profile != game.management.fps && review != nil
    }
    private var observed: Bool {
        if let report = model.report(for: game), case .matched = report.state { return true }
        return model.activity.running[game.id] != nil
    }
    private var canLaunch: Bool {
        profile != nil && profile == game.management.fps && review?.blocked == nil && !model.busy && !observed
    }
    private var destination: String {
        if let id = game.steamID { return "Steam · App ID " + id }
        return game.exe + " · Direct launch"
    }
    private var sessionNote: String {
        if game.steamID != nil {
            return
                "Other games started by this Steam or EA session may inherit the limit. Quit both clients before switching games or returning to normal launches."
        }
        return
            "Starts the selected executable directly in CrossOver. Shortcut arguments and custom launchers are skipped. Use only for standalone games."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GuideHeading(
                title: "FPS Control", subtitle: game.title + " · " + game.bottle.name,
                symbol: "gauge.with.dots.needle.50percent"
            )
            .lineLimit(2)
            VStack(alignment: .leading, spacing: 12) {
                Picker("Frame rate", selection: $choice) {
                    Text("Off").tag(0)
                    ForEach(FPSProfile.presets, id: \.self) { Text(String($0)).tag($0) }
                    Text("Custom").tag(-1)
                }.pickerStyle(.segmented).accessibilityLabel("Frame rate in FPS")
                if choice == -1 {
                    HStack {
                        TextField("FPS", text: $custom).frame(width: 82).accessibilityLabel("Custom FPS")
                        Text("10–360 FPS · Whole numbers only")
                            .foregroundStyle(limit == nil ? Color.orange : Color.secondary)
                    }
                }
                if let review {
                    if !review.routes.isEmpty {
                        if review.routes.count > 1 {
                            Picker("Launch with", selection: $routeID) {
                                Text("Choose a runtime").tag("")
                                ForEach(review.routes) { item in
                                    Text(item.name + " · " + item.layer.rawValue).tag(item.id)
                                        .help(item.applicationPath)
                                }
                            }
                        }
                        if let route {
                            HStack {
                                Label(route.layer.rawValue, systemImage: "square.3.layers.3d")
                                    .fontWeight(.medium)
                                Spacer()
                                Text(route.name).foregroundStyle(.secondary).lineLimit(1).truncationMode(
                                    .middle
                                ).help(route.applicationPath)
                            }
                            if choice != 0 && route.supportsLatency {
                                Toggle("Low latency · Request one queued frame", isOn: $lowLatency)
                                    .help("Leave off for the layer’s default queue depth.")
                            }
                        }
                    }
                    if let reason = review.unavailable {
                        Label(reason, systemImage: "info.circle")
                    } else if choice == 0 {
                        Text(
                            "Off removes this saved request. Your existing game and bottle settings stay in place."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    } else if let limit, let route {
                        Divider()
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(limit) FPS").font(.title2.bold()).monospacedDigit()
                            Spacer()
                            Text(String(format: "%.2f ms per frame", 1000.0 / Double(limit)))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }.accessibilityElement(children: .combine)
                        if let setting = profile?.setting {
                            Text(setting).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        }
                        Text(
                            route.layer == .dxmt || route.layer == .d3dMetal
                                ? "Experimental. Timing can vary with VSync and display refresh. Actual FPS is unverified."
                                : "Requested target only. The app doesn’t measure the resulting frame rate."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    }
                } else if failure == nil {
                    ProgressView("Checking the installation…").controlSize(.small)
                }
            }.padding(16).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
            if let review, review.unavailable == nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(destination).font(.headline)
                        Text(sessionNote).foregroundStyle(.secondary)
                        if let saved = game.management.fps,
                            !review.routes.contains(where: { $0.id == saved.route })
                        {
                            notice(
                                "The saved configuration changed. Review and save it again, or turn it off.")
                        }
                        if let message = review.blocked {
                            notice(message)
                        } else if observed {
                            notice("Game still detected. Quit the game and refresh.")
                        }
                        ForEach(review.warnings, id: \.self) { notice($0) }
                    }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(
                    height: review.warnings.isEmpty && review.blocked == nil && !observed
                        && game.management.fps?.route == routeID ? 90 : 146)
            }
            if let failure {
                Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(choice == 0 ? "Turn Off" : "Save Limit") { save() }
                    .disabled(!canSave || model.busy)
                Button("Launch with Limit…") { confirm = true }.disabled(!canLaunch)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24).frame(width: 555).disabled(working)
        .interactiveDismissDisabled(working)
        .task { await refresh() }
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

    private func notice(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }

    private func refresh() async {
        working = true
        defer { working = false }
        failure = nil
        do {
            let state = try await model.service.fpsReview(game)
            if let saved = game.management.fps, state.routes.contains(where: { $0.id == saved.route }) {
                routeID = saved.route
            } else if !state.routes.contains(where: { $0.id == routeID }) {
                routeID = state.routes.count == 1 ? state.routes[0].id : ""
            }
            review = state
        } catch {
            review = nil
            failure = LibraryModel.managementError(error)
        }
    }

    private func save() {
        guard canSave, !model.busy else { return }
        let value = profile
        working = true
        model.busy = true
        Task {
            defer {
                working = false
                model.busy = false
            }
            do {
                let updated = try await model.service.saveFPS(value, for: game)
                if let i = model.inventory.games.firstIndex(where: { $0.id == game.id }) {
                    model.inventory.games[i].management = updated
                }
                model.lastLimitedLaunch = nil
                game.management = updated
                if value == nil { dismiss() } else { await refresh() }
            } catch { failure = LibraryModel.managementError(error) }
        }
    }

    private func launch() {
        guard canLaunch, let review, let profile else { return }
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
