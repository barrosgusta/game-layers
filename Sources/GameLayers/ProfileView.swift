import GameLayersCore
import SwiftUI

struct ProfileLink: View {
    let game: Game
    let model: LibraryModel
    @State private var detail = "View tested settings and issues"

    private struct Key: Equatable {
        let refreshed: Date?
        let sheet: String?
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Button("Compatibility Profile…", systemImage: "checklist") {
                    model.sheet = .doctor(game, .profile)
                }
                .buttonStyle(.link).help("Compare results and record a play test (⇧⌘P)")
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Doctor…", systemImage: "stethoscope") { model.sheet = .doctor(game) }
                .fixedSize().help("Open Compatibility Doctor (⇧⌘D)")
        }.disabled(model.busy)
            .task(id: Key(refreshed: model.refreshed, sheet: model.sheet?.id)) {
                guard model.sheet == nil else { return }
                do {
                    let latest = try await model.service.latestTest(for: game)
                    guard !Task.isCancelled else { return }
                    detail =
                        latest.map {
                            "Last test · " + $0.outcome.rawValue + " · "
                                + $0.date.formatted(date: .abbreviated, time: .omitted)
                        } ?? "View tested settings and issues"
                } catch {
                    if !Task.isCancelled { detail = "Test history unavailable" }
                }
            }
    }
}

extension CompatibilityProfile.Status {
    fileprivate var symbol: String {
        switch self {
        case .tested(.played), .knownGood: "checkmark.circle.fill"
        case .tested(.failed): "xmark.octagon.fill"
        case .tested(.limited), .unavailable, .unreadable: "exclamationmark.triangle.fill"
        case .tested(.menu): "play.circle"
        case .changed: "arrow.triangle.2.circlepath"
        case .untested: "questionmark.circle"
        }
    }
    fileprivate var color: Color {
        switch self {
        case .tested(.played), .knownGood: .green
        case .tested(.failed): .red
        case .tested(.limited), .unavailable, .unreadable, .changed: .orange
        case .tested(.menu), .untested: .accentColor
        }
    }
}

