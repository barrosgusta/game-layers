import GameLayersCore
import SwiftUI
import UniformTypeIdentifiers

struct AdvancedDiagnosticsView: View {
    let game: Game
    let service: LibraryService
    @Environment(\.dismiss) private var dismiss
    @State private var result: AdvancedDiagnostics?
    @State private var section = Page.reports
    @State private var selected = [URL]()
    @State private var importing = false
    @State private var preview = false
    @State private var reading = false
    @State private var issue: String?
    private enum Page: String, CaseIterable {
        case reports = "Crash Reports"
        case exits = "Recent Exits"
        case builds = "Compare Builds"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                GuideHeading(
                    title: "Advanced Diagnostics", subtitle: game.title + " · " + game.bottle.name,
                    symbol: "waveform.path.ecg.rectangle"
                ).lineLimit(2)
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                    .disabled(reading).help(
                        "Read local reports, launches, exits and saved observations again")
            }
            Picker("Evidence", selection: $section) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Diagnostics section")
            if let issue { Label(issue, systemImage: "exclamationmark.triangle").font(.callout) }
            if reading {
                ProgressView("Checking local evidence…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let result {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !result.notices.isEmpty {
                            ForEach(result.notices, id: \.self) {
                                Label($0, systemImage: "info.circle").font(.callout).foregroundStyle(
                                    .secondary)
                            }
                        }
                        switch section {
                        case .reports: reports(result)
                        case .exits: exits(result)
                        case .builds: BuildReview(data: result)
                        }
                    }.padding(.trailing, 4).frame(maxWidth: .infinity, alignment: .leading)
                }.id(section)
            } else {
                Spacer()
            }
            Divider()
            HStack {
                Button("Add Reports…", systemImage: "doc.badge.plus") { importing = true }
                    .help("Read selected .ips reports for this review only").disabled(reading)
                if !selected.isEmpty {
                    Button("Clear Selection (\(selected.count))") {
                        selected = []
                        Task { await load() }
                    }
                    .help("Stop including selected reports. Files stay in place.").disabled(reading)
                }
                Spacer()
                Button("Preview Summary…", systemImage: "doc.text") { preview = true }
                    .disabled(reading || result == nil)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24).frame(width: 700, height: 590)
        .task { await load() }
        .fileImporter(
            isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "ips") ?? .data],
            allowsMultipleSelection: true
        ) { response in
            switch response {
            case .success(let files):
                selected = Array(Set(selected + files)).sorted { $0.path < $1.path }
                Task { await load() }
            case .failure: issue = "The selected reports could not be opened."
            }
        }
        .sheet(isPresented: $preview) { if let result { ReportPreview(markdown: result.summary) } }
    }

    private func load() async {
        guard !reading else { return }
        reading = true
        result = nil
        issue = nil
        let access = selected.prefix(128).filter { $0.startAccessingSecurityScopedResource() }
        defer {
            reading = false
            for file in access { file.stopAccessingSecurityScopedResource() }
        }
        do {
            let value = try await service.advancedDiagnostics(game, additional: selected)
            if !Task.isCancelled { result = value }
        } catch { issue = LibraryModel.managementError(error) }
    }

    @ViewBuilder private func reports(_ data: AdvancedDiagnostics) -> some View {
        HStack(spacing: 10) {
            stat("Path matches", data.matches, "checkmark.circle")
            stat("Possible matches", data.possible, "questionmark.circle")
            stat("Groups", data.crashes.count, "square.stack")
        }
        if data.launches.contains(where: { $0.outcome == .timeout }) {
            HStack {
                let recent = data.launches.first?.outcome == .timeout
                Label(
                    recent ? "Rockstar Launcher timed out" : "Earlier Rockstar Launcher timeout",
                    systemImage: recent ? "exclamationmark.triangle" : "clock.arrow.circlepath"
                )
                .fontWeight(.medium)
                Spacer()
                Button("View Launches") { section = .exits }
            }
        }
        if data.crashes.isEmpty {
            ContentUnavailableView(
                "No matching reports", systemImage: "doc.text.magnifyingglass",
                description: Text(
                    "No macOS crash report could be linked to this executable. Check Recent Exits for Windows errors or add a saved .ips report."
                )
            ).frame(maxWidth: .infinity)
        } else {
            ForEach([true, false], id: \.self) { exact in
                let groups = data.crashes.filter { $0.exact == exact }
                if !groups.isEmpty {
                    SectionCard(
                        title: exact
                            ? "Matched by executable path" : "Possible matches · excluded from comparisons",
                        symbol: exact ? "scope" : "questionmark.circle"
                    ) {
                        ForEach(groups) { group in
                            if group.id != groups.first?.id { Divider() }
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(group.module).fontWeight(.semibold)
                                    Spacer()
                                    Text(group.count == 1 ? "1 report" : "\(group.count) reports").font(
                                        .callout.weight(.medium)
                                    ).foregroundStyle(.tint)
                                }
                                Text(group.exception + " · macOS " + group.builds.joined(separator: ", "))
                                    .font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                                if let date = group.dates.first {
                                    DisclosureGroup(
                                        "Latest " + date.formatted(date: .abbreviated, time: .shortened)
                                    ) {
                                        ForEach(Array(group.dates.enumerated()), id: \.offset) { _, date in
                                            Text(date.formatted(date: .long, time: .standard)).frame(
                                                maxWidth: .infinity, alignment: .leading)
                                        }
                                    }.font(.callout).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Text(
                "The first frame of the faulting thread shows where execution stopped. Another component can cause the fault. Unknown images lack reliable frame evidence. Unrecognized names appear as Other image."
            )
            .font(.callout).foregroundStyle(.secondary)
        }
        Text(
            "Checks this user’s DiagnosticReports folder, Retired and selected .ips files on demand. Reports stay on your Mac. Only exact path matches count toward build comparisons."
        )
        .font(.callout).foregroundStyle(.secondary)
    }

    private func stat(_ name: String, _ value: Int, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(name, systemImage: symbol).font(.callout).foregroundStyle(.secondary)
            Text("\(value)").font(.title2.weight(.semibold)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func exits(_ data: AdvancedDiagnostics) -> some View {
        if !data.launches.isEmpty {
            RockstarTimeline(launches: data.launches)
        }
        if data.exits.isEmpty && !data.launches.isEmpty {
            Text("No matching game exits in the Steam or EA logs.").foregroundStyle(.secondary)
        } else if data.exits.isEmpty {
            ContentUnavailableView(
                "No game exits found", systemImage: "clock",
                description: Text(
                    "Steam and EA may have no recent entries for this executable. Standalone games can still have macOS reports."
                ))
        } else {
            SectionCard(title: "Recent launcher exits · \(data.exitCount)", symbol: "clock.arrow.circlepath")
            {
                ForEach(data.exits) { row in
                    if row.id > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Label(
                                row.description,
                                systemImage: row.clean ? "checkmark.circle" : "exclamationmark.triangle"
                            ).fontWeight(.medium)
                            Text(row.code).monospaced().foregroundStyle(.secondary)
                            Spacer()
                            Text(row.count == 1 ? "1 exit" : "\(row.count) exits")
                        }
                        if let image = row.module {
                            Text("Wine instruction · " + image).font(.callout.weight(.medium))
                        }
                        Text(row.sources.joined(separator: " + ") + " · latest " + row.last).font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        Text(
            "Up to five recent exits are grouped by code and available Wine module evidence. A nonzero exit alone cannot establish a crash. Wine attribution requires one nearby access violation and one matching module range."
        )
        .font(.callout).foregroundStyle(.secondary)
    }
}

struct RockstarTimeline: View {
    let launches: [RockstarLaunch]

    var body: some View {
        SectionCard(title: "Rockstar Launcher", symbol: "macwindow") {
            ForEach(launches) { launch in
                if launch.id != launches.first?.id { Divider() }
                HStack(alignment: .firstTextBaseline) {
                    switch launch.outcome {
                    case .timeout:
                        Label {
                            Text("No window after 60 seconds").fontWeight(.medium)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    case .window:
                        Label("Window detected", systemImage: "macwindow")
                    case .unknown:
                        Label("Window status unknown", systemImage: "questionmark.circle")
                    }
                    Spacer()
                    Text(launch.date.formatted(date: .abbreviated, time: .standard))
                        .foregroundStyle(.secondary).monospacedDigit()
                }.accessibilityElement(children: .combine)
            }
        }
        Text(
            "A window can be a startup dialog. A timeout alone can’t confirm a crash. These events stay out of exit counts, build comparisons and shared summaries."
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct BuildReview: View {
    let data: AdvancedDiagnostics
    @State private var source: BuildSource
    @State private var baseline: String?
    @State private var target: String?

    init(data: AdvancedDiagnostics) {
        self.data = data
        let sources = BuildSource.allCases
        let first =
            sources.first { (data.builds[$0]?.count ?? 0) > 1 } ?? sources.first {
                data.builds[$0]?.isEmpty == false
            } ?? .mac
        _source = State(initialValue: first)
    }
    private var samples: [BuildSample] { data.builds[source] ?? [] }
    private var after: BuildSample? { samples.first { $0.id == target } ?? samples.first }
    private var before: BuildSample? {
        samples.first { $0.id == baseline && $0.id != after?.id } ?? samples.first { $0.id != after?.id }
    }
    var body: some View {
        Picker("Compare", selection: $source) {
            ForEach(BuildSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).onChange(of: source) {
            baseline = nil
            target = nil
        }
        Text(source.guidance).font(.callout).foregroundStyle(.secondary)
        if source == .steam && data.unassigned > 0 {
            Label(
                "\(data.unassigned) sessions without a recorded Steam build are excluded.",
                systemImage: "info.circle"
            ).font(.callout).foregroundStyle(.secondary)
        }
        if let before, let after {
            HStack(alignment: .top, spacing: 14) {
                version("Baseline", before, isTarget: false)
                Button {
                    baseline = after.id
                    target = before.id
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                }
                .help("Swap builds").accessibilityLabel("Swap builds").padding(.top, 24)
                version("Target", after, isTarget: true)
            }
            let changes = after.differences(from: before)
            SectionCard(title: "Recorded differences", symbol: "list.bullet.rectangle") {
                if changes.isEmpty {
                    Text("No nonzero exits or reported issues in these samples.")
                } else {
                    ForEach(changes) { row in
                        if row.id != changes.first?.id { Divider() }
                        HStack {
                            Text(row.id).fontWeight(.medium)
                            Spacer()
                            Text("\(row.before) → \(row.after)").monospacedDigit()
                            Text(row.change).foregroundStyle(row.delta > 0 ? Color.orange : Color.secondary)
                                .frame(width: 110, alignment: .trailing)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
        } else {
            if let only = after { Text(only.id + " · " + only.context).fontWeight(.medium) }
            ContentUnavailableView(
                "Two builds needed", systemImage: "arrow.left.arrow.right",
                description: Text(
                    source == .mac
                        ? "Add matching crash reports from another macOS build."
                        : "Monitor sessions on another version. For Steam games, you can also record play tests in Compatibility Profile."
                ))
        }
        Text(
            "Most recently observed builds appear first. Counts reflect available evidence. Check for other changes before attributing a regression to a build."
        )
        .font(.callout).foregroundStyle(.secondary)
    }

    private func version(_ label: String, _ item: BuildSample, isTarget: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.callout.weight(.medium))
            Picker(
                label,
                selection: Binding(
                    get: { item.id },
                    set: { choice in
                        if isTarget {
                            if before?.id == choice { baseline = item.id }
                            target = choice
                        } else {
                            if after?.id == choice { target = item.id }
                            baseline = choice
                        }
                    })
            ) {
                ForEach(samples) { Text($0.id).tag($0.id) }
            }.labelsHidden().accessibilityLabel(label)
            Text(item.context).font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
