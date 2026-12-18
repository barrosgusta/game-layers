import GameLayersCore
import SwiftUI

struct RuntimePanel: View {
    let game: Game
    let model: LibraryModel
    @Environment(\.scenePhase) private var phase
    @State private var inspector = RuntimeInspector()
    @Binding var report: LiveReport?
    @State private var installed: [RuntimeItem]?
    @State private var expanded = false

    private struct Refresh: Equatable {
        let date: Date?
        let active: Bool
        let monitoring: Bool
        let expanded: Bool
    }

    var body: some View {
        let key = Refresh(
            date: model.refreshed, active: phase == .active, monitoring: model.monitoring, expanded: expanded)
        SectionCard(title: "Runtime", symbol: "cpu") {
            if let report = model.monitoring ? model.activity.reports[game.id] : report {
                observation(report)
            } else {
                Text("Checking loaded libraries…").foregroundStyle(.secondary)
            }
            Divider()
            DisclosureGroup("Installed runtimes", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    if let installed {
                        if installed.isEmpty { Text("No supported runtime found in the standard folders.") }
                        ForEach(installed) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).fontWeight(.medium)
                                ForEach(item.components, id: \.self) { component in
                                    Text(component).font(.callout).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).textSelection(.enabled)
            }
        }.task(id: key) {
            let shared = model.inventory.games.contains {
                $0.id != game.id && $0.executable == game.executable
            }
            if key.expanded {
                let items = await inspector.installed(for: game)
                guard !Task.isCancelled else { return }
                installed = items
            }
            guard !key.monitoring else { return }
            repeat {
                let result = await inspector.observe(game, sharedExecutable: shared)
                guard !Task.isCancelled else { return }
                if result != report {
                    let previous = report
                    report = result
                    if let previous, case .matched = previous.state, result.state == .idle, !model.busy {
                        // Pick up the new exit record and clear the library's running badge.
                        model.reload()
                    } else if case .matched = result.state, previous?.state == .idle, !game.running,
                        !model.busy
                    {
                        model.reload()
                    }
                }
                guard key.active else { break }
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
            } while !Task.isCancelled
        }
    }

    @ViewBuilder
    private func observation(_ report: LiveReport) -> some View {
        switch report.state {
        case .idle:
            Label("Open the game to check its loaded graphics libraries.", systemImage: "play.circle")
                .foregroundStyle(.secondary)
        case .unavailable:
            Label(
                game.executable == nil
                    ? "Choose an executable to inspect its runtime."
                    : !game.present
                        ? "Reconnect the game folder to inspect its runtime."
                        : "Unable to verify the running executable. Try refreshing the library.",
                systemImage: "questionmark.circle"
            ).foregroundStyle(.secondary)
        case .ambiguous:
            Label(
                "Multiple entries or processes match this executable. The runtime is uncertain.",
                systemImage: "exclamationmark.triangle"
            ).foregroundStyle(.orange)
        case .matched(let pid):
            let layers = report.layers.map(\.rawValue).joined(separator: " + ")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(
                        layers.isEmpty ? "No recognized graphics layer" : "Loaded · " + layers,
                        systemImage: "waveform.path.ecg"
                    )
                    .fontWeight(.medium)
                    Spacer()
                    Text("PID \(String(pid))").monospacedDigit().foregroundStyle(.secondary)
                }
                if let metal = report.metal { Text("D3DMetal " + metal) }
                if let wine = report.wine { Text("Wine " + wine) }
                if !report.modules.isEmpty {
                    Text("Loaded files · " + report.modules.joined(separator: ", "))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if report.layers.count > 1 {
                    Text("Several layers are loaded. The active renderer is uncertain.").foregroundStyle(
                        .secondary)
                } else if let actual = report.layers.first, actual != game.renderer,
                    ![Renderer.auto, .other, .azimuth].contains(game.renderer)
                {
                    Label(
                        "Loaded libraries differ from the configuration.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.orange)
                }
            }.textSelection(.enabled)
                .help(
                    "Checks mapped files approximately every six seconds. Loaded files may include support libraries."
                )
        }
    }
}

struct ExitHistory: View {
    let sessions: [Session]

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
            ForEach(Array(sessions.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider() }
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: row.clean ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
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

    private func metadata(_ row: Session) -> String {
        var text = row.sources.joined(separator: " + ")
        if let seconds = row.seconds {
            let duration = Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
            text += "  ·  " + duration
        }
        return text
    }
}
