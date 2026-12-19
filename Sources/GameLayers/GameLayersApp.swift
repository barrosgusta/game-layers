import AppKit
import GameLayersCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: "monitorSessions")
    }
}

@main struct GameLayersApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var library = LibraryModel()
    var body: some Scene {
        Window("Game Layers", id: "library") {
            LibraryView(library: library)
                .frame(minWidth: 770, minHeight: 520)
                .task { await library.refresh() }
        }.defaultSize(width: 1140, height: 774)
            .windowResizability(.contentMinSize)
            .commands {
                SidebarCommands()
                InspectorCommands()
                CommandMenu("Library") {
                    Button("Runtime Manager…") { library.sheet = .runtimes }
                        .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(library.busy)
                    Divider()
                    Button("Compatibility Profile…") {
                        if let game = library.game { library.sheet = .doctor(game, .profile) }
                    }
                    .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(
                        library.game == nil || library.busy)
                    Button("Compatibility Doctor…") {
                        if let game = library.game { library.sheet = .doctor(game) }
                    }
                    .keyboardShortcut("d", modifiers: [.command, .shift]).disabled(
                        library.game == nil || library.busy)
                    Button("Run Checks") { if let game = library.game { library.check(game) } }
                        .disabled(library.game == nil || library.busy)
                    Button("Export Diagnostics…") { library.previewReport() }
                        .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(library.game == nil)
                    Divider()
                    Toggle("Monitor in Background", isOn: library.monitoringBinding)
                }
                CommandGroup(replacing: .newItem) {
                    Button("Add Game…", systemImage: "plus") { library.sheet = .add }
                        .keyboardShortcut("n").disabled(library.busy || !library.loaded)
                    Button("Refresh Library", systemImage: "arrow.clockwise") { library.reload() }
                        .keyboardShortcut("r").disabled(library.busy)
                }
            }
        SwiftUI.Settings { LocationsView(model: library) }
        MenuBarExtra(
            "Game Layers",
            systemImage: library.activity.running.isEmpty ? "square.3.layers.3d" : "gamecontroller.fill",
            isInserted: library.monitoringBinding
        ) {
            MonitoringMenu(model: library)
        }
    }
}

enum Sheet: Identifiable {
    case add
    case runtimes
    case doctor(Game, DoctorPage = .findings)
    case checks(String, [Check])
    case edit(Game)
    case report(String)
    var id: String {
        switch self {
        case .doctor: "doctor"
        case .runtimes: "runtimes"
        case .add: "add"
        case .checks: "checks"
        case .edit: "edit"
        case .report: "report"
        }
    }
}
struct Message: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
}
enum Grouping: String, CaseIterable, Identifiable {
    case renderer = "Graphics Layer"
    case bottle = "Bottle"
    case library = "All Games"
    var id: Self { self }
    func section(_ game: Game) -> String {
        switch self {
        case .renderer: game.renderer.rawValue
        case .bottle: game.bottle.name
        case .library: "Library"
        }
    }
}
@MainActor @Observable final class LibraryModel {
    let service = LibraryService()
    let monitor = SessionMonitor()
    @ObservationIgnored var polling: Task<Void, Never>?
    var monitoring = UserDefaults.standard.bool(forKey: "monitorSessions")
    var activity = MonitorState()
    var monitorError: String?
    var observation: (gameID: String, exe: URL?, report: LiveReport)?
    var backupFeedback: (gameID: String, message: Message)?
    var inventory = Inventory()
    var loaded = false
    var busy = false
    var query = ""
    var selected: String?
    var sheet: Sheet?
    var message: Message?
    var refreshed: Date?
    var initialError: String?
    var visible: [Game] {
        let search = query.trimmingCharacters(in: .whitespaces)
        return inventory.games.filter { game in
            search.isEmpty
                || [game.title, game.exe, game.bottle.name, game.renderer.rawValue, game.steamID ?? ""]
                    .joined(separator: " ").localizedStandardContains(search)
        }
    }
    var game: Game? { visible.first { $0.id == selected } }
    func chooseVisible(preferred: String? = nil) {
        let items = visible
        if let preferred, items.contains(where: { $0.id == preferred }) {
            selected = preferred
        } else if !items.contains(where: { $0.id == selected }) {
            selected = items.first?.id
        }
    }
    func reload() { Task { await refresh() } }
    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let scan = try await service.scan()
            if Task.isCancelled { return }
            inventory = scan
            chooseVisible(preferred: loaded ? nil : UserDefaults.standard.string(forKey: "selectedGame"))
            refreshed = Date()
            loaded = true
            initialError = nil
            await loadSessions()
        } catch {
            initialError = error.localizedDescription
            if loaded { message = Message(title: "Refresh Failed", detail: error.localizedDescription) }
        }
    }
    func save(_ settings: GameLayersCore.Settings, select: String? = nil) {
        guard loaded, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                inventory = try await service.update(settings, previous: inventory.settings)
                if select != nil { query = "" }
                chooseVisible(preferred: select)
                await loadSessions()
                refreshed = Date()
            } catch {
                message = Message(title: "Couldn’t Update Library", detail: error.localizedDescription)
            }
        }
    }
    func check(_ game: Game) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { sheet = .checks(game.title, try await service.checks(game)) } catch {
                message = Message(title: "Checks Unavailable", detail: error.localizedDescription)
            }
        }
    }
    func perform(_ operation: LibraryOperation, for game: Game) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                let result = try await service.perform(operation, for: game, settings: inventory.settings)
                let success = Message(title: "Game Layers", detail: result)
                if case .backup = operation, self.game?.id == game.id {
                    backupFeedback = (game.id, success)
                } else {
                    message = success
                }
            } catch {
                message = Message(title: "Couldn’t Complete Action", detail: error.localizedDescription)
            }
            busy = false
            await refresh()
        }
    }
    func remove(_ game: Game) {
        var options = inventory.settings
        options.custom.removeAll { $0.id == game.id }
        save(options)
    }
    func reveal(_ path: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([path])
    }
}

