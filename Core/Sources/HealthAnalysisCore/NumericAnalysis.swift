import Foundation

public enum NumericAnalysisPhase: Sendable {
    case reading, calculating
}

public enum AnalysisConfidence: String, Codable, Sendable {
    case insufficient, low, moderate, high
}

public struct NumericAnalysisCoverage: Codable, Sendable {
    public struct Variable: Identifiable, Codable, Sendable {
        public let id: AnalysisVariable.ID
        public let daysMatchingOutput: Int
        public let distinctAlignedValues: Int
    }

    public let variables: [Variable]
    public let firstDay: LogDay?
    public let lastDay: LogDay?
    public let observations: Int
    public let outputDays: Int
    public let gapDays: Int
    public let daysWithConfirmedDefaults: Int
}

public struct NumericAnalysisEffect: Identifiable, Codable, Sendable {
    public struct ID: Hashable, Sendable {
        let input: AnalysisVariable.ID
        let inputCategory: UUID?
        let outputCategory: UUID?
    }

    public let input: AnalysisVariable
    public let estimate: Double
    public let interval: ClosedRange<Double>
    public let ratingComparison: ClosedRange<Int>?
    public let categoryComparison: AnalysisCategoryComparison?
    public let outputCategory: LogOption?
    public var id: ID { ID(input: input.id, inputCategory: categoryComparison?.group.id, outputCategory: outputCategory?.id) }

    let standardizationScale: Double
    public var standardizedEstimate: Double { estimate / standardizationScale }
    public var standardizedInterval: ClosedRange<Double> {
        (interval.lowerBound / standardizationScale)...(interval.upperBound / standardizationScale)
    }

    public func isWellSupportedNearZero(confidence: AnalysisConfidence) -> Bool {
        confidence == .high && standardizedInterval.lowerBound >= -0.25 && standardizedInterval.upperBound <= 0.25
    }
}

public struct NumericAnalysisChart: Codable, Sendable {
    public struct Point: Identifiable, Codable, Sendable {
        public let id: Int
        public let input: Double
        public let output: Double
    }

    public let observed: [Point]
    public let fitted: [Point]
}

public struct AnalysisHealthReport: Identifiable, Codable, Sendable {
    public let id: AnalysisVariable.ID
    public let name: String
    public let measurementCount: Int
    public let status: PreparedHealthHistory.Status

    init(_ prepared: PreparedHealthVariable) {
        id = prepared.id
        name = prepared.variable.name
        measurementCount = prepared.measurements.count
        status = prepared.status
    }
}

public struct NumericAnalysisResult: Codable, Sendable {
    public enum Issue: String, Codable, Sendable {
        case invalidSelection, logUnavailable, unsupportedVariables
        case healthReadFailed, insufficientObservations, inadequateVariation, sparseCounts, sparseYesNo, sparseRating
        case binaryUncertaintyUnavailable, ratingUncertaintyUnavailable, ratingContrastOutOfRange, indistinguishableInputs, cancelled
        case sparseCategory, categoryUncertaintyUnavailable, categoryContrastOutOfRange
    }

    public let inputs: [AnalysisVariable]
    public let output: AnalysisVariable?
    public let coverage: NumericAnalysisCoverage?
    public let effects: [NumericAnalysisEffect]
    public let confidence: AnalysisConfidence
    public let issue: Issue?
    public let limitingVariable: AnalysisVariable?
    public let chart: NumericAnalysisChart?
    public let effectiveDays: Int?
    public let dependenceLag: Int?
    public let export: NumericAnalysisExport?
    public let health: [AnalysisHealthReport]

    public var evidence: NumericAnalysisExport.Evidence? { export?.evidence }
    public var singleTransitionVariable: String? { evidence?.singleTransitionVariable }
    public let categoryGroups: [AnalysisCategoryGroups]
    public var minimumObservations: Int { NumericRegression.minimumObservations(inputCount: inputs.count, categories: categoryGroups) }
    public var minimumVariationDays: Int { NumericRegression.minimumVariationDays }
    public var minimumCountVariationDays: Int { minimumVariationDays }

