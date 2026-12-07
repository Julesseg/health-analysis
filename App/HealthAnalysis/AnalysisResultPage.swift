import HealthAnalysisCore
import SwiftUI

struct AnalysisResultPage: View {
    @Binding var session: HealthAnalysisSession
    let configuration: AnalysisConfiguration
    let run: AnalysisRun?
    let editing: SavedAnalysis?
    let isSaved: Bool
    let onSave: (UUID) -> Void
    let onRun: ((AnalysisRun) -> Void)?
    @State private var latest: AnalysisRun?
    @State private var phase: NumericAnalysisPhase?
    @State private var isRunning = false
    @State private var failedUpdate: [AnalysisHealthReport]?
    @State private var updateFailed = false

    init(session: Binding<HealthAnalysisSession>, configuration: AnalysisConfiguration, run: AnalysisRun,
         editing: SavedAnalysis? = nil, onRun: ((AnalysisRun) -> Void)? = nil, onSave: @escaping (UUID) -> Void) {
        _session = session
        self.configuration = configuration
        self.run = run
        self.editing = editing
        self.onSave = onSave
        self.onRun = onRun
        isSaved = false
    }

    init(session: Binding<HealthAnalysisSession>, saved: SavedAnalysis, onSave: @escaping (UUID) -> Void) {
        _session = session
        configuration = saved.configuration
        run = saved.lastRun
        editing = saved
        self.onSave = onSave
        onRun = nil
        isSaved = true
    }

    var body: some View {
        Group {
            if let shown = latest ?? run {
                AnalysisResultView(result: shown.result, failedUpdate: failedUpdate, phase: phase,
                                   isStale: shown.logRevisions != session.analysisLogRevisions(for: configuration.variables),
                                   canRun: !isRunning, run: runAgain)
            } else {
                ContentUnavailableView {
                    Label("No result yet", systemImage: "chart.xyaxis.line")
                } actions: {
                    if let phase {
                        AnalysisProgress(phase: phase)
                    } else {
                        Button("Analyze", action: runAgain).disabled(isRunning)
                    }
                }
            }
        }
        .navigationTitle(isSaved ? (editing?.title ?? "") : "Analysis Result")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSaved, let editing {
                NavigationLink("Edit", value: AnalysisRoute.edit(editing.id))
            } else {
                SaveAnalysisButton(session: $session, editing: editing, configuration: configuration,
                                   run: latest ?? run, onSave: onSave)
                    .disabled(isRunning)
            }
        }
        .alert("Couldn’t update the result. Try again.", isPresented: $updateFailed) {
            Button("OK") {}
        }
    }

    private func runAgain() {
        guard !isRunning else { return }
        let snapshot = session
        isRunning = true
        failedUpdate = nil
        Task {
            defer { phase = nil; isRunning = false }
            let update = await snapshot.runAnalysis(configuration, refresh: true) { phase = $0 }
            if update.result.coverage == nil, (latest ?? run)?.result.coverage != nil {
                if update.result.issue == .healthReadFailed {
                    failedUpdate = update.result.health
                } else {
                    updateFailed = true
                }
                return
            }
            if isSaved, let id = editing?.id {
                guard let current = session.savedAnalyses?.first(where: { $0.id == id }),
                      current.configuration == configuration else { return }
                if update.result.coverage != nil {
                    do {
                        try session.saveAnalysis(id: id, title: current.title, configuration: configuration, run: update)
                        latest = nil
                    } catch {
                        updateFailed = true
                    }
                    return
                }
            }
            latest = update
            onRun?(update)
        }
    }
}

struct SaveAnalysisButton: View {
    @Binding var session: HealthAnalysisSession
    let editing: SavedAnalysis?
    let configuration: AnalysisConfiguration
    let run: AnalysisRun?
    let onSave: (UUID) -> Void
    @State private var showingSave = false
    @State private var title = ""
    @State private var failed = false

    var body: some View {
        Button("Save") {
            title = editing?.title ?? session.defaultAnalysisTitle(for: configuration)
            failed = false
            showingSave = true
        }
        .sheet(isPresented: $showingSave) {
            NavigationStack {
                Form {
                    TextField("Title", text: $title)
                    if failed {
                        Text("Couldn’t save this analysis. Try again.")
                    }
                }
                .navigationTitle("Save Analysis")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingSave = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            do {
                                let id = try session.saveAnalysis(id: editing?.id, title: title, configuration: configuration, run: run)
                                showingSave = false
                                onSave(id)
                            } catch {
                                failed = true
                            }
                        }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }
}
