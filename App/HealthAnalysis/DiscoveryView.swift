import HealthAnalysisCore
import SwiftUI

struct DiscoveryView: View {
    let session: HealthAnalysisSession
    @Binding var report: DiscoveryReport?
    @Binding var progress: DiscoveryProgress?

    var body: some View {
        List {
            if let report {
                Section {
                    if report.suggestions.isEmpty {
                        Text("No strong associations found.")
                    }
                    ForEach(report.suggestions) { suggestion in
                        NavigationLink(session.defaultAnalysisTitle(for: suggestion.configuration),
                                       value: AnalysisRoute.suggestion(suggestion.configuration))
                    }
                } footer: {
                    Text("Screened \(report.screenedPairs) comparisons and checked \(report.validatedPairs) on full history. A sampled search can miss patterns.")
                }
                if report.unavailableCategories > 0 {
                    Text("Couldn’t read \(report.unavailableCategories) Health categories.")
                }
            } else {
                switch progress {
                case let .probing(done, total):
                    progressRow("Checking Health categories", done, total)
                case let .screening(done, total):
                    progressRow("Screening sampled comparisons", done, total)
                case let .validating(done, total):
                    progressRow("Checking full history", done, total)
                    #if DEBUG
                    if let fixture = AnalysisHealthFixture.configured, fixture.holdsReadForProgress {
                        Button("Resume fixture read") { Task { await fixture.releaseInitialRead() } }
                            .accessibilityIdentifier("resume-fixture-read")
                    }
                    #endif
                case nil:
                    ProgressView("Preparing discovery")
                }
            }
        }
        .navigationTitle("Discover")
    }

    private func progressRow(_ label: LocalizedStringKey, _ done: Int, _ total: Int) -> some View {
        ProgressView(value: Double(done), total: Double(max(1, total))) {
            Text(label)
        } currentValueLabel: {
            Text("\(done) of \(total)")
        }
        .accessibilityIdentifier("discovery-progress")
    }
}
