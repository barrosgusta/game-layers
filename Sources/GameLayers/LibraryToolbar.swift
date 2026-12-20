import AppKit
import GameLayersCore
import SwiftUI

struct LibraryToolbar: CustomizableToolbarContent {
    let model: LibraryModel
    @Binding var inspecting: Bool
    var body: some CustomizableToolbarContent {
        ToolbarItem(id: "library.add") {
            Button("Add Game", systemImage: "plus") { model.sheet = .add }
                .help("Add game (⌘N)").disabled(model.busy || !model.loaded)
        }.visibilityPriority(.low)
        ToolbarItem(id: "library.refresh") {
            Button("Refresh", systemImage: "arrow.clockwise") { model.reload() }
                .help("Refresh library (⌘R)").disabled(model.busy)
        }
        ToolbarSpacer(.fixed)
        ToolbarItem(id: "game.doctor") {
            Button("Compatibility Doctor…", systemImage: "stethoscope") {
                if let game = model.game { model.sheet = .doctor(game) }
            }.disabled(model.game?.isCrossOver != true || model.busy).help("Compatibility Doctor (⇧⌘D)")
        }.visibilityPriority(.high)
        ToolbarItem(id: "game.check") {
            Button("Run Checks", systemImage: "checkmark.circle") {
                if let game = model.game { model.check(game) }
            }.disabled(model.game == nil || model.busy).help("Run installation checks")
        }.visibilityPriority(.high)
        ToolbarItem(id: "game.export") {
            Button("Export Diagnostics…", systemImage: "square.and.arrow.up") { model.previewReport() }
                .disabled(model.game == nil).help("Preview and export diagnostics")
        }
        ToolbarItem(id: "game.options") {
            Menu("Game Options", systemImage: "ellipsis") {
                if let game = model.game {
                    GameActions(model: model, game: game)
                    Divider()
                    Button("Run Checks") { model.check(game) }.disabled(model.busy)
                    Button("Export Diagnostics…") { model.previewReport() }
                }
            }.disabled(model.game == nil).help("Game options")
        }
        ToolbarSpacer(.fixed)
        ToolbarItem(id: "game.inspector") {
            Toggle("Inspector", systemImage: "sidebar.right", isOn: $inspecting)
                .help(inspecting ? "Hide inspector" : "Show inspector")
        }.visibilityPriority(.high)
        ToolbarItem(id: "library.runtimes") {
            Button("Runtime Manager…", systemImage: "shippingbox") { model.sheet = .runtimes }
                .help("Runtime Manager (⇧⌘R)").disabled(model.busy)
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "library.settings") {
            SettingsLink { Label("Settings", systemImage: "gearshape") }
        }.defaultCustomization(.hidden)
    }
}

struct GameActions: View {
    let model: LibraryModel
    let game: Game
    var body: some View {
        Button(
            game.management.favorite ? "Remove from Favorites" : "Add to Favorites",
            systemImage: game.management.favorite ? "star.slash" : "star"
        ) { model.favorite(game) }
        .disabled(model.busy || game.management.unreadable)
        if game.isCrossOver {
            Button("Advanced Configuration…", systemImage: "slider.horizontal.3") {
                model.sheet = .advanced(game)
            }
            .disabled(model.busy)
            Button("Display Settings…", systemImage: "display") { model.sheet = .display(game) }
                .disabled(model.busy)
            Button("FPS Control…", systemImage: "gauge.with.dots.needle.50percent") {
                model.sheet = .fps(game)
            }
            .disabled(model.busy || game.management.unreadable)
        }
        Button("Manage Game…", systemImage: "slider.horizontal.3") { model.sheet = .manage(game) }
            .disabled(model.busy || game.management.unreadable)
        if game.hasLaunchTarget {
            Button("Launch Game…", systemImage: "play.fill") { model.launching = game }.disabled(
                !model.canOpen(game))
        }
        Divider()
        Button("Advanced Diagnostics…", systemImage: "waveform.path.ecg.rectangle") {
            model.sheet = .diagnostics(game)
        }.disabled(model.busy)
        if game.isCrossOver {
            Button("Compatibility Profile…", systemImage: "checklist") {
                model.sheet = .doctor(game, .profile)
            }
            .disabled(model.busy)
            Button("Compatibility Doctor…", systemImage: "stethoscope") { model.sheet = .doctor(game) }
                .disabled(model.busy)
            Button("Runtime Manager…", systemImage: "shippingbox") { model.sheet = .runtimes }
                .disabled(model.busy)
        }
        Button("Show in Finder", systemImage: "folder") { model.reveal(game.folder) }.disabled(!game.present)
        if game.application == nil {
            Button("Edit Entry…", systemImage: "pencil") { model.sheet = .edit(game) }.disabled(model.busy)
        }
        Button("Copy Executable Path", systemImage: "doc.on.doc") {
            guard let path = game.executable else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path.path, forType: .string)
        }.disabled(game.executable == nil)
    }
}

extension LibraryModel {
    func report(for game: Game) -> LiveReport? {
        if monitoring { return activity.reports[game.id] }
        guard observation?.gameID == game.id, observation?.exe == game.executable else { return nil }
        return observation?.report
    }

    func previewReport() {
        guard let game else { return }
        sheet = .report(
            DiagnosticReport.markdown(
                game: game, live: report(for: game), history: activity.history[game.id] ?? [],
                appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                backupsOnline: inventory.backupsOnline))
    }
}

struct LibraryFooter: View {
    let model: LibraryModel
    let grouping: Binding<Grouping>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 10) {
            if model.busy {
                ProgressView().controlSize(.small).accessibilityLabel("Working")
            } else {
                Menu {
                    Toggle("Monitor in Background", isOn: model.monitoringBinding)
                    SettingsLink { Text("Settings…") }
                } label: {
                    Image(
                        systemName: model.monitorError == nil
                            ? model.monitoring ? "waveform.circle.fill" : "waveform.circle"
                            : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(
                        model.monitorError != nil
                            ? Color.orange : model.monitoring ? Color.accentColor : Color.secondary
                    )
                    .contentTransition(.symbolEffect(.replace))
                    .animation(reduceMotion ? nil : .smooth, value: model.monitoring)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Library monitoring").accessibilityValue(
                        model.monitoring ? "On" : "Off"
                    )
                    .help(
                        model.monitorError
                            ?? (model.monitoring ? "Background monitoring on" : "Background monitoring off"))
            }
            let count = model.inventory.games.count
            let bottles = model.inventory.bottles.count
            let filtering = model.filters != LibraryFilters() || !model.query.isEmpty
            Text(
                filtering
                    ? "\(model.visible.count) of \(count) entries"
                    : "\(count) \(count == 1 ? "entry" : "entries") · \(bottles) \(bottles == 1 ? "bottle" : "bottles")"
            )
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 2)
            Menu("Group By", systemImage: "line.3.horizontal.decrease") {
                Picker("Group By", selection: grouping) {
                    ForEach(Grouping.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.inline)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize().help(
                "Group library")
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }
}
