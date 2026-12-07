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
                if result.effects.count == 1, let effect = result.effects.first, let output = result.output {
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
                    } else if issue == .sparseRating {
                        Text("Need at least \(result.minimumVariationDays) aligned days with a rating other than the most common one.")
                            .foregroundStyle(.secondary)
                    } else if issue == .sparseCategory {
                        Text("Need at least \(result.minimumVariationDays) aligned days in each observed category.")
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
                            if result.effects.count > 1 {
                                Text(conclusion(effect, output: output))
                                    .font(.subheadline)
                                    .accessibilityIdentifier("analysis-conclusion")
                            }
                            Text(effectLabel(effect, output: output))
                                .accessibilityIdentifier("analysis-effect")
                            Text(intervalLabel(effect, output: output))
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
                    if usesRatings {
                        Text("Rating levels follow their recorded order. Tied days share a percentile, and steps between levels don’t have to be equal.")
                    }
                    if output.ratingLevels != nil {
                        Text("Percentile points describe differences in where ratings fall among these aligned days, not differences between rating labels.")
                    }
                    if result.categoryGroups.contains(where: { $0.reference != nil }) {
                        Text("Category Inputs compare each observed group with the reference group.")
                    }
                    if !result.categoryGroups.isEmpty {
                        Text("Intervals describe individual comparisons, not all comparisons together.")
                    }
                    if result.effects.contains(where: { $0.outputCategory != nil }) {
                        Text("For a category Output, each estimate describes how the chance of one named category differs with the Input.")
                    }
                    if result.inputs.count > 1 {
                        Text("Each estimate accounts for the other selected inputs. Associations do not establish cause.")
                    } else {
                        Text("Associations do not establish cause.")
                    }
                }
            }

            ForEach(result.categoryGroups) { category in
                Section {
                    ForEach(category.groups) { group in
                        LabeledContent {
                            if group.observations == 0 {
                                Text("Not observed")
                            } else if group.observations < result.minimumVariationDays {
                                Text("\(group.observations) aligned days · Sparse")
                            } else if group.id == category.reference?.id {
                                Text("\(group.observations) aligned days · Reference")
                            } else {
                                Text("\(group.observations) aligned days")
                            }
                        } label: {
                            Text(group.option.label)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("\(variableLabel(category.variable)) categories")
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
                        if result.categoryGroups.contains(where: { $0.variable.name == variable }) {
                            Text("A category comparison for \(variable) separates earlier and later dates. It may reflect other changes over time, so confidence is low.")
                        } else {
                            Text("\(variable) changed only once across the aligned dates. The comparison may reflect other changes over time, so confidence is low.")
                        }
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

    private var usesRatings: Bool {
        result.output?.ratingLevels != nil || result.inputs.contains { $0.ratingLevels != nil }
    }

    private func ratingEndpoints(_ effect: NumericAnalysisEffect) -> (higher: String, lower: String)? {
        guard let levels = effect.input.ratingLevels, let range = effect.ratingComparison else { return nil }
        return (levels[range.upperBound], levels[range.lowerBound])
    }

    private func effectLabel(_ effect: NumericAnalysisEffect, output: AnalysisVariable) -> LocalizedStringKey {
        let value = number(effect.estimate * displayScale(output, effect: effect))
        let unit = effectUnit(output, effect: effect)
        if let comparison = effect.categoryComparison { return "\(value) \(unit) for \(comparison.group.label) versus \(comparison.reference.label)" }
        if let (higher, lower) = ratingEndpoints(effect) { return "\(value) \(unit) for \(higher) versus \(lower)" }
        if effect.input.isYesNo { return "\(value) \(unit) for Yes versus No" }
        return "\(value) \(unit) per \(effect.input.unit ?? "")"
    }

    private func displayScale(_ output: AnalysisVariable, effect: NumericAnalysisEffect) -> Double {
        output.isYesNo || output.ratingLevels != nil || effect.outputCategory != nil ? 100 : 1
    }

    private func effectUnit(_ output: AnalysisVariable, effect: NumericAnalysisEffect) -> String {
        if output.ratingLevels != nil { return String(localized: "percentile points") }
        if output.isYesNo || effect.outputCategory != nil { return String(localized: "percentage points") }
        return output.unit ?? ""
    }

    private func intervalLabel(_ effect: NumericAnalysisEffect, output: AnalysisVariable) -> LocalizedStringKey {
        let interval = effect.interval
        if output.isYesNo || usesRatings || effect.outputCategory != nil || effect.categoryComparison != nil {
            let scale = displayScale(output, effect: effect)
            return "Approx. 95% interval: \(number(scale * interval.lowerBound)) to \(number(scale * interval.upperBound)) \(effectUnit(output, effect: effect))"
        }
        return "Approx. 95% interval: \(number(interval.lowerBound)) to \(number(interval.upperBound))"
    }

    private func conclusion(_ effect: NumericAnalysisEffect, output: AnalysisVariable) -> LocalizedStringKey {
        if effect.categoryComparison != nil || effect.outputCategory != nil {
            let name = if let category = effect.outputCategory { String(localized: "chance of \(category.label) for \(output.name)") }
                       else if output.isYesNo { String(localized: "chance of Yes for \(output.name)") }
                       else if output.ratingLevels != nil { String(localized: "\(output.name) ratings") }
                       else { output.name }
            if let comparison = effect.categoryComparison {
                if effect.interval.lowerBound > 0 { return "Higher \(name) for \(comparison.group.label) versus \(comparison.reference.label)" }
                if effect.interval.upperBound < 0 { return "Lower \(name) for \(comparison.group.label) versus \(comparison.reference.label)" }
                return "No clear difference in \(name) for \(comparison.group.label) versus \(comparison.reference.label)"
            }
            if effect.interval.lowerBound > 0 { return "Higher \(name) with \(effect.input.name)" }
            if effect.interval.upperBound < 0 { return "Lower \(name) with \(effect.input.name)" }
            return "No clear difference in \(name) with \(effect.input.name)"
        }
        if usesRatings {
            let name = if output.ratingLevels != nil { String(localized: "\(output.name) ratings") }
                       else if output.isYesNo { String(localized: "chance of Yes for \(output.name)") }
                       else { output.name }
            if let (higher, lower) = ratingEndpoints(effect) {
                let input = variableLabel(effect.input)
                if effect.interval.lowerBound > 0 { return "Higher \(name) for \(input) rated \(higher) versus \(lower)" }
                if effect.interval.upperBound < 0 { return "Lower \(name) for \(input) rated \(higher) versus \(lower)" }
                return "No clear difference in \(name) for \(input) rated \(higher) versus \(lower)"
            }
            if output.ratingLevels != nil {
                if effect.interval.lowerBound > 0 { return "Higher \(name) with \(effect.input.name)" }
                if effect.interval.upperBound < 0 { return "Lower \(name) with \(effect.input.name)" }
                return "No clear difference in \(name) with \(effect.input.name)"
            }
        }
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
        let inputLevels = chartLevels(input)
        let outputLevels = chartLevels(output)
        let inputTicks = Array(Set(data.observed.map(\.input))).sorted()
        let outputTicks = Array(Set(data.observed.map(\.output))).sorted()
        return Section(data.fitted.isEmpty ? "Observed ratings" : "Observed and fitted") {
            let chart = Chart {
                ForEach(data.observed) { point in
                    let mark = PointMark(x: .value(inputLabel, point.input), y: .value(outputLabel, point.output))
                        .foregroundStyle(by: .value("Series", "Observed days"))
                    if inputLevels != nil || outputLevels != nil {
                        mark.accessibilityLabel("Observed day")
                            .accessibilityValue("\(inputLabel), \(chartValue(point.input, levels: inputLevels)). \(outputLabel), \(chartValue(point.output, levels: outputLevels)).")
                    } else {
                        mark
                    }
                }
                ForEach(data.fitted) { point in
                    LineMark(x: .value(inputLabel, point.input), y: .value(outputLabel, point.output))
                        .foregroundStyle(by: .value("Series", "Fitted association"))
                }
            }
            .chartXAxis {
                if let inputLevels {
                    AxisMarks(values: inputTicks) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(chartValue(value.as(Double.self) ?? 0, levels: inputLevels), anchor: .top)
                    }
                } else {
                    AxisMarks()
                }
            }
            .chartYAxis {
                if let outputLevels {
                    AxisMarks(values: outputTicks) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(chartValue(value.as(Double.self) ?? 0, levels: outputLevels))
                    }
                } else {
                    AxisMarks()
                }
            }
            .chartXScale(domain: .automatic(includesZero: false, dataType: Double.self) { domain in
                if inputLevels != nil, let low = inputTicks.first, let high = inputTicks.last {
                    domain = [low - 0.5, high + 0.5]
                }
            })
            .chartYScale(domain: .automatic(includesZero: false, dataType: Double.self) { domain in
                if outputLevels != nil, let low = outputTicks.first, let high = outputTicks.last {
                    domain = [low - 0.25, high + 0.25]
                }
            })
            .chartXAxisLabel(inputLabel)
            .chartYAxisLabel(outputLabel)
            .frame(height: 220)
            if data.fitted.isEmpty {
                let spokenLevels = ratingAxisDescription(inputLabel, levels: inputLevels, ticks: inputTicks)
                                 + ratingAxisDescription(outputLabel, levels: outputLevels, ticks: outputTicks)
                chart
                    .accessibilityLabel("Observed ratings for \(inputLabel) and \(outputLabel)")
                    .accessibilityValue(spokenLevels.joined(separator: " "))
                    .accessibilityIdentifier("analysis-chart")
                Text("Days with the same values overlap. No line is drawn between rating levels.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                chart.accessibilityLabel("Observed and fitted association")
            }
            if let count = result.coverage?.observations, count > data.observed.count {
                Text("The chart shows \(data.observed.count) of \(count) observations. The estimate uses all \(count).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func ratingAxisDescription(_ name: String, levels: [String]?, ticks: [Double]) -> [String] {
        guard let levels else { return [] }
        let list = ticks.map { chartValue($0, levels: levels) }.formatted(.list(type: .and).locale(locale))
        return [String(localized: "\(name) levels, \(list).")]
    }

    private func chartLevels(_ variable: AnalysisVariable) -> [String]? {
        if variable.isYesNo { return [String(localized: "No"), String(localized: "Yes")] }
        return variable.ratingLevels
    }

    private func chartValue(_ value: Double, levels: [String]?) -> String {
        if let levels, levels.indices.contains(Int(value)) { return levels[Int(value)] }
        return number(value)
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
            if issue == .sparseRating {
                return "Too little rating variation in \(variableLabel(variable))."
            }
            if issue == .sparseCategory {
                return "Too few days in a category for \(variableLabel(variable))."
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
        case .unsupportedVariables: "Choose quantities, counts, yes/no variables, ratings, or Daily Log categories for this analysis."
        case .healthReadFailed: "Couldn’t read the selected Apple Health measurements."
        case .insufficientObservations: "There aren’t enough aligned observations to estimate an association."
        case .inadequateVariation: "At least one selected variable doesn’t vary enough across the aligned dates."
        case .sparseYesNo: "There are too few Yes or No days to estimate an association."
        case .binaryUncertaintyUnavailable: "These Inputs leave too little variation to estimate uncertainty for the yes/no Output."
        case .sparseCounts: "At least one count is too sparse to estimate an association."
        case .sparseRating: "At least one rating varies too little to estimate an association."
        case .ratingUncertaintyUnavailable: "These aligned days leave too little variation to estimate rating uncertainty."
        case .ratingContrastOutOfRange: "The fitted rating comparison falls outside the possible range. Try a different selection."
        case .sparseCategory: "At least one category has too few aligned days to estimate an association."
        case .categoryUncertaintyUnavailable: "These aligned days leave too little variation to estimate category uncertainty."
        case .categoryContrastOutOfRange: "The fitted category comparison falls outside the possible range. Try a different selection."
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
