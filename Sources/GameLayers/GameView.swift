import Foundation
import GameLayersCore
import SwiftUI

private actor Artwork {
    static let shared = Artwork()
    func header(_ game: Game) -> Data? {
        guard let id = game.steamID, let steam = game.steam else { return nil }
        let root = steam.appending(path: "appcache/librarycache")
        for relative in [id + "/header.jpg", id + "_header.jpg"] {
            let path = root.appending(path: relative)
            guard let values = try? path.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                values.isRegularFile == true, (values.fileSize ?? 0) <= 4_000_000
            else { continue }
            if let data = try? Data(contentsOf: path) { return data }
        }
        return nil
    }
}

private struct Cover: View {
    let game: Game
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                let color: Color =
                    game.renderer == .d9mt ? .indigo : game.renderer == .azimuth ? .orange : .teal
                ZStack {
                    Rectangle().fill(color.gradient)
                    Image(systemName: "gamecontroller.fill").font(.system(size: 34)).foregroundStyle(.white)
                }
            }
        }.frame(width: 154, height: 72).clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
            .task(id: game.id) {
                if let data = await Artwork.shared.header(game), !Task.isCancelled {
                    image = NSImage(data: data)
                }
            }
    }
}

struct GameView: View {
    let game: Game
    let model: LibraryModel
    @State private var snapshotID: String?
    @State private var restoring = false
    @State private var switching = false
    private var backup: Snapshot? { game.snapshots.first { $0.id == snapshotID } ?? game.snapshots.first }
    private var status: String {
        !game.present
            ? "Offline"
            : game.running ? "Running" : game.executable == nil ? "Choose executable" : "Installed"
    }
    private var cacheLocked: Bool {
        game.running || !game.present || !model.inventory.backupsOnline || model.busy
    }
    private var statusIcon: String {
        if !game.present { return "externaldrive.badge.exclamationmark" }
        if game.executable == nil { return "questionmark.circle" }
        return game.running ? "play.circle.fill" : "checkmark.circle"
    }
    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(game.title).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: statusIcon)
                    .foregroundStyle(game.present && game.executable != nil ? Color.green : Color.orange)
                    .accessibilityHidden(true)
                Text(status + " · " + (game.isCustom ? "Custom entry" : "Steam"))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(.secondary).font(.callout)
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                HStack(spacing: 17) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 17) {
                            Cover(game: game)
                            heading.frame(minWidth: 208, alignment: .leading)
                        }
                        heading
                    }
                    Spacer(minLength: 1)
                    Menu("Game Options", systemImage: "ellipsis.circle") {
                        Button("Show in Finder", systemImage: "folder") { model.reveal(game.folder) }
                            .disabled(!game.present)
                        Button("Edit Entry…", systemImage: "pencil") { model.sheet = .edit(game) }
                        Button("Copy Executable Path", systemImage: "doc.on.doc") {
                            guard let path = game.executable else { return }
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(path.path, forType: .string)
                        }.disabled(game.executable == nil)
                    }.labelStyle(.iconOnly).fixedSize().menuIndicator(.hidden).menuStyle(.borderlessButton)
                        .help("Game options")
                }
                if let warning = model.inventory.warnings.first {
                    Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(
                        .callout)
                }
                SectionCard(title: "Installation", symbol: "shippingbox") {
                    Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 10) {
                        value("Bottle", game.bottle.name + (game.bottle.msync ? " · MSync" : ""))
                        value("Executable", game.exe)
                        if let id = game.steamID {
                            value("Steam", "App " + id + (game.build.isEmpty ? "" : " · Build " + game.build))
                        }
                        value("Graphics", game.renderer.rawValue)
                        if game.bottle.preference != game.renderer || game.renderer == .other {
                            value(
                                "Bottle setting",
                                game.bottle.preference == .other
                                    ? game.bottle.rawPreference : game.bottle.preference.rawValue)
                        }
                        if !game.display.isEmpty { value("Display", game.display) }
                    }.textSelection(.enabled)
                    Divider()
                    HStack {
                        Text(game.evidence).font(.callout).foregroundStyle(.secondary).fixedSize(
                            horizontal: false, vertical: true)
                        Spacer()
                        if game.executable == nil {
                            Button("Choose Executable…") { model.sheet = .edit(game) }.disabled(model.busy)
                        } else {
                            Button("Run Checks") { model.check(game) }.disabled(model.busy).buttonStyle(
                                .borderedProminent)
                        }
                    }
                }
                if let mode = game.launcher { launcher(mode) }
                cache
                if !game.sessions.isEmpty {
                    SectionCard(title: "Recent Exits", symbol: "clock.arrow.circlepath") {
                        ForEach(Array(game.sessions.enumerated()), id: \.offset) { index, row in
                            if index > 0 { Divider() }
                            HStack(spacing: 10) {
                                Image(
                                    systemName: row.clean
                                        ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                                )
                                .foregroundStyle(row.clean ? Color.green : Color.orange)
                                .accessibilityLabel(row.clean ? "Success" : "Warning")
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 10) {
                                        Text(row.time).monospacedDigit().foregroundStyle(.secondary)
                                            .fixedSize()
                                        Spacer(minLength: 4)
                                        Text(row.detail).fixedSize()
                                        Text(row.code).font(.system(.caption, design: .monospaced))
                                            .fixedSize()
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(row.time).monospacedDigit().foregroundStyle(.secondary)
                                            Spacer()
                                            Text(row.code).font(.system(.caption, design: .monospaced))
                                        }
                                        Text(row.detail)
                                    }
                                }
                            }.font(.callout).textSelection(.enabled)
                        }
                    }
                }
                if let date = model.refreshed {
                    Text("Refreshed \(date.formatted(date:.omitted,time:.shortened))").font(.caption)
                        .foregroundStyle(.secondary)
                }
            }.padding(26).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
    func value(_ key: String, _ text: String) -> some View {
        GridRow {
            Text(key).foregroundStyle(.secondary)
            Text(text).lineLimit(2).truncationMode(.middle)
        }
    }
    func launcher(_ mode: LauncherState) -> some View {
        SectionCard(title: "Shader Compatibility", symbol: "square.3.layers.3d") {
            HStack {
                Text(mode.rawValue).fontWeight(.medium)
                Spacer()
                Button(mode == .original ? "Use Shared Fix…" : "Restore Original…") { switching = true }
                    .disabled(cacheLocked || model.inventory.clientsRunning)
            }
            if model.inventory.clientsRunning {
                Text("Quit Steam and EA, then refresh to switch launchers.").foregroundStyle(.secondary)
            }
            if let event = game.shaderEvent, let log = game.shaderLog {
                HStack {
                    Text("Last shared run · " + event).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Show Log") { model.reveal(log) }.buttonStyle(.link)
                }
            }
        }.alert("Switch this Steam launcher?", isPresented: $switching) {
            Button("Cancel", role: .cancel) {}
            Button("Switch") { model.perform(.launcher(mode.other), for: game) }
        } message: {
            Text(
                "Game Layers will back up the current launch option before selecting \(mode.other.rawValue) for this game."
            )
        }
    }
    private func backupPicker(_ backup: Snapshot) -> some View {
        Picker("Backup", selection: Binding(get: { backup.id }, set: { snapshotID = $0 })) {
            ForEach(game.snapshots) { item in
                Text(item.time + " · " + item.bytes.formatted(.byteCount(style: .file))).tag(item.id)
            }
        }.labelsHidden().accessibilityLabel("Shader cache backup")
    }
    @ViewBuilder private func backupActions(_ backup: Snapshot) -> some View {
        Button("Show Backups") {
            model.reveal(model.inventory.settings.backupRoot.appending(path: game.cacheKey + "/" + backup.id))
        }.buttonStyle(.link)
        Button("Restore…") { restoring = true }.disabled(cacheLocked || game.restriction != nil)
    }
    var cache: some View {
        SectionCard(title: "Shader Cache", symbol: "externaldrive") {
            if let cache = game.cache {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(
                            game.bytes == 0 ? "No cache data" : game.bytes.formatted(.byteCount(style: .file))
                        ).font(.headline).monospacedDigit()
                        Text(game.renderer == .d9mt ? "D9MT pipeline file" : "D3DMetal per-game folder").font(
                            .callout
                        ).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Show in Finder", systemImage: "folder") { model.reveal(cache) }.labelStyle(
                        .iconOnly
                    ).help("Show cache in Finder").disabled(game.bytes == 0)
                    Button("Back Up Now") { model.perform(.backup, for: game) }.disabled(
                        cacheLocked || game.bytes == 0)
                }
                if !model.inventory.backupsOnline {
                    Text("Connect your backup drive or choose another folder in Settings.").foregroundStyle(
                        .secondary)
                } else if game.running {
                    Text("Quit the game before managing the cache.").foregroundStyle(.secondary)
                }
                if let restriction = game.restriction { Text(restriction).foregroundStyle(.orange) }
                if let backup {
                    Divider()
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            backupPicker(backup).fixedSize()
                            Spacer()
                            backupActions(backup)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            backupPicker(backup)
                            HStack {
                                Spacer()
                                backupActions(backup)
                            }
                        }
                    }.alert("Restore this cache?", isPresented: $restoring) {
                        Button("Cancel", role: .cancel) {}
                        Button("Restore") { model.perform(.restore(backup.id), for: game) }
                    } message: {
                        Text(
                            "Verify the backup from \(backup.time) and save the current cache before replacing it. Only \(game.title) is affected."
                        )
                    }
                }
            } else {
                Text("Cache management is unavailable for this configuration.").foregroundStyle(.secondary)
            }
        }
    }
}
struct SectionCard<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: symbol).font(.headline)
            GroupBox {
                VStack(alignment: .leading, spacing: 12) { content }.frame(
                    maxWidth: .infinity, alignment: .leading
                ).padding(8)
            }
        }
    }
}
