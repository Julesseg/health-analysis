import Foundation

enum NumericRegression {
    struct Effect {
        let estimate: Double
        let interval: ClosedRange<Double>
    }

    struct Fit {
        let effects: [Effect]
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
    static let minimumCountVariationDays = 8

    static func fit(rows: [[Double]], output: [Double], days: [Int], inputCount: Int, countColumns: Set<Int>) -> Result {
        let n = rows.count
        guard !Task.isCancelled else { return .unavailable(.cancelled) }
        guard n >= minimumObservations(inputCount: inputCount) else { return .unavailable(.insufficientObservations) }
        guard let response = Centered(output) else { return .unavailable(.inadequateVariation, limitingColumn: inputCount) }
        if countColumns.contains(inputCount), hasSparseCounts(output) {
            return .unavailable(.sparseCounts, limitingColumn: inputCount)
        }
        var terms: [Centered] = []
        for column in 0..<inputCount {
            let values = rows.map { $0[column] }
            guard let term = Centered(values) else {
                return .unavailable(.inadequateVariation, limitingColumn: column)
            }
            if countColumns.contains(column), hasSparseCounts(values) {
                return .unavailable(.sparseCounts, limitingColumn: column)
            }
            terms.append(term)
        }
        guard let design = OrthogonalDesign(columns: terms.map(\.normalized)) else {
            return .unavailable(Task.isCancelled ? .cancelled : .indistinguishableInputs)
        }
        let projections = design.basis.map { dot($0, response.normalized) }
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
            let beta = dot(inverseRow, projections)
            var scores = Array(repeating: 0.0, count: n)
            for column in index..<inputCount {
                let coefficient = inverseRow[column]
                for row in scores.indices { scores[row] += coefficient * design.basis[column][row] }
            }
            for row in scores.indices { scores[row] *= residuals[row] }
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
            let scale = response.length / terms[index].length
            let estimate = beta * scale
            let uncertainty = halfWidth * scale
            let lower = estimate - uncertainty
            let upper = estimate + uncertainty
            guard estimate.isFinite, lower.isFinite, upper.isFinite else { return .unavailable(.inadequateVariation) }
            effects.append(Effect(estimate: estimate, interval: lower...upper))
        }
        let chart = inputCount == 1 ? chart(rows: rows, output: output, x: terms[0], y: response, slope: effects[0].estimate) : nil
        return .estimated(Fit(effects: effects, effectiveDays: effectiveDays, dependenceLag: maxLag,
                              relativeHalfWidth: relativeHalfWidth, chart: chart))
    }

    private static func hasSparseCounts(_ values: [Double]) -> Bool {
        let frequencies = values.reduce(into: [Double: Int]()) { $0[$1, default: 0] += 1 }
        return values.count - (frequencies.values.max() ?? 0) < minimumCountVariationDays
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
        rows: [[Double]], output: [Double], x: Centered, y: Centered, slope: Double
    ) -> NumericAnalysisChart? {
        let ordered = rows.indices.sorted { lhs, rhs in
            rows[lhs][0] == rows[rhs][0] ? lhs < rhs : rows[lhs][0] < rows[rhs][0]
        }
        let sampleCount = min(300, ordered.count)
        let observed = (0..<sampleCount).map { sample in
            let index = ordered[sample * (ordered.count - 1) / (sampleCount - 1)]
            return NumericAnalysisChart.Point(id: index, input: rows[index][0], output: output[index])
        }
        guard let min = observed.first?.input, let max = observed.last?.input else { return nil }
        let fitted = [min, max].enumerated().map { index, value in
            NumericAnalysisChart.Point(id: index, input: value, output: y.mean + slope * (value - x.mean))
        }
        guard fitted.allSatisfy({ $0.output.isFinite }) else { return nil }
        return NumericAnalysisChart(observed: observed, fitted: fitted)
    }
}
