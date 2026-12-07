import HealthAnalysisCore
import SwiftUI

enum AnalysisRoute: Hashable {
    case new, saved(UUID), edit(UUID)
}

struct AnalysisHome: View {
    @Binding var session: HealthAnalysisSession
    @Binding var showingSettings: Bool
    @State private var path: [AnalysisRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let analyses = session.savedAnalyses {
                    if analyses.isEmpty {
                        ContentUnavailableView {
                            Label("No saved analyses yet.", systemImage: "chart.xyaxis.line")
                        } actions: {
                            discover.buttonStyle(.bordered)
                        }
                    } else {
                        List {
                            let pending = analyses.filter {
                                if case .updating = session.refreshStatus(for: $0.id) { return true }
                                return false
                            }.count
                            if pending > 1 { Text("Refreshing \(pending) saved analyses…") }
                            ForEach(analyses) { analysis in
                                NavigationLink(value: AnalysisRoute.saved(analysis.id)) {
                                    VStack(alignment: .leading) {
                                        Text(analysis.title)
                                        switch session.refreshStatus(for: analysis.id) {
                                        case .updating(let phase): AnalysisProgress(phase: phase)
                                        case .needsRetry: Text("Refresh needed").font(.caption).foregroundStyle(.secondary)
                                        case .idle: EmptyView()
                                        }
                                    }
                                }
                            }
                            discover
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label("Couldn’t open saved analyses.", systemImage: "exclamationmark.triangle")
                    } actions: {
                        Button("Try again") { session.retryOpeningSavedAnalyses() }
                    }
                }
            }
            .navigationTitle("Analysis")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: AnalysisRoute.new) { Label("New Analysis", systemImage: "plus") }
                }
            }
            .navigationDestination(for: AnalysisRoute.self) { route in
                switch route {
                case .new:
                    AnalysisBuilder(session: $session, onSave: openSaved)
                case .saved(let id):
                    if let analysis = session.savedAnalyses?.first(where: { $0.id == id }) {
                        AnalysisResultPage(session: $session, saved: analysis, onSave: openSaved)
                            .id(analysis.configuration)
                    }
                case .edit(let id):
                    if let analysis = session.savedAnalyses?.first(where: { $0.id == id }) {
                        AnalysisBuilder(session: $session, editing: analysis, onSave: openSaved)
                    }
                }
            }
        }
    }

    private var discover: some View {
        NavigationLink("Discover") {
            ContentUnavailableView("Discovery is coming in a later build.", systemImage: "magnifyingglass")
                .navigationTitle("Discover")
        }
    }

    private func openSaved(_ id: UUID) {
        path = [.saved(id)]
    }
}
