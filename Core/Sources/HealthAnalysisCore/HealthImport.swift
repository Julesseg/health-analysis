import Foundation

public struct ImportedHealthVariable: Sendable {
    public let identifier: String
    public let sampleType: String
    public let name: String
    public let unit: String?
    public let dailySummary: HealthDailySummary
    public let categoryName: String

    public init(
        identifier: String, sampleType: String, name: String, unit: String?, dailySummary: HealthDailySummary,
        categoryName: String? = nil
    ) {
        self.identifier = identifier
        self.sampleType = sampleType
        self.name = name
        self.unit = unit
        self.dailySummary = dailySummary
        self.categoryName = categoryName ?? name
    }

    var analysisVariable: AnalysisVariable {
        AnalysisVariable(id: .health(identifier), name: name, unit: unit)
    }

}

public struct HealthSourceCategory: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let measurements: [String]
}

public struct HealthSourceOptions: Sendable {
    public let selected: HealthContributor?
    public let contributors: [HealthContributor]
    public let lastRefreshStatus: PreparedHealthHistory.Status?
}

public struct PreparedHealthVariable: Sendable, Identifiable {
    public let variable: ImportedHealthVariable
    public let measurements: [HealthObservation]
    public let status: PreparedHealthHistory.Status
    public let lastSuccessfulRead: Date?
    let revision: UUID?

    public var id: AnalysisVariable.ID { .health(variable.identifier) }

    public var failure: HealthReadFailure? {
        if case .failed(let reason) = status { return reason }
        return nil
    }
}

