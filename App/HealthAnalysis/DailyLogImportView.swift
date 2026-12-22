import HealthAnalysisCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DailyLogImportView: View {
    @Binding var session: HealthAnalysisSession
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var copied = false
    @State private var loading = false
    @State private var preview: DailyLogImport?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if let export = session.dailyLogExport {
                    Section {
                        Button(copied ? "Prompt Copied" : "Copy Prompt", systemImage: copied ? "checkmark" : "doc.on.doc") {
                            do {
                                UIPasteboard.general.string = try export.importPrompt()
                                copied = true
                            } catch {
                                errorMessage = "Couldn’t copy the prompt. " + error.localizedDescription
                            }
                        }
                    } footer: {
                        Text("Paste the prompt into an AI assistant with your source data to create a CSV. The prompt includes variable definitions and a fictional example. It excludes your logged observations.")
                    }
                }
                Section {
                    Button("Choose CSV File", systemImage: "doc") {
                        #if DEBUG
                        if let csv = ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_CSV"] {
                            load { Data(csv.utf8) }
                            return
                        }
                        #endif
                        choosing = true
                    }
                    .disabled(loading)
                    if loading { ProgressView("Checking file…") }
                    if let errorMessage { Text(verbatim: errorMessage).foregroundStyle(.red) }
                } footer: {
                    Text("Use one row per variable and one column per date. Blank cells leave saved values unchanged.")
                }
                if let preview {
                    Section("Observations") {
                        LabeledContent("New", value: preview.additions.formatted())
                        LabeledContent("Replaced", value: preview.replacements.formatted())
                    }
                    if !preview.newNames.isEmpty {
                        Section("New variables") {
                            ForEach(preview.newNames, id: \.self) { Text(verbatim: $0) }
                        }
                    }
                    if preview.additions + preview.replacements == 0 {
                        Text("No changes to import.")
                    }
                }
            }
            .navigationTitle("Import Daily Log CSV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let preview, preview.additions + preview.replacements > 0 {
                        Button("Import") {
                            do {
                                try session.importDailyLog(preview)
                                dismiss()
                            } catch {
                                errorMessage = "Nothing was imported. " + error.localizedDescription
                            }
                        }
                    }
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText]) { result in
                load {
                    let url = try result.get()
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    return try Data(contentsOf: url)
                }
            }
        }
    }

    private func load(_ read: @escaping @Sendable () throws -> Data) {
        preview = nil
        errorMessage = nil
        loading = true
        let validate = session.previewDailyLogImport
        Task {
            defer { loading = false }
            do {
                preview = try await Task.detached { try validate(read()) }.value
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
