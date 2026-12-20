import GameLayersCore
import SwiftUI

struct GuideCommands: Commands {
    let library: LibraryModel
    @Environment(\.openWindow) private var openWindow

    private func present(_ sheet: Sheet) {
        openWindow(id: "library")
        library.sheet = sheet
    }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { present(.updates) }
                .disabled(library.sheet != nil || library.launching != nil || library.busy)
        }
        CommandGroup(replacing: .help) {
            Button("Get Started…") { present(.welcome) }
                .disabled(library.sheet != nil || library.busy || !library.loaded)
            Button("System Check…") { present(.system) }
                .disabled(library.sheet != nil || library.busy)
            Divider()
            if let guide = URL(string: "https://github.com/barrosgusta/game-layers#readme") {
                Link("Game Layers Guide", destination: guide)
            }
        }
    }
}

struct GuideHeading: View {
    let title: String
    let subtitle: String
    let symbol: String
    var body: some View {
        HStack(spacing: 15) {
            Image(systemName: symbol)
                .font(.system(size: 27, weight: .medium))
                .foregroundStyle(.white).accessibilityHidden(true)
                .frame(width: 54, height: 54)
                .background(.blue.gradient, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text(subtitle).foregroundStyle(.secondary)
            }
        }
    }
}

struct WelcomeView: View {
    let model: LibraryModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    private var count: String {
        let games = model.inventory.games.count
        let bottles = model.inventory.bottles.count
        if games == 0 { return "Connect your games to get started." }
        return
            "\(games) \(games == 1 ? "entry" : "entries") · \(bottles) \(bottles == 1 ? "bottle" : "bottles")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            GuideHeading(title: "Welcome to Game Layers", subtitle: count, symbol: "square.3.layers.3d")
            VStack(alignment: .leading, spacing: 15) {
                if model.inventory.bottles.isEmpty {
                    tip(
                        "folder", "Connect your library",
                        "Add a Mac app or Wine prefix with Add Game (⌘N). Connect a CrossOver Bottles folder in Settings."
                    )
                } else {
                    tip(
                        "gamecontroller", "Find your games",
                        "Mac game apps and Steam games appear automatically. Use Add Game (⌘N) for another app, Wine prefix or Windows executable."
                    )
                }
                Divider()
                tip(
                    "star", "Make it yours",
                    "Select a game and open Manage Game (⇧⌘M) to add a favorite, choose a banner or link a trusted CrossOver shortcut."
                )
                Divider()
                tip(
                    "stethoscope", "Check a setup",
                    "Use Run Checks to verify files. For CrossOver games, open Compatibility Doctor (⇧⌘D) to review settings and save a tested configuration."
                )
            }
            .padding(18).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
            Text(
                "Your library stays on this Mac. Monitoring is optional. Check for app updates in the Game Layers menu."
            )
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose Folders…") {
                    dismiss()
                    openSettings()
                }.disabled(model.busy)
                Spacer()
                Button("Show Library") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(25).frame(width: 510)
    }
    private func tip(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: icon).font(.title2).foregroundStyle(.tint)
                .frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .combine)
    }
}

struct SystemCheckView: View {
    let service: LibraryService
    @Environment(\.dismiss) private var dismiss
    @State private var check: SystemCheck?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            GuideHeading(
                title: "System Check", subtitle: "Hardware and storage on this Mac", symbol: "desktopcomputer"
            )
            Group {
                if let check {
                    VStack(spacing: 11) {
                        row("Operating system", check.system)
                        row("Architecture", check.appleSilicon ? "Apple silicon" : "Requires Apple silicon")
                        row("Memory", "\(check.memoryGB) GB")
                        Divider()
                        row("Graphics", check.gpu ?? "No default Metal device")
                        row("Metal support", check.metalFamily ?? "Unknown")
                        Divider()
                        row("Bottles folder", check.library)
                        row("Backup folder", check.backups)
                        row(
                            "Temporary folder",
                            check.temporaryWritable ? "Writable" : "Unavailable · launch blocked")
                    }.padding(18).background(
                        .quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
                } else if failed {
                    ContentUnavailableView(
                        "Couldn’t Read Settings", systemImage: "exclamationmark.triangle",
                        description: Text("Check your library settings and try again."))
                } else {
                    ProgressView("Checking this Mac…")
                }
            }.frame(maxWidth: .infinity, minHeight: 245)
            Text(
                check?.temporaryWritable == false
                    ? "Check free space and access to your macOS temporary folder, then refresh. Game Layers pauses new launches until it can write a test file."
                    : "Game Layers creates and removes a test file before each launch. USB speeds describe the connection only."
            )
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Refresh", systemImage: "arrow.clockwise") { attempt += 1 }
                    .disabled(check == nil && !failed)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(25).frame(width: 490)
            .task(id: attempt) {
                check = nil
                failed = false
                let result = try? await service.systemCheck()
                guard !Task.isCancelled else { return }
                check = result
                failed = result == nil
            }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }
}