actor HealthImport {
    private struct CategoryPreparation {
        let version: Int
        let history: PreparedHealthHistory?
    }

    let catalog: [ImportedHealthVariable]
    let categories: [HealthSourceCategory]
    private let reader: any HealthHistoryReader
    private let history: HealthHistory
    private let storage: HealthImportStorage
    private let timeZone: TimeZone
    private let fieldsByCategory: [String: Set<String>]
    private var selections: [String: HealthContributor] = [:]
    private var selectableContributors: [String: [HealthContributor]] = [:]
    private var loadingInventories: [String: Task<HealthContributorInventory, any Error>] = [:]
    private var sourceChanges: [String: Task<PreparedHealthHistory.Status, Never>] = [:]
    private var sourceVersions: [String: Int] = [:]

    init(catalog: [ImportedHealthVariable], reader: any HealthHistoryReader, logURL: URL, timeZone: TimeZone) {
        self.catalog = catalog
        self.reader = reader
        self.timeZone = timeZone
        let storage = HealthImportStorage(logURL: logURL)
        self.storage = storage
        history = HealthHistory(reader: reader, storage: storage, timeZone: timeZone)
        let grouped = Dictionary(grouping: catalog, by: \.sampleType)
        fieldsByCategory = grouped.mapValues { Set($0.map(\.identifier)) }
        categories = grouped.compactMap { id, group in
            group.first.map { HealthSourceCategory(id: id, name: $0.categoryName, measurements: group.map(\.name)) }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func prepare(_ selection: Set<AnalysisVariable.ID>, refresh: Bool, now: Date,
                 requestAuthorization: Bool = true) async -> [PreparedHealthVariable] {
        let requested = catalog.filter { selection.contains(.health($0.identifier)) }
        guard !requested.isEmpty else { return [] }
        let scopes = Dictionary(grouping: requested, by: \.sampleType).mapValues { Set($0.map(\.identifier)) }
        let authorizationFailure: HealthReadFailure?
        do {
            if requestAuthorization {
                try await reader.authorize(Set(requested.map(\.identifier)))
            }
            authorizationFailure = nil
        } catch {
            authorizationFailure = error as? HealthReadFailure ?? .queryFailed
        }
        let sampleTypes = scopes.keys.sorted()
        var prepared: [String: CategoryPreparation] = [:]
        while !Task.isCancelled, let sampleType = sampleTypes.first(where: { prepared[$0]?.version != sourceVersions[$0, default: 0] }) {
            let version = sourceVersions[sampleType, default: 0]
            let history = await prepareCategory(sampleType, fields: scopes[sampleType, default: []], refresh: refresh, now: now,
                                                requestAuthorization: requestAuthorization, authorizationFailure: authorizationFailure)
            prepared[sampleType] = CategoryPreparation(version: version, history: history)
        }

        return requested.map { variable in
            let history = prepared[variable.sampleType]?.history
            let measurements = history?.series[variable.identifier] ?? []
            let status = history?.status(for: variable.identifier) ?? authorizationFailure.map(PreparedHealthHistory.Status.failed) ?? .empty
            return PreparedHealthVariable(
                variable: variable, measurements: measurements,
                status: status, lastSuccessfulRead: history?.lastReadByField[variable.identifier],
                revision: history?.revisions[variable.identifier]
            )
        }
    }

    func probe(_ variables: [ImportedHealthVariable], days: [DateInterval], now: Date,
               progress: @MainActor @Sendable (DiscoveryProgress) -> Void) async -> [PreparedHealthVariable] {
        let categories = Dictionary(grouping: variables, by: \.sampleType)
        var results: [PreparedHealthVariable] = []
        await progress(.probing(0, categories.count))
        for (index, category) in categories.keys.sorted().enumerated() {
            if Task.isCancelled { break }
            let fields = categories[category] ?? []
            var readings: [String: [HealthObservation]] = [:]
            var failure: HealthReadFailure?
            do {
                guard let reader = reader as? any DiscoveryHealthReader else { throw HealthReadFailure.unavailable }
                while let change = sourceChanges[category] { _ = await change.value }
                if let source = try await contributor(for: category, now: now) {
                    let scope = HealthReadScope(sampleType: category, contributor: source.id, fields: Set(fields.map(\.identifier)))
                    let sample = try await reader.probe(scope, days: days, limitPerDay: 8)
                    readings = Dictionary(grouping: sample.filter { $0.contributor.id == source.id }, by: \.variable)
                }
            } catch { failure = error as? HealthReadFailure ?? .queryFailed }
            for field in fields {
                let sample = readings[field.identifier] ?? []
                let status: PreparedHealthHistory.Status = failure.map { .failed($0) } ?? (sample.isEmpty ? .empty : .available)
                results.append(.init(variable: field, measurements: sample, status: status, lastSuccessfulRead: nil, revision: UUID()))
            }
            await progress(.probing(index + 1, categories.count))
        }
        return results
    }

    private func contributor(for category: String, now: Date) async throws -> HealthContributor? {
        if let source = try selectedContributor(for: category) { return source }
        let inventory = try await availableContributors(for: category, rankAt: now)
        return try resolveContributor(for: category, from: inventory)
    }

    func requestAccess() async throws {
        try await reader.authorize(Set(catalog.map(\.identifier)))
    }

    func sourceOptions(for sampleType: String, now: Date) async throws -> HealthSourceOptions {
        guard let fields = fieldsByCategory[sampleType] else { throw HealthReadFailure.unavailable }
        try await reader.authorize(fields)
        try await reader.authorizeCategory(sampleType)
        let whenToRank = try selectedContributor(for: sampleType) == nil ? now : nil
        let inventory = try await availableContributors(for: sampleType, rankAt: whenToRank)
        let selected = try resolveContributor(for: sampleType, from: inventory)
        var contributors = inventory.contributors.map(\.contributor)
        if let selected, !contributors.contains(where: { $0.id == selected.id }) {
            contributors.append(selected)
        }
        contributors.sort {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        selectableContributors[sampleType] = contributors
        let lastStatus: PreparedHealthHistory.Status?
        if let selected {
            let scope = HealthReadScope(sampleType: sampleType, contributor: selected.id)
            lastStatus = await history.lastFullRefreshStatus(for: scope)
        } else {
            lastStatus = nil
        }
        return HealthSourceOptions(selected: selected, contributors: contributors, lastRefreshStatus: lastStatus)
    }

    func selectContributor(_ id: String, for sampleType: String, now: Date) async throws -> PreparedHealthHistory.Status {
        if selectableContributors[sampleType] == nil {
            _ = try await sourceOptions(for: sampleType, now: now)
        }
        while let active = sourceChanges[sampleType] { _ = await active.value }
        guard let contributor = selectableContributors[sampleType]?.first(where: { $0.id == id }) else {
            throw HealthReadFailure.unavailable
        }
        if try selectedContributor(for: sampleType)?.id != id {
            try recordSelection(contributor, for: sampleType)
            sourceVersions[sampleType, default: 0] += 1
        }

        let task = Task {
            defer { sourceChanges[sampleType] = nil }
            let scope = HealthReadScope(sampleType: sampleType, contributor: id)
            return await history.prepare(scope, refresh: true, now: now).status
        }
        sourceChanges[sampleType] = task
        return await task.value
    }

    private func prepareCategory(
        _ sampleType: String, fields: Set<String>, refresh: Bool, now: Date,
        requestAuthorization: Bool, authorizationFailure: HealthReadFailure?
    ) async -> PreparedHealthHistory? {
        while let change = sourceChanges[sampleType] { _ = await change.value }
        var permissionFailure = authorizationFailure
        if requestAuthorization && permissionFailure == nil {
            do {
                try await reader.authorizeCategory(sampleType)
            } catch {
                permissionFailure = error as? HealthReadFailure ?? .queryFailed
            }
        }
        do {
            let selected = if permissionFailure == nil {
                try await contributor(for: sampleType, now: now)
            } else {
                try selectedContributor(for: sampleType)
            }
            guard let selected else {
                return permissionFailure.map { .init(status: .failed($0), series: [:], lastReadByField: [:]) }
            }
            let scope = HealthReadScope(sampleType: sampleType, contributor: selected.id, fields: fields)
            if let permissionFailure {
                return await history.failedPreparation(scope, failure: permissionFailure)
            }
            return await history.prepare(scope, refresh: refresh, now: now)
        } catch {
            let failure = permissionFailure ?? (error as? HealthReadFailure ?? .queryFailed)
            return .init(status: .failed(failure), series: [:], lastReadByField: [:])
        }
    }

    private func selectedContributor(for sampleType: String) throws -> HealthContributor? {
        if let selected = selections[sampleType] { return selected }
        let selected = try storage.load(HealthContributor.self, category: sampleType, file: "source.json")
        selections[sampleType] = selected
        return selected
    }

    private func resolveContributor(for sampleType: String, from inventory: HealthContributorInventory) throws -> HealthContributor? {
        if let selected = try selectedContributor(for: sampleType) { return selected }
        guard let preferred = inventory.preferred else { return nil }
        try recordSelection(preferred, for: sampleType)
        return preferred
    }

    private func recordSelection(_ contributor: HealthContributor, for sampleType: String) throws {
        try storage.save(contributor, category: sampleType, file: "source.json")
        selections[sampleType] = contributor
    }

    private func availableContributors(for sampleType: String, rankAt now: Date?) async throws -> HealthContributorInventory {
        if let active = loadingInventories[sampleType] { return try await active.value }
        let interval = rankingInterval(at: now)
        let task = Task {
            defer { loadingInventories[sampleType] = nil }
            return try await reader.contributors(for: sampleType, recentDays: interval, timeZone: timeZone)
        }
        loadingInventories[sampleType] = task
        return try await task.value
    }

    private func rankingInterval(at now: Date?) -> DateInterval? {
        now.map { now in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let today = calendar.startOfDay(for: now)
            let start = calendar.date(byAdding: .day, value: -89, to: today) ?? today
            return DateInterval(start: start, end: now)
        }
    }

    func fullDiscoveryHistory(for category: String, fields: [ImportedHealthVariable], now: Date) async throws -> [PreparedHealthVariable] {
        let source: HealthContributor?
        if let selected = try selectedContributor(for: category) {
            source = selected
        } else {
            let inventory = try await reader.contributors(for: category, recentDays: rankingInterval(at: now), timeZone: timeZone)
            try Task.checkCancellation()
            source = try resolveContributor(for: category, from: inventory)
        }
        guard let source else { return [] }
        let scope = HealthReadScope(sampleType: category, contributor: source.id, fields: Set(fields.map(\.identifier)))
        let batch = try await reader.read(scope)
        try Task.checkCancellation()
        let history = HealthHistory.discoveryHistory(batch, scope: scope, now: now)
        return fields.compactMap { field in
            guard let measurements = history.series[field.identifier], !measurements.isEmpty else { return nil }
            return PreparedHealthVariable(variable: field, measurements: measurements, status: .available,
                                          lastSuccessfulRead: now, revision: nil)
        }
    }
}
