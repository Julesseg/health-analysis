import HealthAnalysisCore
import HealthKit

actor HealthKitHistoryReader: HealthHistoryReader {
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

    func read(_ scope: HealthReadScope) async throws -> [HealthObservation] {
        guard HKHealthStore.isHealthDataAvailable(),
              var family = catalog.families[scope.sampleType] else { throw HealthReadFailure.unavailable }
        if let fields = scope.fields {
            let selected = family.fields.filter { fields.contains(family.id(for: $0)) }
            guard !selected.isEmpty else { return [] }
            family = HealthSampleFamily(type: family.type, fields: selected)
        }
        do {
            if family.type.requiresPerObjectAuthorization() {
                try await store.requestPerObjectReadAuthorization(for: family.type, predicate: nil)
            }
            return try await read(family, contributor: scope.contributor)
        } catch {
            throw Self.readFailure(error)
        }
    }

    private func read(_ family: HealthSampleFamily, contributor: String?) async throws -> [HealthObservation] {
        let predicate: NSPredicate?
        if let contributor {
            let sources = try await HKSourceQueryDescriptor(
                predicate: HKSamplePredicate.sample(type: family.type)
            ).result(for: store)
            guard let source = sources.first(where: { $0.bundleIdentifier == contributor }) else { return [] }
            predicate = HKQuery.predicateForObjects(from: source)
        } else {
            predicate = nil
        }

        let samplePredicate = HKSamplePredicate.sample(type: family.type, predicate: predicate)
        var anchor: HKQueryAnchor?
        var observations: [HealthObservation] = []
        var deletedRecords: Set<UUID> = []
        while true {
            try Task.checkCancellation()
            let batch = try await HKAnchoredObjectQueryDescriptor(
                predicates: [samplePredicate], anchor: anchor, limit: Self.batchSize
            ).result(for: store)
            if batch.addedSamples.isEmpty && batch.deletedObjects.isEmpty { break }
            guard anchor != batch.newAnchor else { throw HealthReadFailure.queryFailed }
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
        if !deletedRecords.isEmpty {
            observations.removeAll { deletedRecords.contains($0.record) }
        }
        return observations
    }

    private func mapRecord(_ sample: HKSample, in family: HealthSampleFamily) async throws -> [HealthObservation] {
        switch sample {
        case let heartbeat as HKHeartbeatSeriesSample:
            return try await heartbeatIntervals(heartbeat, family: family)
        case let route as HKWorkoutRoute:
            return try await routeMeasurements(route, family: family)
        default:
            return Self.mapSample(sample, in: family)
        }
    }

    static func mapSample(
        _ sample: HKSample, in family: HealthSampleFamily, contributor: HealthContributor? = nil
    ) -> [HealthObservation] {
        let contributor = contributor ?? HealthContributor(sample)
        return family.fields.flatMap { field in
            field.extract(sample).map { component in
                HealthObservation(
                    variable: family.id(for: field), record: sample.uuid, component: component.identity,
                    start: component.interval?.start ?? sample.startDate, end: component.interval?.end ?? sample.endDate,
                    contributor: component.contributor ?? contributor, value: component.value, dimensions: component.dimensions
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
                contributor: contributor, value: value
            ))
        }
        return observations
    }

    private func heartbeatIntervals(
        _ sample: HKHeartbeatSeriesSample, family: HealthSampleFamily
    ) async throws -> [HealthObservation] {
        guard let field = family.fields.first, let unit = field.unit else { return [] }
        let query = HKHeartbeatSeriesQueryDescriptor(sample)
        let contributor = HealthContributor(sample)
        var previous: TimeInterval?
        var intervals: [HealthObservation] = []
        for try await beat in query.results(for: store) {
            if let previous, !beat.precededByGap, beat.timeIntervalSinceStart > previous {
                intervals.append(HealthObservation(
                    variable: family.id(for: field), record: sample.uuid,
                    component: String(beat.timeIntervalSinceStart),
                    start: sample.startDate.addingTimeInterval(previous),
                    end: sample.startDate.addingTimeInterval(beat.timeIntervalSinceStart),
                    contributor: contributor, value: .quantity((beat.timeIntervalSinceStart - previous) * 1000, unit: unit)
                ))
            }
            previous = beat.timeIntervalSinceStart
        }
        return intervals
    }

    private func routeMeasurements(
        _ sample: HKWorkoutRoute, family: HealthSampleFamily
    ) async throws -> [HealthObservation] {
        let query = HKWorkoutRouteQueryDescriptor(sample)
        let source = HealthContributor(sample)
        var observations: [HealthObservation] = []
        var index = 0
        for try await location in query.results(for: store) {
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
                    contributor: source, value: .quantity(value, unit: unit)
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
