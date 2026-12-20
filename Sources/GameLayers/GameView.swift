import GameLayersCore
import SwiftUI

struct GameView: View {
    let game: Game
    let model: LibraryModel
    @Binding var inspecting: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var snapshotID: String?
    @State private var restoring: Snapshot?
    @State private var switching = false
    @State private var wide = false

    private struct ObservationKey: Equatable {
        let date: Date?
        let active: Bool
        let monitoring: Bool
        let executable: URL?
    }

    private var backup: Snapshot? { game.snapshots.first { $0.id == snapshotID } ?? game.snapshots.first }
    private var running: Bool {
        if case .matched = model.report(for: game)?.state { return true }
        return game.running || model.activity.running[game.id] != nil
    }
    private var cacheLocked: Bool {
        running || !game.present || !model.inventory.backupsOnline || model.busy
    }
    private var feedback: Message? {
        model.backupFeedback?.gameID == game.id ? model.backupFeedback?.message : nil
    }

    var body: some View {
        let key = ObservationKey(
            date: model.refreshed, active: phase == .active, monitoring: model.monitoring,
            executable: game.executable)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                GameBanner(game: game, running: running, service: model.service)
                VStack(alignment: .leading, spacing: 18) {
                    GameControls(game: game, model: model)
                    ForEach(
                        Array(
                            Set(
                                (game.isCrossOver ? model.inventory.warnings : [])
                                    + model.inventory.sourceWarnings)
                        ).sorted(), id: \.self
                    ) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(
                            .callout)
                    }
                    if game.isCrossOver {
                        let layout =
                            wide
                            ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
                            : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                        layout {
                            VStack(alignment: .leading, spacing: 18) {
                                RuntimePanel(game: game, model: model, inspecting: $inspecting)
                                PerformancePanel(game: game, model: model)
                                DisplayPanel(game: game, model: model)
                                installation
                                if let mode = game.launcher {
                                    launcher(mode)
                                } else if wide && !game.sessions.isEmpty {
                                    ExitHistory(sessions: game.sessions)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 18) {
                                cache
                                SessionPanel(game: game, model: model)
                                if (!wide || game.launcher != nil) && !game.sessions.isEmpty {
                                    ExitHistory(sessions: game.sessions)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ExpandedGamePanel(game: game, model: model)
                        SessionPanel(game: game, model: model)
                        if !game.sessions.isEmpty { ExitHistory(sessions: game.sessions) }
                    }
                    if let refreshed = model.refreshed {
                        Text("Refreshed \(refreshed.formatted(date:.omitted,time:.shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(22).frame(maxWidth: wide ? 1320 : 820, alignment: .leading).frame(
                    maxWidth: .infinity)
            }
        }
        .onGeometryChange(for: Bool.self) {
            $0.size.width >= 784
        } action: {
            wide = $0
        }
        .task(id: key) { await model.observe(game, active: key.active) }
    }

    private var installation: some View {
        SectionCard(title: "Installation", symbol: "shippingbox") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 7) {
                value("Bottle", game.bottle.name + (game.bottle.msync ? " · MSync" : ""))
                value("Executable", game.exe)
            }.textSelection(.enabled)
            Divider()
            ProfileLink(game: game, model: model)
            Button("Advanced Diagnostics…", systemImage: "waveform.path.ecg.rectangle") {
                model.sheet = .diagnostics(game)
            }.disabled(model.busy).help("Group crash reports and compare builds (⇧⌘I)")
            if game.executable == nil {
                Button("Choose Executable…") { model.sheet = .edit(game) }.disabled(model.busy)
            }
        }
    }
    private func value(_ label: String, _ text: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(text).lineLimit(2).truncationMode(.middle).help(text)
        }
    }
    func launcher(_ mode: LauncherState) -> some View {
        SectionCard(title: "Shader Compatibility", symbol: "square.3.layers.3d") {
            HStack {
                Text(mode.rawValue).fontWeight(.medium)
                Spacer()
                Button(mode == .original ? "Use Shared Fix…" : "Restore Original…") { switching = true }
                    .disabled(cacheLocked || model.inventory.clientsRunning)
            }
            if model.inventory.clientsRunning {
                Text("Quit Steam and EA, then refresh to switch launchers.").foregroundStyle(.secondary)
            }
            if let event = game.shaderEvent, let log = game.shaderLog {
                HStack {
                    Text("Last shared run · " + event).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Show Log") { model.reveal(log) }.buttonStyle(.link)
                }
            }
        }.alert("Switch this Steam launcher?", isPresented: $switching) {
            Button("Cancel", role: .cancel) {}
            Button("Switch") { model.perform(.launcher(mode.other), for: game) }
        } message: {
            Text(
                "Game Layers will back up the current launch option before selecting \(mode.other.rawValue) for this game."
            )
        }
    }
    private func backupPicker(_ backup: Snapshot) -> some View {
        Picker("Backup", selection: Binding(get: { backup.id }, set: { snapshotID = $0 })) {
            ForEach(game.snapshots) { item in
                Text(item.time + " · " + item.bytes.formatted(.byteCount(style: .file))).tag(item.id)
            }
        }.labelsHidden().accessibilityLabel("Shader cache backup")
    }
    @ViewBuilder private func backupActions(_ backup: Snapshot) -> some View {
        Button("Show Backups") {
            model.reveal(model.inventory.settings.backupRoot.appending(path: game.cacheKey + "/" + backup.id))
        }.buttonStyle(.link)
        Button("Restore…") { restoring = backup }.disabled(
            cacheLocked || game.restriction != nil || backup.compatibility.blocked)
    }
    var cache: some View {
        SectionCard(title: "Shader Cache", symbol: "externaldrive") {
            if let cache = game.cache {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(
                            game.bytes == 0 ? "No cache data" : game.bytes.formatted(.byteCount(style: .file))
                        ).font(.headline).monospacedDigit()
                        Text(game.renderer == .d9mt ? "D9MT pipeline file" : "D3DMetal per-game folder").font(
                            .callout
                        ).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Show in Finder", systemImage: "folder") { model.reveal(cache) }.labelStyle(
                        .iconOnly
                    ).help("Show cache in Finder").disabled(game.bytes == 0)
                    Button("Back Up Now") { model.perform(.backup, for: game) }.disabled(
                        cacheLocked || game.bytes == 0)
                }
                if !model.inventory.backupsOnline {
                    Text("Connect your backup drive or choose another folder in Settings.").foregroundStyle(
                        .secondary)
                } else if running {
                    Text("Quit the game before managing the cache.").foregroundStyle(.secondary)
                }
                if let feedback {
                    Label {
                        Text(feedback.detail).font(.callout).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            .transition(.symbolEffect(.appear))
                    }.transition(.opacity).task(id: feedback.id) {
                        do { try await Task.sleep(for: .seconds(5)) } catch { return }
                        if model.backupFeedback?.message.id == feedback.id { model.backupFeedback = nil }
                    }
                }
                if let restriction = game.restriction { Text(restriction).foregroundStyle(.orange) }
                if let backup {
                    Divider()
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            backupPicker(backup).fixedSize()
                            Spacer()
                            backupActions(backup)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            backupPicker(backup)
                            HStack {
                                Spacer()
                                backupActions(backup)
                            }
                        }
                    }
                    let status = backup.compatibility
                    Label(
                        status.explanation,
                        systemImage: status.blocked
                            ? "xmark.octagon"
                            : status.needsReview ? "exclamationmark.triangle" : "checkmark.circle"
                    )
                    .font(.callout).foregroundStyle(status == .match ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .alert(
                        restoring?.compatibility.needsReview == true
                            ? "Restore an unverified cache?" : "Restore this cache?",
                        isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                        presenting: restoring
                    ) { item in
                        Button("Cancel", role: .cancel) {}
                        Button(item.compatibility.needsReview ? "Restore Anyway" : "Restore") {
                            model.perform(
                                .restore(item.id, allowUnverified: item.compatibility.needsReview), for: game)
                        }
                    } message: { item in
                        Text(
                            (item.compatibility.needsReview
                                ? item.compatibility.explanation + ". Check compatibility first. " : "")
                                + "Game Layers will verify the files from \(item.time) and back up the current cache before replacing it."
                        )
                    }
                }
            } else {
                Text("Cache management is unavailable for this configuration.").foregroundStyle(.secondary)
            }
        }.animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: feedback?.id)
    }
}
struct SectionCard<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(.tint)
            }.font(.headline).accessibilityAddTraits(.isHeader)
            GroupBox {
                VStack(alignment: .leading, spacing: 12) { content }.frame(
                    maxWidth: .infinity, alignment: .leading
                ).padding(8)
            }
        }
    }
}
