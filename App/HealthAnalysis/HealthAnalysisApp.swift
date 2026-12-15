import HealthAnalysisCore
import SwiftUI

@main
struct HealthAnalysisApp: App {
    @State private var session = Self.makeSession()

    var body: some Scene {
        WindowGroup {
            if session.needsFirstUseSetup {
                FirstUseSetupView(session: $session)
            } else {
                ContentView(session: $session)
            }
        }
    }

    private static func makeSession() -> HealthAnalysisSession {
        let catalog = HealthCatalog.current
        let reader: any HealthHistoryReader
        #if DEBUG
        if let fixture = AnalysisHealthFixture.configured {
            var session = HealthAnalysisSession(storeURL: storeURL, healthCatalog: catalog.variables, healthReader: fixture)
            fixture.seedNumericLog(in: &session)
            return session
        }
        #endif
        reader = HealthKitHistoryReader(catalog: catalog)
        return HealthAnalysisSession(storeURL: storeURL, healthCatalog: catalog.variables, healthReader: reader)
    }

    private static var storeURL: URL {
        #if DEBUG
        if let identifier = ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_STORE"],
           let id = UUID(uuidString: identifier) {
            return URL.temporaryDirectory.appending(path: "DailyLog-\(id.uuidString).json")
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "DailyLog.json")
    }
}
