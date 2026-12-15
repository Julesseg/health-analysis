import Foundation

enum NumericRegression {
    struct Effect {
        let inputIndex: Int
        let estimate: Double
        let interval: ClosedRange<Double>
        let standardizationScale: Double
        let ratingComparison: ClosedRange<Int>?
        let categoryComparison: AnalysisCategoryComparison?
        let outputCategory: LogOption?
    }

    struct Fit {
        let effects: [Effect]
        let singleTransitionVariable: String?
        let effectiveDays: Int
        let dependenceLag: Int
        let relativeHalfWidth: Double
        let chart: NumericAnalysisChart?
    }

    enum Result {
        case unavailable(NumericAnalysisResult.Issue, limitingColumn: Int? = nil)
        case estimated(Fit)
    }

    static func minimumObservations(inputCount: Int, categories: [AnalysisCategoryGroups]) -> Int {
        let extraColumns = categories.filter { $0.referenceIndex != nil }.reduce(0) { $0 + $1.observed.count - 2 }
        return max(30, 8 * (inputCount + extraColumns + 1))
    }
    static let minimumVariationDays = 8

    private struct Predictor {
        let inputIndex: Int
        let values: [Double]
        var comparison: AnalysisCategoryComparison? = nil
        var referenceRows: [Bool]? = nil
    }

    static func fit(
        rows: [[Double]], output: [Double], days: [Int], inputs: [AnalysisVariable], outputVariable: AnalysisVariable,
        categoryGroups: [AnalysisCategoryGroups]
    ) -> Result {
        guard !Task.isCancelled else { return .unavailable(.cancelled) }
        guard rows.count >= minimumObservations(inputCount: inputs.count, categories: categoryGroups) else {
            return .unavailable(.insufficientObservations)
        }
        var rows = rows
        var output = output
        for (index, variable) in inputs.enumerated() where variable.isClockTime {
            guard let minutes = unwrappedClockMinutes(rows.map { $0[index] }) else {
                return .unavailable(.ambiguousClockRange, limitingColumn: index)
            }
            for row in rows.indices { rows[row][index] = minutes[row] / 60 }
        }
        if outputVariable.isClockTime {
            guard let minutes = unwrappedClockMinutes(output) else {
                return .unavailable(.ambiguousClockRange, limitingColumn: inputs.count)
            }
            output = minutes
        }
        let variables = inputs + [outputVariable]
        let categories = Dictionary(uniqueKeysWithValues: categoryGroups.map { ($0.id, $0) })
        for (index, variable) in variables.enumerated() {
            guard let groups = categories[variable.id] else { continue }
            if groups.observed.count < 2 { return .unavailable(.inadequateVariation, limitingColumn: index) }
            if groups.hasSparseGroup { return .unavailable(.sparseCategory, limitingColumn: index) }
        }
        let predictors: [Predictor] = inputs.enumerated().flatMap { index, variable in
            let values = rows.map { $0[index] }
            guard let groups = categories[variable.id], let reference = groups.referenceIndex else {
                return [Predictor(inputIndex: index, values: values)]
            }
            let referenceRows = values.map { $0 == Double(reference) }
            return groups.observed.filter { $0 != reference }.map { group in
                Predictor(inputIndex: index, values: values.map { $0 == Double(group) ? 1 : 0 },
                          comparison: .init(group: groups.groups[group].option, reference: groups.groups[reference].option),
                          referenceRows: referenceRows)
            }
        }
        guard let groups = categories[outputVariable.id] else {
            return fitOutcome(predictors: predictors, output: output, days: days, rows: rows,
                              inputs: inputs, outputVariable: outputVariable, outputCategory: nil)
        }
        var effects: [Effect] = []
        var singleTransition: String?
        var effectiveDays = rows.count
        var dependenceLag = 0
        var relativeHalfWidth = 0.0
        for group in groups.observed {
            let response = output.map { $0 == Double(group) ? 1.0 : 0 }
            let result = fitOutcome(predictors: predictors, output: response, days: days, rows: rows,
                                    inputs: inputs, outputVariable: outputVariable, outputCategory: groups.groups[group].option)
            guard case .estimated(let fit) = result else { return result }
            effects.append(contentsOf: fit.effects)
            singleTransition = singleTransition ?? fit.singleTransitionVariable
            effectiveDays = min(effectiveDays, fit.effectiveDays)
            dependenceLag = max(dependenceLag, fit.dependenceLag)
            relativeHalfWidth = max(relativeHalfWidth, fit.relativeHalfWidth)
        }
        return .estimated(Fit(effects: effects.sorted { $0.inputIndex < $1.inputIndex }, singleTransitionVariable: singleTransition,
                              effectiveDays: effectiveDays, dependenceLag: dependenceLag, relativeHalfWidth: relativeHalfWidth, chart: nil))
    }

