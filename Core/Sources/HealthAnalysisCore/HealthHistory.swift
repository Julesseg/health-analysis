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

public struct HealthContributor: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct HealthContributorInventory: Sendable {
    public struct Entry: Sendable {
        public let contributor: HealthContributor
        public let recentDayCount: Int

        public init(contributor: HealthContributor, recentDayCount: Int) {
            self.contributor = contributor
            self.recentDayCount = recentDayCount
        }
    }

    public let contributors: [Entry]
    public let preferredID: String?

    public init(contributors: [Entry], preferredID: String? = nil) {
        self.contributors = contributors
        self.preferredID = preferredID
    }

    var preferred: HealthContributor? {
        if let match = contributors.first(where: { $0.contributor.id == preferredID }) {
            return match.contributor
        }
        return contributors.min { lhs, rhs in
            if lhs.recentDayCount != rhs.recentDayCount { return lhs.recentDayCount > rhs.recentDayCount }
            return lhs.contributor.id < rhs.contributor.id
        }?.contributor
    }
}

public enum HealthMeasurementValue: Codable, Equatable, Sendable {
    case quantity(Double, unit: String)
    case category(Int, label: String)
}

public struct HealthObservation: Codable, Equatable, Sendable {
    public let variable: String
    public let record: UUID
    public let component: String?
    public let start: Date
    public let end: Date
    public let contributor: HealthContributor
    public let value: HealthMeasurementValue
    public let timeZoneIdentifier: String?
    public let dimensions: [String: HealthMeasurementValue]

    public init(
        variable: String,
        record: UUID,
        component: String? = nil,
        start: Date,
        end: Date,
        contributor: HealthContributor,
        value: HealthMeasurementValue,
        dimensions: [String: HealthMeasurementValue] = [:],
        timeZoneIdentifier: String? = nil
    ) {
        self.variable = variable
        self.record = record
        self.component = component
        self.start = start
        self.end = end
        self.contributor = contributor
        self.value = value
        self.timeZoneIdentifier = timeZoneIdentifier
        self.dimensions = dimensions
    }
}

public enum HealthReadFailure: String, Codable, Error, Sendable {
    case locked
    case unavailable
    case queryFailed
    case storageFailed
}

public protocol HealthHistoryReader: Sendable {
    func authorize(_ variables: Set<String>) async throws
    func authorizeCategory(_ sampleType: String) async throws
    func contributors(for sampleType: String, recentDays: DateInterval?, timeZone: TimeZone) async throws -> HealthContributorInventory
    func read(_ scope: HealthReadScope) async throws -> HealthReadBatch
}

public protocol DiscoveryHealthReader: HealthHistoryReader {
    func probe(_ scope: HealthReadScope, days: [DateInterval], limitPerDay: Int) async throws -> [HealthObservation]
}

public extension HealthHistoryReader {
    func authorizeCategory(_ sampleType: String) async throws {}
}

public struct HealthReadBatch: Sendable {
    public let observations: [HealthObservation]
    public let deletedRecords: Set<UUID>

    public init(observations: [HealthObservation], deletedRecords: Set<UUID> = []) {
        self.observations = observations
        self.deletedRecords = deletedRecords
    }
}

public struct PreparedHealthHistory: Sendable {
    public enum Status: Codable, Equatable, Sendable {
        case available
        case empty
        case failed(HealthReadFailure)
    }

    public let status: Status
    public let series: [String: [HealthObservation]]
    let lastReadByField: [String: Date]
    var confirmedFields: Set<String>? = nil
    var revisions: [String: UUID] = [:]

    func status(for field: String) -> Status {
        if case .failed = status { return status }
        guard confirmedFields?.contains(field) != false, series[field]?.isEmpty == false else { return .empty }
        return .available
    }
}

