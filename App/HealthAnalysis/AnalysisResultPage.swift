import HealthAnalysisCore
import SwiftUI

struct AnalysisPreview {
    let run: AnalysisRun
    let failure: AnalysisRun?

    init(_ attempt: AnalysisRun, previous: AnalysisRun? = nil) {
        if !attempt.canReplaceResult, let previous, previous.canReplaceResult {
            run = previous
            failure = attempt
        } else {
            run = attempt
            failure = nil
        }
    }
}

struct AnalysisResultPage: View {
    @Binding var session: HealthAnalysisSession
    let configuration: AnalysisConfiguration
    let preview: AnalysisPreview?
    let editing: SavedAnalysis?
    let isSaved: Bool
    let onSave: (UUID) -> Void
    let onRun: ((AnalysisPreview) -> Void)?
    @State private var latest: AnalysisPreview?
    @State private var phase: NumericAnalysisPhase?
    @State private var isRunning = false

    init(session: Binding<HealthAnalysisSession>, configuration: AnalysisConfiguration, preview: AnalysisPreview,
         editing: SavedAnalysis? = nil, onRun: ((AnalysisPreview) -> Void)? = nil, onSave: @escaping (UUID) -> Void) {
        _session = session
        self.configuration = configuration
        self.preview = preview
        self.editing = editing
        self.onSave = onSave
        self.onRun = onRun
        isSaved = false
    }

    init(session: Binding<HealthAnalysisSession>, saved: SavedAnalysis, onSave: @escaping (UUID) -> Void) {
        _session = session
        configuration = saved.configuration
        preview = saved.lastRun.map { AnalysisPreview($0) }
        editing = saved
        self.onSave = onSave
        onRun = nil
        isSaved = true
    }

    var body: some View {
        let savedStatus = isSaved ? editing.map { session.refreshStatus(for: $0.id) } : nil
        let currentPhase: NumericAnalysisPhase? = if case .updating(let current) = savedStatus { current } else { phase }
        Group {
            if let current = latest ?? preview {
                let shown = current.run
                AnalysisResultView(configuration: configuration, result: shown.result, failedUpdate: current.failure?.result.health, phase: currentPhase,
                                   isStale: shown.logRevisions != session.analysisLogRevisions(for: configuration.variables),
                                   lastUpdated: isSaved || current.failure != nil ? shown.completedAt : nil, needsRetry: savedStatus == .needsRetry)
            } else {
                ContentUnavailableView {
                    Label("No result yet", systemImage: "chart.xyaxis.line")
                } description: {
                    if savedStatus == .needsRetry { Text("Couldn’t update this analysis. Tap Refresh to try again.") }
                } actions: {
                    if let currentPhase { AnalysisProgress(phase: currentPhase) }
                }
            }
        }
        .navigationTitle(isSaved ? (editing?.title ?? "") : "Analysis Result")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSaved, let editing {
                Button("Refresh") { Task { await session.refreshSavedAnalysis(editing.id) } }
                    .disabled(currentPhase != nil)
                NavigationLink("Edit", value: AnalysisRoute.edit(editing.id))
            } else {
                Button("Run again", action: runAgain).disabled(isRunning)
                SaveAnalysisButton(session: $session, editing: editing, configuration: configuration,
                                   preview: latest ?? preview, onSave: onSave)
                    .disabled(isRunning)
            }
        }
    }

    private func runAgain() {
        guard !isRunning else { return }
        let snapshot = session
        isRunning = true
        Task {
            defer { phase = nil; isRunning = false }
            let update = await snapshot.runAnalysis(configuration, refresh: true) { phase = $0 }
            let result = AnalysisPreview(update, previous: (latest ?? preview)?.run)
            latest = result
            onRun?(result)
        }
    }
}

struct SaveAnalysisButton: View {
    @Binding var session: HealthAnalysisSession
    let editing: SavedAnalysis?
    let configuration: AnalysisConfiguration
    let preview: AnalysisPreview?
    let onSave: (UUID) -> Void
    @State private var showingSave = false

    var body: some View {
        Button("Save") { showingSave = true }
            .sheet(isPresented: $showingSave) {
                SaveAnalysisSheet(title: editing?.title ?? session.defaultAnalysisTitle(for: configuration)) { title in
                    let id = try await session.saveAnalysis(id: editing?.id, title: title, configuration: configuration,
                                                            run: preview?.run, failedAttemptAt: preview?.failure?.completedAt)
                    showingSave = false
                    onSave(id)
                }
            }
    }
}

private struct SaveAnalysisSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var title: String
    let save: (String) async throws -> Void
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title).disabled(saving)
                if failed { Text("Couldn’t save this analysis. Try again.") }
            }
            .navigationTitle("Save Analysis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            defer { saving = false }
                            do { try await save(title) } catch { failed = true }
                        }
                    }
                    .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }
}
