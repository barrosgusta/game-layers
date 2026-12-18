import AppKit
import GameLayersCore
import SwiftUI

extension LibraryModel {
    func loadSessions() async {
        do {
            let state = try await monitor.history(inventory.games, reconcile: monitoring)
            if !Task.isCancelled { activity = state }
            monitorError = nil
        } catch { monitorError = error.localizedDescription }
        if monitoring, polling == nil { startMonitoring() }
    }

    // An explicit closure also works with Swift 6.1's actor-isolated binding setters.
    var monitoringBinding: Binding<Bool> {
        Binding(get: { self.monitoring }, set: { self.setMonitoring($0) })
    }

    func setMonitoring(_ enabled: Bool) {
        guard enabled != monitoring else { return }
        monitoring = enabled
        UserDefaults.standard.set(enabled, forKey: "monitorSessions")
        if enabled {
            startMonitoring()
        } else {
            polling?.cancel()
            polling = nil
            activity.running = [:]
            activity.reports = [:]
            Task { await monitor.stop() }
        }
    }

    private func startMonitoring() {
        guard polling == nil else { return }
        // Independent of a window's view task. Closing the library keeps the menu active.
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.monitoring else { return }
                do {
                    let sample = try await self.monitor.poll(self.inventory.games)
                    guard !Task.isCancelled else { return }
                    let transition = self.activity.running.mapValues(\.id) != sample.running.mapValues(\.id)
                    if self.activity != sample { self.activity = sample }
                    self.monitorError = nil
                    if transition { await self.refresh() }
                } catch {
                    if Task.isCancelled { return }
                    self.monitorError = error.localizedDescription
                }
                do { try await Task.sleep(for: .seconds(6), tolerance: .seconds(1)) } catch { return }
            }
        }
    }

    func clearSessions() {
        Task {
            do {
                try await monitor.clear()
                activity = MonitorState()
                monitorError = nil
            } catch { monitorError = error.localizedDescription }
        }
    }
}

struct MonitoringMenu: View {
    let model: LibraryModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        if model.monitorError != nil {
            Text("Session monitoring needs attention")
        } else if model.activity.running.isEmpty {
            Text("Waiting for a game")
        } else {
            ForEach(model.inventory.games) { game in
                if let row = model.activity.running[game.id] {
                    Button {
                        model.query = ""
                        model.selected = game.id
                        show()
                    } label: {
                        Text(game.title + " · " + row.elapsed)
                    }
                }
            }
        }
        Divider()
        Button("Show Game Layers") { show() }
        Button("Stop Monitoring") {
            show()
            model.setMonitoring(false)
        }
        Divider()
        Button("Quit Game Layers") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func show() {
        openWindow(id: "library")
        NSApp.activate(ignoringOtherApps: true)
    }
}

extension PlaySession {
    var elapsed: String { Duration.seconds(duration).formatted(.time(pattern: .hourMinuteSecond)) }
}

struct SessionPanel: View {
    let game: Game
    let model: LibraryModel
    @State private var expanded = false

    var body: some View {
        let rows = model.activity.history[game.id] ?? []
        SectionCard(title: "Sessions", symbol: "clock") {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Monitor in Background").fontWeight(.medium)
                    Text(
                        model.monitoring
                            ? "Monitoring all games while Game Layers is open."
                            : "Keep the last 20 observed sessions per game on this Mac."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle(
                    "Monitor in Background",
                    isOn: model.monitoringBinding
                )
                .labelsHidden().toggleStyle(.switch).help("Monitor all games while Game Layers is open")
            }
            if let error = model.monitorError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if let current = model.activity.running[game.id] {
                Divider()
                row(current, running: true)
            }
            ForEach(rows.prefix(expanded ? 20 : 2)) { item in
                Divider()
                row(item, running: false)
            }
            if rows.count > 2 {
                Button(expanded ? "Show Less" : "Show All \(rows.count) Sessions") { expanded.toggle() }
                    .buttonStyle(.link)
            }
        }
    }

    private func row(_ item: PlaySession, running: Bool) -> some View {
        let layers = item.layers.map(\.rawValue).joined(separator: " + ")
        let versions = [item.wine.map { "Wine " + $0 }, item.metal.map { "D3DMetal " + $0 }].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(layers.isEmpty ? "Layer unknown" : layers).fontWeight(.medium)
                Spacer()
                Text(item.elapsed).monospacedDigit()
            }.foregroundStyle(.primary)
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(item.start.formatted(date: .abbreviated, time: .shortened)).fixedSize()
                    Spacer()
                    outcome(item, running: running).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.start.formatted(date: .abbreviated, time: .shortened))
                    outcome(item, running: running)
                }
            }
            if !versions.isEmpty {
                Text(versions.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }.font(.callout)
            .help("Duration is approximate and covers only the time observed by Game Layers.")
    }

    @ViewBuilder private func outcome(_ item: PlaySession, running: Bool) -> some View {
        if running {
            Label("Observing", systemImage: "waveform.path.ecg").foregroundStyle(.tint)
        } else if let code = item.code {
            if code == "0x00000000" {
                Label {
                    Text("Clean exit")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            } else {
                Label(code, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        } else {
            Text("Exit unknown")
        }
    }
}
