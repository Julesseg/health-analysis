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
                if result.inputs.count == 1, let effect = result.effects.first, let output = result.output {
                    Text(conclusion(effect, output: output))
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("analysis-conclusion")
                }
                if let issue = result.issue {
                    Text(issueMessage(issue))
                        .font(.headline)
                        .accessibilityIdentifier("analysis-issue")
                    if issue == .insufficientObservations {
                        Text("Need at least \(result.minimumObservations) aligned observations with a value for every Input and the Output.")
                            .foregroundStyle(.secondary)
                        Text(result.health.isEmpty
                             ? "Record more overlapping days in Log or choose fewer Inputs."
                             : "Check Apple Health access and sources in Settings, or choose fewer Inputs.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if issue == .inadequateVariation {
                        Text("Choose a variable that changes across the aligned dates.")
                            .foregroundStyle(.secondary)
                    } else if issue == .sparseYesNo {
                        Text("Need at least \(result.minimumVariationDays) aligned Yes days and \(result.minimumVariationDays) aligned No days.")
                            .foregroundStyle(.secondary)
                    } else if issue == .sparseCounts {
                        Text("Need at least \(result.minimumCountVariationDays) aligned days with a value other than the most common count. Recorded zeros count. Missing days don’t.")
                            .foregroundStyle(.secondary)
                    }
                }
                if !result.inputs.isEmpty {
                    let names = result.inputs.map { variableLabel($0) }.formatted(.list(type: .and).locale(locale))
                    LabeledContent("Inputs", value: names)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Inputs")
                        .accessibilityValue(names)
                        .accessibilityIdentifier("analysis-result-inputs")
                }
                if let output = result.output {
                    LabeledContent("Output", value: variableLabel(output))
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
            }

            if let output = result.output, !result.effects.isEmpty {
                Section {
                    ForEach(result.effects) { effect in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(variableLabel(effect.input))
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            if result.inputs.count > 1 {
                                Text(conclusion(effect, output: output))
                                    .font(.subheadline)
                                    .accessibilityIdentifier("analysis-conclusion")
                            }
                            Text(effectLabel(effect, output: output))
                                .accessibilityIdentifier("analysis-effect")
                            Text(intervalLabel(effect.interval, output: output))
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
                    if output.isCount {
                        Text("The estimates describe best-fit differences in daily counts, not predictions for individual days.")
                    }
                    if result.inputs.count > 1 {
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
                    if let variable = result.singleTransitionVariable {
                        Text("\(variable) changed between Yes and No only once across the aligned dates. The comparison may reflect other changes over time, so confidence is low.")
                    }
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
        .safeAreaInset(edge: .top, spacing: 0) {
            if let phase {
                AnalysisProgress(phase: phase)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(.bar)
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

    private func effectLabel(_ effect: NumericAnalysisEffect, output: AnalysisVariable) -> LocalizedStringKey {
        let value = number(effect.estimate * (output.isYesNo ? 100 : 1))
        if output.isYesNo {
            if effect.input.isYesNo { return "\(value) percentage points for Yes versus No" }
            return "\(value) percentage points per \(effect.input.unit ?? "")"
        }
        if effect.input.isYesNo { return "\(value) \(output.unit ?? "") for Yes versus No" }
        return "\(value) \(output.unit ?? "") per \(effect.input.unit ?? "")"
    }

    private func intervalLabel(_ interval: ClosedRange<Double>, output: AnalysisVariable) -> LocalizedStringKey {
        if output.isYesNo {
            return "Approx. 95% interval: \(number(100 * interval.lowerBound)) to \(number(100 * interval.upperBound)) percentage points"
        }
        return "Approx. 95% interval: \(number(interval.lowerBound)) to \(number(interval.upperBound))"
    }

    private func conclusion(_ effect: NumericAnalysisEffect, output: AnalysisVariable) -> LocalizedStringKey {
        if output.isYesNo {
            if effect.interval.lowerBound > 0 { return "Higher estimated chance of Yes for \(output.name)" }
            if effect.interval.upperBound < 0 { return "Lower estimated chance of Yes for \(output.name)" }
            return "No clear difference in the chance of Yes for \(output.name)"
        }
        if effect.input.isYesNo {
            if effect.interval.lowerBound > 0 { return "Higher \(output.name) for \(effect.input.name) Yes versus No" }
            if effect.interval.upperBound < 0 { return "Lower \(output.name) for \(effect.input.name) Yes versus No" }
            return "No clear difference in \(output.name) for \(effect.input.name) Yes versus No"
        }
        return effect.conclusion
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
        variableLabel(variable, includingUnit: true)
    }

    private func variableLabel(_ variable: AnalysisVariable, includingUnit: Bool = false) -> String {
        let variables = result.inputs + (result.output.map { [$0] } ?? [])
        let namesakes = variables.filter {
            $0.id != variable.id && $0.name.localizedStandardCompare(variable.name) == .orderedSame
        }
        let source = sourceLabel(variable)
        var details = namesakes.isEmpty ? [] : [source]
        if let unit = variable.unit, includingUnit || namesakes.contains(where: { sourceLabel($0) == source }) {
            details.append(unit)
        }
        guard !details.isEmpty else { return variable.name }
        return String(localized: "\(variable.name) (\(details.joined(separator: ", ")))")
    }

    private func sourceLabel(_ variable: AnalysisVariable) -> String {
        switch variable.id {
        case .health: String(localized: "Apple Health")
        case .log: String(localized: "Daily Log")
        }
    }

    private func issueMessage(_ issue: NumericAnalysisResult.Issue) -> LocalizedStringKey {
        if let variable = result.limitingVariable {
            if issue == .inadequateVariation {
                return "\(variableLabel(variable)) doesn’t vary enough across the aligned dates."
            }
            if issue == .sparseYesNo {
                return "Too few Yes or No days for \(variableLabel(variable))."
            }
            if issue == .sparseCounts {
                return "Too little count variation in \(variableLabel(variable))."
            }
        }
        return issue.message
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
        case .unsupportedVariables: "Choose quantities, counts, or yes/no variables for this analysis."
        case .healthReadFailed: "Couldn’t read the selected Apple Health measurements."
        case .insufficientObservations: "There aren’t enough aligned observations to estimate an association."
        case .inadequateVariation: "At least one selected variable doesn’t vary enough across the aligned dates."
        case .sparseYesNo: "There are too few Yes or No days to estimate an association."
        case .binaryUncertaintyUnavailable: "These Inputs leave too little variation to estimate uncertainty for the yes/no Output."
        case .sparseCounts: "At least one count is too sparse to estimate an association."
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
