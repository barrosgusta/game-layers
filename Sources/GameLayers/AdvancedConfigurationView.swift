import AppKit
import GameLayersCore
import SwiftUI

struct AdvancedConfigurationView: View {
    let model: LibraryModel
    @State private var game: Game

    init(model: LibraryModel, game: Game) {
        self.model = model
        _game = State(initialValue: game)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var scope: AdvancedScope = .graphics
    @State private var review: AdvancedReview?
    @State private var profiles = [SteamProfileChoice]()
    @State private var profileID: String?
    @State private var draft = [String: String]()
    @State private var working = false
    @State private var preview = false
    @State private var restoring = false
    @State private var issue: String?
    @State private var saved = false
    @State private var crossOver: NSRunningApplication?
    @State private var confirmingQuit = false
    // Coalesce automatic and manual checks. Apply independently revalidates
    // the live processes and reviewed settings before writing.
    @State private var checkInFlight = false
    @State private var quitIssue: String?
    @Environment(\.scenePhase) private var phase

    private var values: [String: String] { restoring ? review?.previous ?? [:] : draft }
    private var changes: [AdvancedChange] { review?.changes(to: values) ?? [] }
    private var ready: Bool {
        guard let review, review.scope == scope, review.profileID == profileID, review.valid(values),
            !changes.isEmpty
        else { return false }
        return !model.busy && !working
    }
    private var blocked: String? { review?.blocked }
    private var runningCrossOver: NSRunningApplication? {
        let matches = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.codeweavers.CrossOver"
        )
        .filter { !$0.isTerminated && $0.executableURL?.lastPathComponent == "CrossOver" }
        return matches.count == 1 ? matches.first : nil
    }
    private var target: String {
        let n = review?.affected ?? 0
        let count = n == 1 ? "1 library entry" : "\(n) library entries"
        switch scope {
        case .graphics, .environment: return "Entire \(game.bottle.name) bottle · \(count)"
        case .libraries: return "\(game.exe) in \(game.bottle.name) · \(count)"
        case .launch:
            let name = profiles.first(where: { $0.id == profileID })?.name ?? "Choose a profile"
            return "\(name) · App ID \(game.steamID ?? "")"
        }
    }
    private var guidance: String {
        switch scope {
        case .graphics:
            return
                "Automatic lets CrossOver choose a graphics layer. Inherit removes the saved preference. Check loaded libraries after relaunch."
        case .environment:
            return
                "These variables affect the entire bottle. Inherit removes the explicit value. Bottle FPS limits can conflict with per-game FPS Control."
        case .libraries:
            return
                "Wine applies these rules to every executable with this filename in the bottle. Inherit keeps global rules in effect. Use only trusted DLLs."
        case .launch:
            return
                "Only this local account and game will change. Check the account yourself. Game Layers cannot tell which account is active."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            GuideHeading(
                title: preview ? (restoring ? "Review Restore" : "Review Changes") : "Advanced Configuration",
                subtitle: game.title + " · " + game.bottle.name, symbol: "slider.horizontal.3"
            ).lineLimit(2)
            if !preview {
                Picker("Section", selection: $scope) {
                    ForEach(AdvancedScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Configuration section")
            }
            if scope == .launch && !profiles.isEmpty && !preview {
                Picker(
                    "Steam account",
                    selection: Binding(
                        get: { profileID },
                        set: { choice in
                            profileID = choice
                            Task { await load() }
                        })
                ) {
                    Text("Choose a local profile").tag(nil as String?)
                    ForEach(profiles) { Text($0.name).tag($0.id as String?) }
                }
            }
            if let review, review.scope == scope, !review.fields.isEmpty {
                Label(
                    target,
                    systemImage: scope.bottleWide
                        ? "shippingbox" : scope == .libraries ? "square.stack.3d.up" : "person.crop.circle"
                )
                .font(.headline).lineLimit(2)
                if preview { comparison } else { editor(review) }
                ViewThatFits(in: .vertical) {
                    instructions(review)
                    ScrollView { instructions(review) }.frame(height: 124)
                }.frame(maxHeight: 124, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
                if saved && !preview && changes.isEmpty {
                    Label(
                        "Saved and verified. Relaunch to check the effect.", systemImage: "checkmark.circle"
                    ).foregroundStyle(.green).font(.callout)
                }
            } else if issue == nil {
                if working {
                    ProgressView("Reading configuration…").controlSize(.small).frame(height: 80)
                } else if scope == .launch {
                    Text(guidance).foregroundStyle(.secondary)
                }
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").fixedSize(
                    horizontal: false, vertical: true)
            }
            if let blocked {
                waiting(blocked)
            } else if preview && issue == nil {
                Label(
                    "Ready to apply. This replaces the last backup for this target and section.",
                    systemImage: "checkmark.circle"
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            controls
        }
        .padding(24).frame(width: 616).disabled(working)
        .interactiveDismissDisabled(working)
        .task(id: scope) {
            profileID = nil
            profiles = []
            await load()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if blocked != nil || preview { await recheck() }
            }
        }
        .onChange(of: phase) { _, value in
            if value == .active { Task { await recheck() } }
        }
        .alert("Quit CrossOver?", isPresented: $confirmingQuit) {
            Button("Cancel", role: .cancel) {}
            Button("Quit CrossOver") {
                guard let app = crossOver, app == runningCrossOver, !app.isTerminated else {
                    Task { await recheck() }
                    return
                }
                if !app.terminate() { quitIssue = "CrossOver could not quit. Close it from its own menu." }
                Task { await recheck() }
            }
        } message: {
            Text(
                "Save your work and close games first. CrossOver will be asked to quit normally. Windows apps may stay open. Game Layers will check again without applying changes."
            )
        }
    }

    @ViewBuilder private func editor(_ review: AdvancedReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if scope == .launch {
                Text("Game arguments").fontWeight(.medium)
                TextField("-windowed -noborder", text: binding("LaunchOptions"))
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Game arguments")
                    .autocorrectionDisabled()
                HStack {
                    Menu("Add Flag") {
                        ForEach(AdvancedField.flags, id: \.self) { flag in
                            let current = draft["LaunchOptions"] ?? ""
                            let addition = current.isEmpty ? flag : current + " " + flag
                            Button(flag) { draft["LaunchOptions"] = addition }
                                .disabled(!AdvancedField.safeOptions(addition))
                        }
                    }.fixedSize()
                    Button("Clear Flags") { binding("LaunchOptions").wrappedValue = "" }
                    Spacer()
                }
                Text(
                    review.valid(draft)
                        ? "Use Add Flag or enter supported switches. Try -w 1920 -h 1080 -refresh 60. Game support varies."
                        : "Use supported flags without conflicting switches, paths, wrappers or commands."
                )
                .font(.callout).foregroundStyle(review.valid(draft) ? Color.secondary : .orange)
            } else {
                HStack(spacing: 8) {
                    Text("Setting").frame(width: labelWidth, alignment: .leading)
                    Text("Saved").frame(width: 125, alignment: .leading)
                    Text("Proposed").frame(width: 174, alignment: .leading)
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(review.fields) { field in
                            row(field, review: review)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicatorsFlash(onAppear: true)
                .frame(height: editorHeight(review))
                if scope == .environment && !review.valid(draft) {
                    Text("Enter 10–360 FPS or clear the field to inherit.").font(.callout).foregroundStyle(
                        .orange)
                }
            }
        }.padding(16).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    private func instructions(_ review: AdvancedReview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(guidance)
            ForEach(review.notes, id: \.self) { message in
                Label(message, systemImage: "info.circle")
            }
        }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func waiting(_ reason: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "lock.fill").foregroundStyle(.orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(reason).fontWeight(.semibold)
                Text(
                    quitIssue
                        ?? (scope == .launch
                            ? "Close the game and its clients. Checking automatically."
                            : "Windows apps can stay open after CrossOver quits. Checking automatically.")
                )
                .foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if scope != .launch && crossOver != nil {
                Button("Quit CrossOver…") { confirmingQuit = true }.fixedSize()
            }
        }.font(.callout).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }

    private func recheck() async {
        guard !working, !checkInFlight, !confirmingQuit, let old = review, old.scope == scope else { return }
        checkInFlight = true
        defer { checkInFlight = false }
        let lastScope = scope
        do {
            let reason = try await model.service.advancedBlock(game, scope: lastScope)
            guard !Task.isCancelled, review == old, scope == lastScope, !working else { return }
            crossOver = runningCrossOver
            if crossOver == nil { quitIssue = nil }
            guard reason != old.blocked else { return }
            if reason != nil {
                review?.blocked = reason
                return
            }
            // A client may rewrite settings as it exits. Re-read before enabling Apply.
            let current = try await model.service.advancedReview(game, scope: lastScope, profileID: profileID)
            guard !Task.isCancelled, review == old, scope == lastScope, !working else { return }
            if !current.sameReview(as: old) {
                await load(keepDraft: true)
                issue = "Settings changed while waiting. Review the latest values before applying."
            } else {
                review = current
            }
        } catch {
            guard !Task.isCancelled, review == old, scope == lastScope, !working else { return }
            review?.blocked = "Couldn’t verify running apps or settings. Refresh the library."
        }
    }

    private var labelWidth: CGFloat { scope == .graphics ? 221 : 204 }

    private func editorHeight(_ review: AdvancedReview) -> CGFloat {
        if scope == .graphics { return CGFloat(review.fields.count) * 48 }
        let libraries = scope == .libraries
        let rows = min(review.fields.count, libraries ? 6 : 4)
        return CGFloat(rows) * (libraries ? 34 : 48) - 8
    }

    private func row(_ field: AdvancedField, review: AdvancedReview) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(field.name).fontWeight(.medium)
                if scope.bottleWide {
                    Text(field.id).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }
            }.frame(width: labelWidth, alignment: .leading)
            Text(field.label(review.current[field.id])).foregroundStyle(.secondary)
                .frame(width: 125, alignment: .leading)
            Group {
                if field.rate {
                    HStack {
                        TextField("Inherit", text: binding(field.id))
                            .accessibilityLabel(field.name).monospacedDigit()
                        Text("FPS").foregroundStyle(.secondary)
                    }
                } else {
                    Picker(field.name, selection: binding(field.id)) {
                        Text("Inherit").tag("")
                        ForEach(field.options, id: \.self) { option in Text(field.label(option)).tag(option) }
                    }.labelsHidden().accessibilityLabel(field.name)
                }
            }.frame(width: 174, alignment: .leading)
        }.frame(minHeight: scope == .libraries ? 26 : 40)
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(
            get: { draft[key] ?? "" },
            set: { value in
                if value.isEmpty && !(scope == .launch && review?.current[key] != nil) {
                    draft.removeValue(forKey: key)
                } else {
                    draft[key] = value
                }
            })
    }

    private var comparison: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(changes) { change in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(change.id).fontWeight(.medium)
                        HStack(alignment: .firstTextBaseline) {
                            Text(change.before).foregroundStyle(.secondary)
                            Image(systemName: "arrow.right").accessibilityLabel("changes to")
                            Text(change.after).foregroundStyle(.tint)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: min(235, CGFloat(changes.count) * 61 + 12))
            .padding(16).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var controls: some View {
        HStack {
            if preview {
                Button("Back") {
                    preview = false
                    restoring = false
                }.keyboardShortcut(.cancelAction)
                Button("Check Again", systemImage: "arrow.clockwise") { Task { await recheck() } }
                    .help("Recheck running apps and keep this preview")
                Spacer()
                Button(restoring ? "Restore Values" : "Apply Changes") { apply() }
                    .buttonStyle(.borderedProminent).disabled(!ready || blocked != nil)
            } else {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await load(keepDraft: true) } }
                    .help(
                        "Refresh the file and check running apps. Changes to saved values reset the preview.")
                if review?.previous != nil {
                    Button("Restore Previous…") {
                        restoring = true
                        preview = true
                    }
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Review Changes…") {
                    restoring = false
                    preview = true
                }
                .buttonStyle(.borderedProminent).disabled(!ready)
            }
        }
    }

