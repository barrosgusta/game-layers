import AppKit
import GameLayersCore
import SwiftUI
import UniformTypeIdentifiers

extension LibraryModel {
    func canOpen(_ game: Game) -> Bool {
        guard !busy, sheet == nil, game.hasLaunchTarget, game.present,
            game.application?.workFolderAvailable != false,
            game.executable != nil, !game.running, activity.running[game.id] == nil
        else { return false }
        if case .matched = report(for: game)?.state { return false }
        return true
    }

    func favorite(_ game: Game) {
        guard !busy && !game.management.unreadable else { return }
        Task {
            do {
                try await apply(
                    game, favorite: !game.management.favorite, shortcut: game.management.shortcut,
                    banner: .keep)
            } catch {
                message = Message(title: "Couldn’t Change Favorite", detail: Self.managementError(error))
            }
        }
    }

    static func managementError(_ error: Error) -> String {
        (error as? Problem)?.errorDescription ?? "Check that the files are available and refresh the library."
    }

    func apply(_ game: Game, favorite: Bool, shortcut: GameShortcut?, banner: BannerChange) async throws {
        guard !busy else { throw Problem("Wait for the library to refresh.") }
        busy = true
        defer { busy = false }
        let updated = try await service.manage(game, favorite: favorite, shortcut: shortcut, banner: banner)
        if let index = inventory.games.firstIndex(where: { $0.id == game.id }) {
            inventory.games[index].management = updated
        }
        chooseVisible()
    }

    func openGame(_ game: Game) {
        guard canOpen(game) else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let launch = try await service.prepareLaunch(for: game)
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = game.application == nil
                config.environment = launch.environment
                _ = try await NSWorkspace.shared.openApplication(at: launch.url, configuration: config)
            } catch {
                message = Message(title: "Couldn’t Launch Game", detail: Self.managementError(error))
            }
        }
    }
}

struct GameControls: View {
    let game: Game
    let model: LibraryModel
    var body: some View {
        ViewThatFits(in: .horizontal) {
            controls
            controls.labelStyle(.iconOnly)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            let favorite = game.management.favorite
            Button {
                model.favorite(game)
            } label: {
                Label(
                    favorite ? "Remove from Favorites" : "Add to Favorites",
                    systemImage: favorite ? "star.fill" : "star"
                )
                .foregroundStyle(favorite ? Color.orange : .secondary)
            }.labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
                .help(favorite ? "Remove from Favorites (⇧⌘F)" : "Add to Favorites (⇧⌘F)")
                .disabled(model.busy || game.management.unreadable)
            if game.management.unreadable {
                Text("Game preferences unavailable").foregroundStyle(.secondary).font(.callout)
            } else if let shortcut = game.management.shortcut {
                Text(shortcut.name).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(shortcut.name)
            }
            Spacer(minLength: 0)
            Button("Manage Game…", systemImage: "slider.horizontal.3") { model.sheet = .manage(game) }
                .fixedSize().disabled(model.busy || game.management.unreadable)
                .help(
                    game.isCrossOver
                        ? "Edit favorite, banner and launch shortcut" : "Edit favorite and banner")
            if game.hasLaunchTarget {
                Button("Launch…", systemImage: "play.fill") { model.launching = game }
                    .buttonStyle(.borderedProminent).fixedSize().disabled(!model.canOpen(game))
                    .help("Review and launch (⌘Return)")
            }
        }
    }
}

struct ManagementView: View {
    let game: Game
    let model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var favorite: Bool
    @State private var shortcut: GameShortcut?
    @State private var banner = BannerChange.keep
    @State private var artwork: CGImage?
    @State private var imageUnavailable = false
    @State private var choosing = false
    @State private var choosingShortcut = false
    @State private var working = false
    @State private var issue: String?
    @State private var imageRevision = 0

    init(game: Game, model: LibraryModel) {
        self.game = game
        self.model = model
        _favorite = State(initialValue: game.management.favorite)
        _shortcut = State(initialValue: game.management.shortcut)
    }

