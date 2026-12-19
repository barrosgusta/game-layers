import AppKit
import GameLayersCore
import SwiftUI

struct DisplayPanel: View {
    let game: Game
    let model: LibraryModel
    var body: some View {
        SectionCard(title: "Display", symbol: "display") {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(game.display.isEmpty ? "Game settings unknown" : game.display)
                        .fontWeight(.medium).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    Text(
                        game.bottle.highResolution.map { "Bottle HiDPI " + ($0 ? "on" : "off") }
                            ?? (game.bottle.inheritsResolution
                                ? "Bottle HiDPI default" : "Bottle HiDPI unknown")
                    )
                    .foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Button("Display Settings…") { model.sheet = .display(game) }
                    .disabled(model.busy).help("Review display settings (⇧⌘V)")
            }
        }
    }
}

struct DisplaySettingsView: View {
    let game: Game
    let model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var scope: DisplayScope = .game
    @State private var review: DisplayReview?
    @State private var profile: DisplayProfile?
    @State private var retina: Bool?
    @State private var width = ""
    @State private var height = ""
    @State private var working = false
    @State private var confirmation: DisplayValue?
    @State private var restoring = false
    @State private var issue: String?
    @State private var success: String?

    private var next: DisplayValue? {
        if scope == .bottle { return .retina(retina) }
        guard var profile, let size = RenderSize(width, height) else { return nil }
        profile.size = size
        return .game(profile)
    }

    private var blocker: String? {
        if let message = review?.blocked { return message }
        if model.activity.running[game.id] != nil { return "Quit the game and refresh before editing." }
        if let report = model.report(for: game), case .matched = report.state {
            return "Game still detected. Quit it and refresh before editing."
        }
        return nil
    }

    private var scopeNote: String {
        if scope == .bottle {
            let count = review?.bottleCount ?? 0
            let entries = count == 1 ? "1 library entry" : "\(count) library entries"
            return "HiDPI affects every app in the \(game.bottle.name) bottle, including \(entries). Restart the bottle to see the effect."
        }
        return review?.shared == true
            ? "This game uses your Mac’s Documents folder. Other installations using this profile will see the change."
            : "Updates the saved game settings in this bottle. Relaunch the game to check the result."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GuideHeading(
                title: "Display Settings", subtitle: game.title + " · " + game.bottle.name, symbol: "display"
            )
            .lineLimit(2)
            Picker("Settings scope", selection: $scope) {
                ForEach(DisplayScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).accessibilityLabel("Settings scope")
            if let review, review.scope == scope, let current = review.current {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Saved").foregroundStyle(.secondary)
                        Text(current.summary).fontWeight(.medium).monospacedDigit()
                        Spacer()
                        Text(review.source).font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    if scope == .game, let profile {
                        editor(profile)
                    } else {
                        Picker("High resolution (HiDPI)", selection: $retina) {
                            if current == .retina(nil) { Text("Default").tag(nil as Bool?) }
                            Text("Off").tag(false as Bool?)
                            Text("On").tag(true as Bool?)
                        }.pickerStyle(.segmented)
                        Text(
                            "On exposes higher pixel resolutions to Windows apps. Off lets the Mac scale the image. The Mac’s display settings stay unchanged."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    }
                    if let next, next != current {
                        Divider()
                        Label(next.summary, systemImage: "arrow.right.circle.fill")
                            .foregroundStyle(.tint).fontWeight(.medium).monospacedDigit()
                            .accessibilityLabel("Proposed settings, " + next.summary)
                    }
                }.padding(16).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 9) {
                    Label(
                        scopeNote, systemImage: scope == .bottle || review.shared ? "person.2" : "info.circle"
                    )
                    if let previous = review.previous {
                        Label("Previous · " + previous.summary, systemImage: "clock.arrow.circlepath")
                    } else if review.previousChanged {
                        Label(
                            "Saved settings changed elsewhere. Restore is unavailable. A new edit replaces the previous backup.",
                            systemImage: "exclamationmark.triangle")
                    } else {
                        Label(
                            "A local backup of the display values is saved before each change.",
                            systemImage: "clock.arrow.circlepath")
                    }
                    if let blocker {
                        Label(blocker, systemImage: "lock.fill").foregroundStyle(.primary).fontWeight(.medium)
                    }
                }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if issue == nil {
                ProgressView("Checking saved settings…").controlSize(.small).frame(height: 90)
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").fixedSize(
                    horizontal: false, vertical: true)
            }
            if let success, next == review?.current {
                Label(success, systemImage: "checkmark.circle").foregroundStyle(.green).font(.callout)
            }
            HStack {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
                    .help("Discard the preview and reread the saved settings")
                if let previous = review?.previous {
                    Button("Restore Previous…") {
                        restoring = true
                        confirmation = previous
                    }
                    .disabled(blocker != nil || model.busy)
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply…") {
                    restoring = false
                    confirmation = next
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    next == nil || next == review?.current || review?.current == nil || blocker != nil
                        || model.busy)
            }
        }
        .padding(24).frame(width: 580)
        .disabled(working).interactiveDismissDisabled(working)
        .task(id: scope) { await refresh() }
        .alert(
            restoring
                ? "Restore previous settings?"
                : scope == .bottle ? "Change HiDPI for the entire bottle?" : "Apply display settings?",
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { target in
            Button("Cancel", role: .cancel) {}
            Button(restoring ? "Restore" : "Apply") { apply(target) }
        } message: { target in
            Text(
                "\(game.title) · \(game.bottle.name)\n\(review?.source ?? "")\n\n\(review?.current?.summary ?? "") → \(target.summary)\n\n\(scopeNote)\n\nThe current values will replace the previous display backup."
            )
        }
    }

