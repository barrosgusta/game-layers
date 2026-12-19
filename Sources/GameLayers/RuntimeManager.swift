import GameLayersCore
import SwiftUI
import UniformTypeIdentifiers

struct RuntimeManager: View {
    let service: LibraryService
    @Environment(\.dismiss) private var dismiss
    @State private var report: RuntimeReview?
    @State private var reviewing = false
    @State private var busy = false
    @State private var issue: String?
    @State private var picking = false
    @State private var confirmation: Change?
    @State private var release: CrossOverRelease?
    @State private var checked: Date?
    @State private var checking = false
    @State private var feedError = false

    private enum Change: String, Identifiable {
        case save = "Save Checkpoint"
        case replace = "Replace Checkpoint"
        case remove = "Remove Checkpoint"
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "shippingbox").font(.title).foregroundStyle(.tint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Runtime Manager").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let report {
                        Text(
                            "\(report.installations.count) \(report.installations.count == 1 ? "runtime entry" : "runtime entries") · \(report.risks.count) \(report.risks.count == 1 ? "game" : "games")"
                        )
                        .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Inspecting runtimes") }
                Button("Refresh", systemImage: "arrow.clockwise") { reload() }
                    .labelStyle(.iconOnly).help("Rescan installed runtimes and clear the comparison")
                    .disabled(busy)
            }.padding(.horizontal, 22).padding(.vertical, 16)
            if let report {
                Picker("Runtime Manager view", selection: $reviewing) {
                    Text("Installed").tag(false)
                    Text("Upgrade Review").tag(true)
                }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 22).padding(.bottom, 14)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let issue {
                            Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        if reviewing {
                            review(report)
                        } else {
                            updates(report)
                            checkpoint(report)
                            installations(report)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                }.id(reviewing).disabled(busy)
            } else if let issue {
                ContentUnavailableView(
                    "Inventory Unavailable", systemImage: "shippingbox", description: Text(issue))
            } else {
                Spacer()
                Text("Reading installed versions and checking local components…").foregroundStyle(.secondary)
                Spacer()
            }
            Divider()
            HStack {
                if let report {
                    Text(
                        "Scanned \(report.date.formatted(date: .omitted, time: .standard)) · No automatic installs"
                    )
                    .foregroundStyle(.secondary).font(.caption)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(busy)
            }.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(
            minWidth: 530, idealWidth: 670, maxWidth: 900, minHeight: 390, idealHeight: 660, maxHeight: 900
        )
        .interactiveDismissDisabled(busy)
        .task { if report == nil { await load() } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.applicationBundle]) { answer in
            switch answer {
            case .success(let url): reload(url: url, selected: report?.comparedID)
            case .failure: issue = "The selected app could not be opened for inspection."
            }
        }
        .alert(item: $confirmation) { action in
            let remove = action == .remove
            let apply = { if let report { save(report, remove: remove) } }
            let message =
                remove
                ? "Only the saved runtime comparison will be deleted. Apps, games, test records and backups stay in place."
                : "Save the installed versions and component fingerprints on this Mac. This replaces any previous checkpoint. It cannot restore runtime files."
            return Alert(
                title: Text(action.rawValue + "?"), message: Text(message),
                primaryButton: remove
                    ? .destructive(Text("Remove"), action: apply)
                    : .default(Text(action == .save ? "Save" : "Replace"), action: apply),
                secondaryButton: .cancel())
        }
    }

    private func reload(url: URL? = nil, other: String? = nil, selected: String? = nil) {
        Task { await load(url: url, other: other, selected: selected) }
    }

    private func load(url: URL? = nil, other: String? = nil, selected: String? = nil) async {
        guard !busy else { return }
        busy = true
        issue = nil
        defer { busy = false }
        do {
            report = try await service.runtimeReview(comparing: url, installedID: other, with: selected)
        } catch {
            if url == nil && other == nil {
                report = nil
            } else if report?.candidate != nil {
                report = try? await service.runtimeReview()
            }
            issue =
                (error as? Problem)?.errorDescription
                ?? "Couldn’t inspect the library. Refresh and try again."
        }
    }

    private func save(_ current: RuntimeReview, remove: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                report = try await service.saveCheckpoint(reviewed: current, remove: remove)
                issue = nil
            } catch {
                issue =
                    (error as? Problem)?.errorDescription
                    ?? "Couldn’t update the checkpoint. Refresh and check the file."
            }
        }
    }

    private func check() {
        checking = true
        feedError = false
        release = nil
        checked = nil
        Task {
            defer { checking = false }
            do {
                release = try await CrossOverRelease.check()
                checked = Date()
            } catch { feedError = true }
        }
    }

    private func updates(_ report: RuntimeReview) -> some View {
        SectionCard(title: "CrossOver for Mac", symbol: "arrow.down.circle") {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    if let release, let checked {
                        Text("Published version " + release.version).fontWeight(.semibold)
                        Text(
                            "Build \(release.build) · Checked \(checked.formatted(date: .omitted, time: .shortened))"
                        )
                        .foregroundStyle(.secondary).font(.callout)
                    } else if feedError {
                        Text("Release unavailable").fontWeight(.medium)
                        Text("Check the connection or review the release notes.").foregroundStyle(.secondary)
                    } else {
                        Text(checking ? "Checking with CodeWeavers…" : "Check for a newer release")
                            .fontWeight(.medium)
                        Text("Checks the CodeWeavers feed on request. No library data is sent.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(
                                horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Button(checking ? "Checking…" : "Check for Updates") { check() }
                    .disabled(checking).fixedSize()
            }
            if let release {
                if release.requiresNewerSystem {
                    Label(
                        "Requires macOS " + (release.minimum ?? "unknown") + " or later.",
                        systemImage: "exclamationmark.triangle")
                }
                ForEach(report.apps) { item in
                    let status = release.status(
                        version: item.record.app?.version, build: item.record.app?.build)
                    let newer = status == .update || status == .rebuild
                    HStack {
                        Text(item.name + " · " + (item.record.app?.version ?? "Unknown"))
                        Spacer()
                        Text(status.rawValue).fontWeight(.medium).foregroundStyle(
                            newer ? Color.accentColor : .secondary)
                    }
                }
                Text("Version numbers cover CrossOver only. Bundled layers and custom fixes may differ.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Review an Upgrade") { reviewing = true }.buttonStyle(.link)
                Spacer()
                if let notes = URL(string: "https://www.codeweavers.com/crossover/changelog") {
                    Link("Release Notes ↗", destination: notes)
                }
            }
        }
    }

    private func checkpoint(_ report: RuntimeReview) -> some View {
        let changes = report.changes
        return SectionCard(title: "Runtime checkpoint", symbol: "clock.arrow.circlepath") {
            if report.checkpointError {
                Label(
                    "The saved file couldn’t be read. Game Layers will leave it untouched.",
                    systemImage: "exclamationmark.triangle")
            } else {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let saved = report.checkpointDate {
                            Text(
                                changes.isEmpty
                                    ? "No detected changes" : "Changes since checkpoint · \(changes.count)"
                            ).fontWeight(.semibold)
                            Text(saved.formatted()).foregroundStyle(.secondary)
                        } else {
                            Text("Track changes on this Mac").fontWeight(.medium)
                            Text(
                                "Save versions and fingerprints to detect replaced files, even when version numbers stay the same."
                            )
                            .font(.callout).foregroundStyle(.secondary).fixedSize(
                                horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    if report.checkpointDate != nil {
                        Button("Replace…") { confirmation = .replace }.disabled(!report.canSave)
                        Button("Remove Checkpoint", systemImage: "trash", role: .destructive) {
                            confirmation = .remove
                        }
                        .labelStyle(.iconOnly).help("Remove checkpoint…")
                    } else {
                        Button("Save Checkpoint…") { confirmation = .save }.fixedSize().disabled(
                            !report.canSave)
                    }
                }
                ForEach(changes.indices, id: \.self) { i in
                    Label(changes[i], systemImage: "arrow.triangle.2.circlepath").font(.callout)
                }
                if !report.canSave {
                    Text("Reconnect missing installations and verify runtime files before saving.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func installations(_ report: RuntimeReview) -> some View {
        if report.installations.isEmpty {
            ContentUnavailableView(
                "No Runtimes Found", systemImage: "shippingbox",
                description: Text("Check Applications and your CrossOver Runtimes folder."))
        } else {
            SectionCard(title: "Installed components", symbol: "square.stack.3d.up") {
                ForEach(report.installations) { item in
                    if item.id != report.installations.first?.id { Divider() }
                    DisclosureGroup {
                        RuntimeTable(rows: RuntimeDifference.compare(nil, item.record), comparing: false)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.name).fontWeight(.medium)
                                Spacer()
                                Text(item.record.source.rawValue).foregroundStyle(.secondary).font(.callout)
                            }
                            Text(summary(item)).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(
                    "Fingerprints identify sampled binaries. Installed files alone cannot establish what a game loaded."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func summary(_ item: RuntimeInstallation) -> String {
        RuntimePart.allCases.compactMap { part -> String? in
            guard let component = item.record.parts[part] else { return nil }
            var name = part.rawValue
            if let version = component.version {
                name += " " + version
            } else if let digest = component.digest, part == .proxy {
                name += " " + digest.prefix(8)
            } else if component.digest == nil {
                name += " unverified"
            }
            if component.linked { name += " (linked)" }
            return name
        }.joined(separator: " · ")
    }
    @ViewBuilder private func review(_ report: RuntimeReview) -> some View {
        SectionCard(title: "Compare CrossOver apps", symbol: "arrow.left.arrow.right") {
            if let selected = report.apps.first(where: { $0.id == report.comparedID }) {
                HStack {
                    if report.apps.count == 1 {
                        Text("Installed · " + selected.name).fontWeight(.medium)
                    } else {
                        Menu {
                            ForEach(report.apps) { app in
                                Button(app.name + " · " + app.record.source.rawValue) {
                                    reload(selected: app.id)
                                }
                            }
                        } label: {
                            Text(selected.name + " · " + selected.record.source.rawValue)
                        }.accessibilityLabel("Installed app").accessibilityValue(selected.name)
                    }
                    Spacer()
                    Menu("Compare With…") {
                        Button("Choose CrossOver App…") { picking = true }
                        ForEach(report.apps.filter { $0.id != selected.id }) { app in
                            Button(app.name + " · " + app.record.source.rawValue) {
                                reload(other: app.id, selected: selected.id)
                            }
                        }
                    }.fixedSize()
                }
                if let other = report.candidate {
                    HStack {
                        Text("Candidate · " + other.name).fontWeight(.medium)
                        Spacer()
                        Button("Clear") { reload(selected: selected.id) }.buttonStyle(.link)
                    }
                    RuntimeTable(rows: report.comparison, comparing: true)
                    if other.record.complete && selected.record.complete
                        && !report.comparison.contains(where: \.changed)
                    {
                        Text("The sampled components match. Other files may differ.").foregroundStyle(
                            .secondary)
                    }
                } else {
                    Text(
                        "Choose another installed copy or an unpacked .app. Game Layers reads the files without running or installing the app."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Text("No CrossOver app detected. Check Applications and refresh.")
            }
        }
        SectionCard(title: "Before upgrading", symbol: "checklist") {
            ForEach(report.warnings.indices, id: \.self) { index in
                Label {
                    Text(report.warnings[index])
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            Text(
                "Keep a rollback copy of the app and bottles. Test on a copy first. A checkpoint cannot restore any files."
            )
            .foregroundStyle(.secondary).font(.callout)
        }
        if !report.risks.isEmpty {
            SectionCard(title: "Games to review · \(report.risks.count)", symbol: "gamecontroller") {
                Text(
                    "Based on local settings. Check which runtime each game actually loads in the inspector."
                )
                .font(.callout).foregroundStyle(.secondary)
                ForEach(report.risks) { risk in
                    Divider()
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(risk.notes.indices, id: \.self) { i in
                                Text("• " + risk.notes[i]).fixedSize(horizontal: false, vertical: true)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        HStack {
                            if risk.urgent {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                    .accessibilityLabel("Needs attention")
                            }
                            Text(risk.title).fontWeight(.medium)
                            Spacer()
                            Text(risk.layer.rawValue).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct RuntimeTable: View {
    let rows: [RuntimeDifference]
    let comparing: Bool

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
            GridRow {
                Text("Component")
                Text("Installed")
                if comparing { Text("Candidate") }
            }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(rows) { row in
                GridRow(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.id.rawValue)
                        if comparing && row.changed {
                            Text(row.binaryChanged ? "Binary differs" : "Changed")
                                .foregroundStyle(.tint).font(.caption.weight(.medium))
                        }
                    }
                    version(comparing ? row.before : row.after)
                    if comparing { version(row.after) }
                }.accessibilityElement(children: .combine)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
            .textSelection(.enabled)
    }

    private func version(_ build: RuntimeBuild?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(build?.label ?? "Undetected").fixedSize(horizontal: false, vertical: true)
            if let minimum = build?.minimum {
                Text("macOS " + minimum + "+").font(.caption).foregroundStyle(.secondary)
            }
            if let hash = build?.digest {
                Text("SHA-256 " + hash.prefix(12)).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            if build?.linked == true { Text("Linked file").font(.caption).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
