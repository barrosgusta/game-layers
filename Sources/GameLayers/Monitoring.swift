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

    var monitoringBinding: Binding<Bool> {
        Binding(get: { self.monitoring }, set: { self.setMonitoring($0) })
    }

    func setMonitoring(_ enabled: Bool) {
        guard enabled != monitoring else { return }
        observation = nil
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
                        model.clearFilters()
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
        let current = model.activity.running[game.id]
        if !rows.isEmpty || current != nil {
            SectionCard(title: "Sessions", symbol: "clock") {
                if let current { row(current, running: true) }
                if let latest = rows.first {
                    if current != nil { Divider() }
                    row(latest, running: false)
                }
                if rows.count > 1 {
                    DisclosureGroup("Earlier sessions (\(rows.count-1))", isExpanded: $expanded) {
                        ForEach(rows.dropFirst()) { item in
                            Divider()
                            row(item, running: false)
                        }
                    }
                }
            }
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func row(_ item: PlaySession, running: Bool) -> some View {
        let layers = item.layers.map(\.rawValue).joined(separator: " + ")
        let versions = [item.wine.map { "Wine " + $0 }, item.metal.map { "D3DMetal " + $0 }].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(game.application != nil ? game.sourceName : layers.isEmpty ? "Layer unknown" : layers)
                    .fontWeight(.medium)
                Spacer()
                Text(item.elapsed).monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText(value: Double(item.duration)))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: item.duration)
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
