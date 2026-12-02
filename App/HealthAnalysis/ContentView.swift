import HealthAnalysisCore
import SwiftUI

struct ContentView: View {
    @Binding var session: HealthAnalysisSession
    @State private var showingSettings = false
    @State private var requestingHealthAccess = false
    @State private var healthAccessFeedback: LocalizedStringKey?

    var body: some View {
        TabView(selection: Binding(get: { session.tab }, set: { session.selectTab($0) })) {
            Tab("Analysis", systemImage: "chart.xyaxis.line", value: HealthAnalysisSession.Tab.analysis) {
                NavigationStack {
                    ContentUnavailableView {
                        Label("No saved analyses yet.", systemImage: "chart.xyaxis.line")
                    } actions: {
                        NavigationLink("Discover") {
                            ContentUnavailableView("Discovery is coming in a later build.", systemImage: "magnifyingglass")
                                .navigationTitle("Discover")
                        }
                        .buttonStyle(.bordered)
                    }
                    .navigationTitle("Analysis")
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Settings", systemImage: "gearshape") { showingSettings = true }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink {
                                AnalysisBuilder(session: $session)
                            } label: {
                                Label("New Analysis", systemImage: "plus")
                            }
                        }
                    }
                }
            }
            Tab("Log", systemImage: "calendar", value: HealthAnalysisSession.Tab.log) {
                NavigationStack {
                    LogView(session: $session)
                }
            }
        }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                Form {
                    Section {
                        NavigationLink("Apple Health Sources") { HealthSourcesView(session: session) }
                        Button("Request Apple Health Access") {
                            Task { await requestHealthAccess() }
                        }
                        .disabled(requestingHealthAccess)
                    } footer: {
                        if requestingHealthAccess {
                            ProgressView("Requesting access…")
                        } else {
                            Text(healthAccessFeedback ?? "Choose which measurements to share. History is imported on demand.")
                        }
                    }
                    LabeledContent("App") { Text("Health Analysis") }
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showingSettings = false }
                    }
                }
            }
        }
    }

    private func requestHealthAccess() async {
        guard !requestingHealthAccess else { return }
        requestingHealthAccess = true
        defer { requestingHealthAccess = false }
        do {
            try await session.requestHealthAccess()
            healthAccessFeedback = "Manage access in Health under Profile → Privacy → Apps → Health Analysis."
        } catch {
            healthAccessFeedback = "Couldn’t request Apple Health access. Try again."
        }
    }
}