public actor HealthHistory {
    private struct ObservationKey: Hashable {
        let record: UUID
        let component: String?
    }

    private struct Snapshot: Codable {
        var series: [String: [HealthObservation]] = [:]
        var lastReadByField: [String: Date] = [:]
        var revisions: [String: UUID]?
        var staleFields: Set<String> = []
        var lastFullRead: Date?
        var lastFullRefreshStatus: PreparedHealthHistory.Status?

        func isCurrent(_ scope: HealthReadScope, now: Date, timeZone: TimeZone) -> Bool {
            let today = LogDay(now, timeZone: timeZone)
            func isToday(_ date: Date?) -> Bool {
                date.map { LogDay($0, timeZone: timeZone) == today } ?? false
            }
            if scope.fields == nil, !isToday(lastFullRead) { return false }
            let fields = scope.fields ?? Set(lastReadByField.keys)
            return staleFields.isDisjoint(with: fields) && fields.allSatisfy { isToday(lastReadByField[$0]) }
        }

        func project(
            _ fields: Set<String>?, status: PreparedHealthHistory.Status? = nil, confirmed: Set<String>? = nil
        ) -> PreparedHealthHistory {
            let selected = fields.map { fields in series.filter { fields.contains($0.key) } } ?? series
            let hasReadableData = selected.keys.contains { confirmed?.contains($0) != false }
            return PreparedHealthHistory(status: status ?? (hasReadableData ? .available : .empty),
                                         series: selected, lastReadByField: lastReadByField, confirmedFields: confirmed, revisions: revisions ?? [:])
        }

        mutating func reconcile(_ batch: HealthReadBatch, scope: HealthReadScope, readAt: Date) -> PreparedHealthHistory {
            var incoming: [String: [ObservationKey: HealthObservation]] = [:]
            for observation in batch.observations where !batch.deletedRecords.contains(observation.record) {
                guard scope.contributor == nil || observation.contributor.id == scope.contributor,
                      scope.fields?.contains(observation.variable) != false else { continue }
                let key = ObservationKey(record: observation.record, component: observation.component)
                incoming[observation.variable, default: [:]][key] = observation
            }
            var confirmed = Set(incoming.keys)
            if !batch.deletedRecords.isEmpty {
                for field in Array(series.keys) {
                    guard let prior = series[field] else { continue }
                    let retained = prior.filter { !batch.deletedRecords.contains($0.record) }
                    guard retained.count != prior.count else { continue }
                    series[field] = retained.isEmpty ? nil : retained
                    revisions?[field] = retained.isEmpty ? nil : UUID()
                    if retained.isEmpty, scope.fields?.contains(field) != false {
                        confirmed.insert(field)
                    }
                }
            }
            for (field, measurements) in incoming {
                let updated = measurements.values.sorted { lhs, rhs in
                    if lhs.start != rhs.start { return lhs.start < rhs.start }
                    if lhs.end != rhs.end { return lhs.end < rhs.end }
                    if lhs.record != rhs.record { return lhs.record.uuidString < rhs.record.uuidString }
                    return (lhs.component ?? "") < (rhs.component ?? "")
                }
                if series[field] != updated {
                    if revisions == nil { revisions = [:] }
                    revisions?[field] = UUID()
                    series[field] = updated
                }
            }
            staleFields.formUnion(previouslyReadFields(in: scope).subtracting(confirmed))
            staleFields.subtract(confirmed)
            for field in confirmed { lastReadByField[field] = readAt }
            let result = project(scope.fields, confirmed: confirmed)
            if scope.fields == nil {
                lastFullRead = confirmed.isEmpty ? nil : readAt
                lastFullRefreshStatus = result.status
            }
            return result
        }

        mutating func recordFailure(_ failure: HealthReadFailure, for scope: HealthReadScope) {
            staleFields.formUnion(previouslyReadFields(in: scope))
            if scope.fields == nil {
                lastFullRead = nil
                lastFullRefreshStatus = .failed(failure)
            }
        }

        private func previouslyReadFields(in scope: HealthReadScope) -> Set<String> {
            let known = Set(lastReadByField.keys)
            return scope.fields.map { known.intersection($0) } ?? known
        }
    }

    static func discoveryHistory(_ batch: HealthReadBatch, scope: HealthReadScope, now: Date) -> PreparedHealthHistory {
        var snapshot = Snapshot()
        return snapshot.reconcile(batch, scope: scope, readAt: now)
    }

    private struct ActiveRead {
        let scope: HealthReadScope
        let task: Task<PreparedHealthHistory, Never>
    }

    private let reader: any HealthHistoryReader
    private let storage: HealthImportStorage?
    private let timeZone: TimeZone
    private var snapshots: [HealthReadScope: Snapshot] = [:]
    private var inFlight: [HealthReadScope: ActiveRead] = [:]

    public init(reader: any HealthHistoryReader) {
        self.reader = reader
        storage = nil
        timeZone = .autoupdatingCurrent
    }

    init(reader: any HealthHistoryReader, storage: HealthImportStorage, timeZone: TimeZone) {
        self.reader = reader
        self.storage = storage
        self.timeZone = timeZone
    }

    public func prepare(
        _ scopes: Set<HealthReadScope>,
        refresh: Bool = false
    ) async -> [HealthReadScope: PreparedHealthHistory] {
        var histories: [HealthReadScope: PreparedHealthHistory] = [:]
        for scope in scopes.sorted(by: { $0.sampleType < $1.sampleType }) {
            if Task.isCancelled { break }
            histories[scope] = await prepare(scope, refresh: refresh, now: .now)
        }
        return histories
    }

    public func cached(_ scopes: Set<HealthReadScope>) -> [HealthReadScope: PreparedHealthHistory] {
        var histories: [HealthReadScope: PreparedHealthHistory] = [:]
        for scope in scopes {
            histories[scope] = cached(scope)
        }
        return histories
    }

    func cached(_ scope: HealthReadScope) -> PreparedHealthHistory? {
        (try? snapshot(for: scope.allFields))?.project(scope.fields)
    }

    func lastFullRefreshStatus(for scope: HealthReadScope) -> PreparedHealthHistory.Status? {
        (try? snapshot(for: scope.allFields))?.lastFullRefreshStatus
    }

    func failedPreparation(_ scope: HealthReadScope, failure: HealthReadFailure) async -> PreparedHealthHistory {
        while let active = inFlight[scope.allFields] { _ = await active.task.value }
        do {
            let previous = try snapshot(for: scope.allFields) ?? Snapshot()
            return recordFailure(failure, scope: scope, previous: previous)
        } catch {
            return Snapshot().project(scope.fields, status: .failed(failure))
        }
    }

    func prepare(_ scope: HealthReadScope, refresh: Bool, now: Date) async -> PreparedHealthHistory {
        let family = scope.allFields
        while let running = inFlight[family] {
            let result = await running.task.value
            if running.scope == scope && !refresh { return result }
        }
        let previous: Snapshot
        do {
            previous = try snapshot(for: family) ?? Snapshot()
        } catch {
            return Snapshot().project(scope.fields, status: .failed(.storageFailed))
        }
        if !refresh, previous.isCurrent(scope, now: now, timeZone: timeZone) {
            return previous.project(scope.fields)
        }

        let task = Task {
            defer { inFlight[family] = nil }
            do {
                let batch = try await reader.read(scope)
                var updated = previous
                let result = updated.reconcile(batch, scope: scope, readAt: now)
                try save(updated, for: family)
                return result
            } catch {
                return recordFailure(error as? HealthReadFailure ?? .queryFailed, scope: scope, previous: previous)
            }
        }
        inFlight[family] = ActiveRead(scope: scope, task: task)
        return await task.value
    }

    private func snapshot(for family: HealthReadScope) throws -> Snapshot? {
        if let snapshot = snapshots[family] { return snapshot }
        var snapshot = try storage?.load(Snapshot.self, category: family.sampleType, file: historyFile(for: family),
                                         recoveringInvalidData: true)
        if let fields = snapshot?.series.keys {
            if snapshot?.revisions == nil { snapshot?.revisions = [:] }
            for field in fields where snapshot?.revisions?[field] == nil { snapshot?.revisions?[field] = UUID() }
        }
        snapshots[family] = snapshot
        return snapshot
    }

    private func save(_ snapshot: Snapshot, for family: HealthReadScope) throws {
        try storage?.save(snapshot, category: family.sampleType, file: historyFile(for: family))
        snapshots[family] = snapshot
    }

    private func recordFailure(_ failure: HealthReadFailure, scope: HealthReadScope, previous: Snapshot) -> PreparedHealthHistory {
        var stale = previous
        stale.recordFailure(failure, for: scope)
        try? save(stale, for: scope.allFields)
        snapshots[scope.allFields] = stale
        return stale.project(scope.fields, status: .failed(failure))
    }

    private func historyFile(for family: HealthReadScope) -> String {
        let encoded = family.contributor.map {
            Data($0.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        } ?? "all"
        return "history-\(encoded).json"
    }
}
