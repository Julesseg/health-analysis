import Foundation

public struct AnalysisVariable: Identifiable, Hashable, Codable, Sendable {
    public enum ID: Hashable, Codable, Sendable {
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
    enum Kind: Hashable, Codable, Sendable { case numeric, count, yesNo, clockTime, rating([String]), category([LogOption]) }
    let kind: Kind
    public var isClockTime: Bool { kind == .clockTime }
    public var isCount: Bool { kind == .count }
    public var isYesNo: Bool { kind == .yesNo }
    public var ratingLevels: [String]? {
        if case .rating(let levels) = kind { return levels }
        return nil
    }
    var categoryOptions: [LogOption]? {
        if case .category(let options) = kind { return options }
        return nil
    }
    var supportsAnalysis: Bool { unit != nil || isClockTime || isYesNo || ratingLevels != nil || categoryOptions != nil }

    public init(id: ID, name: String, unit: String? = nil, isCount: Bool = false) {
        self.init(id: id, name: name, unit: unit, kind: isCount ? .count : .numeric)
    }

    init(id: ID, name: String, unit: String? = nil, kind: Kind) {
        self.id = id
        self.name = name
        self.unit = unit
        self.kind = kind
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
