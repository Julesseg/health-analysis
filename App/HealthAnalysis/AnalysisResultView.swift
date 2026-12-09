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
    let configuration: AnalysisConfiguration
    let result: NumericAnalysisResult
    let failedUpdate: [AnalysisHealthReport]?
    let phase: NumericAnalysisPhase?
    let isStale: Bool
    let lastUpdated: Date?
    let needsRetry: Bool
    @Environment(\.locale) private var locale

    var body: some View {
        List {
            Section {
                if result.effects.count == 1, let effect = result.effects.first, let output = result.output {
                    Text(conclusion(effect, output: output))
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("analysis-conclusion")
                    Text(effectLabel(effect, output: output))
                        .accessibilityIdentifier("analysis-effect")
                }
                if let lastUpdated {
                    let date = Text(lastUpdated, format: .dateTime.year().month().day().hour().minute().second())
                    LabeledContent("Last updated") { date }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Last updated")
                        .accessibilityValue(date)
                        .accessibilityIdentifier("analysis-last-updated")
                }
                if needsRetry { Text("Couldn’t update this analysis. Tap Refresh to try again.") }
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
                    } else if issue == .sparseClock {
                        Text("Need at least \(result.minimumVariationDays) aligned days outside the most frequent time.")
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
                if configuration.supportsSameDay {
                    LabeledContent("Compare days", value: configuration.timing == .sameDay ? "Same day" : "Previous day")
                }
                LabeledContent("Confidence in estimate", value: result.confidence.label)
                    .accessibilityIdentifier("analysis-confidence")
                if let variable = result.singleTransitionVariable {
                    if result.categoryGroups.contains(where: { $0.variable.name == variable }) {
                        Text("A category comparison for \(variable) separates earlier and later dates. It may reflect other changes over time, so confidence is low.")
                    } else {
                        Text("\(variable) changed only once across the aligned dates. The comparison may reflect other changes over time, so confidence is low.")
                    }
                }
                if isStale {
                    Text(lastUpdated == nil || failedUpdate != nil ? "Log records changed. Run again to update this result."
                                            : "Log records changed. Tap Refresh to update this result.")
                        .accessibilityIdentifier("analysis-stale")
                }
                if failedUpdate != nil {
                    Text(failedUpdate?.isEmpty == true ? "Couldn’t update this analysis. Showing the previous result."
                         : "Couldn’t update Apple Health. Showing the previous result.")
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
                                Text(effectLabel(effect, output: output))
                                    .accessibilityIdentifier("analysis-effect")
                            }
                            Text(intervalLabel(effect, output: output))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if result.chart == nil, effect.interval.lowerBound < effect.interval.upperBound {
                                intervalChart(effect, output: output)
                            }
                            if effect.isWellSupportedNearZero(confidence: result.confidence) {
                                Text("Even the ends of the interval indicate a small difference relative to the variation in this Output.")
                                    .font(.subheadline)
                            } else if effect.interval.contains(0), effect.interval.lowerBound < effect.interval.upperBound {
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
                    if output.isClockTime || result.inputs.contains(where: \.isClockTime) {
                        Text("Clock differences follow the observed times across midnight. A positive timing difference means later on the local clock.")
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
                    if result.issue == .insufficientObservations {
                        coverageByVariable(coverage)
                    } else {
                        DisclosureGroup("Overlap and variation by variable") { coverageByVariable(coverage) }
                    }
                } header: {
                    Text("Coverage")
                } footer: {
                    if let output = result.output {
                        switch output.id {
                        case .health:
                            if configuration.timing == .sameDay {
                                Text("Both daily summaries use readings ending on the same local date. Either measurement can occur first.")
                            } else {
                                Text("For each output date, the Inputs use the complete local day before the earliest reading began.")
                            }
                            if result.inputs.contains(where: \.isClockTime) {
                                Text("Health readings use their recorded zone or the common zone of the clock entries. Days with uncertain timing are excluded.")
                            }
                        case .log:
                            if output.isClockTime {
                                Text("Clock Inputs must precede the Output on its local day. Apple Health Inputs include only readings completed by that time. Untimed Log Inputs use the previous complete day. Days with uncertain event order are excluded.")
                            } else {
                                Text("The Inputs and Output use the same local day.")
                            }
                        }
                    }
                }
            }

            if let chart = result.chart, let output = result.output, let effect = result.effects.first {
                chartSection(chart, input: effect.input, output: output)
            }

            if let evidence = result.evidence {
                Section("About this confidence") {
                    evidenceRow("Effective days", value: evidence.effectiveDays.formatted(), grade: evidence.grade(for: .effectiveDays))
                    evidenceRow("Overlap", value: evidence.coverageFraction.formatted(.percent.precision(.fractionLength(0...1))),
                                grade: evidence.grade(for: .overlap))
                    evidenceRow("Aligned days using confirmed defaults", value: evidence.confirmedDefaultFraction.formatted(.percent.precision(.fractionLength(0...1))),
                                grade: evidence.grade(for: .confirmedDefaults))
                    evidenceRow("Widest standardized interval half-width", value: number(evidence.maximumStandardizedIntervalHalfWidth),
                                grade: evidence.grade(for: .intervalWidth))
                    Text("The lowest grade limits confidence. Overlap compares aligned days with the larger of days with Output and the span of usable dates. Interval widths are scaled to the observed variation. Uncertainty accounts for dependence up to \(evidence.maximumLagDays) calendar days.")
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
        if effect.input.isClockTime { return "\(value) \(unit) per hour later" }
        if effect.input.isYesNo { return "\(value) \(unit) for Yes versus No" }
        return "\(value) \(unit) per \(effect.input.unit ?? "")"
    }

    private func displayScale(_ output: AnalysisVariable, effect: NumericAnalysisEffect) -> Double {
        output.isYesNo || output.ratingLevels != nil || effect.outputCategory != nil ? 100 : 1
    }

    private func effectUnit(_ output: AnalysisVariable, effect: NumericAnalysisEffect) -> String {
        if output.isClockTime { return String(localized: "minutes") }
        if output.ratingLevels != nil { return String(localized: "percentile points") }
        if output.isYesNo || effect.outputCategory != nil { return String(localized: "percentage points") }
        return output.unit ?? ""
    }

    private func intervalLabel(_ effect: NumericAnalysisEffect, output: AnalysisVariable) -> LocalizedStringKey {
        let scale = displayScale(output, effect: effect)
        let lower = number(scale * effect.interval.lowerBound)
        let upper = number(scale * effect.interval.upperBound)
        let unit = effectUnit(output, effect: effect)
        if effect.input.isClockTime {
            return "Approx. 95% interval: \(lower) to \(upper) \(unit) per hour later"
        }
        if let inputUnit = effect.input.unit {
            return "Approx. 95% interval: \(lower) to \(upper) \(unit) per \(inputUnit)"
        }
        return "Approx. 95% interval: \(lower) to \(upper) \(unit)"
    }

    private func conclusion(_ effect: NumericAnalysisEffect, output: AnalysisVariable) -> LocalizedStringKey {
        let input = variableLabel(effect.input)
        let outcome: String
        if let category = effect.outputCategory { outcome = String(localized: "chance of \(category.label) for \(variableLabel(output))") }
        else if output.isYesNo { outcome = String(localized: "chance of Yes for \(variableLabel(output))") }
        else if output.ratingLevels != nil { outcome = String(localized: "\(variableLabel(output)) ratings") }
        else { outcome = variableLabel(output) }

        let comparison: String
        if let groups = effect.categoryComparison {
            comparison = String(localized: "with \(input) recorded as \(groups.group.label) versus \(groups.reference.label)")
        } else if let (higher, lower) = ratingEndpoints(effect) {
            comparison = String(localized: "for \(input) rated \(higher) versus \(lower)")
        } else if effect.input.isClockTime {
            comparison = String(localized: "with later \(input)")
        } else if effect.input.isYesNo {
            comparison = String(localized: "on \(input) Yes days versus No days")
        } else {
            comparison = String(localized: "with higher \(input)")
        }
        if effect.isWellSupportedNearZero(confidence: result.confidence) { return "Small estimated difference in \(outcome) \(comparison)" }
        if output.isClockTime {
            if effect.interval.lowerBound > 0 { return "Later \(outcome) \(comparison)" }
            if effect.interval.upperBound < 0 { return "Earlier \(outcome) \(comparison)" }
        }
        if effect.interval.lowerBound > 0 { return "Higher \(outcome) \(comparison)" }
        if effect.interval.upperBound < 0 { return "Lower \(outcome) \(comparison)" }
        return "Uncertain difference in \(outcome) \(comparison)"
    }

    private func coverageByVariable(_ coverage: NumericAnalysisCoverage) -> some View {
        let variables = result.inputs + (result.output.map { [$0] } ?? [])
        return ForEach(coverage.variables) { entry in
            if let variable = variables.first(where: { $0.id == entry.id }) {
                VStack(alignment: .leading) {
                    Text(variableLabel(variable)).font(.headline)
                    if entry.id != result.output?.id {
                        Text("Available for \(entry.daysMatchingOutput) of \(coverage.outputDays) Output days")
                    }
                    Text("Distinct values on aligned days: \(entry.distinctAlignedValues)")
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func evidenceRow(_ title: LocalizedStringKey, value: String, grade: AnalysisConfidence) -> some View {
        LabeledContent(title) { Text("\(value) · \(grade.label)") }
            .accessibilityElement(children: .combine)
    }

    private func intervalChart(_ effect: NumericAnalysisEffect, output: AnalysisVariable) -> some View {
        let scale = displayScale(output, effect: effect)
        let unit = effectUnit(output, effect: effect)
        return Chart {
            RuleMark(x: .value("Zero difference", 0))
                .lineStyle(StrokeStyle(dash: [3]))
                .foregroundStyle(.secondary)
            RuleMark(xStart: .value(unit, scale * effect.interval.lowerBound),
                     xEnd: .value(unit, scale * effect.interval.upperBound), y: .value("Estimate", 0))
            PointMark(x: .value(unit, scale * effect.estimate), y: .value("Estimate", 0))
        }
        .chartYAxis(.hidden)
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Estimate and approximate 95% interval")
        .accessibilityValue(Text("\(Text(effectLabel(effect, output: output))). \(Text(intervalLabel(effect, output: output)))"))
    }

    private func chartSection(_ data: NumericAnalysisChart, input: AnalysisVariable, output: AnalysisVariable) -> some View {
        let inputLabel = axisLabel(input)
        let outputLabel = axisLabel(output)
        let inputLevels = chartLevels(input)
        let outputLevels = chartLevels(output)
        let inputTicks = Array(Set(data.observed.map(\.input))).sorted()
        let outputTicks = Array(Set(data.observed.map(\.output))).sorted()
        func inputValue(_ value: Double) -> String {
            input.isClockTime ? clockLabel(minutes: value * 60) : chartValue(value, levels: inputLevels)
        }
        func outputValue(_ value: Double) -> String {
            output.isClockTime ? clockLabel(minutes: value) : chartValue(value, levels: outputLevels)
        }
        return Section(data.fitted.isEmpty ? "Observed ratings" : "Observed and fitted") {
            let chart = Chart {
                ForEach(data.observed) { point in
                    PointMark(x: .value(inputLabel, point.input), y: .value(outputLabel, point.output))
                        .foregroundStyle(by: .value("Series", "Observed days"))
                        .accessibilityLabel("Observed day")
                        .accessibilityValue("\(inputLabel), \(inputValue(point.input)). \(outputLabel), \(outputValue(point.output)).")
                }
                ForEach(data.fitted) { point in
                    LineMark(x: .value(inputLabel, point.input), y: .value(outputLabel, point.output))
                        .foregroundStyle(by: .value("Series", "Fitted association"))
                        .accessibilityLabel("Fitted estimate")
                        .accessibilityValue("\(inputLabel), \(inputValue(point.input)). \(outputLabel), \(outputValue(point.output)).")
                }
            }
            .chartXAxis {
                if input.isClockTime {
                    AxisMarks(values: .automatic(desiredCount: 4)) { tick in
                        AxisGridLine()
                        AxisTick()
                        if let value = tick.as(Double.self) { AxisValueLabel(inputValue(value)) }
                    }
                } else if let inputLevels {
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
                if output.isClockTime {
                    AxisMarks(values: .automatic(desiredCount: 4)) { tick in
                        AxisGridLine()
                        AxisTick()
                        if let value = tick.as(Double.self) { AxisValueLabel(outputValue(value)) }
                    }
                } else if let outputLevels {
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
            } else if let effect = result.effects.first {
                chart
                    .accessibilityLabel("Observed days and fitted association for \(inputLabel) and \(outputLabel)")
                    .accessibilityValue(Text("\(Text(effectLabel(effect, output: output))). \(Text(intervalLabel(effect, output: output)))"))
                    .accessibilityIdentifier("analysis-chart")
                Text(intervalLabel(effect, output: output))
                    .font(.footnote)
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

    private func clockLabel(minutes: Double) -> String {
        Date(timeIntervalSinceReferenceDate: minutes.rounded() * 60)
            .formatted(Date.FormatStyle(time: .shortened, locale: locale, timeZone: .gmt))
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
            if issue == .ambiguousClockRange {
                return "The aligned times for \(variableLabel(variable)) span half a day or more. An earlier-to-later comparison is ambiguous."
            }
            if issue == .sparseClock {
                return "Too few aligned days differ from the most frequent time for \(variableLabel(variable))."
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
        case .unsupportedVariables: "Choose quantities, counts, yes/no variables, ratings, Daily Log categories, or times of day for this analysis."
        case .healthReadFailed: "Couldn’t read the selected Apple Health measurements."
        case .insufficientObservations: "There aren’t enough aligned observations to estimate an association."
        case .inadequateVariation: "At least one selected variable doesn’t vary enough across the aligned dates."
        case .sparseYesNo: "There are too few Yes or No days to estimate an association."
        case .binaryUncertaintyUnavailable: "These Inputs leave too little variation to estimate uncertainty for the yes/no Output."
        case .sparseCounts: "At least one count is too sparse to estimate an association."
        case .sparseRating: "At least one rating varies too little to estimate an association."
        case .ratingUncertaintyUnavailable: "These aligned days leave too little variation to estimate rating uncertainty."
        case .ratingContrastOutOfRange: "The fitted rating comparison falls outside the possible range. Try a different selection."
        case .ambiguousClockRange: "Clock times must fit within a span shorter than 12 hours."
        case .sparseClock: "At least one time of day varies too little across aligned dates."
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
