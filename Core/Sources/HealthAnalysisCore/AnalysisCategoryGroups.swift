import Foundation

public struct AnalysisCategoryGroups: Identifiable, Codable, Sendable {
    public struct Group: Identifiable, Codable, Sendable {
        public let option: LogOption
        public let observations: Int
        public var id: UUID { option.id }
    }

    public let variable: AnalysisVariable
    public let groups: [Group]
    public var id: AnalysisVariable.ID { variable.id }
    public var reference: LogOption? { referenceIndex.map { groups[$0].option } }
    let observed: [Int]
    let referenceIndex: Int?

    init(variable: AnalysisVariable, options: [LogOption], values: [Double], isInput: Bool) {
        self.variable = variable
        let counts = values.reduce(into: [Int: Int]()) { $0[Int($1), default: 0] += 1 }
        let groups = options.enumerated().map { Group(option: $0.element, observations: counts[$0.offset, default: 0]) }
        self.groups = groups
        observed = groups.indices.filter { groups[$0].observations > 0 }.sorted {
            groups[$0].option.label < groups[$1].option.label
        }
        referenceIndex = isInput && observed.count > 1 ? observed.max {
            let lhs = groups[$0], rhs = groups[$1]
            return lhs.observations == rhs.observations ? lhs.option.label > rhs.option.label : lhs.observations < rhs.observations
        } : nil
    }

    var hasSparseGroup: Bool {
        observed.contains { groups[$0].observations < NumericRegression.minimumVariationDays }
    }
}

public struct AnalysisCategoryComparison: Codable, Sendable {
    public let group: LogOption
    public let reference: LogOption
}
