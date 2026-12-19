import GameLayersCore
import SwiftUI

struct AppUpdatesView: View {
    @Environment(\.dismiss) private var dismiss
    let installed: AppVersion?
    let fetch: @Sendable () async throws -> AppReleases
    @State private var includeBetas: Bool
    @State private var releases: AppReleases?
    @State private var failed = false
    @State private var attempt = 0

    init(
        installed: AppVersion? = AppVersion.installed(),
        fetch: @escaping @Sendable () async throws -> AppReleases = AppReleases.check
    ) {
        self.installed = installed
        self.fetch = fetch
        _includeBetas = State(initialValue: installed?.isBeta ?? true)
    }

    private var latest: AppVersion? { releases?.newest(includeBetas: includeBetas) }
    private var checking: Bool { !failed && releases == nil }
    private var page: URL? { latest?.page ?? URL(string: AppVersion.releasesPage) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            GuideHeading(
                title: "Game Layers Updates",
                subtitle: installed.map { "Installed · " + $0.tag } ?? "Unversioned build",
                symbol: "arrow.down.circle")
            VStack(alignment: .leading, spacing: 12) {
                status
                Divider()
                Toggle("Include beta releases", isOn: $includeBetas)
                    .help("Compare with public beta and stable releases in this check.")
            }
            .padding(16).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: .infinity)
            #if LOCAL_STAGEIN
                Label(
                    "This installation uses local launcher support. Replacing it with a public build will remove that integration.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            #endif
            Text(
                "Checks GitHub on request. No library data is sent. Review the release notes before installing an update yourself."
            )
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Check Again") { attempt += 1 }.disabled(checking)
                if let page {
                    Link(latest == nil ? "All Releases" : "View Release", destination: page)
                        .buttonStyle(.bordered).help("Open the project on GitHub")
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(25).frame(width: 475)
            .task(id: attempt) {
                releases = nil
                failed = false
                do {
                    let result = try await fetch()
                    guard !Task.isCancelled else { return }
                    releases = result
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
    }

    @ViewBuilder private var status: some View {
        if checking {
            HStack {
                ProgressView().controlSize(.small)
                Text("Checking public releases…")
            }
        } else if failed {
            Label("Couldn’t check for updates", systemImage: "wifi.exclamationmark").font(.headline)
            Text("GitHub may be unavailable or limiting requests. Try again later.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if let latest {
            if let installed {
                if installed < latest {
                    Label("Update available", systemImage: "arrow.up.circle.fill").font(.headline)
                } else if installed == latest {
                    Label("You’re up to date", systemImage: "checkmark.circle.fill").font(.headline)
                } else {
                    Label("Installed version is newer", systemImage: "info.circle").font(.headline)
                }
            } else {
                Text("Can’t compare this build").font(.headline)
            }
            Text("Latest \(latest.isBeta ? "beta" : "stable release") · \(latest.tag)")
                .foregroundStyle(.secondary)
        } else {
            Label("No stable release found", systemImage: "info.circle").font(.headline)
            Text("Include beta releases to see preview builds.").foregroundStyle(.secondary)
        }
    }
}
