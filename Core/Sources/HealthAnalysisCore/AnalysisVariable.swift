import Foundation

public struct AnalysisVariable: Identifiable, Hashable, Sendable {
    public enum ID: Hashable, Sendable {
        case health(String)
        case log(UUID)

        var logID: UUID? {
            if case .log(let id) = self { return id }
            return nil
        }
    }

    public let id: ID
    public let name: String
    public let unit: String?
    public let isCount: Bool

    public init(id: ID, name: String, unit: String? = nil, isCount: Bool = false) {
        self.id = id
        self.name = name
        self.unit = unit
        self.isCount = isCount
    }

    public static func matching(_ query: String, in catalog: [Self]) -> [Self] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
    }
}

public enum HealthDailySummary: Sendable {
    case sum
    case mean
    case timeWeightedMean
    case equivalentContinuousLevel
    case events
    case categories
}
