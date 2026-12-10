import Foundation

public struct NumericAnalysisExport: Codable, Sendable {
    struct Variable: Codable {
        let name: String
        let unit: String?
        let isYesNo: Bool?
        let isClockTime: Bool?
        let ratingLevels: [String]?
        let categoryOptions: [LogOption]?
        let source: String

        init(_ variable: AnalysisVariable) {
            name = variable.name
            unit = variable.unit
            isClockTime = variable.isClockTime ? true : nil
            isYesNo = variable.isYesNo ? true : nil
            ratingLevels = variable.ratingLevels
            categoryOptions = variable.categoryOptions
            switch variable.id {
            case .health: source = "Apple Health"
            case .log: source = "Daily Log"
            }
        }
    }

    struct Row: Codable {
        let inputDay: LogDay
        let inputDays: [LogDay]?
        let outputDay: LogDay
        let inputs: [Double]
        let output: Double
        let usesConfirmedDefault: Bool
    }

    struct Estimate: Codable {
        let slope: Double
        let lower95: Double
        let upper95: Double
        let ratingComparison: ClosedRange<Int>?
        let categoryComparison: AnalysisCategoryComparison?
        let outputCategory: LogOption?
        let inputIndex: Int?
    }

    public struct Evidence: Codable, Sendable {
        public enum Criterion: CaseIterable, Sendable {
            case effectiveDays, overlap, confirmedDefaults, intervalWidth
        }

        public let singleTransitionVariable: String?
        public let effectiveDays: Int
        public let maximumLagDays: Int
        public let coverageFraction: Double
        public let confirmedDefaultFraction: Double
        public let maximumStandardizedIntervalHalfWidth: Double

        public func grade(for criterion: Criterion) -> AnalysisConfidence {
            switch criterion {
            case .effectiveDays:
                if effectiveDays >= 80 { return .high }
                if effectiveDays >= 30 { return .moderate }
            case .overlap:
                if coverageFraction >= 0.80 { return .high }
                if coverageFraction >= 0.50 { return .moderate }
            case .confirmedDefaults:
                if confirmedDefaultFraction <= 0.10 { return .high }
                if confirmedDefaultFraction <= 0.30 { return .moderate }
            case .intervalWidth:
                if maximumStandardizedIntervalHalfWidth <= 0.25 { return .high }
                if maximumStandardizedIntervalHalfWidth <= 0.50 { return .moderate }
            }
            return .low
        }

        var confidence: AnalysisConfidence {
            let grades = Criterion.allCases.map(grade(for:))
            if singleTransitionVariable != nil || grades.contains(.low) { return .low }
            return grades.contains(.moderate) ? .moderate : .high
        }
    }

    private(set) var formatVersion = 1
    public let timing: AnalysisTiming?
    let timeZone: String
    let inputs: [Variable]
    let output: Variable
    let rows: [Row]
    let coverage: NumericAnalysisCoverage
    let confidence: AnalysisConfidence
    let issue: NumericAnalysisResult.Issue?
    let evidence: Evidence?
    let estimatesInInputOrder: [Estimate]
    let chart: NumericAnalysisChart?

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