    private static func unwrappedClockMinutes(_ values: [Double]) -> [Double]? {
        let anchor = values[0]
        let minutes = values.map { value in
            if value - anchor >= 720 { return value - 1_440 }
            if value - anchor <= -720 { return value + 1_440 }
            return value
        }
        guard let first = minutes.min(), let last = minutes.max(), last - first < 720 else { return nil }
        return minutes
    }

    private static func fitOutcome(
        predictors: [Predictor], output: [Double], days: [Int], rows: [[Double]], inputs: [AnalysisVariable],
        outputVariable: AnalysisVariable, outputCategory: LogOption?
    ) -> Result {
        let inputCount = predictors.count
        let n = rows.count
        guard !Task.isCancelled else { return .unavailable(.cancelled) }
        let probabilityOutput = outputVariable.isYesNo || outputCategory != nil
        let hasCategory = outputCategory != nil || predictors.contains { $0.comparison != nil }
        let outputRanks = outputVariable.ratingLevels.map { _ in RatingRanks(output) }
        guard let response = Centered(outputRanks?.values ?? output) else {
            return .unavailable(.inadequateVariation, limitingColumn: inputs.count)
        }
        if let issue = sparseIssue(for: outputVariable, values: output) {
            return .unavailable(issue, limitingColumn: inputs.count)
        }
        var singleTransition = singleTransitionName(outputVariable, values: output)
        var terms: [Centered] = []
        var inputRanks: [RatingRanks?] = []
        for predictor in predictors {
            let variable = inputs[predictor.inputIndex]
            let values = predictor.values
            let ranks = variable.ratingLevels.map { _ in RatingRanks(values) }
            guard let term = Centered(ranks?.values ?? values) else {
                return .unavailable(.inadequateVariation, limitingColumn: predictor.inputIndex)
            }
            if let issue = sparseIssue(for: variable, values: values) {
                return .unavailable(issue, limitingColumn: predictor.inputIndex)
            }
            if singleTransition == nil {
                if let referenceRows = predictor.referenceRows, changesOnlyOnce(values.indices.compactMap({
                    values[$0] == 1 || referenceRows[$0] ? referenceRows[$0] : nil
                })) {
                    singleTransition = variable.name
                } else {
                    singleTransition = singleTransitionName(variable, values: values)
                }
            }
            terms.append(term)
            inputRanks.append(ranks)
        }
        guard let design = OrthogonalDesign(columns: terms.map(\.normalized)) else {
            return .unavailable(Task.isCancelled ? .cancelled : .indistinguishableInputs)
        }
        let projections = design.basis.map { dot($0, response.normalized) }
        let betas = design.inverse.map { dot($0, projections) }
        let hasRating = outputRanks != nil || inputRanks.contains { $0 != nil }
        var residuals = response.normalized
        for (basis, coefficient) in zip(design.basis, projections) {
            for row in residuals.indices { residuals[row] -= basis[row] * coefficient }
        }
        let roundoffBound = 4 * Double(n) * Double.ulpOfOne
        if dot(residuals, residuals) <= roundoffBound * roundoffBound {
            residuals = Array(repeating: 0, count: n)
        }
        let lag = max(14, Int(4 * pow(Double(n) / 100, 2.0 / 9)))
        let maxLag = lag * 2
        let correction = Double(n) / Double(n - inputCount - 1)
        var effects: [Effect] = []
        var effectiveDays = n
        var relativeHalfWidth = 0.0
        for (index, inverseRow) in design.inverse.enumerated() {
            guard !Task.isCancelled else { return .unavailable(.cancelled) }
            let predictor = predictors[index]
            let input = inputs[predictor.inputIndex]
            let inflation = dot(inverseRow, inverseRow)
            guard inflation <= 1_000 else { return .unavailable(.indistinguishableInputs) }
            let beta = betas[index]
            var coefficientWeights = Array(repeating: 0.0, count: n)
            for column in index..<inputCount {
                let coefficient = inverseRow[column]
                for row in coefficientWeights.indices { coefficientWeights[row] += coefficient * design.basis[column][row] }
            }
            var scores = coefficientWeights.indices.map { coefficientWeights[$0] * residuals[$0] }
            // Empirical ranks change when a day's weight changes, even with zero fit residuals.
            if let outputRanks {
                outputRanks.addMidrankScores(to: &scores, contributions: coefficientWeights.map { $0 / response.length })
            }
            for term in inputRanks.indices {
                guard let ranks = inputRanks[term] else { continue }
                let inverseGram = dot(inverseRow, design.inverse[term])
                ranks.addMidrankScores(to: &scores, contributions: coefficientWeights.indices.map {
                    (inverseGram * residuals[$0] - coefficientWeights[$0] * betas[term]) / terms[term].length
                })
            }
            let contrast = inputRanks[index]
            if let contrast {
                contrast.addContrastScores(to: &scores, beta: beta)
            }
            let diagonal = dot(scores, scores)
            var variance = diagonal
            var longVariance = diagonal
            for recent in scores.indices {
                var old = recent - 1
                while old >= 0 {
                    let distance = days[recent] - days[old]
                    if distance > maxLag { break }
                    let covariance = 2 * scores[recent] * scores[old]
                    if distance <= lag { variance += covariance * (1 - Double(distance) / Double(lag + 1)) }
                    longVariance += covariance * (1 - Double(distance) / Double(maxLag + 1))
                    old -= 1
                }
            }
            let robustVariance = max(diagonal, variance, longVariance)
            if robustVariance > 0, diagonal > 0 {
                effectiveDays = min(effectiveDays, max(1, Int(floor(Double(n) * (diagonal / robustVariance)))))
            }
            let halfWidth = 1.96 * sqrt(robustVariance * correction)
            relativeHalfWidth = max(relativeHalfWidth, halfWidth)
            let scale = response.length / terms[index].length * (contrast?.span ?? 1)
            var estimate = beta * scale
            let uncertainty = halfWidth * scale
            var lower = estimate - uncertainty
            var upper = estimate + uncertainty
            guard estimate.isFinite, lower.isFinite, upper.isFinite else { return .unavailable(.inadequateVariation) }
            let useScore = inputs.count == 1 &&
                (input.isYesNo || predictor.comparison != nil || contrast?.groupCount == 2) &&
                (probabilityOutput || outputRanks?.groupCount == 2)
            if useScore {
                let inputHigh = contrast.map { Double($0.comparison.upperBound) } ?? 1
                let outputHigh = outputRanks.map { Double($0.comparison.upperBound) } ?? 1
                let pairs = predictor.values.indices.compactMap { row -> (Bool, Bool)? in
                    let inGroup = predictor.values[row] == inputHigh
                    if let referenceRows = predictor.referenceRows, !inGroup && !referenceRows[row] { return nil }
                    return (inGroup, output[row] == outputHigh)
                }
                let score = binaryDifferenceInterval(pairs)
                let span = outputRanks?.span ?? 1
                lower = min(lower, score.lowerBound * span)
                upper = max(upper, score.upperBound * span)
            } else if hasCategory, halfWidth <= roundoffBound {
                return .unavailable(.categoryUncertaintyUnavailable)
            } else if hasRating, halfWidth <= roundoffBound {
                return .unavailable(.ratingUncertaintyUnavailable)
            } else if outputVariable.isYesNo, lower == upper {
                return .unavailable(.binaryUncertaintyUnavailable)
            }
            if useScore || ((contrast != nil || predictor.comparison != nil) && (outputRanks != nil || probabilityOutput)) ||
                (input.isYesNo && (outputRanks != nil || outputCategory != nil)) {
                let limit = useScore ? outputRanks?.span ?? 1 : 1
                guard abs(estimate) <= limit + roundoffBound else {
                    return .unavailable(hasCategory ? .categoryContrastOutOfRange : .ratingContrastOutOfRange)
                }
                estimate = min(limit, max(-limit, estimate))
                lower = max(-limit, lower)
                upper = min(limit, upper)
                relativeHalfWidth = max(relativeHalfWidth, max(estimate - lower, upper - estimate) / scale)
            }
            if predictor.comparison != nil {
                let outputDeviation = response.length / sqrt(Double(n))
                relativeHalfWidth = max(relativeHalfWidth, max(estimate - lower, upper - estimate) / outputDeviation)
            }
            let isContrast = predictor.comparison != nil || contrast != nil || input.isYesNo
            let standardizationScale = isContrast ? response.length / sqrt(Double(n)) : scale
            guard standardizationScale.isFinite, standardizationScale > 0 else { return .unavailable(.inadequateVariation) }
            effects.append(Effect(inputIndex: predictor.inputIndex, estimate: estimate, interval: lower...upper,
                                  standardizationScale: standardizationScale,
                                  ratingComparison: contrast?.comparison, categoryComparison: predictor.comparison,
                                  outputCategory: outputCategory))
        }
        var singleInputChart: NumericAnalysisChart?
        if !hasCategory, inputCount == 1, hasRating || (!inputs[0].isYesNo && !outputVariable.isYesNo) {
            singleInputChart = chart(rows: rows, output: output, x: terms[0], y: response,
                                     slope: hasRating ? nil : effects[0].estimate)
        }
        return .estimated(Fit(effects: effects, singleTransitionVariable: singleTransition, effectiveDays: effectiveDays, dependenceLag: maxLag,
                              relativeHalfWidth: relativeHalfWidth, chart: singleInputChart))
    }

