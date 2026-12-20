import GameLayersCore
import SwiftUI

struct RuntimePanel: View {
    let game: Game
    let model: LibraryModel
    @Binding var inspecting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func field(_ title: String, value: String, symbol: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
                    .contentTransition(.symbolEffect(.replace))
                Text(value).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    var body: some View {
        let summary = RuntimeSummary(game: game, report: model.report(for: game))
        let confirmed = summary.status == .detected
        SectionCard(title: "Graphics", symbol: "square.3.layers.3d") {
            HStack(alignment: .top, spacing: 16) {
                field(
                    "Configured", value: game.renderer.rawValue, symbol: "slider.horizontal.3",
                    color: .accentColor)
                Divider()
                field(
                    "Loaded", value: summary.value,
                    symbol: summary.warning
                        ? "exclamationmark.triangle.fill"
                        : confirmed ? "checkmark.circle.fill" : "circle.dashed",
                    color: summary.warning ? .orange : confirmed ? .green : .secondary)
            }.fixedSize(horizontal: false, vertical: true)
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: summary.status)
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text(summary.explanation).foregroundStyle(summary.warning ? Color.orange : .secondary)
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(inspecting ? "Hide Details" : "Details") { inspecting.toggle() }.buttonStyle(.link)
                    .fixedSize()
                    .accessibilityLabel(inspecting ? "Hide runtime inspector" : "Show runtime inspector")
            }
            Button("Advanced Configuration…", systemImage: "slider.horizontal.3") {
                model.sheet = .advanced(game)
            }
            .disabled(model.busy).help("Review advanced configuration (⇧⌘A)")
        }
    }
}

extension LibraryModel {
    // Owned by the selected detail, independent of inspector visibility and column count.
    func observe(_ game: Game, active: Bool) async {
        guard !monitoring else { return }
        let inspector = RuntimeInspector()
        let shared = inventory.games.contains { $0.id != game.id && $0.executable == game.executable }
        repeat {
            let previous = report(for: game)?.state
            let result = await inspector.observe(game, sharedExecutable: shared)
            guard !Task.isCancelled, !monitoring, self.game?.id == game.id else { return }
            if report(for: game) != result {
                observation = (game.id, game.executable, result)
                if case .matched = previous, result.state == .idle, !busy {
                    reload()
                } else if case .matched = result.state, previous == .idle, !game.running, !busy {
                    reload()
                }
            }
            guard active else { break }
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
        } while !Task.isCancelled
    }
}

struct GameInspector: View {
    let game: Game
    let model: LibraryModel
    @State private var installed: [RuntimeItem]?
    @State private var showPaths = false
    @State private var showInstalled = true
    var body: some View {
        let report = model.report(for: game)
        Form {
            Section("Installation") {
                if game.isCrossOver {
                    info("Bottle", game.bottle.name)
                } else {
                    info("Source", game.sourceName)
                }
                if game.bottle.isWine { info("Prefix", game.bottle.name) }
                info("Executable", game.exe)
                if let id = game.steamID { info("Steam app", id) }
                if !game.build.isEmpty { info("Build", game.build) }
                if game.isCrossOver { info("MSync", game.bottle.msync ? "On" : "Off") }
                if !game.display.isEmpty { info("Display", game.display) }
                Button("Run Checks") { model.check(game) }.disabled(model.busy)
            }
            if game.application == nil {
                Section("Graphics") {
                    if game.isCrossOver {
                        info(
                            "Bottle setting",
                            game.bottle.preference == .other
                                ? game.bottle.rawPreference : game.bottle.preference.rawValue)
                        info("Configured", game.renderer.rawValue)
                    }
                    Text(game.evidence).font(.callout).foregroundStyle(.secondary)
                    info("Loaded", RuntimeSummary(game: game, report: report).value)
                    if let report, case .matched(let pid) = report.state {
                        info("Process ID", String(pid))
                        if let metal = report.metal { info("D3DMetal", metal) }
                        if let wine = report.wine { info("Wine", wine) }
                        if !report.modules.isEmpty {
                            info("Mapped files", report.modules.joined(separator: ", "))
                        }
                    }
                }
            } else if let app = game.application {
                Section("Application") {
                    info("Discovery", app.automatic ? "Automatic" : "Added manually")
                    if let revision = app.revision { info("Revision", revision) }
                    if let report, case .matched(let pid) = report.state { info("Process ID", String(pid)) }
                }
            }
            Section {
                if game.isCrossOver {
                    Button("Runtime Manager…", systemImage: "shippingbox") { model.sheet = .runtimes }
                        .help("Check versions and review upgrades (⇧⌘R)").disabled(model.busy)
                    DisclosureGroup("Installed runtimes", isExpanded: $showInstalled) {
                        if let installed {
                            if installed.isEmpty {
                                Text("No runtime found in standard folders.").foregroundStyle(.secondary)
                            }
                            ForEach(installed) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).fontWeight(.medium)
                                    ForEach(item.components, id: \.self) {
                                        Text($0).foregroundStyle(.secondary).font(.callout)
                                    }
                                }.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                DisclosureGroup("Local paths", isExpanded: $showPaths) {
                    info("Game folder", game.folder.path)
                    if let cache = game.cache { info("Shader cache", cache.path) }
                    if game.bottle.isWine { info("Prefix", game.bottle.root.path) }
                    if game.isCrossOver { info("Backups", model.inventory.settings.backupRoot.path) }
                }
            }
        }.formStyle(.grouped).accessibilityLabel("Game inspector")
            .task(id: model.refreshed) {
                guard game.isCrossOver else { return }
                let items = await RuntimeInspector().installed(for: game)
                guard !Task.isCancelled else { return }
                installed = items
            }
    }

    private func info(_ label: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(label).foregroundStyle(.secondary).fixedSize()
                Spacer()
                Text(value).fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).fixedSize(horizontal: false, vertical: true)
            }
        }.textSelection(.enabled).accessibilityElement(children: .combine)
    }
}

struct ExitHistory: View {
    let sessions: [Session]
    @State private var expanded = false

    var body: some View {
        SectionCard(title: "Recent Exits", symbol: "clock.arrow.circlepath") {
            if let summary = Session.pattern(in: sessions) {
                Label {
                    Text(summary).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Divider()
            }
            let failed = sessions.filter { !$0.clean }.count
            let summary = failed == 0 ? "All clean" : "\(failed) with errors"
            DisclosureGroup(
                "\(sessions.count) \(sessions.count == 1 ? "record" : "records") · \(summary)",
                isExpanded: $expanded
            ) {
                ForEach(Array(sessions.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider() }
                    HStack(alignment: .top, spacing: 10) {
                        Image(
                            systemName: row.clean ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(row.clean ? Color.green : Color.orange)
                        .accessibilityLabel(row.clean ? "Success" : "Warning")
                        VStack(alignment: .leading, spacing: 4) {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 10) {
                                    Text(row.time).monospacedDigit().fixedSize()
                                    Spacer(minLength: 4)
                                    Text(row.detail).fixedSize()
                                    Text(row.code).monospaced().fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.time).monospacedDigit()
                                    Text(row.detail)
                                    Text(row.code).monospaced()
                                }
                            }
                            Text(metadata(row)).font(.caption).foregroundStyle(.secondary)
                        }
                    }.font(.callout).textSelection(.enabled)
                }
            }
        }

    }
    private func metadata(_ row: Session) -> String {
        var text = row.sources.joined(separator: " + ")
        if let seconds = row.seconds {
            let duration = Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
            text += "  ·  " + duration
        }
        return text
    }
}
