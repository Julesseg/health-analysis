import Foundation

public enum DiscoveryProgress: Equatable, Sendable {
    case probing(Int, Int), screening(Int, Int), validating(Int, Int)
}

public struct DiscoverySuggestion: Identifiable, Sendable {
    public let configuration: AnalysisConfiguration
    public let run: AnalysisRun
    public var id: AnalysisConfiguration { configuration }
}

public struct DiscoveryReport: Sendable {
    public fileprivate(set) var suggestions: [DiscoverySuggestion] = []
    public internal(set) var unavailableCategories = 0
    public fileprivate(set) var readingCategory: String?
    public internal(set) var screenedPairs = 0
    public fileprivate(set) var validatedPairs = 0
}

struct DiscoveryCandidate: Sendable {
    static let minimumStrength = 0.35

    let input: AnalysisVariable
    let output: AnalysisVariable
    let timing: AnalysisTiming
    let effect: NumericAnalysisEffect
    let score: Double

    var configuration: AnalysisConfiguration { .init(inputs: [input.id], output: output.id, timing: timing) }
}

extension NumericAnalysisWorker {
    private func discoveryTimings(_ input: AnalysisVariable, _ output: AnalysisVariable) -> [AnalysisTiming] {
        // A same-day pair uses the same daily summaries in either direction.
        if case .health(let a) = input.id, case .health(let b) = output.id, a < b { return [.ordered, .sameDay] }
        return [.ordered]
    }

    func shortlist(variables: [AnalysisVariable], log: DailyLog?, days: [LogDay], health: [PreparedHealthVariable],
                   timeZone: TimeZone, progress: @MainActor @Sendable (DiscoveryProgress) -> Void) async -> ([DiscoveryCandidate], Int) {
        func sample<T>(_ history: [LogDay: T]) -> [LogDay: T] {
            Dictionary(uniqueKeysWithValues: days.compactMap { day in history[day].map { (day, $0) } })
        }
        var recent = log
        recent?.entries = sample(log?.entries ?? [:])
        recent?.confirmedDays = sample(log?.confirmedDays ?? [:])
        recent?.typed?.entries = sample(log?.typed?.entries ?? [:])
        recent?.typed?.confirmedDefaults = sample(log?.typed?.confirmedDefaults ?? [:])
        let logs = summarizeLog(recent, ids: Set(variables.compactMap(\.id.logID)))
        let measured = Dictionary(uniqueKeysWithValues: health.map { ($0.id, $0) })
        let minimumDays = NumericRegression.minimumObservations(inputCount: 1, categories: [])
        let eligible = variables.compactMap { variable -> (AnalysisVariable, Series)? in
            let series: Series?
            if let id = variable.id.logID {
                series = logs[id]
            } else if let item = measured[variable.id], item.status == .available {
                series = preparedHealthSeries(item, timeZone: timeZone)
            } else { return nil }
            guard let series, series.asOutput.count >= minimumDays, let first = series.asOutput.values.first,
                  series.asOutput.values.contains(where: { $0.value != first.value }) else { return nil }
            return (variable, series)
        }
        let n = eligible.count
        let pairs = n * (n - 1)
        let budget = min(128, pairs)
        var comparisons: [(AnalysisVariable, AnalysisVariable, AnalysisTiming)] = []
        for i in 0..<budget {
            if Task.isCancelled { return ([], 0) }
            let pair = i * pairs / budget
            let inputIndex = pair / (n - 1)
            let outputOffset = pair % (n - 1)
            let (input, inputSeries) = eligible[inputIndex]
            let (output, outputSeries) = eligible[outputOffset >= inputIndex ? outputOffset + 1 : outputOffset]
            // Clock/Health pairs need the original event zones and cutoffs for exact alignment.
            let needsEventZones = (input.isClockTime && measured[output.id] != nil)
                || (output.isClockTime && measured[input.id] != nil)
            for timing in discoveryTimings(input, output) {
                if !needsEventZones {
                    let bothClocks = input.isClockTime && output.isClockTime
                    let overlap = outputSeries.asOutput.lazy.filter { day, value in
                        if timing == .sameDay { return inputSeries.asOutput[day] != nil }
                        return inputSeries.asInput[bothClocks ? day : value.behaviorDay] != nil
                    }
                    guard overlap.prefix(minimumDays).count == minimumDays else { continue }
                }
                comparisons.append((input, output, timing))
            }
        }
        let count = min(128, comparisons.count)
        let pairsToFit = (0..<count).map { comparisons[$0 * comparisons.count / count] }
        await progress(.screening(0, pairsToFit.count))
        var candidates: [DiscoveryCandidate] = []
        for (i, pair) in pairsToFit.enumerated() {
            if Task.isCancelled { return ([], i) }
            let (input, output, timing) = pair
            let selectedHealth = [measured[input.id], measured[output.id]].compactMap { $0 }
            let result = run(inputs: [input], output: output, log: nil, health: selectedHealth,
                             timeZone: timeZone, timing: timing, preparedLog: logs)
            if let effect = result.effects.max(by: { abs($0.standardizedEstimate) < abs($1.standardizedEstimate) }) {
                let score = abs(effect.standardizedEstimate)
                candidates.append(.init(input: input, output: output, timing: timing, effect: effect, score: score))
            }
            await progress(.screening(i + 1, pairsToFit.count))
        }
        return (Array(candidates.sorted { $0.score > $1.score }.prefix(8)), pairsToFit.count)
    }