    private static func binaryDifferenceInterval(_ pairs: [(Bool, Bool)]) -> ClosedRange<Double> {
        var yesDays = 0.0
        var yesEvents = 0.0
        var noEvents = 0.0
        for (high, event) in pairs {
            if high {
                yesDays += 1
                if event { yesEvents += 1 }
            } else if event {
                noEvents += 1
            }
        }
        let noDays = Double(pairs.count) - yesDays
        func wilson(_ p: Double, days: Double) -> ClosedRange<Double> {
            let z = 1.96
            let correction = z * z / days
            let center = p + correction / 2
            let radius = z * sqrt((p * (1 - p) + correction / 4) / days)
            return ((center - radius) / (1 + correction))...((center + radius) / (1 + correction))
        }
        let yes = yesEvents / yesDays
        let no = noEvents / noDays
        let yesBounds = wilson(yes, days: yesDays)
        let noBounds = wilson(no, days: noDays)
        let lower = yes - no - hypot(yes - yesBounds.lowerBound, noBounds.upperBound - no)
        let upper = yes - no + hypot(yesBounds.upperBound - yes, no - noBounds.lowerBound)
        return lower...upper
    }

    private static func singleTransitionName(_ variable: AnalysisVariable, values: [Double]) -> String? {
        guard variable.isClockTime || variable.isYesNo || variable.ratingLevels != nil || variable.categoryOptions != nil,
              changesOnlyOnce(values) else { return nil }
        return variable.name
    }

