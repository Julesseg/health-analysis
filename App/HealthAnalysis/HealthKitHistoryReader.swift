import HealthAnalysisCore
import HealthKit

actor HealthKitHistoryReader: DiscoveryHealthReader {
    private static let batchSize = 512
    private let store = HKHealthStore()
    private let catalog: HealthCatalog

    init(catalog: HealthCatalog) {
        self.catalog = catalog
    }

    func authorize(_ variables: Set<String>) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthReadFailure.unavailable }
        let types = Set(variables.flatMap { catalog.readTypes[$0] ?? [] })
        let standardTypes = types.filter { !$0.requiresPerObjectAuthorization() }
        do {
            if !standardTypes.isEmpty {
                try await store.requestAuthorization(toShare: [], read: standardTypes)
            }
        } catch {
            throw Self.readFailure(error)
        }
    }

    func authorizeCategory(_ sampleType: String) async throws {
        guard let family = catalog.families[sampleType], family.type.requiresPerObjectAuthorization() else { return }
        do {
            try await store.requestPerObjectReadAuthorization(for: family.type, predicate: nil)
        } catch {
            throw Self.readFailure(error)
        }
    }

    func contributors(for sampleType: String, recentDays: DateInterval?, timeZone: TimeZone) async throws -> HealthContributorInventory {
        guard HKHealthStore.isHealthDataAvailable(), let family = catalog.families[sampleType] else {
            throw HealthReadFailure.unavailable
        }
        do {
            let sources = try await sources(for: family.type)
            let days = if let recentDays, sources.count > 1 {
                try await recentDaysBySource(for: family.type, interval: recentDays, timeZone: timeZone)
            } else { [String: Set<Date>]() }
            return HealthContributorInventory(contributors: sources.map { source in
                .init(contributor: HealthContributor(id: source.bundleIdentifier, name: source.name),
                      recentDayCount: days[source.bundleIdentifier]?.count ?? 0)
            })
        } catch {
            throw Self.readFailure(error)
        }
    }

    private func recentDaysBySource(
        for type: HKSampleType, interval: DateInterval, timeZone: TimeZone
    ) async throws -> [String: Set<Date>] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var days: [String: Set<Date>] = [:]
        var start = interval.start
        while start < interval.end {
            try Task.checkCancellation()
            guard let next = calendar.date(byAdding: .day, value: 1, to: start) else { break }
            let end = min(interval.end, next)
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            for source in try await sources(for: type, predicate: predicate) {
                days[source.bundleIdentifier, default: []].insert(start)
            }
            start = end
        }
        return days
    }

    func probe(_ scope: HealthReadScope, days: [DateInterval], limitPerDay: Int) async throws -> [HealthObservation] {
        guard var family = catalog.families[scope.sampleType] else { throw HealthReadFailure.unavailable }
        family.fields = family.fields.filter { scope.fields?.contains(family.id(for: $0)) != false }
        do {
            guard let start = days.first?.start, let end = days.last?.end else { return [] }
            let period = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictEndDate)
            let available = try await sources(for: family.type, predicate: period)
            guard let source = available.first(where: { $0.bundleIdentifier == scope.contributor }) else { return [] }
            let contributor = HKQuery.predicateForObjects(from: source)
            var observations: [HealthObservation] = []
            for day in days {
                try Task.checkCancellation()
                let dates = HKQuery.predicateForSamples(withStart: day.start, end: day.end, options: .strictEndDate)
                let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [contributor, dates])
                let query = HKSampleQueryDescriptor(predicates: [.sample(type: family.type, predicate: predicate)],
                                                    sortDescriptors: [SortDescriptor(\.endDate)], limit: limitPerDay)
                var counts: [String: Int] = [:]
                for sample in try await query.result(for: store) {
                    let mapped = try await mapRecord(sample, in: family, limit: limitPerDay)
                    for point in mapped where counts[point.variable, default: 0] < limitPerDay {
                        guard point.end >= day.start, point.end < day.end else { continue }
                        counts[point.variable, default: 0] += 1
                        observations.append(point)
                    }
                }
            }
            return observations
        } catch { throw Self.readFailure(error) }
    }

    func read(_ scope: HealthReadScope) async throws -> HealthReadBatch {
        guard HKHealthStore.isHealthDataAvailable(),
              var family = catalog.families[scope.sampleType] else { throw HealthReadFailure.unavailable }
        if let fields = scope.fields {
            let selected = family.fields.filter { fields.contains(family.id(for: $0)) }
            guard !selected.isEmpty else { return HealthReadBatch(observations: []) }
            family.fields = selected
        }
        do {
            return try await read(family, contributor: scope.contributor)
        } catch {
            throw Self.readFailure(error)
        }
    }

    private func sources(for type: HKSampleType, predicate: NSPredicate? = nil) async throws -> [HKSource] {
        try await HKSourceQueryDescriptor(predicate: HKSamplePredicate.sample(type: type, predicate: predicate)).result(for: store)
    }

    private func read(_ family: HealthSampleFamily, contributor: String?) async throws -> HealthReadBatch {
        var predicate: NSPredicate?
        if let contributor {
            let source = try await sources(for: family.type).first { $0.bundleIdentifier == contributor }
            // A source with no remaining samples can still have deletion records.
            predicate = source.map { HKQuery.predicateForObjects(from: $0) }
        }

        let samplePredicate = HKSamplePredicate.sample(type: family.type, predicate: predicate)
        var anchor: HKQueryAnchor?
        var observations: [HealthObservation] = []
        var deletedRecords: Set<UUID> = []
        while let batch = try await nextBatch(for: samplePredicate, after: anchor) {
            let samples = batch.addedSamples.filter {
                contributor == nil || $0.sourceRevision.source.bundleIdentifier == contributor
            }
            if let quantityType = family.type as? HKQuantityType, let unit = family.fields.first?.unit {
                let series = samples.compactMap { $0 as? HKQuantitySample }.filter { $0.count > 1 }
                observations += try await quantitySeries(series, type: quantityType, unit: unit)
            }
            for sample in samples {
                if let quantity = sample as? HKQuantitySample, quantity.count > 1 { continue }
                let mapped = try await mapRecord(sample, in: family)
                observations.append(contentsOf: mapped.filter {
                    contributor == nil || $0.contributor.id == contributor
                })
            }
            deletedRecords.formUnion(batch.deletedObjects.map(\.uuid))
            anchor = batch.newAnchor
            await Task.yield()
        }
        return HealthReadBatch(observations: observations, deletedRecords: deletedRecords)
    }

    private func nextBatch(
        for predicate: HKSamplePredicate<HKSample>, after anchor: HKQueryAnchor?
    ) async throws -> HKAnchoredObjectQueryDescriptor<HKSample>.Result? {
        try Task.checkCancellation()
        let batch = try await HKAnchoredObjectQueryDescriptor(
            predicates: [predicate], anchor: anchor, limit: Self.batchSize
        ).result(for: store)
        if batch.addedSamples.isEmpty && batch.deletedObjects.isEmpty { return nil }
        guard anchor != batch.newAnchor else { throw HealthReadFailure.queryFailed }
        return batch
    }

    private func mapRecord(_ sample: HKSample, in family: HealthSampleFamily, limit: Int? = nil) async throws -> [HealthObservation] {
        switch sample {
        case let heartbeat as HKHeartbeatSeriesSample:
            return try await heartbeatIntervals(heartbeat, family: family, limit: limit)
        case let route as HKWorkoutRoute:
            return try await routeMeasurements(route, family: family, limit: limit)
        default:
            return Self.mapSample(sample, in: family, componentLimit: limit ?? .max)
        }
    }

    static func mapSample(
        _ sample: HKSample, in family: HealthSampleFamily, contributor: HealthContributor? = nil, componentLimit: Int = .max
    ) -> [HealthObservation] {
        let contributor = contributor ?? HealthContributor(sample)
        return family.fields.flatMap { field in
            field.extract(sample, componentLimit).prefix(componentLimit).map { component in
                HealthObservation(
                    variable: family.id(for: field), record: sample.uuid, component: component.identity,
                    start: component.interval?.start ?? sample.startDate, end: component.interval?.end ?? sample.endDate,
                    contributor: component.contributor ?? contributor, value: component.value, dimensions: component.dimensions,
                    timeZoneIdentifier: sample.metadata?[HKMetadataKeyTimeZone] as? String
                )
            }
        }
    }

    private func quantitySeries(
        _ samples: [HKQuantitySample], type: HKQuantityType, unit: String
    ) async throws -> [HealthObservation] {
        guard !samples.isEmpty else { return [] }
        let predicate = HKQuery.predicateForObjects(with: Set(samples.map(\.uuid)))
        let query = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: predicate),
            options: [.includeSample, .orderByQuantitySampleStartDate]
        )
        let healthUnit = HKUnit(from: unit)
        let sources = Dictionary(uniqueKeysWithValues: samples.map { ($0.uuid, HealthContributor($0)) })
        var offsets: [UUID: Int] = [:]
        var observations: [HealthObservation] = []
        for try await point in query.results(for: store) {
            guard let id = point.sample?.uuid, let contributor = sources[id],
                  let value = healthQuantity(point.quantity, unit: unit, healthUnit: healthUnit) else { continue }
            let offset = offsets[id, default: 0]
            offsets[id] = offset + 1
            observations.append(HealthObservation(
                variable: type.identifier, record: id, component: String(offset),
                start: point.dateInterval.start, end: point.dateInterval.end,
                contributor: contributor, value: value, timeZoneIdentifier: point.sample?.metadata?[HKMetadataKeyTimeZone] as? String
            ))
        }
        return observations
    }

    private func heartbeatIntervals(
        _ sample: HKHeartbeatSeriesSample, family: HealthSampleFamily, limit: Int?
    ) async throws -> [HealthObservation] {
        guard let field = family.fields.first, let unit = field.unit else { return [] }
        let query = HKHeartbeatSeriesQueryDescriptor(sample)
        let contributor = HealthContributor(sample)
        var previous: TimeInterval?
        var intervals: [HealthObservation] = []
        var beats = 0
        for try await beat in query.results(for: store) {
            beats += 1
            if let limit, beats > limit + 1 { break }
            if let previous, !beat.precededByGap, beat.timeIntervalSinceStart > previous {
                intervals.append(HealthObservation(
                    variable: family.id(for: field), record: sample.uuid,
                    component: String(beat.timeIntervalSinceStart),
                    start: sample.startDate.addingTimeInterval(previous),
                    end: sample.startDate.addingTimeInterval(beat.timeIntervalSinceStart),
                    contributor: contributor, value: .quantity((beat.timeIntervalSinceStart - previous) * 1000, unit: unit),
                    timeZoneIdentifier: sample.metadata?[HKMetadataKeyTimeZone] as? String
                ))
            }
            previous = beat.timeIntervalSinceStart
        }
        return intervals
    }

    private func routeMeasurements(
        _ sample: HKWorkoutRoute, family: HealthSampleFamily, limit: Int?
    ) async throws -> [HealthObservation] {
        let query = HKWorkoutRouteQueryDescriptor(sample)
        let source = HealthContributor(sample)
        var observations: [HealthObservation] = []
        var index = 0
        for try await location in query.results(for: store) {
            if let limit, index >= limit { break }
            for field in family.fields {
                let value = switch field.key {
                case "speed": location.speedAccuracy >= 0 ? location.speed : .nan
                case "altitude": location.verticalAccuracy >= 0 ? location.altitude : .nan
                default: Double.nan
                }
                guard value.isFinite, let unit = field.unit else { continue }
                observations.append(HealthObservation(
                    variable: family.id(for: field), record: sample.uuid,
                    component: String(index), start: location.timestamp, end: location.timestamp,
                    contributor: source, value: .quantity(value, unit: unit),
                    timeZoneIdentifier: sample.metadata?[HKMetadataKeyTimeZone] as? String
                ))
            }
            index += 1
        }
        return observations
    }

    private static func readFailure(_ error: Error) -> HealthReadFailure {
        if let failure = error as? HealthReadFailure { return failure }
        guard let error = error as? HKError else { return .queryFailed }
        switch error.code {
        case .errorDatabaseInaccessible: return .locked
        case .errorHealthDataUnavailable, .errorHealthDataRestricted: return .unavailable
        default: return .queryFailed
        }
    }
}