struct LibraryView: View {
    @Bindable var library: LibraryModel
    @Environment(\.scenePhase) private var phase
    @AppStorage("groupBy") private var group: Grouping = .renderer
    @State private var removing: Game?
    @SceneStorage("library.inspector") private var inspecting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        NavigationSplitView {
            let sections = Dictionary(grouping: library.visible, by: group.section)
            List(selection: $library.selected) {
                ForEach(sections.keys.sorted(), id: \.self) { title in
                    Section {
                        ForEach(sections[title] ?? []) { game in
                            SidebarRow(game: game, observing: library.activity.running[game.id] != nil).tag(
                                game.id
                            )
                            .contextMenu {
                                GameActions(model: library, game: game)
                                if game.isCustom {
                                    Button(
                                        "Remove from Library…", systemImage: "minus.circle",
                                        role: .destructive
                                    ) { removing = game }
                                }
                            }
                        }
                    } header: {
                        Text(title + "  " + String(sections[title]?.count ?? 0))
                    }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $library.query, placement: .sidebar, prompt: "Search games")
            .navigationSplitViewColumnWidth(min: 210, ideal: 276, max: 380)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                LibraryFooter(model: library, grouping: $group)
            }
        } detail: {
            // A stable container keeps toolbar IDs unique while the selected content crossfades.
            ZStack {
                if let game = library.game {
                    GameView(game: game, model: library, inspecting: $inspecting)
                        .id(game.id).transition(.opacity)
                } else if !library.loaded && library.busy {
                    ProgressView("Reading library…")
                } else if let error = library.initialError {
                    ContentUnavailableView(
                        "Library Unavailable", systemImage: "externaldrive.badge.exclamationmark",
                        description: Text(error))
                } else if !library.visible.isEmpty {
                    ContentUnavailableView("Select a Game", systemImage: "sidebar.left")
                } else if !library.query.isEmpty {
                    ContentUnavailableView.search(text: library.query)
                } else {
                    ContentUnavailableView {
                        Label("Add Your Games", systemImage: "gamecontroller")
                    } description: {
                        Text(
                            library.inventory.warnings.first
                                ?? "Choose a CrossOver Bottles folder to find Steam games, or add a Windows executable from a bottle."
                        )
                    } actions: {
                        SettingsLink { Text("Choose Folders…") }
                        Button("Add Game…") { library.sheet = .add }.disabled(
                            library.inventory.bottles.isEmpty)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: library.game?.id)
                .navigationTitle(library.game?.title ?? "Game Layers")
                .navigationSubtitle(library.game.map { $0.bottle.name + " · " + $0.renderer.rawValue } ?? "")
                .toolbar(id: "library.actions") {
                    LibraryToolbar(model: library, inspecting: $inspecting)
                }
                .inspector(isPresented: $inspecting) {
                    Group {
                        if let game = library.game {
                            GameInspector(game: game, model: library).id(game.id)
                        } else {
                            ContentUnavailableView("Select a Game", systemImage: "sidebar.left")
                        }
                    }.inspectorColumnWidth(min: 260, ideal: 292, max: 420)
                }
        }
        .onChange(of: library.query) { library.chooseVisible() }
        .onChange(of: library.selected) { _, new in
            library.backupFeedback = nil
            if let new, library.query.isEmpty { UserDefaults.standard.set(new, forKey: "selectedGame") }
        }
        .onChange(of: phase) { _, new in
            if new == .active, library.loaded, library.sheet == nil, !library.busy { library.reload() }
        }
        .sheet(item: $library.sheet) { item in
            switch item {
            case .doctor(let game, let page): DoctorView(game: game, service: library.service, page: page)
            case .runtimes: RuntimeManager(service: library.service)
            case .add: EntryEditor(model: library, game: nil)
            case .report(let markdown): ReportPreview(markdown: markdown)
            case .edit(let game): EntryEditor(model: library, game: game)
            case .checks(let title, let checks): ChecksView(title: title, checks: checks)
            }
        }
        .alert(
            library.message?.title ?? "",
            isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })
        ) {
            Button("OK") { library.message = nil }
        } message: {
            Text(library.message?.detail ?? "")
        }
        .alert(
            "Remove this entry?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { game in
            Button("Remove", role: .destructive) { library.remove(game) }
            Button("Cancel", role: .cancel) {}
        } message: { game in
            Text("This removes \(game.title) from Game Layers. Its files, saves and backups stay in place.")
        }
    }
}

struct SidebarRow: View {
    let game: Game
    let observing: Bool
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: game.isCustom ? "gamecontroller" : "square.stack.3d.up")
                .frame(width: 19).accessibilityHidden(true)
            Text(game.title).lineLimit(2).help(game.title + " · " + game.bottle.name)
            Spacer(minLength: 1)
            if game.running || observing {
                Image(systemName: "play.fill").font(.caption).accessibilityLabel("Running")
            }
            if !game.present {
                Image(systemName: "externaldrive.badge.exclamationmark").accessibilityLabel("Offline")
            }
        }.padding(.vertical, 4)
    }
}
