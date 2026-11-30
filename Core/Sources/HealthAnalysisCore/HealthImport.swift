public struct ImportedHealthVariable: Sendable {
    public let identifier: String
    public let sampleType: String
    public let name: String
    public let unit: String?
    public let dailySummary: HealthDailySummary

    public init(identifier: String, sampleType: String, name: String, unit: String?, dailySummary: HealthDailySummary) {
        self.identifier = identifier
        self.sampleType = sampleType
        self.name = name
        self.unit = unit
        self.dailySummary = dailySummary
    }

    var analysisVariable: AnalysisVariable {
        AnalysisVariable(id: .health(identifier), name: name, unit: unit)
    }

}

public struct PreparedHealthVariable: Sendable, Identifiable {
    public let variable: ImportedHealthVariable
    public let measurements: [HealthObservation]
    public let failure: HealthReadFailure?

    public var id: AnalysisVariable.ID { .health(variable.identifier) }
}

struct HealthImport: Sendable {
    let catalog: [ImportedHealthVariable]
    let reader: any HealthHistoryReader
    let history: HealthHistory

    init(catalog: [ImportedHealthVariable], reader: any HealthHistoryReader) {
        self.catalog = catalog
        self.reader = reader
        history = HealthHistory(reader: reader)
    }

    func prepare(_ selection: Set<AnalysisVariable.ID>, refresh: Bool) async -> [PreparedHealthVariable] {
        let requested = catalog.filter { selection.contains(.health($0.identifier)) }
        guard !requested.isEmpty else { return [] }
        let grouped = Dictionary(grouping: requested, by: \.sampleType)
        let scopes = grouped.mapValues { group in
            HealthReadScope(sampleType: group[0].sampleType, fields: Set(group.map(\.identifier)))
        }
        let failure: HealthReadFailure?
        let prepared: [HealthReadScope: PreparedHealthHistory]
        do {
            try await reader.authorize(Set(requested.map(\.identifier)))
            failure = nil
            prepared = await history.prepare(Set(scopes.values), refresh: refresh)
        } catch {
            failure = error as? HealthReadFailure ?? .queryFailed
            prepared = await history.cached(Set(scopes.values))
        }
        return requested.map { variable in
            let history = scopes[variable.sampleType].flatMap { prepared[$0] }
            let problem: HealthReadFailure?
            if case .failed(let reason) = history?.status {
                problem = reason
            } else {
                problem = failure
            }
            return PreparedHealthVariable(
                variable: variable, measurements: history?.series[variable.identifier] ?? [], failure: problem
            )
        }
    }
}
