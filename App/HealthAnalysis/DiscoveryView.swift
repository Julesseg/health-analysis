import HealthAnalysisCore
import SwiftUI

enum FullSearchStatus { case running, stopped, finished, noAdditionalResults }

struct DiscoveryView: View {
    let session: HealthAnalysisSession
    @Binding var report: DiscoveryReport?
    @Binding var progress: DiscoveryProgress?

    @Binding var fullSearch: FullSearchStatus?
    let startFullSearch: () -> Void
    let stopFullSearch: () -> Void

    var body: some View {
        List {
            if fullSearch != nil || report != nil {
                if fullSearch == .running {
                    if let category = report?.readingCategory {
                        ProgressView("Reading \(category)")
                    } else {
                        ProgressView("Searching full history")
                    }
                    Button("Stop Search", action: stopFullSearch)
                } else if fullSearch == .stopped {
                    Text("Search stopped.")
                }
                Section {
                    if let report, report.suggestions.isEmpty, fullSearch != .running, fullSearch != .stopped {
                        Text("No strong associations found.")
                    }
                    ForEach(report?.suggestions ?? []) { suggestion in
                        let question = suggestion.configuration
                        let title = session.defaultAnalysisTitle(for: question)
                        NavigationLink(value: AnalysisRoute.suggestion(question)) {
                            if question.supportsSameDay, question.timing == .ordered {
                                Text("\(title) (previous day)")
                            } else {
                                Text(title)
                            }
                        }
                    }
                    if fullSearch == .noAdditionalResults {
                        Text("No additional strong associations found.")
                    }
                } footer: {
                    if fullSearch != nil {
                        Text("Checked \(report?.validatedPairs ?? 0) comparisons on full history.")
                    } else if let report {
                        Text("Screened \(report.screenedPairs) comparisons and checked \(report.validatedPairs) on full history. A sampled search can miss patterns.")
                    }
                }
                if let report, report.unavailableCategories > 0 {
                    Text("Couldn’t read \(report.unavailableCategories) Health categories.")
                }
                if fullSearch == nil, let report {
                    Section {
                        Button(report.suggestions.isEmpty ? "Search Full History" : "Find More Associations", action: startFullSearch)
                    } footer: {
                        Text("Search full history for up to two new associations. You can stop at any time.")
                    }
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
