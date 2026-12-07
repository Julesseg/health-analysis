import Foundation

public struct NumericAnalysisExport: Encodable, Sendable {
    struct Variable: Encodable {
        let name: String
        let unit: String?
        let isYesNo: Bool?
        let ratingLevels: [String]?
        let categoryOptions: [LogOption]?
        let source: String

        init(_ variable: AnalysisVariable) {
            name = variable.name
            unit = variable.unit
            isYesNo = variable.isYesNo ? true : nil
            ratingLevels = variable.ratingLevels
            categoryOptions = variable.categoryOptions
            switch variable.id {
            case .health: source = "Apple Health"
            case .log: source = "Daily Log"
            }
        }
    }

    struct Row: Encodable {
        let inputDay: LogDay
        let inputDays: [LogDay]?
        let outputDay: LogDay
        let inputs: [Double]
        let output: Double
        let usesConfirmedDefault: Bool
    }

    struct Estimate: Encodable {
        let slope: Double
        let lower95: Double
        let upper95: Double
        let ratingComparison: ClosedRange<Int>?
        let categoryComparison: AnalysisCategoryComparison?
        let outputCategory: LogOption?
        let inputIndex: Int?
    }

    struct Evidence: Encodable {
        let singleTransitionVariable: String?
        let effectiveDays: Int
        let maximumLagDays: Int
        let coverageFraction: Double
        let confirmedDefaultFraction: Double
        let maximumStandardizedIntervalHalfWidth: Double
    }

    let formatVersion = 1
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
