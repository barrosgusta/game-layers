import GameLayersCore
import SwiftUI

enum DoctorPage { case findings, profile, knownGood }

struct DoctorView: View {
    let game: Game
    let service: LibraryService
    @Environment(\.dismiss) private var dismiss
    @State private var report: DoctorReport?
    @State var page: DoctorPage
    @State private var busy = false
    @State private var error: String?
    @State private var editing = false
    @State private var removing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "stethoscope").font(.title).foregroundStyle(.tint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Compatibility Doctor").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(game.title).lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Checking configuration") }
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
                    .labelStyle(.iconOnly).help("Read the current configuration again").disabled(busy)
            }.padding(.horizontal, 22).padding(.vertical, 16)
            if let report {
                Picker("Doctor view", selection: $page) {
                    Text("Findings").tag(DoctorPage.findings)
                    Text("Profile").tag(DoctorPage.profile)
                    Text(report.changes.isEmpty ? "Known Good" : "Known Good (\(report.changes.count))").tag(
                        DoctorPage.knownGood)
                }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 22).padding(.bottom, 14)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        switch page {
                        case .findings: DoctorFindings(report: report)
                        case .profile:
                            ProfileView(report: report, page: $page, locked: busy || error != nil) { change in
                                Task { await updateProfile(report, change: change) }
                            }
                        case .knownGood: comparison(report)
                        }
                    }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
                }.id(page)
            } else if let error {
                ContentUnavailableView(
                    "Doctor Unavailable", systemImage: "exclamationmark.triangle",
                    description: Text(error))
            } else {
                Spacer()
                Text("Checking the installation and local settings…").foregroundStyle(.secondary)
                Spacer()
            }
            Divider()
            HStack {
                if let report {
                    Text(
                        "Checked \(report.date.formatted(date: .omitted, time: .standard)) · Read-only inspection"
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(busy)
            }.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(
            minWidth: 510, idealWidth: 630, maxWidth: 860, minHeight: 390, idealHeight: 610, maxHeight: 860
        )
        .interactiveDismissDisabled(busy)
        .task { await refresh() }
        .sheet(isPresented: $editing) {
            if let report {
                SnapshotEditor(replacing: report.baseline != nil) { notes in
                    editing = false
                    Task { await update(report, notes: notes) }
                }
            }
        }
        .alert("Remove the known-good snapshot?", isPresented: $removing) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                if let report { Task { await update(report, notes: nil) } }
            }
        } message: {
            Text(
                "This deletes the saved configuration and notes for this game. Game files and shader backups stay in place."
            )
        }
    }

    @ViewBuilder private func comparison(_ report: DoctorReport) -> some View {
        if let problem = report.snapshotError {
            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        } else {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    if let baseline = report.baseline {
                        Text("Known good · " + baseline.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.headline)
                        if !baseline.notes.isEmpty {
                            DisclosureGroup("Gameplay notes") { Text(baseline.notes).textSelection(.enabled) }
                        }
                    } else {
                        Text("Save a working configuration").font(.headline)
                        Text("After testing the game, save the settings here to compare future changes.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 14)
                if report.baseline != nil {
                    Button("Remove…", systemImage: "trash", role: .destructive) { removing = true }
                        .labelStyle(.iconOnly).help("Remove snapshot").disabled(
                            !report.canSave || busy || error != nil)
                }
                Button(report.baseline == nil ? "Mark as Known Good…" : "Replace…") { editing = true }
                    .disabled(!report.canSave || busy || error != nil)
            }
        }
        if report.rows.isEmpty {
            Label(
                "Check the drive, executable and game build before comparing or saving.",
                systemImage: "externaldrive.badge.exclamationmark"
            ).foregroundStyle(.secondary)
        } else {
            if report.baseline != nil {
                if report.changes.isEmpty {
                    Label("No differences in the available settings", systemImage: "equal.circle")
                } else {
                    SectionCard(
                        title: report.changes.count == 1
                            ? "1 difference" : "\(report.changes.count) differences",
                        symbol: "arrow.left.arrow.right"
                    ) {
                        configurationTable(report.changes, compare: true)
                    }
                }
            }
            SectionCard(title: "Current configuration", symbol: "slider.horizontal.3") {
                configurationTable(report.rows, compare: false)
            }
            Text(
                "Installed versions describe this Mac. Digests identify changes without showing paths or launch commands. Snapshots can’t restore settings or predict stability."
            )
            .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        do { report = try await service.diagnose(game) } catch {
            report = nil
            self.error = (error as? Problem)?.errorDescription ?? "Check library access and refresh."
        }
    }

    private func updateProfile(_ reviewed: DoctorReport, change: ProfileChange) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { report = try await service.updateProfile(for: game, reviewed: reviewed, change: change) } catch {
            self.error =
                (error as? Problem)?.errorDescription
                ?? "Couldn’t verify the test history. Refresh to check its status."
        }
    }

    private func update(_ reviewed: DoctorReport, notes: String?) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { report = try await service.updateKnownGood(for: game, reviewed: reviewed, notes: notes) } catch {
            self.error =
                (error as? Problem)?.errorDescription
                ?? "Couldn’t verify the snapshot. Refresh to check its status."
        }
    }
}

