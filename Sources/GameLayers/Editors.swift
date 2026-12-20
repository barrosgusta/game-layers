import AppKit
import GameLayersCore
import SwiftUI
import UniformTypeIdentifiers

struct ChecksView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let checks: [Check]
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Installation Checks").font(.title2.bold())
            Text(title).foregroundStyle(.secondary)
            ForEach(checks, id: \.self) { row in
                Label {
                    Text(row.title).textSelection(.enabled)
                } icon: {
                    Image(systemName: row.passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(row.passed ? Color.green : Color.orange)
                        .accessibilityLabel(row.passed ? "Passed" : "Check")
                }
            }
            Divider()
            HStack {
                Text("File checks only. The game stays closed.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 450)
    }
}
struct EntryEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: LibraryModel
    let game: Game?
    enum Kind: String, CaseIterable {
        case app = "Mac App"
        case windows = "Windows Game"
        case prefix = "Wine Prefix"
    }
    @State private var kind = Kind.app
    @State private var name = ""
    @State private var bottle = ""
    @State private var file: URL?
    @State private var choosing = false
    @State private var error = ""
    var steam: Bool { game?.steamID != nil }
    private var environments: [Bottle] {
        guard let game else { return model.inventory.environments }
        return model.inventory.environments.filter { $0.isWine == game.bottle.isWine }
    }
    private var environment: Bottle? { environments.first { $0.id == bottle } }
    private var fileType: UTType {
        switch kind {
        case .app: .applicationBundle
        case .windows: UTType(filenameExtension: "exe") ?? .data
        case .prefix: .folder
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(game == nil ? "Add Game" : "Edit Entry").font(.title2.bold())
            if game == nil {
                Picker("Source", selection: $kind) {
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).onChange(of: kind) {
                    file = nil
                    name = ""
                    error = ""
                }
            }
            if kind != .windows {
                HStack {
                    Image(systemName: kind == .app ? "macwindow" : "shippingbox")
                        .font(.title).foregroundStyle(.tint).accessibilityHidden(true)
                    Text(
                        file?.lastPathComponent
                            ?? (kind == .app ? "Choose a game application" : "Choose a prefix folder")
                    )
                    .lineLimit(1).truncationMode(.middle).help(file?.path ?? "")
                    Spacer()
                    Button("Choose…") { choosing = true }
                }
                Text(
                    kind == .app
                        ? "Link an app from any folder. Game Layers already looks for games in Applications and Games, including linked MacNativeGames apps."
                        : "Select the folder containing drive_c, system.reg and user.reg. Steam games appear automatically. Add other executables with Windows Game. Your Wine manager handles launches."
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if environments.isEmpty {
                Text("Link a Wine prefix or choose a CrossOver Bottles folder in Settings first.")
                SettingsLink { Text("Open Settings…") }
            } else {
                Form {
                    Picker("Environment", selection: $bottle) {
                        ForEach(environments) {
                            Text($0.selectionLabel).tag($0.id).help($0.root.path)
                        }
                    }.disabled(steam)
                    TextField("Name", text: $name).disabled(steam)
                    LabeledContent("Executable") {
                        HStack {
                            Text(file?.lastPathComponent ?? "Choose an .exe file").truncationMode(.middle)
                                .lineLimit(1).help(file?.path ?? "")
                            Spacer()
                            Button("Choose…") { choosing = true }
                        }
                    }
                }
                Text(
                    "This links the executable to your library for inspection. It stays in its current folder."
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                if steam, let game,
                    model.inventory.settings.custom.contains(where: {
                        $0.id == LibraryService.overrideID(for: game)
                    })
                {
                    Button("Use Automatic Detection") { save(reset: true) }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(game == nil ? (kind == .prefix ? "Link Prefix" : "Add") : "Save") {
                    save(reset: false)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(
                    model.busy || file == nil
                        || (kind == .windows
                            && (environment == nil
                                || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                )
            }
        }
        .padding(24).frame(width: 480)
        .onAppear {
            name = game?.title ?? ""
            if game != nil { kind = .windows }
            bottle = game?.bottle.id ?? model.inventory.environments.first?.id ?? ""
            file = game?.executable
        }
        .fileImporter(
            isPresented: $choosing, allowedContentTypes: [fileType]
        ) { result in
            switch result {
            case .success(let url):
                guard kind != .windows || url.pathExtension.lowercased() == "exe" else {
                    error = "Select a Windows executable."
                    return
                }
                file = url
                error = ""
                if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
            case .failure(let reason): error = reason.localizedDescription
            }
        }
    }
    func save(reset: Bool) {
        var settings = model.inventory.settings
        if kind != .windows, let file {
            do {
                switch kind {
                case .app:
                    let id = try settings.addApplication(file)
                    if model.inventory.games.contains(where: { $0.id == id }) {
                        model.clearFilters()
                        model.chooseVisible(preferred: id)
                    } else {
                        model.save(settings, select: id)
                    }
                case .prefix:
                    try settings.addPrefix(file)
                    model.clearFilters()
                    model.save(settings)
                case .windows: return
                }
                dismiss()
            } catch { self.error = LibraryModel.managementError(error) }
            return
        }
        guard let environment else { return }
        let id = game.map { $0.isCustom ? $0.id : LibraryService.overrideID(for: $0) } ?? UUID().uuidString
        settings.custom.removeAll { $0.id == id }
        if !reset {
            guard let file else { return }
            if model.inventory.games.contains(where: {
                $0.id != game?.id && $0.bottle.id == bottle
                    && $0.executable?.path == file.resolvingSymlinksInPath().path
            }) {
                error = "This executable is already in the selected environment."
                return
            }
            var entry = Entry(
                id: id, title: name.trimmingCharacters(in: .whitespacesAndNewlines),
                executable: file.path, bottle: environment.name)
            entry.winePrefix = environment.linkedPrefix
            settings.custom.append(entry)
        }
        model.save(settings, select: game?.id ?? id)
        dismiss()
    }
}
struct LocationsView: View {
    let model: LibraryModel
    enum Target { case bottles, backups, prefix }
    @State private var unlinking: String?
    @State private var clearing = false
    @State private var target: Target = .bottles
    @State private var choose = false
    @State private var error: String?
    var body: some View {
        Form {
            Section("Mac games") {
                Toggle(
                    "Find game apps automatically",
                    isOn: Binding(
                        get: { model.inventory.settings.discoverMacGames != false },
                        set: { enabled in
                            var settings = model.inventory.settings
                            settings.discoverMacGames = enabled
                            model.save(settings)
                        }))
                Text(
                    "Search both Applications folders and their Games subfolders. Apps added manually stay linked."
                )
                .font(.callout).foregroundStyle(.secondary)
                if model.inventory.settings.hiddenApplications?.isEmpty == false {
                    Button("Restore Hidden Apps") {
                        var settings = model.inventory.settings
                        settings.hiddenApplications = nil
                        model.save(settings)
                    }
                }
            }
            Section("Wine prefixes") {
                ForEach(model.inventory.settings.winePrefixes ?? [], id: \.self) { path in
                    HStack {
                        let connected = model.inventory.prefixes.contains { $0.id == path }
                        let prefix = URL(fileURLWithPath: path)
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text((connected ? "" : "Unavailable · ") + prefix.lastPathComponent)
                                Text(
                                    (prefix.deletingLastPathComponent().path as NSString)
                                        .abbreviatingWithTildeInPath
                                )
                                .font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                            }
                        } icon: {
                            Image(
                                systemName: connected ? "shippingbox" : "externaldrive.badge.exclamationmark")
                        }.lineLimit(1).help(path)
                        Spacer()
                        Button("Unlink…") { unlinking = path }
                    }
                }
                Button("Link Wine Prefix…") {
                    target = .prefix
                    choose = true
                }
                Text(
                    "Read Steam libraries from an existing prefix. Use Add Game for standalone Windows executables."
                )
                .font(.callout).foregroundStyle(.secondary)
                if target == .prefix, let error { Text(error).foregroundStyle(.red) }
            }
            .alert(
                "Unlink this Wine prefix?",
                isPresented: Binding(get: { unlinking != nil }, set: { if !$0 { unlinking = nil } }),
                presenting: unlinking
            ) { path in
                Button("Unlink", role: .destructive) {
                    var settings = model.inventory.settings
                    settings.unlinkPrefix(path)
                    model.save(settings)
                }
                Button("Cancel", role: .cancel) {}
            } message: { path in
                Text(
                    "Remove the library entries and executable choices for \((path as NSString).abbreviatingWithTildeInPath)? The prefix, games and saves stay in place."
                )
            }
            Section("Sessions") {
                Toggle(
                    "Monitor in Background",
                    isOn: model.monitoringBinding)
                Text(
                    "Observe all library games from the menu bar. Completed sessions stay on this Mac. Quitting stops monitoring."
                )
                .font(.callout).foregroundStyle(.secondary)
                if let problem = model.monitorError {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Button("Clear Session History…", role: .destructive) { clearing = true }
                    .alert("Clear observed sessions for all games?", isPresented: $clearing) {
                        Button("Clear History", role: .destructive) { model.clearSessions() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            "This also resets active observations. Original game and launcher logs stay in place."
                        )
                    }
            }
            Section("Library") {
                location("CrossOver Bottles", path: model.inventory.settings.bottles, kind: .bottles)
                Text(
                    "Select the folder containing your bottles. Steam libraries are read through each bottle’s mapped drives."
                ).font(.callout).foregroundStyle(.secondary)
            }
            Section("Backups") {
                location("Backup folder", path: model.inventory.settings.backups, kind: .backups)
                Text(
                    "Changing folders leaves existing backups in place. Select the previous folder to see them again."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                if target != .prefix, let error { Text(error).foregroundStyle(.red) }
                Button("Use Default Folders") {
                    var settings = model.inventory.settings
                    let defaults = GameLayersCore.Settings()
                    settings.bottles = defaults.bottles
                    settings.backups = defaults.backups
                    model.save(settings)
                }
            }
        }.formStyle(.grouped).frame(width: 510, height: 620).disabled(model.busy || !model.loaded)
            .fileImporter(isPresented: $choose, allowedContentTypes: [.folder]) { result in
                do {
                    let url = try result.get().resolvingSymlinksInPath()
                    var settings = model.inventory.settings
                    switch target {
                    case .bottles: settings.bottles = url.path
                    case .backups: settings.backups = url.path
                    case .prefix: try settings.addPrefix(url)
                    }
                    error = nil
                    model.save(settings)
                } catch { self.error = error.localizedDescription }
            }
    }
    func location(_ title: String, path: String, kind: Target) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text((path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(
                    .secondary
                ).lineLimit(2).truncationMode(.middle).help(path)
            }
            Spacer()
            Button("Choose…") {
                target = kind
                choose = true
            }
        }
    }
}
