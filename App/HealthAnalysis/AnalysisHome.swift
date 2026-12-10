import HealthAnalysisCore
import SwiftUI

enum AnalysisRoute: Hashable {
    case new, discover, suggestion(AnalysisConfiguration), saved(UUID), edit(UUID)
}

struct AnalysisHome: View {
    @Binding var session: HealthAnalysisSession
    @Binding var showingSettings: Bool
    @State private var attemptedOpen = false
    @State private var path: [AnalysisRoute] = []

    @State private var fullSearch: FullSearchStatus?
    @State private var discoveryTask: Task<Void, Never>?
    @State private var discoveryReport: DiscoveryReport?
    @State private var discoveryProgress: DiscoveryProgress?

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
                } else if attemptedOpen {
                    ContentUnavailableView {
                        Label("Couldn’t open saved analyses.", systemImage: "exclamationmark.triangle")
                    } actions: {
                        Button("Try again") { Task { await openSavedAnalyses() } }
                    }
                } else {
                    ProgressView("Opening saved analyses")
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
                case .discover:
                    DiscoveryView(session: session, report: $discoveryReport, progress: $discoveryProgress,
                                  fullSearch: $fullSearch, startFullSearch: startFullSearch, stopFullSearch: stopFullSearch)
                case .suggestion(let configuration):
                    if let suggestion = discoveryReport?.suggestions.first(where: { $0.configuration == configuration }) {
                        AnalysisResultPage(session: $session, configuration: configuration, preview: AnalysisPreview(suggestion.run), onSave: openSaved)
                    }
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
        .task { await openSavedAnalyses() }
        .onChange(of: path) {
            if !path.contains(.discover) { endDiscovery() }
        }
        .onChange(of: session.tab) {
            if session.tab != .analysis, path.contains(.discover) {
                endDiscovery()
                path.removeAll()
            }
        }
    }

    private func openSavedAnalyses() async {
        attemptedOpen = false
        await session.openSavedAnalyses()
        attemptedOpen = true
    }

    private var discover: some View {
        Button("Discover") {
            endDiscovery()
            path.append(.discover)
            let snapshot = session
            discoveryTask = Task {
                let report = await snapshot.discover { phase in
                    if !Task.isCancelled { discoveryProgress = phase }
                }
                guard !Task.isCancelled else { return }
                discoveryReport = report
                discoveryProgress = nil
            }
        }
    }

    private func startFullSearch() {
        guard fullSearch == nil, let initial = discoveryReport else { return }
        fullSearch = .running
        let snapshot = session
        discoveryTask = Task {
            let completed = await snapshot.discoverFullHistory(keeping: initial.suggestions) { partial in
                if !Task.isCancelled { discoveryReport = partial }
            }
            guard !Task.isCancelled else { return }
            discoveryReport = completed
            fullSearch = !initial.suggestions.isEmpty && completed.suggestions.count == initial.suggestions.count
                ? .noAdditionalResults : .finished
        }
    }

    private func stopFullSearch() {
        discoveryTask?.cancel()
        fullSearch = .stopped
    }

    private func endDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = nil
        fullSearch = nil
        discoveryProgress = nil
        discoveryReport = nil
    }

    private func openSaved(_ id: UUID) {
        path = [.saved(id)]
    }
}