private struct DoctorFindings: View {
    let report: DoctorReport
    var body: some View {
        group(.attention, title: "Needs attention", symbol: "exclamationmark.octagon", color: .red)
        group(.review, title: "Review", symbol: "exclamationmark.triangle", color: .orange)
        group(.information, title: "Observations", symbol: "info.circle", color: .accentColor)
        let passed = report.checks.filter(\.passed).count
        DisclosureGroup("Installation checks · \(passed) of \(report.checks.count) passed") {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(report.checks, id: \.self) { check in
                    Label(
                        check.title,
                        systemImage: check.passed ? "checkmark.circle" : "exclamationmark.triangle"
                    )
                    .accessibilityValue(check.passed ? "Passed" : "Needs attention")
                }
            }.padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
        }
        Text("These checks cannot verify gameplay, stability or which library rendered a frame.")
            .font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder private func group(_ priority: Finding.Priority, title: String, symbol: String, color: Color)
        -> some View
    {
        let items = report.findings.filter { $0.priority == priority }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Label {
                    Text(title + " · \(items.count)")
                } icon: {
                    Image(systemName: symbol).foregroundStyle(color)
                }
                .font(.headline).accessibilityAddTraits(.isHeader)
                GroupBox {
                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            if index > 0 { Divider() }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).fontWeight(.semibold)
                                Text(item.evidence)
                                Text(item.action).font(.callout).foregroundStyle(.secondary)
                            }.fixedSize(horizontal: false, vertical: true).accessibilityElement(
                                children: .combine)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(8).textSelection(.enabled)
                }
            }
        }
    }
}

private struct SnapshotEditor: View {
    let replacing: Bool
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmed = false
    @State private var notes = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(replacing ? "Replace known-good snapshot?" : "Mark as known good?").font(.title2.bold())
            Text(
                replacing
                    ? "The current configuration and new notes will replace your previous snapshot and notes."
                    : "This saves a comparison on this Mac. Game settings and shader caches stay untouched."
            )
            .fixedSize(horizontal: false, vertical: true)
            TextField("Gameplay or stability notes (optional)", text: $notes, axis: .vertical)
                .lineLimit(3...6).textFieldStyle(.roundedBorder)
            Text("Local only · Keep secrets out of notes · \(notes.count)/\(KnownGood.noteLimit)")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("I tested the game and this configuration worked for me.", isOn: $confirmed)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(replacing ? "Replace Snapshot" : "Save Snapshot") { save(notes) }
                    .keyboardShortcut(.defaultAction).disabled(
                        !confirmed || notes.count > KnownGood.noteLimit)
            }
        }.padding(22).frame(width: 450)
    }
}

@MainActor func configurationTable(_ rows: [ConfigurationRow], compare: Bool, previous: String = "Known good")
    -> some View
{
    Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 9) {
        if compare {
            GridRow {
                Text("Setting")
                Text(previous)
                Text("Current")
            }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
            Divider().gridCellUnsizedAxes(.horizontal)
        }
        ForEach(rows) { row in
            GridRow {
                Text(row.id.rawValue).foregroundStyle(.secondary)
                if compare {
                    Text(row.label(row.before ?? "Unknown")).frame(
                        maxWidth: .infinity, alignment: .leading)
                }
                Text(row.label(row.current)).fontWeight(compare ? .medium : .regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
                .accessibilityLabel(
                    compare
                        ? "\(row.id.rawValue), \(previous) \(row.label(row.before ?? "Unknown")), current \(row.label(row.current))"
                        : "\(row.id.rawValue), \(row.label(row.current))")
        }
    }.textSelection(.enabled)
}
