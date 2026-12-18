import GameLayersCore
import SwiftUI
import UniformTypeIdentifiers

struct ReportPreview: View, Identifiable {
    let id = UUID()
    let markdown: String
    @Environment(\.dismiss) private var dismiss
    @State private var exporting = false
    @State private var copied = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export Diagnostics").font(.title2.bold())
            Text(
                "Review the Markdown before sharing. Paths, account names, custom titles and raw logs are omitted."
            )
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(verbatim: markdown).font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }.background(.background, in: RoundedRectangle(cornerRadius: 10))
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button(copied ? "Copied" : "Copy Markdown", systemImage: copied ? "checkmark" : "doc.on.doc")
                {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(markdown, forType: .string)
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save As…") { exporting = true }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 540, height: 490)
            .fileExporter(
                isPresented: $exporting, document: ReportDocument(markdown: markdown),
                contentType: ReportDocument.type, defaultFilename: "Game-Layers.md"
            ) { result in
                switch result {
                case .success: dismiss()
                case .failure(let issue): error = issue.localizedDescription
                }
            }
    }
}

private struct ReportDocument: FileDocument {
    static let type = UTType(filenameExtension: "md") ?? .plainText
    static var readableContentTypes: [UTType] { [type] }
    let markdown: String
    init(markdown: String) { self.markdown = markdown }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        markdown = String(decoding: data, as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(markdown.utf8))
    }
}
