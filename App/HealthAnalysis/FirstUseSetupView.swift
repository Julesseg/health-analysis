import HealthAnalysisCore
import SwiftUI

struct FirstUseSetupView: View {
    @Binding var session: HealthAnalysisSession
    @State private var showingCategories = false
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            Form {
                HealthAccessSection(session: session)
                Section {
                    Button("Set Up Custom Tracking") { showingCategories = true }
                } footer: {
                    Text("Add your own variables and defaults now or later in Log.")
                }
                Section {
                    Button("Continue to Analysis") {
                        do {
                            try session.finishFirstUseSetup()
                        } catch {
                            saveFailed = true
                        }
                    }
                } footer: {
                    if saveFailed {
                        Text("Couldn’t save setup. Try again.")
                    }
                }
            }
            .navigationTitle("Welcome")
            .sheet(isPresented: $showingCategories) {
                LogCategoriesView(session: $session, selectedDay: session.logDay)
            }
        }
    }
}

struct HealthAccessSection: View {
    let session: HealthAnalysisSession
    @State private var requestingAccess = false
    @State private var feedback: LocalizedStringKey?

    var body: some View {
        Section {
            Button("Request Apple Health Access") {
                Task { await requestAccess() }
            }
            .disabled(requestingAccess)
        } header: {
            Text("Apple Health")
        } footer: {
            if requestingAccess {
                ProgressView("Requesting access…")
            } else {
                Text(feedback ?? "Choose which measurements Health Analysis can read. Granting access leaves your history in Apple Health until an analysis needs it.")
            }
        }
    }

    private func requestAccess() async {
        guard !requestingAccess else { return }
        requestingAccess = true
        defer { requestingAccess = false }
        do {
            try await session.requestHealthAccess()
            feedback = "Manage access in Health under Profile → Privacy → Apps → Health Analysis."
        } catch {
            feedback = "Couldn’t request Apple Health access. Try again."
        }
    }
}