    private func load(keepDraft: Bool = false) async {
        let old = review
        working = true
        defer { working = false }
        review = nil
        preview = false
        restoring = false
        saved = false
        issue = nil
        do {
            let result = try await model.service.advancedReview(game, scope: scope, profileID: profileID)
            guard !Task.isCancelled else { return }
            if !keepDraft || old?.scope != result.scope || old?.profileID != result.profileID
                || old?.current != result.current || old?.fields != result.fields
            {
                draft = result.current
            }
            profiles = result.profiles
            crossOver = runningCrossOver
            quitIssue = nil
            review = result
        } catch {
            issue = LibraryModel.managementError(error)
            if scope == .launch && profileID != nil {
                let list = try? await model.service.advancedReview(game, scope: .launch)
                profiles = list?.profiles ?? []
                if !profiles.contains(where: { $0.id == profileID }) { profileID = nil }
            }
        }
    }

    private func apply() {
        guard let review, ready, blocked == nil, preview else { return }
        let requested = values
        working = true
        model.busy = true
        Task {
            defer {
                working = false
                model.busy = false
            }
            do {
                try await model.service.applyAdvanced(requested, for: game, reviewed: review)
                model.inventory = try await model.service.scan()
                model.refreshed = Date()
                if let updated = model.inventory.games.first(where: { $0.id == game.id }) {
                    game = updated
                }
                model.chooseVisible()
                await load()
                saved = self.review?.current == requested
            } catch {
                issue = LibraryModel.managementError(error)
                preview = false
                restoring = false
                self.review = nil
            }
        }
    }
}
