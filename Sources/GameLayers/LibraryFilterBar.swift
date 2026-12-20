import GameLayersCore
import SwiftUI

struct LibraryFilterBar: View {
    @Bindable var model: LibraryModel

    var body: some View {
        let filters = model.filters
        let count = filters.labels.count - (filters.favorites ? 1 : 0)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Toggle(
                    "Favorites", systemImage: filters.favorites ? "star.fill" : "star",
                    isOn: $model.filters.favorites
                )
                .toggleStyle(.button).help("Show only favorites")
                Spacer(minLength: 0)
                Menu {
                    Picker("Source", selection: $model.filters.source) {
                        ForEach(LibraryFilters.Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Status", selection: $model.filters.status) {
                        ForEach(LibraryFilters.Status.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Bottle", selection: $model.filters.bottle) {
                        Text("All Bottles").tag(String?.none)
                        ForEach(Set(model.inventory.bottles.map(\.name)).sorted(), id: \.self) {
                            Text($0).tag(Optional($0))
                        }
                    }
                    Picker("Graphics Layer", selection: $model.filters.layer) {
                        Text("All Layers").tag(Renderer?.none)
                        ForEach(
                            Renderer.allCases.filter { layer in
                                model.inventory.games.contains {
                                    $0.application == nil && $0.renderer == layer
                                }
                            }
                        ) {
                            Text($0.rawValue).tag(Optional($0))
                        }
                    }
                    Divider()
                    Toggle("Has Shader Backups", isOn: $model.filters.backups)
                    Toggle("Custom Artwork", isOn: $model.filters.artwork)
                    Toggle("Linked Shortcut", isOn: $model.filters.shortcuts)
                    Divider()
                    Button("Clear Filters") { model.filters = LibraryFilters() }.disabled(
                        filters == LibraryFilters())
                } label: {
                    Label(
                        count == 0 ? "Filter" : "Filter (\(count))",
                        systemImage: count == 0
                            ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }.menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
                    .accessibilityValue(filters.labels.joined(separator: ", "))
                    .help(count == 0 ? "Filter games" : filters.labels.joined(separator: " · "))
            }.controlSize(.small).padding(.horizontal, 14).padding(.vertical, 8)
            if count > 0 {
                HStack {
                    Text(filters.labels.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button("Clear Filters", systemImage: "xmark.circle.fill") {
                        model.filters = LibraryFilters()
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Clear filters")
                }.padding(.horizontal, 14).padding(.bottom, 8)
            }
        }
    }
}