    func validate(_ candidates: [DiscoveryCandidate], variables: [AnalysisVariable], log: DailyLog?,
                  health: [PreparedHealthVariable], timeZone: TimeZone, report: DiscoveryReport,
                  progress: @MainActor @Sendable (DiscoveryProgress) -> Void) async -> DiscoveryReport {
        let selections = Set(candidates.flatMap { $0.configuration.variables })
        let logs = summarizeLog(log, ids: Set(selections.compactMap(\.logID)))
        let measured = Dictionary(uniqueKeysWithValues: health.map { ($0.id, $0) })
        let multiplier = discoveryMultiplier(variables)
        var ranked: [(DiscoverySuggestion, Double)] = []
        var report = report
        for candidate in candidates {
            if Task.isCancelled { return report }
            let configuration = candidate.configuration
            let selectedHealth = [measured[candidate.input.id], measured[candidate.output.id]].compactMap { $0 }
            let result = run(inputs: [candidate.input], output: candidate.output, log: nil, health: selectedHealth,
                             timeZone: timeZone, timing: candidate.timing, preparedLog: logs)
            report.validatedPairs += 1
            await progress(.validating(report.validatedPairs, candidates.count))
            guard result.confidence == .high || result.confidence == .moderate,
                  let effect = result.effects.first(where: { $0.id == candidate.effect.id }),
                  effect.categoryComparison?.reference.id == candidate.effect.categoryComparison?.reference.id,
                  effect.ratingComparison == candidate.effect.ratingComparison,
                  effect.estimate.sign == candidate.effect.estimate.sign else { continue }
            let strength = discoveryStrength(effect, multiplier: multiplier)
            guard strength >= DiscoveryCandidate.minimumStrength else { continue }
            ranked.append((suggestion(configuration, result: result, log: log), strength))
        }
        report.suggestions = ranked.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
        return report
    }

    private func discoveryMultiplier(_ variables: [AnalysisVariable]) -> Double {
        let inputs = variables.map { variable in
            let levels = Double(variable.categoryOptions?.count ?? variable.ratingLevels?.count ?? 0)
            return max(1, levels * (levels - 1) / 2)
        }
        let outputs = variables.map { Double(max(1, $0.categoryOptions?.count ?? 0)) }
        let contrasts = inputs.reduce(0, +) * outputs.reduce(0, +) - zip(inputs, outputs).reduce(0) { $0 + $1.0 * $1.1 }
        let healthCount = Double(variables.filter { $0.id.logID == nil }.count)
        let sameDayPairs = healthCount * (healthCount - 1) / 2
        return sqrt(2 * Foundation.log(2 * max(1, contrasts + sameDayPairs) / 0.05)) / 1.96
    }

    private func discoveryStrength(_ effect: NumericAnalysisEffect, multiplier: Double) -> Double {
        let estimate = effect.standardizedEstimate
        let interval = effect.standardizedInterval
        let width = max(estimate - interval.lowerBound, interval.upperBound - estimate)
        return abs(estimate) - multiplier * width
    }

