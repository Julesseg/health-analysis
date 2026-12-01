import Foundation

public struct HealthReadScope: Hashable, Sendable {
    public let sampleType: String
    public let contributor: String?
    public let fields: Set<String>?

    public init(sampleType: String, contributor: String? = nil, fields: Set<String>? = nil) {
        self.sampleType = sampleType
        self.contributor = contributor
        self.fields = fields
    }

    fileprivate var allFields: Self { Self(sampleType: sampleType, contributor: contributor) }
}

public struct HealthContributor: Hashable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public enum HealthMeasurementValue: Equatable, Sendable {
    case quantity(Double, unit: String)
    case category(Int, label: String)
}

public struct HealthObservation: Equatable, Sendable {
    public let variable: String
    public let record: UUID
    public let component: String?
    public let start: Date
    public let end: Date
    public let contributor: HealthContributor
    public let value: HealthMeasurementValue
    public let dimensions: [String: HealthMeasurementValue]

    public init(
        variable: String,
        record: UUID,
        component: String? = nil,
        start: Date,
        end: Date,
        contributor: HealthContributor,
        value: HealthMeasurementValue,
        dimensions: [String: HealthMeasurementValue] = [:]
    ) {
        self.variable = variable
        self.record = record
        self.component = component
        self.start = start
        self.end = end
        self.contributor = contributor
        self.value = value
        self.dimensions = dimensions
    }
}

public enum HealthReadFailure: Error, Equatable, Sendable {
    case locked
    case unavailable
    case queryFailed
}

public protocol HealthHistoryReader: Sendable {
    func authorize(_ variables: Set<String>) async throws
    func read(_ scope: HealthReadScope) async throws -> [HealthObservation]
}

public struct PreparedHealthHistory: Sendable {
    public enum Status: Equatable, Sendable {
        case available
        case empty
        case failed(HealthReadFailure)
    }

    public let status: Status
    public let series: [String: [HealthObservation]]
}

public actor HealthHistory {
    private struct Snapshot {
        var series: [String: [HealthObservation]]
        var coveredFields: Set<String>?

        func contains(_ scope: HealthReadScope) -> Bool {
            guard let coveredFields else { return true }
            guard let fields = scope.fields else { return false }
            return fields.isSubset(of: coveredFields)
        }

        func project(_ fields: Set<String>?) -> PreparedHealthHistory {
            let selected = fields.map { fields in series.filter { fields.contains($0.key) } } ?? series
            return PreparedHealthHistory(status: selected.isEmpty ? .empty : .available, series: selected)
        }
    }

    private struct ActiveRead {
        let scope: HealthReadScope
        let task: Task<PreparedHealthHistory, Never>
    }

    private let reader: any HealthHistoryReader
    private var successful: [HealthReadScope: Snapshot] = [:]
    private var inFlight: [HealthReadScope: ActiveRead] = [:]

    public init(reader: any HealthHistoryReader) {
        self.reader = reader
    }

    public func prepare(
        _ scopes: Set<HealthReadScope>,
        refresh: Bool = false
    ) async -> [HealthReadScope: PreparedHealthHistory] {
        var histories: [HealthReadScope: PreparedHealthHistory] = [:]
        for scope in scopes.sorted(by: { $0.sampleType < $1.sampleType }) {
            if Task.isCancelled { break }
            histories[scope] = await prepare(scope, refresh: refresh)
        }
        return histories
    }

    public func cached(_ scopes: Set<HealthReadScope>) -> [HealthReadScope: PreparedHealthHistory] {
        var histories: [HealthReadScope: PreparedHealthHistory] = [:]
        for scope in scopes {
            histories[scope] = successful[scope.allFields]?.project(scope.fields)
        }
        return histories
    }

    private func prepare(_ scope: HealthReadScope, refresh: Bool) async -> PreparedHealthHistory {
        let family = scope.allFields
        while let running = inFlight[family] {
            let result = await running.task.value
            if running.scope == scope { return result }
        }
        if !refresh, let previous = successful[family], previous.contains(scope) {
            return previous.project(scope.fields)
        }

        let task = Task {
            let result: PreparedHealthHistory
            do {
                let observations = try await reader.read(scope)
                let grouped = Dictionary(grouping: observations, by: \.variable)
                let series = grouped.mapValues { $0.sorted { $0.start < $1.start } }
                result = recordSuccessfulRead(series, scope: scope)
            } catch {
                result = PreparedHealthHistory(
                    status: .failed(error as? HealthReadFailure ?? .queryFailed),
                    series: successful[family]?.project(scope.fields).series ?? [:]
                )
            }
            inFlight[family] = nil
            return result
        }
        inFlight[family] = ActiveRead(scope: scope, task: task)
        return await task.value
    }

    private func recordSuccessfulRead(
        _ series: [String: [HealthObservation]], scope: HealthReadScope
    ) -> PreparedHealthHistory {
        let snapshot: Snapshot
        if let fields = scope.fields, var previous = successful[scope.allFields] {
            for field in fields {
                previous.series[field] = series[field]
            }
            previous.coveredFields?.formUnion(fields)
            snapshot = previous
        } else {
            snapshot = Snapshot(series: series, coveredFields: scope.fields)
        }
        successful[scope.allFields] = snapshot
        return snapshot.project(scope.fields)
    }
}
