import Charts
import HealthAnalysisCore
import SwiftUI
import UniformTypeIdentifiers

struct AnalysisProgress: View {
    let phase: NumericAnalysisPhase

    var body: some View {
        ProgressView(phase == .reading ? "Reading Apple Health…" : "Aligning and calculating…")
            .accessibilityIdentifier("numeric-analysis-progress")
    }
}

struct AnalysisResultView: View {
    let result: NumericAnalysisResult
    let failedUpdate: [AnalysisHealthReport]?
    let phase: NumericAnalysisPhase?
    let isStale: Bool
    let canRun: Bool
    let run: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        List {
            Section {
                ForEach(result.effects) { effect in
                    VStack(alignment: .leading, spacing: 4) {
                        if result.effects.count > 1 {
                            Text(effect.input.name)
                                .font(.subheadline)
                        }
                        Text(effect.conclusion)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("analysis-conclusion")
                    }
                }
                if let issue = result.issue {
                    Text(issue.message)
                        .font(.headline)
                        .accessibilityIdentifier("analysis-issue")
                }
                if let output = result.output {
                    LabeledContent("Output", value: output.name)
                }
                LabeledContent("Confidence in estimate", value: result.confidence.label)
                    .accessibilityIdentifier("analysis-confidence")
                if isStale {
                    Text("Log records changed. Run again to update this result.")
                        .accessibilityIdentifier("analysis-stale")
                }
                if failedUpdate != nil {
                    Text("Couldn’t update Apple Health. Showing the previous result.")
                }
                if let phase {
                    AnalysisProgress(phase: phase)
                }
            }

            if let output = result.output, !result.effects.isEmpty {
                Section {
                    ForEach(result.effects) { effect in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(effect.input.name)
                                .font(.headline)
                            Text("\(number(effect.estimate)) \(output.unit ?? "") per \(effect.input.unit ?? "")")
                                .accessibilityIdentifier("analysis-effect")
                            Text("Approx. 95% interval: \(number(effect.interval.lowerBound)) to \(number(effect.interval.upperBound))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if effect.interval.contains(0), effect.interval.lowerBound < effect.interval.upperBound {
                                Text("The interval includes zero. The direction of this association is uncertain.")
                                    .font(.subheadline)
                            }
                        }
                        .accessibilityElement(children: .contain)
                    }
                } header: {
                    Text("Estimated associations")
                } footer: {
                    if result.effects.count > 1 {
                        Text("Each estimate accounts for the other selected inputs. Associations do not establish cause.")
                    } else {
                        Text("Associations do not establish cause.")
                    }
                }
            }

            if let coverage = result.coverage {
                Section {
                    if let first = coverage.firstDay, let last = coverage.lastDay {
                        LabeledContent("Usable dates", value: "\(date(first)) – \(date(last))")
                    }
                    LabeledContent("Aligned observations", value: coverage.observations.formatted())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Aligned observations")
                        .accessibilityValue(coverage.observations.formatted())
                        .accessibilityIdentifier("analysis-observations")
                    LabeledContent("Days with output", value: coverage.outputDays.formatted())
                    LabeledContent("Gap days within usable dates", value: coverage.gapDays.formatted())
                    LabeledContent("Days with confirmed defaults", value: coverage.daysWithConfirmedDefaults.formatted())
                } header: {
                    Text("Coverage")
                } footer: {
                    if let output = result.output {
                        switch output.id {
                        case .health:
                            Text("For each output date, the Inputs use the complete local day before the earliest reading began.")
                        case .log:
                            Text("The Inputs and Output use the same local day.")
                        }
                    }
                }
            }

            if let chart = result.chart, let output = result.output, let effect = result.effects.first {
                chartSection(chart, input: effect.input, output: output)
            }

            if let days = result.effectiveDays, let lag = result.dependenceLag {
                Section("About this confidence") {
                    LabeledContent("Effective days (estimate)", value: days.formatted())
                    Text("A small or near-zero association can have high confidence when its estimate is precise.")
                    Text("The grade considers overlap, confirmed defaults, and interval width. Uncertainty accounts for dependence up to \(lag) calendar days.")
                        .foregroundStyle(.secondary)
                }
            }

