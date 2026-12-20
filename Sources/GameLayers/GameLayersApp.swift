import AppKit
import GameLayersCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: "monitorSessions")
    }
}

@main @MainActor enum GameLayersMain {
    static func main() {
        LaunchEnvironment.prepareApplication()
        GameLayersApp.main()
    }
}

struct GameLayersApp: App {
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
                GuideCommands(library: library)
                SidebarCommands()
                InspectorCommands()
                CommandMenu("Library") {
                    Button("Advanced Configuration…") {
                        if let game = library.game { library.sheet = .advanced(game) }
                    }.keyboardShortcut("a", modifiers: [.command, .shift])
                        .disabled(library.game?.isCrossOver != true || library.busy || library.sheet != nil)
                    Button("Display Settings…") {
                        if let game = library.game { library.sheet = .display(game) }
                    }.keyboardShortcut("v", modifiers: [.command, .shift])
                        .disabled(library.game?.isCrossOver != true || library.busy || library.sheet != nil)
                    Button("FPS Control…") {
                        if let game = library.game { library.sheet = .fps(game) }
                    }.keyboardShortcut("l", modifiers: [.command, .shift])
                        .disabled(
                            library.game?.isCrossOver != true || library.game?.management.unreadable != false
                                || library.busy
                                || library.sheet != nil)
                    Button("Launch Game…") { library.launching = library.game }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(library.game.map { !library.canOpen($0) } ?? true)
                    Button(
                        library.game?.management.favorite == true
                            ? "Remove from Favorites" : "Add to Favorites"
                    ) {
                        if let game = library.game { library.favorite(game) }
                    }.keyboardShortcut("f", modifiers: [.command, .shift])
                        .disabled(
                            library.game?.management.unreadable != false || library.busy
                                || library.sheet != nil)
                    Button("Manage Game…") {
                        if let game = library.game { library.sheet = .manage(game) }
                    }.keyboardShortcut("m", modifiers: [.command, .shift])
                        .disabled(
                            library.game?.management.unreadable != false || library.busy
                                || library.sheet != nil)
                    Divider()
                    Button("Runtime Manager…") { library.sheet = .runtimes }
                        .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(library.busy)
                    Divider()
                    Button("Compatibility Profile…") {
                        if let game = library.game { library.sheet = .doctor(game, .profile) }
                    }
                    .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(
                        library.game?.isCrossOver != true || library.busy)
                    Button("Compatibility Doctor…") {
                        if let game = library.game { library.sheet = .doctor(game) }
                    }
                    .keyboardShortcut("d", modifiers: [.command, .shift]).disabled(
                        library.game?.isCrossOver != true || library.busy)
                    Button("Run Checks") { if let game = library.game { library.check(game) } }
                        .disabled(library.game == nil || library.busy)
                    Button("Advanced Diagnostics…") {
                        if let game = library.game { library.sheet = .diagnostics(game) }
                    }.keyboardShortcut("i", modifiers: [.shift, .command])
                        .disabled(library.game == nil || library.busy || library.sheet != nil)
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
    case welcome, system, updates
    case add
    case runtimes
    case doctor(Game, DoctorPage = .findings)
    case checks(String, [Check])
    case edit(Game)
    case manage(Game)
    case diagnostics(Game)
    case advanced(Game)
    case display(Game)
    case fps(Game)
    case report(String)
    var id: String {
        switch self {
        case .welcome: "welcome"
        case .system: "system"
        case .updates: "updates"
        case .doctor: "doctor"
        case .runtimes: "runtimes"
        case .add: "add"
        case .checks: "checks"
        case .manage: "manage"
        case .diagnostics: "diagnostics"
        case .advanced: "advanced"
        case .display: "display"
        case .fps: "fps"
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
    case bottle = "Bottle or Prefix"
    case source = "Environment"
    case library = "All Games"
    var id: Self { self }
    func section(_ game: Game) -> String {
        switch self {
        case .renderer: game.application == nil ? game.renderer.rawValue : game.sourceName
        case .bottle: game.bottle.selectionLabel
        case .source: game.environmentName
        case .library: "Library"
        }
    }
}
@MainActor @Observable final class LibraryModel {
    let service: LibraryService
    init(service: LibraryService = LibraryService()) { self.service = service }
    let monitor = SessionMonitor()
    @ObservationIgnored var polling: Task<Void, Never>?
    var monitoring = UserDefaults.standard.bool(forKey: "monitorSessions")
    var activity = MonitorState() {
        didSet {
            if filters.status == .running && activity.running.keys != oldValue.running.keys {
                updateVisible()
            }
        }
    }
    var monitorError: String?
    var observation: (gameID: String, exe: URL?, report: LiveReport)?
    var backupFeedback: (gameID: String, message: Message)?
    var inventory = Inventory() { didSet { updateVisible() } }
    var loaded = false
    var busy = false
    var launching: Game?
    var lastLimitedLaunch: (id: String, profile: FPSProfile, date: Date)?
    var filters = LibraryFilters() { didSet { updateVisible() } }
    var query = "" { didSet { updateVisible() } }
    var selected: String?
    var sheet: Sheet?
    var message: Message?
    var refreshed: Date?
    var initialError: String?
    // All toolbar commands and the sidebar share one result until a filter input changes.
    private(set) var visible: [Game] = []
    private func updateVisible() {
        visible = filters.apply(inventory.games, query: query, running: Set(activity.running.keys))
    }
    func clearFilters() {
        query = ""
        filters = LibraryFilters()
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
            let defaults = UserDefaults.standard
            let prior = defaults.string(forKey: "selectedGame")
            if !loaded, sheet == nil,
                scan.needsWelcome(hasVisited: prior != nil || defaults.bool(forKey: "visitedWelcome"))
            {
                sheet = .welcome
            }
            inventory = scan
            chooseVisible(preferred: loaded ? nil : prior)
            refreshed = Date()
            loaded = true
            initialError = nil
            await loadSessions()
        } catch {
            initialError = error.localizedDescription
            if loaded { message = Message(title: "Refresh Failed", detail: error.localizedDescription) }
        }
    }
    func save(_ settings: GameLayersCore.Settings, select: String? = nil, removing: Game? = nil) {
        guard loaded, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let linked = (settings.winePrefixes ?? []).first {
                    inventory.settings.winePrefixes?.contains($0) != true
                }
                if let removing {
                    inventory = try await service.removeEntry(removing, previous: settings)
                } else {
                    inventory = try await service.update(settings, previous: inventory.settings)
                }
                if select != nil || linked != nil { clearFilters() }
                let added = linked.flatMap { path in inventory.games.first { $0.bottle.linkedPrefix == path }
                }
                chooseVisible(preferred: select ?? added?.id)
                if linked != nil && added == nil {
                    message = Message(
                        title: "Wine Prefix Linked",
                        detail:
                            "No Steam games were found. Choose Add Game → Windows Game to link a standalone executable."
                    )
                }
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
        save(inventory.settings, removing: game)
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
                                if game.isCustom || game.application != nil {
                                    Button(
                                        game.application == nil
                                            ? "Remove from Library…" : "Hide from Library…",
                                        systemImage: "minus.circle",
                                        role: .destructive
                                    ) { removing = game }.disabled(library.busy)
                                }
                            }
                        }
                    } header: {
                        Text(title + "  " + String(sections[title]?.count ?? 0))
                    }
                }
            }
            .listStyle(.sidebar)
            // Rebuild filtered sections together to avoid reentrant table updates when a filter clears.
            .id(library.filters)
            .searchable(text: $library.query, placement: .sidebar, prompt: "Search games")
            .navigationSplitViewColumnWidth(min: 210, ideal: 276, max: 380)
            .safeAreaInset(edge: .top, spacing: 0) {
                LibraryFilterBar(model: library)
            }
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
                } else if !library.query.isEmpty || library.filters != LibraryFilters() {
                    ContentUnavailableView {
                        Label("No Matching Games", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("Try another search or clear the active filters.")
                    } actions: {
                        Button("Clear Search and Filters") { library.clearFilters() }
                    }
                } else {
                    ContentUnavailableView {
                        Label("Add Your Games", systemImage: "gamecontroller")
                    } description: {
                        Text(
                            library.inventory.sourceWarnings.first ?? library.inventory.warnings.first
                                ?? "Add a Mac app, a Wine prefix or a Windows game. Choose the CrossOver Bottles folder in Settings."
                        )
                    } actions: {
                        SettingsLink { Text("Choose Folders…") }
                        Button("Add Game…") { library.sheet = .add }.disabled(library.busy)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: library.game?.id)
                .navigationTitle(library.game?.title ?? "Game Layers")
                .navigationSubtitle(
                    library.game.map {
                        $0.isCrossOver
                            ? $0.bottle.name + " · " + $0.renderer.rawValue
                            : $0.application == nil ? $0.bottle.selectionLabel : $0.sourceName
                    } ?? ""
                )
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
        .onChange(of: library.filters) { library.chooseVisible() }
        .onChange(of: Set(library.activity.running.keys)) {
            if library.filters.status == .running { library.chooseVisible() }
        }
        .onChange(of: library.selected) { _, new in
            library.backupFeedback = nil
            if let new, library.query.isEmpty, library.filters == LibraryFilters() {
                UserDefaults.standard.set(new, forKey: "selectedGame")
            }
        }
        .onChange(of: phase) { _, new in
            if new == .active, library.loaded, library.sheet == nil, !library.busy { library.reload() }
        }
        .sheet(item: $library.sheet) { item in
            switch item {
            case .welcome:
                WelcomeView(model: library)
                    .onAppear { UserDefaults.standard.set(true, forKey: "visitedWelcome") }
            case .system: SystemCheckView(service: library.service)
            case .updates: AppUpdatesView()
            case .doctor(let game, let page): DoctorView(game: game, service: library.service, page: page)
            case .runtimes: RuntimeManager(service: library.service)
            case .add: EntryEditor(model: library, game: nil)
            case .report(let markdown): ReportPreview(markdown: markdown)
            case .diagnostics(let game): AdvancedDiagnosticsView(game: game, service: library.service)
            case .advanced(let game): AdvancedConfigurationView(model: library, game: game)
            case .display(let game): DisplaySettingsView(game: game, model: library)
            case .fps(let game): FPSControlView(game: game, model: library)
            case .manage(let game): ManagementView(game: game, model: library)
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
            library.launching?.application == nil ? "Open the linked shortcut?" : "Open this Mac app?",
            isPresented: Binding(
                get: { library.launching != nil }, set: { if !$0 { library.launching = nil } }),
            presenting: library.launching
        ) { game in
            Button("Cancel", role: .cancel) {}
            Button(game.application == nil ? "Open Shortcut" : "Open App") { library.openGame(game) }
        } message: { game in
            if let app = game.application {
                Text(
                    "Open \(app.bundle.lastPathComponent) with macOS?\n\n\((app.bundle.path as NSString).abbreviatingWithTildeInPath)\n\nOnly open apps you trust."
                )
            } else {
                Text(
                    "\(game.title) · \(game.bottle.name)\n\nOpen \(game.management.shortcut?.name ?? "shortcut") with macOS? The shortcut controls what starts."
                        + (game.management.fps == nil
                            ? ""
                            : "\n\nThis ordinary shortcut skips the Game Layers FPS request. Use Performance for a limited launch.")
                )
            }
        }
        .alert(
            removing?.application == nil ? "Remove this entry?" : "Hide this app?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { game in
            Button(game.application == nil ? "Remove" : "Hide", role: .destructive) { library.remove(game) }
            Button("Cancel", role: .cancel) {}
        } message: { game in
            if let app = game.application {
                Text(
                    "Hide \(game.title) and keep its files, artwork and favorites? "
                        + (app.automatic
                            ? "Restore hidden apps in Settings." : "Use Add Game to link it again."))
            } else {
                Text(
                    "Remove \(game.title), its favorite, FPS preference, banner copy and shortcut link from Game Layers? Original files, saves, shortcuts and backups stay in place."
                )
            }
        }
    }
}

struct SidebarRow: View {
    let game: Game
    let observing: Bool
    var body: some View {
        HStack(spacing: 9) {
            Image(
                systemName: game.application != nil
                    ? "macwindow"
                    : game.bottle.isWine
                        ? "shippingbox" : game.isCustom ? "gamecontroller" : "square.stack.3d.up"
            )
            .frame(width: 19).accessibilityHidden(true)
            Text(game.title).lineLimit(2).help(
                game.title + " · " + (game.application == nil ? game.bottle.selectionLabel : game.sourceName))
            Spacer(minLength: 1)
            if game.management.favorite {
                Image(systemName: "star.fill").foregroundStyle(.orange).font(.caption).accessibilityLabel(
                    "Favorite")
            }
            if game.running || observing {
                Image(systemName: "play.fill").font(.caption).accessibilityLabel("Running")
            }
            if !game.present {
                Image(systemName: "externaldrive.badge.exclamationmark").accessibilityLabel("Offline")
            }
        }.padding(.vertical, 4)
    }
}
