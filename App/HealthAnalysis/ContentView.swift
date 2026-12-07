import HealthAnalysisCore
import SwiftUI

struct ContentView: View {
    @Binding var session: HealthAnalysisSession
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingSettings = false

    var body: some View {
        TabView(selection: Binding(get: { session.tab }, set: { session.selectTab($0) })) {
            Tab("Analysis", systemImage: "chart.xyaxis.line", value: HealthAnalysisSession.Tab.analysis) {
                AnalysisHome(session: $session, showingSettings: $showingSettings)
            }
            Tab("Log", systemImage: "calendar", value: HealthAnalysisSession.Tab.log) {
                NavigationStack {
                    LogView(session: $session)
                }
            }
        }
        .onChange(of: scenePhase == .active && session.savedAnalyses != nil, initial: true) { _, active in
            if active { Task { await session.refreshSavedAnalysesIfNeeded() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            if scenePhase == .active { Task { await session.refreshSavedAnalysesIfNeeded() } }
        }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                Form {
                    NavigationLink("Apple Health Sources") { HealthSourcesView(session: session) }
                    HealthAccessSection(session: session)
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
}