    private var custom: Bool {
        switch banner {
        case .keep: game.management.hasArtwork
        case .replace: true
        case .reset: false
        }
    }
    private var changed: Bool {
        if case .keep = banner {
            return game.management.favorite != favorite || game.management.shortcut != shortcut
        }
        return true
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3").font(.title).foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Manage Game").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(game.title + " · " + game.bottle.name).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Toggle("Favorite", systemImage: favorite ? "star.fill" : "star", isOn: $favorite)
                    .toggleStyle(.button).fixedSize()
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let issue {
                        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    SectionCard(title: "Banner artwork", symbol: "photo") {
                        GameBanner(game: game, running: game.running, customImage: artwork)
                            .id(imageRevision).clipShape(RoundedRectangle(cornerRadius: 10))
                        if imageUnavailable {
                            Text("Saved artwork is unavailable. Choose an image or use the default banner.")
                                .foregroundStyle(.orange)
                        }
                        HStack {
                            Button("Choose Image…") {
                                choosingShortcut = false
                                choosing = true
                            }
                            if custom {
                                Button("Use Default") {
                                    artwork = nil
                                    imageUnavailable = false
                                    imageRevision += 1
                                    banner = game.management.hasArtwork ? .reset : .keep
                                }
                            }
                        }
                        Text(
                            "A wide JPEG, PNG or HEIC works best. Game Layers saves a resized copy on this Mac."
                        )
                        .font(.callout).foregroundStyle(.secondary).fixedSize(
                            horizontal: false, vertical: true)
                    }
                    if game.isCrossOver {
                        SectionCard(title: "Launch shortcut", symbol: "arrow.up.forward.app") {
                            if let shortcut {
                                Label(shortcut.name, systemImage: "app").fontWeight(.medium)
                            }
                            HStack {
                                Button(shortcut == nil ? "Choose Shortcut…" : "Change Shortcut…") {
                                    choosingShortcut = true
                                    choosing = true
                                }.disabled(!game.present || game.executable == nil)
                                if shortcut != nil {
                                    Button("Unlink") { self.shortcut = nil }
                                }
                            }
                            Text(
                                !game.present || game.executable == nil
                                    ? "Reconnect the game and choose an executable to link a shortcut."
                                    : "Choose this game’s CrossOver .app for the selected bottle. Verify the target yourself. Saving leaves Steam options and the original shortcut untouched."
                            )
                            .font(.callout).foregroundStyle(.secondary).fixedSize(
                                horizontal: false, vertical: true)
                        }
                    }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                if working {
                    ProgressView().controlSize(.small).accessibilityLabel("Reading game preferences")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(!changed || model.busy)
            }.padding(.horizontal, 22).padding(.vertical, 14)
        }.frame(
            minWidth: 490, idealWidth: 570, maxWidth: 760, minHeight: 420, idealHeight: 650, maxHeight: 840
        )
        .disabled(working).interactiveDismissDisabled(working)
        .task {
            if game.management.hasArtwork {
                working = true
                let value = await model.service.artwork(for: game)
                artwork = value?.image
                imageUnavailable = artwork == nil
                imageRevision += 1
                working = false
            }
        }
        .fileImporter(
            isPresented: $choosing,
            allowedContentTypes: choosingShortcut ? [.applicationBundle] : [.jpeg, .png, .heic]
        ) { answer in
            switch answer {
            case .success(let url): pick(url)
            case .failure: issue = "Couldn’t read the selected file."
            }
        }
    }

    private func pick(_ url: URL) {
        working = true
        issue = nil
        Task {
            defer { working = false }
            do {
                if choosingShortcut {
                    shortcut = try await model.service.link(url, for: game)
                } else {
                    let prepared = try await model.service.prepareArtwork(url)
                    artwork = prepared.image
                    banner = .replace(prepared)
                    imageUnavailable = false
                    imageRevision += 1
                }
            } catch { issue = LibraryModel.managementError(error) }
        }
    }

    private func save() {
        working = true
        Task {
            defer { working = false }
            do {
                try await model.apply(game, favorite: favorite, shortcut: shortcut, banner: banner)
                dismiss()
            } catch { issue = LibraryModel.managementError(error) }
        }
    }
}
