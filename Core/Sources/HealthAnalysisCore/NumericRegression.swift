import Foundation

enum NumericRegression {
    struct Effect {
        let estimate: Double
        let interval: ClosedRange<Double>
        let ratingComparison: ClosedRange<Int>?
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

    static func minimumObservations(inputCount: Int) -> Int { max(30, 8 * (inputCount + 1)) }
    static let minimumVariationDays = 8

    static func fit(rows: [[Double]], output: [Double], days: [Int], inputs: [AnalysisVariable], outputVariable: AnalysisVariable) -> Result {
        let inputCount = inputs.count
        let n = rows.count
        guard !Task.isCancelled else { return .unavailable(.cancelled) }
        guard n >= minimumObservations(inputCount: inputCount) else { return .unavailable(.insufficientObservations) }
        let outputRanks = outputVariable.ratingLevels.map { _ in RatingRanks(output) }
        guard let response = Centered(outputRanks?.values ?? output) else {
            return .unavailable(.inadequateVariation, limitingColumn: inputCount)
        }
        if let issue = sparseIssue(for: outputVariable, values: output) {
            return .unavailable(issue, limitingColumn: inputCount)
        }
        var singleTransition = singleTransitionName(outputVariable, values: output)
        var terms: [Centered] = []
        var inputRanks: [RatingRanks?] = []
        for column in 0..<inputCount {
            let values = rows.map { $0[column] }
            let ranks = inputs[column].ratingLevels.map { _ in RatingRanks(values) }
            guard let term = Centered(ranks?.values ?? values) else {
                return .unavailable(.inadequateVariation, limitingColumn: column)
            }
            if let issue = sparseIssue(for: inputs[column], values: values) {
                return .unavailable(issue, limitingColumn: column)
            }
            if singleTransition == nil { singleTransition = singleTransitionName(inputs[column], values: values) }
            terms.append(term)
            inputRanks.append(ranks)
        }
        guard let design = OrthogonalDesign(columns: terms.map(\.normalized)) else {
            return .unavailable(Task.isCancelled ? .cancelled : .indistinguishableInputs)
        }
        let projections = design.basis.map { dot($0, response.normalized) }
        let betas = design.inverse.map { dot($0, projections) }
        let hasRating = outputRanks != nil || inputRanks.contains { $0 != nil }
        let scoreInterval: ClosedRange<Double>?
        if inputCount == 1, inputs[0].isYesNo || inputRanks[0]?.groupCount == 2,
           outputVariable.isYesNo || outputRanks?.groupCount == 2 {
            let inputHigh = inputRanks[0].map { Double($0.comparison.upperBound) } ?? 1
            let outputHigh = outputRanks.map { Double($0.comparison.upperBound) } ?? 1
            let difference = binaryDifferenceInterval(input: rows.map { $0[0] == inputHigh }, output: output.map { $0 == outputHigh })
            let span = outputRanks?.span ?? 1
            scoreInterval = (difference.lowerBound * span)...(difference.upperBound * span)
        } else {
            scoreInterval = nil
        }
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
            if let scoreInterval {
                lower = min(lower, scoreInterval.lowerBound)
                upper = max(upper, scoreInterval.upperBound)
            } else if hasRating, halfWidth <= roundoffBound {
                return .unavailable(.ratingUncertaintyUnavailable)
            } else if outputVariable.isYesNo, lower == upper {
                return .unavailable(.binaryUncertaintyUnavailable)
            }
            if scoreInterval != nil || (contrast != nil && (outputRanks != nil || outputVariable.isYesNo)) ||
                (outputRanks != nil && inputs[index].isYesNo) {
                let limit = scoreInterval == nil ? 1 : outputRanks?.span ?? 1
                guard abs(estimate) <= limit + roundoffBound else { return .unavailable(.ratingContrastOutOfRange) }
                estimate = min(limit, max(-limit, estimate))
                lower = max(-limit, lower)
                upper = min(limit, upper)
                relativeHalfWidth = max(relativeHalfWidth, max(estimate - lower, upper - estimate) / scale)
            }
            effects.append(Effect(estimate: estimate, interval: lower...upper, ratingComparison: contrast?.comparison))
        }
        var singleInputChart: NumericAnalysisChart?
        if inputCount == 1, hasRating || (!inputs[0].isYesNo && !outputVariable.isYesNo) {
            singleInputChart = chart(rows: rows, output: output, x: terms[0], y: response,
                                     slope: hasRating ? nil : effects[0].estimate)
        }
        return .estimated(Fit(effects: effects, singleTransitionVariable: singleTransition, effectiveDays: effectiveDays, dependenceLag: maxLag,
                              relativeHalfWidth: relativeHalfWidth, chart: singleInputChart))
    }

    private static func binaryDifferenceInterval(input: [Bool], output: [Bool]) -> ClosedRange<Double> {
        var yesDays = 0.0
        var yesEvents = 0.0
        var noEvents = 0.0
        for (high, event) in zip(input, output) {
            if high {
                yesDays += 1
                if event { yesEvents += 1 }
            } else if event {
                noEvents += 1
            }
        }
        let noDays = Double(input.count) - yesDays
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
        guard variable.isYesNo || variable.ratingLevels != nil, let first = values.first,
              let change = values.firstIndex(where: { $0 != first }),
              values[change...].allSatisfy({ $0 == values[change] }) else { return nil }
        return variable.name
    }

    private static func sparseIssue(for variable: AnalysisVariable, values: [Double]) -> NumericAnalysisResult.Issue? {
        guard variable.isCount || variable.isYesNo || variable.ratingLevels != nil else { return nil }
        let frequencies = values.reduce(into: [Double: Int]()) { $0[$1, default: 0] += 1 }
        guard values.count - (frequencies.values.max() ?? 0) < minimumVariationDays else { return nil }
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