    @ViewBuilder private func editor(_ draft: DisplayProfile) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
            GridRow {
                Text("Window mode")
                Picker(
                    "Window mode",
                    selection: Binding(
                        get: { draft.mode },
                        set: { mode in
                            var changed = draft
                            changed.mode = mode
                            if changed.size != draft.size { select(changed.size) }
                            profile = changed
                        })
                ) {
                    ForEach(WindowMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Window mode")
            }
            GridRow {
                Text("Resolution")
                HStack {
                    TextField("Width", text: $width).accessibilityLabel("Width in pixels").frame(width: 76)
                    Text("×").foregroundStyle(.secondary)
                    TextField("Height", text: $height).accessibilityLabel("Height in pixels").frame(width: 76)
                    Text("px").foregroundStyle(.secondary)
                    Spacer()
                    Menu("Presets") { presets }.fixedSize()
                }.monospacedDigit()
            }
            if let sync = draft.sync {
                GridRow {
                    Text("VSync")
                    Picker("Vertical sync", selection: Binding(get: { sync }, set: { profile?.sync = $0 })) {
                        ForEach(
                            VerticalSync.allCases.filter { $0 != .half || draft.format == .redDead },
                            id: \.self
                        ) {
                            Text($0.rawValue).tag($0)
                        }
                    }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Vertical sync")
                }
            }
        }
        if next == nil {
            Text("Use whole pixels. Minimum 640 × 360, maximum 8192 per side and 35.4 million pixels total.")
                .font(.callout).foregroundStyle(.orange)
        } else {
            Text(
                "Mode \(draft.format.code(for:draft.mode)) · "
                    + (draft.mode == .borderless
                        ? "Borderless games may use the desktop size."
                        : draft.sync == nil
                            ? "This profile has no supported VSync switch."
                            : "Game options may override these settings.")
            )
            .foregroundStyle(.secondary).font(.callout)
        }
    }

    @ViewBuilder private var presets: some View {
        let screens = NSScreen.screens
        ForEach(screens.indices, id: \.self) { index in
            let screen = screens[index]
            let frame = screen.frame.size
            let scale = screen.backingScaleFactor
            Menu(screen.localizedName) {
                if let logical = RenderSize(String(Int(frame.width)), String(Int(frame.height))) {
                    Button("Logical · " + logical.label) { select(logical) }
                }
                if scale > 1,
                    let backing = RenderSize(
                        String(Int(frame.width * scale)), String(Int(frame.height * scale)))
                {
                    Button("Backing pixels · " + backing.label) { select(backing) }
                }
            }
        }
        Divider()
        ForEach(
            [
                "1280x720", "1600x900", "1920x1080", "1920x1200", "2560x1440", "2560x1600", "3440x1440",
                "3840x2160",
            ], id: \.self
        ) { preset in
            let parts = preset.components(separatedBy: "x")
            if let size = RenderSize(parts[0], parts[1]) {
                Button(size.label) { select(size) }
            }
        }
    }
    private func select(_ size: RenderSize) {
        width = String(size.width)
        height = String(size.height)
    }

    private func refresh() async {
        working = true
        defer { working = false }
        review = nil
        profile = nil
        issue = nil
        success = nil
        do {
            let result = try await model.service.displayReview(game, scope: scope)
            guard !Task.isCancelled else { return }
            review = result
            switch result.current {
            case .game(let draft):
                profile = draft
                select(draft.size)
            case .retina(let value): retina = value
            case nil: break
            }
        } catch { issue = LibraryModel.managementError(error) }
    }

    private func apply(_ target: DisplayValue) {
        guard let review, review.scope == scope, !working, !model.busy, blocker == nil else { return }
        working = true
        model.busy = true
        Task {
            defer {
                working = false
                model.busy = false
            }
            do {
                try await model.service.applyDisplay(target, for: game, reviewed: review)
                model.inventory = try await model.service.scan()
                model.chooseVisible()
                model.refreshed = Date()
                await refresh()
                if self.review?.current == target {
                    success = "Saved and verified. Check the result after relaunch."
                }
            } catch {
                issue = LibraryModel.managementError(error)
                self.review = nil
            }
        }
    }
}