    private func suggestion(_ configuration: AnalysisConfiguration, result: NumericAnalysisResult, log: DailyLog?) -> DiscoverySuggestion {
        var revisions: [UUID: UUID] = [:]
        for case .log(let id) in configuration.variables { revisions[id] = log?.analysisRevisions?[id] }
        let run = AnalysisRun(result: result, completedAt: .now, logRevisions: revisions)
        return DiscoverySuggestion(configuration: configuration, run: run)
    }

    func discoverFullHistory(logVariables: [AnalysisVariable], log: DailyLog?, healthImport: HealthImport?, timeZone: TimeZone,
                             now: Date, keeping suggestions: [DiscoverySuggestion],
                             update: @MainActor @Sendable (DiscoveryReport) -> Void) async -> DiscoveryReport {
        let imported = (healthImport?.catalog ?? []).filter { $0.analysisVariable.supportsAnalysis }
        let multiplier = discoveryMultiplier(logVariables + imported.map(\.analysisVariable))
        let logs = summarizeLog(log, ids: Set(logVariables.compactMap(\.id.logID)))
        var seen: [AnalysisVariable] = []
        var series: [AnalysisVariable.ID: Series] = [:]
        var reports: [AnalysisVariable.ID: AnalysisHealthReport] = [:]
        var report = DiscoveryReport(suggestions: suggestions)
        let existingPairs = Set(suggestions.map { $0.configuration.variables })
        let limit = suggestions.count + 2
        await update(report)

        func compare(_ variable: AnalysisVariable, daily: Series, health: PreparedHealthVariable?, on worker: isolated NumericAnalysisWorker) async {
            series[variable.id] = daily
            for other in seen where !existingPairs.contains([variable.id, other.id]) {
                directions: for (input, output) in [(other, variable), (variable, other)] {
                    for timing in worker.discoveryTimings(input, output) {
                        guard !Task.isCancelled, report.suggestions.count < limit else { return }
                        let result: NumericAnalysisResult
                        if let health, other.isClockTime {
                            result = worker.run(inputs: [input], output: output, log: nil, health: [health], timeZone: timeZone, timing: timing, preparedLog: logs)
                        } else {
                            let selected = [input, output].compactMap { reports[$0.id] }
                            result = worker.fit(inputs: [input], output: output, series: series, healthReports: selected, timeZone: timeZone, timing: timing)
                        }
                        guard !Task.isCancelled else { return }
                        report.validatedPairs += 1
                        let qualifies = (result.confidence == .high || result.confidence == .moderate) && result.effects.contains {
                            worker.discoveryStrength($0, multiplier: multiplier) >= DiscoveryCandidate.minimumStrength
                        }
                        if qualifies {
                            report.suggestions.append(worker.suggestion(.init(inputs: [input.id], output: output.id, timing: timing), result: result, log: log))
                        }
                        await update(report)
                        if qualifies { break directions }
                    }
                }
            }
            seen.append(variable)
        }

        for variable in logVariables {
            guard !Task.isCancelled, report.suggestions.count < limit else { return report }
            if let id = variable.id.logID, let daily = logs[id] {
                await compare(variable, daily: daily, health: nil, on: self)
            }
        }
        guard let healthImport else { return report }
        let categories = Dictionary(grouping: imported, by: \.sampleType)
        for category in categories.keys.sorted() {
            guard !Task.isCancelled, report.suggestions.count < limit else { return report }
            do {
                let categoryFields = categories[category] ?? []
                report.readingCategory = categoryFields.first?.categoryName
                await update(report)
                guard !Task.isCancelled else { return report }
                let fields = try await healthImport.fullDiscoveryHistory(for: category, fields: categoryFields, now: now)
                report.readingCategory = nil
                for field in fields {
                    guard !Task.isCancelled, report.suggestions.count < limit else { return report }
                    let daily = preparedHealthSeries(field, timeZone: timeZone)
                    reports[field.id] = AnalysisHealthReport(field)
                    await compare(field.variable.analysisVariable, daily: daily, health: field, on: self)
                }
            } catch {
                guard !Task.isCancelled else { return report }
                report.readingCategory = nil
                report.unavailableCategories += 1
                await update(report)
            }
        }
        return report
    }
}