struct ProfileView: View {
    let report: DoctorReport
    @Binding var page: DoctorPage
    let locked: Bool
    let update: (ProfileChange) -> Void
    @State private var recording = false
    @State private var removing: PlayTest?
    private var profile: CompatibilityProfile { report.profile }
    private var advice: CompatibilityProfile.Guidance { profile.guidance }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            status
            guidance
            if let published = profile.published {
                SectionCard(title: "Published test", symbol: "book") {
                    Text(published.title).fontWeight(.medium)
                    Text(published.details).fixedSize(horizontal: false, vertical: true)
                    Link("Read the Stage-In test report", destination: published.source)
                }
            }
            if !profile.tests.isEmpty { history }
            observations
        }
        .sheet(isPresented: $recording) {
            PlayTestEditor(settings: report.rows) { change in
                recording = false
                update(change)
            }
        }
        .alert(
            "Remove this test result?",
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { test in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { update(.remove(test.id)) }
        } message: { test in
            Text(
                "This deletes the \(test.date.formatted()) result and its notes. Known Good, sessions and game files stay in place."
            )
        }
    }

    private var status: some View {
        let status = profile.status
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: status.symbol).font(.title2).foregroundStyle(status.color).accessibilityHidden(
                true)
            VStack(alignment: .leading, spacing: 5) {
                Text(status.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                if let test = profile.currentTest {
                    Text("Matching settings · " + test.date.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                    if !test.issues.isEmpty { Text(test.issueList).fontWeight(.medium) }
                } else if status == .changed {
                    Text("The available settings differ from earlier results.").foregroundStyle(.secondary)
                } else if status == .untested {
                    Text("Record a result after trying the game.").foregroundStyle(.secondary)
                } else if status == .knownGood {
                    Text("Available settings match your saved snapshot.").foregroundStyle(.secondary)
                }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Record Test…", systemImage: "plus") { recording = true }
                .buttonStyle(.borderedProminent).disabled(locked || !profile.canRecord).fixedSize()
        }
    }

    private var guidance: some View {
        let guide = advice
        return SectionCard(title: "Settings guidance", symbol: "slider.horizontal.3") {
            HStack {
                Text(guide.heading).fontWeight(.semibold)
                Spacer()
                if let date = guide.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                }
            }
            if !guide.rows.isEmpty {
                let compare = guide.rows.contains(where: \.changed)
                configurationTable(guide.rows, compare: compare, previous: "Tested")
            } else if profile.canRecord {
                configurationTable(
                    report.rows.filter { [.renderer, .msync].contains($0.id) }, compare: false)
            }
            Text(guide.explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let warning = report.findings.first(where: { $0.priority != .information }) {
                Divider()
                Label(warning.title, systemImage: "exclamationmark.triangle").fontWeight(.medium)
                Text(warning.action).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Review Findings") { page = .findings }
                Spacer()
                Button(report.baseline == nil ? "Known Good…" : "Compare Known Good") { page = .knownGood }
            }.buttonStyle(.link)
        }
    }

    private var history: some View {
        SectionCard(title: "Your tests · \(profile.tests.count)", symbol: "clock.arrow.circlepath") {
            ForEach(profile.tests) { test in
                if test.id != profile.tests.first?.id { Divider() }
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 10) {
                        if !test.issues.isEmpty {
                            Text("Reported issues · " + test.issueList).fontWeight(.medium)
                        }
                        if !test.notes.isEmpty { Text(test.notes).textSelection(.enabled) }
                        let rows = profile.rows(for: test)
                        let changes = rows.filter(\.changed)
                        if rows.isEmpty {
                            Text("Current configuration unavailable.")
                        } else if changes.isEmpty {
                            Text("Available settings match this result.").foregroundStyle(.secondary)
                        } else {
                            configurationTable(changes, compare: true, previous: "Tested")
                        }
                        Button("Remove Test…", role: .destructive) { removing = test }
                            .disabled(locked || !profile.canRecord)
                    }.padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(test.outcome.rawValue).fontWeight(.medium)
                            Spacer()
                            Text(test.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Text(test.setup).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var observations: some View {
        SectionCard(title: "Session evidence", symbol: "waveform.path.ecg") {
            Text(profile.sessionSummary).fontWeight(.medium)
            if let runtime = profile.latestRuntime, let recent = profile.sessions?.first {
                Text("Last observed · \(recent.end.formatted())\n" + runtime)
                Text(
                    "Observed modules and exit codes can span different setups. They cannot confirm gameplay."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct PlayTestEditor: View {
    let settings: [ConfigurationRow]
    let save: (ProfileChange) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var outcome: PlayOutcome?
    @State private var issues = Set<PlayIssue>()
    @State private var notes = ""
    @State private var confirmed = false

    private var valid: Bool {
        confirmed && outcome != nil && (outcome != .limited || !issues.isEmpty)
            && notes.count <= KnownGood.noteLimit && notes.utf8.count <= 8192
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Record a play test").font(.title2.bold())
            Text(
                "Save the result with the settings you reviewed. This leaves Known Good and game files unchanged."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            GroupBox {
                configurationTable(
                    settings.filter { [.build, .renderer, .msync, .crossOver].contains($0.id) },
                    compare: false
                )
                .padding(5)
            }
            Picker("Result", selection: $outcome) {
                Text("Choose a result").tag(nil as PlayOutcome?)
                ForEach(PlayOutcome.allCases, id: \.self) { value in
                    Text(value.rawValue).tag(Optional(value))
                }
            }
            .onChange(of: outcome) { _, _ in
                confirmed = false
                if outcome == .played || outcome == nil { issues.removeAll() }
            }
            if outcome != nil && outcome != .played {
                Text(outcome == .limited ? "Issues · Select at least one" : "Issues (optional)").font(
                    .headline)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 100), alignment: .leading)], alignment: .leading
                ) {
                    ForEach(PlayIssue.allCases, id: \.self) { issue in
                        Toggle(
                            issue.rawValue,
                            isOn: Binding(
                                get: { issues.contains(issue) },
                                set: { enabled in
                                    if enabled { issues.insert(issue) } else { issues.remove(issue) }
                                }))
                    }
                }
            }
            TextField("What did you try? (optional)", text: $notes, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder)
            Text("Local only · Keep secrets out of notes · \(notes.count)/\(KnownGood.noteLimit)")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("I tested the game with these settings.", isOn: $confirmed)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Test") { if let outcome { save(.record(outcome, issues, notes)) } }
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(22).frame(width: 480)
    }
}