    private static func changesOnlyOnce<T: Equatable>(_ values: [T]) -> Bool {
        guard let first = values.first, let change = values.firstIndex(where: { $0 != first }) else { return false }
        return values[change...].allSatisfy { $0 == values[change] }
    }

    private static func sparseIssue(for variable: AnalysisVariable, values: [Double]) -> NumericAnalysisResult.Issue? {
        guard variable.isClockTime || variable.isCount || variable.isYesNo || variable.ratingLevels != nil else { return nil }
        let frequencies = values.reduce(into: [Double: Int]()) { $0[$1, default: 0] += 1 }
        guard values.count - (frequencies.values.max() ?? 0) < minimumVariationDays else { return nil }
        if variable.isClockTime { return .sparseClock }
        if variable.isYesNo { return .sparseYesNo }
        return variable.isCount ? .sparseCounts : .sparseRating
    }

    private struct RatingRanks {
        let values: [Double]
        let groups: [Int]
        let comparison: ClosedRange<Int>
        let span: Double
        let groupCount: Int

        init(_ levels: [Double]) {
            let counts = levels.reduce(into: [Double: Int]()) { $0[$1, default: 0] += 1 }
            let sorted = counts.keys.sorted()
            let positions = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($0.element, $0.offset) })
            groups = levels.map { positions[$0]! }
            var below = 0.0
            let midranks = sorted.map { level in
                let count = Double(counts[level]!)
                let rank = (below + 0.5 * count) / Double(levels.count)
                below += count
                return rank
            }
            values = groups.map { midranks[$0] }
            comparison = Int(sorted[0])...Int(sorted[sorted.count - 1])
            span = midranks[midranks.count - 1] - midranks[0]
            groupCount = sorted.count
        }

        func addMidrankScores(to scores: inout [Double], contributions: [Double]) {
            var sums = Array(repeating: 0.0, count: groupCount)
            for row in groups.indices { sums[groups[row]] += contributions[row] }
            var above = 0.0
            for group in sums.indices.reversed() {
                let tied = sums[group]
                sums[group] = above + 0.5 * tied
                above += tied
            }
            let n = Double(groups.count)
            let mean = groups.reduce(0.0) { $0 + sums[$1] } / n
            for row in groups.indices { scores[row] += (sums[groups[row]] - mean) / n }
        }

        func addContrastScores(to scores: inout [Double], beta: Double) {
            let scale = beta / (Double(groups.count) * span)
            for row in groups.indices {
                let position = groups[row]
                let spanContribution = position == 0 || position == groupCount - 1 ? 0.5 : 1.0
                scores[row] += scale * (spanContribution - span)
            }
        }
    }

    private struct Centered {
        let mean: Double
        let length: Double
        let normalized: [Double]

        init?(_ values: [Double]) {
            mean = values.reduce(0, +) / Double(values.count)
            let center = mean
            let deviations = values.map { $0 - center }
            length = sqrt(NumericRegression.dot(deviations, deviations))
            guard length.isFinite, length > 0,
                  (values.max() ?? 0) - (values.min() ?? 0) > max(1e-12, abs(mean) * 1e-12) else { return nil }
            let norm = length
            normalized = deviations.map { $0 / norm }
        }
    }

    private struct OrthogonalDesign {
        let basis: [[Double]]
        let inverse: [[Double]]

        init?(columns: [[Double]]) {
            let count = columns.count
            var basis: [[Double]] = []
            var upper = Array(repeating: Array(repeating: 0.0, count: count), count: count)
            for (column, values) in columns.enumerated() {
                if Task.isCancelled { return nil }
                var remainder = values
                for _ in 0..<2 {
                    for prior in basis.indices {
                        let amount = NumericRegression.dot(basis[prior], remainder)
                        upper[prior][column] += amount
                        for row in remainder.indices { remainder[row] -= amount * basis[prior][row] }
                    }
                }
                let length = sqrt(NumericRegression.dot(remainder, remainder))
                guard length >= 1e-8 else { return nil }
                upper[column][column] = length
                basis.append(remainder.map { $0 / length })
            }
            var inverse = Array(repeating: Array(repeating: 0.0, count: count), count: count)
            for row in (0..<count).reversed() {
                inverse[row][row] = 1 / upper[row][row]
                for column in (row + 1)..<count {
                    var value = 0.0
                    for k in (row + 1)...column { value -= upper[row][k] * inverse[k][column] }
                    inverse[row][column] = value / upper[row][row]
                }
            }
            self.basis = basis
            self.inverse = inverse
        }
    }

    private static func dot(_ lhs: [Double], _ rhs: [Double]) -> Double {
        var result = 0.0
        for index in lhs.indices { result += lhs[index] * rhs[index] }
        return result
    }

    private static func chart(
        rows: [[Double]], output: [Double], x: Centered, y: Centered, slope: Double?
    ) -> NumericAnalysisChart? {
        let ordered = rows.indices.sorted { lhs, rhs in
            rows[lhs][0] == rows[rhs][0] ? lhs < rhs : rows[lhs][0] < rows[rhs][0]
        }
        let sampleCount = min(300, ordered.count)
        let observed = (0..<sampleCount).map { sample in
            let index = ordered[sample * (ordered.count - 1) / (sampleCount - 1)]
            return NumericAnalysisChart.Point(id: index, input: rows[index][0], output: output[index])
        }
        guard let slope else { return NumericAnalysisChart(observed: observed, fitted: []) }
        guard let min = observed.first?.input, let max = observed.last?.input else { return nil }
        let fitted = [min, max].enumerated().map { index, value in
            NumericAnalysisChart.Point(id: index, input: value, output: y.mean + slope * (value - x.mean))
        }
        guard fitted.allSatisfy({ $0.output.isFinite }) else { return nil }
        return NumericAnalysisChart(observed: observed, fitted: fitted)
    }
}