    init(
        inputs: [AnalysisVariable], output: AnalysisVariable?, coverage: NumericAnalysisCoverage? = nil, effects: [NumericAnalysisEffect] = [],
        confidence: AnalysisConfidence = .insufficient, issue: Issue? = nil, chart: NumericAnalysisChart? = nil,
        effectiveDays: Int? = nil, dependenceLag: Int? = nil, health: [AnalysisHealthReport] = [],
        export: NumericAnalysisExport? = nil, limitingVariable: AnalysisVariable? = nil, categoryGroups: [AnalysisCategoryGroups] = []
    ) {
        self.inputs = inputs
        self.output = output
        self.coverage = coverage
        self.effects = effects
        self.confidence = confidence
        self.issue = issue
        self.limitingVariable = limitingVariable
        self.chart = chart
        self.effectiveDays = effectiveDays
        self.dependenceLag = dependenceLag
        self.export = export
        self.health = health
        self.categoryGroups = categoryGroups
    }
}

actor NumericAnalysisWorker {
    private struct DailyValue {
        let value: Double
        let behaviorDay: LogDay
        var confirmedDefault = false
    }

    private struct Series {
        var asInput: [LogDay: Double] = [:]
        var asOutput: [LogDay: DailyValue] = [:]
    }

    private struct PreparedSeries {
        let revision: UUID
        let timeZone: TimeZone
        let series: Series
    }

    private struct Summary {
        var sum = 0.0
        var count = 0
        var weightedSum = 0.0
        var weight = 0.0
        var earliestStart = Date.distantFuture

        mutating func add(_ value: Double, observation: HealthObservation, method: HealthDailySummary) {
            earliestStart = min(earliestStart, observation.start)
            count += 1
            let duration = observation.end.timeIntervalSince(observation.start)
            switch method {
            case .timeWeightedMean:
                if duration > 0 {
                    weightedSum += value * duration
                    weight += duration
                }
                sum += value
            case .equivalentContinuousLevel:
                let duration = duration > 0 ? duration : 1
                weightedSum += pow(10, value / 10) * duration
                weight += duration
            case .sum, .mean, .events, .categories:
                sum += value
            }
        }

        func value(using method: HealthDailySummary) -> Double {
            switch method {
            case .sum: sum
            case .timeWeightedMean: weight > 0 ? weightedSum / weight : sum / Double(count)
            case .equivalentContinuousLevel: 10 * log10(weightedSum / weight)
            case .mean, .events, .categories: sum / Double(count)
            }
        }
    }

    private var prepared: [AnalysisVariable.ID: PreparedSeries] = [:]

    func run(
        inputs: [AnalysisVariable], output: AnalysisVariable, log: DailyLog?, health: [PreparedHealthVariable], timeZone: TimeZone
    ) -> NumericAnalysisResult {
        guard !Task.isCancelled else { return .init(inputs: inputs, output: output, issue: .cancelled) }
        let healthReports = health.map(AnalysisHealthReport.init)
        guard !health.contains(where: { $0.failure != nil }) else {
            return .init(inputs: inputs, output: output, issue: .healthReadFailed, health: healthReports)
        }
        let variables = inputs + [output]
        let logSeries = summarizeLog(log, ids: Set(variables.compactMap(\.id.logID)))
        var series: [AnalysisVariable.ID: Series] = [:]
        for (id, values) in logSeries { series[.log(id)] = values }
        for item in health where item.status == .available {
            if Task.isCancelled { return .init(inputs: inputs, output: output, issue: .cancelled) }
            if let cached = prepared[item.id], cached.revision == item.revision, cached.timeZone == timeZone {
                series[item.id] = cached.series
            } else {
                let values = summarizeHealth(item, timeZone: timeZone)
                if let revision = item.revision, !Task.isCancelled {
                    prepared[item.id] = PreparedSeries(revision: revision, timeZone: timeZone, series: values)
                }
                series[item.id] = values
            }
        }
        let outputSeries = series[output.id]?.asOutput ?? [:]
        var rows: [NumericAnalysisExport.Row] = []
        var withDefaults = 0
        var matchingDays = Array(repeating: 0, count: inputs.count)
        for day in outputSeries.keys.sorted() {
            if Task.isCancelled { return .init(inputs: inputs, output: output, issue: .cancelled) }
            guard let observed = outputSeries[day] else { continue }
            var row: [Double] = []
            var confirmed = observed.confirmedDefault
            for (index, input) in inputs.enumerated() {
                guard let inputSeries = series[input.id], let value = inputSeries.asInput[observed.behaviorDay] else { continue }
                matchingDays[index] += 1
                row.append(value)
                if inputSeries.asOutput[observed.behaviorDay]?.confirmedDefault == true { confirmed = true }
            }
            guard row.count == inputs.count else { continue }
            rows.append(.init(inputDay: observed.behaviorDay, outputDay: day, inputs: row,
                              output: observed.value, usesConfirmedDefault: confirmed))
            if confirmed { withDefaults += 1 }
        }
        let count = rows.count
        let calendarDays = rows.map { $0.outputDay.calendarIndex }
        let span = (calendarDays.last ?? 0) - (calendarDays.first ?? 0) + (count > 0 ? 1 : 0)
        let outputValues = rows.map(\.output)
        let variableCoverage = inputs.enumerated().map { index, input in
            NumericAnalysisCoverage.Variable(id: input.id, daysMatchingOutput: matchingDays[index],
                                             distinctAlignedValues: Set(rows.lazy.map { $0.inputs[index] }).count)
        }
        let coverage = NumericAnalysisCoverage(
            variables: variableCoverage + [.init(id: output.id, daysMatchingOutput: outputSeries.count,
                                                  distinctAlignedValues: Set(outputValues).count)],
            firstDay: rows.first?.outputDay, lastDay: rows.last?.outputDay, observations: count, outputDays: outputSeries.count,
            gapDays: span - count, daysWithConfirmedDefaults: withDefaults
        )
        var categoryGroups = inputs.enumerated().compactMap { index, variable in
            variable.categoryOptions.map {
                AnalysisCategoryGroups(variable: variable, options: $0, values: rows.map { $0.inputs[index] }, isInput: true)
            }
        }
        if let options = output.categoryOptions {
            categoryGroups.append(.init(variable: output, options: options, values: outputValues, isInput: false))
        }
        func export(confidence: AnalysisConfidence, issue: NumericAnalysisResult.Issue? = nil,
                    evidence: NumericAnalysisExport.Evidence? = nil, fit: NumericRegression.Fit? = nil) -> NumericAnalysisExport {
            .init(timeZone: timeZone.identifier, inputs: inputs.map(NumericAnalysisExport.Variable.init),
                  output: .init(output), rows: rows, coverage: coverage, confidence: confidence, issue: issue,
                  evidence: evidence, estimatesInInputOrder: fit?.effects.map {
                      .init(slope: $0.estimate, lower95: $0.interval.lowerBound, upper95: $0.interval.upperBound,
                            ratingComparison: $0.ratingComparison, categoryComparison: $0.categoryComparison,
                            outputCategory: $0.outputCategory, inputIndex: categoryGroups.isEmpty ? nil : $0.inputIndex)
                  } ?? [], chart: fit?.chart)
        }
        switch NumericRegression.fit(rows: rows.map(\.inputs), output: outputValues, days: calendarDays,
                                     inputs: inputs, outputVariable: output, categoryGroups: categoryGroups) {
        case .unavailable(let issue, let limitingColumn):
            return .init(inputs: inputs, output: output, coverage: coverage, issue: issue, health: healthReports,
                         export: export(confidence: .insufficient, issue: issue),
                         limitingVariable: limitingColumn.map { variables[$0] }, categoryGroups: categoryGroups)
        case .estimated(let fit):
            let overlap = Double(count) / Double(max(span, outputSeries.count))
            let defaultShare = Double(withDefaults) / Double(count)
            let effects = fit.effects.map { effect in
                NumericAnalysisEffect(input: inputs[effect.inputIndex], estimate: effect.estimate, interval: effect.interval,
                                      ratingComparison: effect.ratingComparison, categoryComparison: effect.categoryComparison,
                                      outputCategory: effect.outputCategory, standardizationScale: effect.standardizationScale)
            }
            let evidence = NumericAnalysisExport.Evidence(
                singleTransitionVariable: fit.singleTransitionVariable, effectiveDays: fit.effectiveDays, maximumLagDays: fit.dependenceLag, coverageFraction: overlap,
                confirmedDefaultFraction: defaultShare, maximumStandardizedIntervalHalfWidth: fit.relativeHalfWidth
            )
            let confidence = evidence.confidence
            return .init(inputs: inputs, output: output, coverage: coverage, effects: effects, confidence: confidence,
                         chart: fit.chart, effectiveDays: fit.effectiveDays, dependenceLag: fit.dependenceLag, health: healthReports,
                         export: export(confidence: confidence, evidence: evidence, fit: fit), categoryGroups: categoryGroups)
        }
    }

    private func summarizeLog(_ log: DailyLog?, ids: Set<UUID>) -> [UUID: Series] {
        guard let log, !ids.isEmpty else { return [:] }
        var result: [UUID: Series] = [:]
        let quantities = Dictionary(uniqueKeysWithValues: log.quantities.filter { ids.contains($0.id) }.map { ($0.id, $0) })
        let typedVariables = Dictionary(uniqueKeysWithValues: (log.typed?.variables ?? []).filter { ids.contains($0.id) }.map { ($0.id, $0) })
        let optionPositions = typedVariables.compactMapValues { variable -> [UUID: Int]? in
            let options = variable.kind.options
            guard !options.isEmpty else { return nil }
            return Dictionary(options.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        }
        func add(day: LogDay, id: UUID, value: Double, confirmed: Bool) {
            guard value.isFinite else { return }
            if confirmed, result[id]?.asOutput[day] != nil { return }
            result[id, default: Series()].asInput[day] = value
            result[id, default: Series()].asOutput[day] = DailyValue(value: value, behaviorDay: day, confirmedDefault: confirmed)
        }
        for (entries, confirmed) in [(log.entries, false), (log.confirmedDays ?? [:], true)] {
            for (day, values) in entries {
                if Task.isCancelled { return [:] }
                for (id, value) in values where quantities[id]?.tracks(day) == true {
                    add(day: day, id: id, value: NSDecimalNumber(decimal: value).doubleValue, confirmed: confirmed)
                }
            }
        }
        for (entries, confirmed) in [(log.typed?.entries ?? [:], false), (log.typed?.confirmedDefaults ?? [:], true)] {
            for (day, values) in entries {
                if Task.isCancelled { return [:] }
                for (id, value) in values {
                    guard let variable = typedVariables[id], day >= variable.startDay else { continue }
                    switch (variable.kind, value) {
                    case (.yesNo, .yesNo(let yes)):
                        add(day: day, id: id, value: yes ? 1 : 0, confirmed: confirmed)
                    case (.count, .count(let count)):
                        add(day: day, id: id, value: Double(count), confirmed: confirmed)
                    case (.rating, .option(let option)), (.category, .option(let option)):
                        if let position = optionPositions[id]?[option] {
                            add(day: day, id: id, value: Double(position), confirmed: confirmed)
                        }
                    default: continue
                    }
                }
            }
        }
        return result
    }

    private func summarizeHealth(_ item: PreparedHealthVariable, timeZone: TimeZone) -> Series {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var inputBuckets: [LogDay: Summary] = [:]
        var outputBuckets: [LogDay: Summary] = [:]
        let method = item.variable.dailySummary
        var lastDayStart: Date?
        var nextDayStart: Date?
        var lastDay: LogDay?
        var previousDay: LogDay?
        for observation in item.measurements {
            if Task.isCancelled { return Series() }
            guard case .quantity(let value, let unit) = observation.value, unit == item.variable.unit,
                  value.isFinite, observation.end >= observation.start else { continue }
            if lastDayStart.map({ observation.end < $0 }) != false || nextDayStart.map({ observation.end >= $0 }) != false {
                let start = calendar.startOfDay(for: observation.end)
                lastDayStart = start
                nextDayStart = calendar.date(byAdding: .day, value: 1, to: start)
                lastDay = LogDay(start, timeZone: timeZone)
                previousDay = calendar.date(byAdding: .day, value: -1, to: start).map { LogDay($0, timeZone: timeZone) }
            }
            guard let outputDay = lastDay else { continue }
            let inputDay = observation.start < observation.end && observation.end == lastDayStart ? previousDay ?? outputDay : outputDay
            inputBuckets[inputDay, default: Summary()].add(value, observation: observation, method: method)
            outputBuckets[outputDay, default: Summary()].add(value, observation: observation, method: method)
        }
        var result = Series()
        for (day, summary) in inputBuckets {
            let value = summary.value(using: method)
            if value.isFinite { result.asInput[day] = value }
        }
        for (day, summary) in outputBuckets {
            let value = summary.value(using: method)
            let anchor = calendar.startOfDay(for: summary.earliestStart)
            if value.isFinite, let previous = calendar.date(byAdding: .day, value: -1, to: anchor) {
                result.asOutput[day] = DailyValue(value: value, behaviorDay: LogDay(previous, timeZone: timeZone))
            }
        }
        return result
    }
}

private extension LogDay {
    var calendarIndex: Int {
        let seconds = date(in: TimeZone(secondsFromGMT: 0)!).timeIntervalSince1970
        return Int(floor(seconds / 86_400))
    }
}
