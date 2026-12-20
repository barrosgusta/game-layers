import GameLayersCore
import SwiftUI

struct ExpandedGamePanel: View {
    let game: Game
    let model: LibraryModel

    var body: some View {
        if let app = game.application {
            SectionCard(title: "Application", symbol: "macwindow") {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    row("App", app.bundle.lastPathComponent)
                    if let version = app.version { row("Version", version) }
                    if let revision = app.revision { row("Source revision", revision) }
                    row("Library", app.automatic ? "Discovered automatically" : "Added manually")
                }.textSelection(.enabled)
                if !game.present {
                    Label(
                        "Reconnect the app or add it again from its new location.",
                        systemImage: "externaldrive.badge.exclamationmark"
                    ).foregroundStyle(.orange)
                }
                if let available = app.workFolderAvailable {
                    Divider()
                    if available {
                        Label("MacNativeGames work folder connected", systemImage: "checkmark.circle")
                    } else {
                        Label(
                            "Reconnect the MacNativeGames work folder and refresh to launch.",
                            systemImage: "exclamationmark.triangle"
                        ).foregroundStyle(.orange)
                    }
                }
                Text(
                    "Launch opens the app through macOS. The app manages its own graphics, game data and updates."
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                actions
            }
        } else {
            SectionCard(title: "Wine prefix", symbol: "shippingbox") {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    row("Prefix", game.bottle.name)
                    row("Executable", game.exe)
                    if let id = game.steamID { row("Steam app", id) }
                    if !game.build.isEmpty { row("Build", game.build) }
                }.textSelection(.enabled)
                if game.executable == nil {
                    Button("Choose Executable…") { model.sheet = .edit(game) }.disabled(model.busy)
                }
                Text(
                    "Open this game in its Wine manager. Game Layers inspects the prefix without changing it."
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                actions
            }
            SectionCard(title: "Graphics", symbol: "cpu") {
                let summary = RuntimeSummary(game: game, report: model.report(for: game))
                LabeledContent("Local evidence", value: game.renderer.rawValue)
                Text(game.evidence).foregroundStyle(.secondary)
                Divider()
                LabeledContent("Loaded libraries", value: summary.value)
                Text(summary.explanation).foregroundStyle(.secondary)
            }
        }
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack { buttons }.fixedSize()
            VStack(alignment: .leading, spacing: 9) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button("Run Checks", systemImage: "checkmark.circle") { model.check(game) }.disabled(model.busy)
        Button("Advanced Diagnostics…", systemImage: "waveform.path.ecg.rectangle") {
            model.sheet = .diagnostics(game)
        }.disabled(model.busy || game.executable == nil)
        Button("Show in Finder", systemImage: "folder") { model.reveal(game.folder) }.disabled(!game.present)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).lineLimit(2).truncationMode(.middle).help(value)
        }
    }
}