            if let history = failedUpdate ?? (result.health.isEmpty ? nil : result.health) {
                Section("Apple Health history") {
                    ForEach(history) { item in
                        VStack(alignment: .leading) {
                            Text(item.name)
                            Text(item.message)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if let export = result.export {
                Section {
                    ShareLink(item: AnalysisFile(export: export), preview: SharePreview("Analysis result")) {
                        Label("Export analysis data", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("analysis-export")
                } footer: {
                    Text("Includes the selected variables, paired dates and daily values, and the evidence behind this result.")
                }
            }
        }
        .navigationTitle("Analysis Result")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Run again", action: run)
                    .disabled(!canRun)
            }
        }
    }

    private func chartSection(_ data: NumericAnalysisChart, input: AnalysisVariable, output: AnalysisVariable) -> some View {
        let inputLabel = axisLabel(input)
        let outputLabel = axisLabel(output)
        return Section("Observed and fitted") {
            Chart {
                ForEach(data.observed) { point in
                    PointMark(x: .value(inputLabel, point.input), y: .value(outputLabel, point.output))
                        .foregroundStyle(by: .value("Series", "Observed days"))
                }
                ForEach(data.fitted) { point in
                    LineMark(x: .value(inputLabel, point.input), y: .value(outputLabel, point.output))
                        .foregroundStyle(by: .value("Series", "Fitted association"))
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxisLabel(inputLabel)
            .chartYAxisLabel(outputLabel)
            .frame(height: 220)
            .accessibilityLabel("Observed and fitted association")
            if let count = result.coverage?.observations, count > data.observed.count {
                Text("The chart shows \(data.observed.count) of \(count) observations. The estimate uses all \(count).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func axisLabel(_ variable: AnalysisVariable) -> String {
        variable.unit.map { "\(variable.name) (\($0))" } ?? variable.name
    }

    private func date(_ day: LogDay) -> String {
        day.date(in: .gmt).formatted(Date.FormatStyle(date: .abbreviated, locale: locale, timeZone: .gmt))
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.locale(locale).precision(.significantDigits(1...4)))
    }
}

private extension NumericAnalysisEffect {
    var conclusion: LocalizedStringKey {
        if interval.lowerBound > 0 { return "Positive linear association detected" }
        if interval.upperBound < 0 { return "Negative linear association detected" }
        return "No clear linear association detected"
    }
}

private extension AnalysisConfidence {
    var label: String {
        switch self {
        case .insufficient: String(localized: "Insufficient")
        case .low: String(localized: "Low")
        case .moderate: String(localized: "Moderate")
        case .high: String(localized: "High")
        }
    }
}

private extension NumericAnalysisResult.Issue {
    var message: LocalizedStringKey {
        switch self {
        case .invalidSelection: "Choose at least one Input and a different Output."
        case .logUnavailable: "Couldn’t open the daily log."
        case .unsupportedVariables: "This analysis needs numeric variables. Choose quantities or counts."
        case .healthReadFailed: "Couldn’t read the selected Apple Health measurements."
        case .insufficientObservations: "There aren’t enough aligned observations to estimate an association."
        case .inadequateVariation: "At least one selected variable doesn’t vary enough across the aligned dates."
        case .indistinguishableInputs: "The selected Inputs vary too closely together to distinguish their associations."
        case .cancelled: "The analysis didn’t finish. Run it again to retry."
        }
    }
}

private extension AnalysisHealthReport {
    var message: LocalizedStringKey {
        let count = measurementCount
        return switch status {
        case .failed(.locked):
            count > 0 ? "\(count) cached measurements. Unlock your iPhone to refresh." : "Unlock your iPhone and try again."
        case .failed(.unavailable):
            count > 0 ? "\(count) cached measurements. Apple Health is unavailable." : "Apple Health is unavailable."
        case .failed(.queryFailed):
            count > 0 ? "\(count) cached measurements. Refresh failed." : "Couldn’t read this measurement."
        case .failed(.storageFailed):
            count > 0 ? "\(count) cached measurements. Couldn’t save refreshed history." : "Couldn’t open or save this history."
        case .empty:
            count > 0 ? "\(count) cached measurements. No readable measurements returned." : "No readable measurements"
        case .available:
            "\(count) measurements ready"
        }
    }
}
private struct AnalysisFile: Transferable {
    let export: NumericAnalysisExport

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            try file.export.jsonData()
        }
        .suggestedFileName("analysis-result.json")
    }
}
