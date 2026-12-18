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
    @State private var name = ""
    @State private var bottle = ""
    @State private var file: URL?
    @State private var choosing = false
    @State private var error = ""
    var steam: Bool { game?.steamID != nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(game == nil ? "Add Game" : "Edit Entry").font(.title2.bold())
            if model.inventory.bottles.isEmpty {
                Text("Choose a Bottles folder in Settings before adding an executable.")
                SettingsLink { Text("Open Settings…") }
            } else {
                Form {
                    Picker("Bottle", selection: $bottle) {
                        ForEach(model.inventory.bottles) { Text($0.name).tag($0.name) }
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
                Button(game == nil ? "Add" : "Save") { save(reset: false) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        model.busy || file == nil || bottle.isEmpty
                            || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24).frame(width: 480)
        .onAppear {
            name = game?.title ?? ""
            bottle = game?.bottle.name ?? model.inventory.bottles.first?.name ?? ""
            file = game?.executable
        }
        .fileImporter(
            isPresented: $choosing, allowedContentTypes: [UTType(filenameExtension: "exe") ?? .data]
        ) { result in
            switch result {
            case .success(let url):
                guard url.pathExtension.lowercased() == "exe" else {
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
        let id = game.map { $0.isCustom ? $0.id : LibraryService.overrideID(for: $0) } ?? UUID().uuidString
        settings.custom.removeAll { $0.id == id }
        if !reset {
            guard let file else { return }
            if model.inventory.games.contains(where: {
                $0.id != game?.id && $0.bottle.name == bottle && $0.executable?.path == file.path
            }) {
                error = "This executable is already in the selected bottle."
                return
            }
            settings.custom.append(
                Entry(
                    id: id, title: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    executable: file.path, bottle: bottle))
        }
        model.save(settings, select: game?.id ?? id)
        dismiss()
    }
}
struct LocationsView: View {
    let model: LibraryModel
    enum Target { case bottles, backups }
    @State private var clearing = false
    @State private var target: Target = .bottles
    @State private var choose = false
    @State private var error: String?
    var body: some View {
        Form {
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
                Button("Use Default Folders") {
                    var settings = model.inventory.settings
                    let defaults = GameLayersCore.Settings()
                    settings.bottles = defaults.bottles
                    settings.backups = defaults.backups
                    model.save(settings)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
        }.formStyle(.grouped).frame(width: 500, height: 555).disabled(model.busy || !model.loaded)
            .fileImporter(isPresented: $choose, allowedContentTypes: [.folder]) { result in
                do {
                    let url = try result.get().resolvingSymlinksInPath()
                    var settings = model.inventory.settings
                    if target == .bottles { settings.bottles = url.path } else { settings.backups = url.path }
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
