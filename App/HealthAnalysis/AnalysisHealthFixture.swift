#if DEBUG
import Foundation
import HealthAnalysisCore
import HealthKit

actor AnalysisHealthFixture: DiscoveryHealthReader {
    let count: Int
    let hasAlternateSource: Bool
    nonisolated let numericStart: Date?
    private nonisolated let adjusted: Bool
    private nonisolated let olderHistory: Bool
    private nonisolated let categories: Bool
    private let watch = HealthContributor(id: "fixture.watch", name: "Fixture watch")
    private let phone = HealthContributor(id: "fixture.phone", name: "Fixture phone")
    private var authorizedTypes = Set<String>()
    nonisolated let holdsReadForProgress: Bool
    private var initialReadReleased = false
    private var hasRead = false
    private(set) var generationStarted: ContinuousClock.Instant?
    private(set) var generationFinished: ContinuousClock.Instant?

    static let configured: AnalysisHealthFixture? = {
        guard let value = ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_HISTORY"],
              let count = Int(value), (0...200_000).contains(count) else { return nil }
        let numeric = ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"]
        return AnalysisHealthFixture(
            count: count,
            hasAlternateSource: ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_ALTERNATE_SOURCE"] == "1",
            numeric: numeric == "1" || numeric == "adjusted" || numeric == "categories" || numeric == "older",
            adjusted: numeric == "adjusted",
            categories: numeric == "categories",
            olderHistory: numeric == "older",
            holdsReadForProgress: ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_PENDING_READ"] == "1"
        )
    }()

    init(count: Int, hasAlternateSource: Bool, numeric: Bool, adjusted: Bool, categories: Bool, olderHistory: Bool = false, holdsReadForProgress: Bool) {
        self.count = count
        self.hasAlternateSource = hasAlternateSource
        self.adjusted = adjusted
        self.categories = categories
        self.olderHistory = olderHistory
        self.holdsReadForProgress = holdsReadForProgress
        numericStart = numeric ? Calendar.current.date(byAdding: .day, value: -Self.numericDays(for: count) - (olderHistory ? 90 : 0),
                                                       to: Calendar.current.startOfDay(for: .now)) : nil
    }

    func authorize(_ variables: Set<String>) async throws {
        authorizedTypes.formUnion(variables)
    }

    func releaseInitialRead() {
        initialReadReleased = true
    }

    func contributors(for sampleType: String, recentDays: DateInterval?, timeZone: TimeZone) async throws -> HealthContributorInventory {
        let identifier = HKQuantityTypeIdentifier.restingHeartRate.rawValue
        guard authorizedTypes.contains(sampleType) else { throw HealthReadFailure.queryFailed }
        guard sampleType == identifier, count > 0 else { return HealthContributorInventory(contributors: []) }
        var contributors = [HealthContributorInventory.Entry(contributor: watch, recentDayCount: 0)]
        if hasAlternateSource { contributors.append(.init(contributor: phone, recentDayCount: 0)) }
        return HealthContributorInventory(contributors: contributors, preferredID: watch.id)
    }

    func probe(_ scope: HealthReadScope, days: [DateInterval], limitPerDay: Int) throws -> [HealthObservation] {
        guard authorizedTypes.contains(scope.sampleType) else { throw HealthReadFailure.queryFailed }
        guard scope.sampleType == HKQuantityTypeIdentifier.restingHeartRate.rawValue, let start = numericStart else { return [] }
        let source = scope.contributor == phone.id ? phone : watch
        return days.flatMap { day -> [HealthObservation] in
            let index = Calendar.current.dateComponents([.day], from: start, to: day.start).day ?? -1
            guard index >= 0, index < Self.numericDays(for: count) else { return [] }
            return (0..<min(limitPerDay, count - index * 1_000)).map { offset in
                let time = day.start.addingTimeInterval(Double(8 * 3_600 + offset))
                return HealthObservation(variable: scope.sampleType, record: UUID(), start: time, end: time,
                                         contributor: source, value: .quantity(numericValue(on: index), unit: "count/min"))
            }
        }
    }

    func read(_ scope: HealthReadScope) async throws -> HealthReadBatch {
        let identifier = HKQuantityTypeIdentifier.restingHeartRate.rawValue
        guard authorizedTypes.contains(scope.sampleType) else { throw HealthReadFailure.queryFailed }
        guard scope.sampleType == identifier else { return HealthReadBatch(observations: []) }
        if holdsReadForProgress, hasRead {
            try await Task.sleep(for: .seconds(5))
        } else if holdsReadForProgress {
            let deadline = ContinuousClock.now + .seconds(120)
            while !initialReadReleased {
                guard ContinuousClock.now < deadline else { throw HealthReadFailure.queryFailed }
                try await Task.sleep(for: .milliseconds(50))
            }
            hasRead = true
        }
        let source = scope.contributor == phone.id ? phone : watch
        let count = source == phone ? 2 : count
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let calendar = Calendar.current
        let numericDates = numericStart.map { start in
            (0..<Self.numericDays(for: count)).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        }
        var observations: [HealthObservation] = []
        observations.reserveCapacity(count)
        generationStarted = .now
        for batch in stride(from: 0, to: count, by: 512) {
            for index in batch..<min(batch + 512, count) {
                let day = index / 1_000
                let timestamp = numericDates?[day].addingTimeInterval(Double(8 * 3_600 + index % 1_000))
                    ?? start.addingTimeInterval(Double(index * (source == phone ? 172_800 : 60)))
                let value = numericDates == nil ? 58 : numericValue(on: day)
                let record = UUID(uuid: (
                    source == phone ? 1 : 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                    UInt8(truncatingIfNeeded: index >> 16), UInt8(truncatingIfNeeded: index >> 8), UInt8(truncatingIfNeeded: index)
                ))
                observations.append(HealthObservation(
                    variable: identifier, record: record, start: timestamp, end: timestamp,
                    contributor: source, value: .quantity(value, unit: "count/min")
                ))
            }
            await Task.yield()
        }
        generationFinished = .now
        return HealthReadBatch(observations: observations)
    }

    nonisolated func seedNumericLog(in session: inout HealthAnalysisSession) {
        guard let start = numericStart, session.quantities.isEmpty else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        guard let first = calendar.date(byAdding: .day, value: -1, to: start) else { return }
        let firstDay = LogDay(first, timeZone: calendar.timeZone)
        if categories {
            seedCategoryLog(in: &session, from: first, calendar: calendar)
            return
        }
        let variables = adjusted
            ? [("Training load", "W"), ("Training duration", "min"), ("Training sum", "W")]
            : [("Caffeine", "mg")]
        let olderOutput = olderHistory ? try? session.createQuantity(name: "Water", unit: "mL", defaultText: "0", effectiveDay: firstDay) : nil
        let ids = variables.compactMap { name, unit in
            try? session.createQuantity(name: name, unit: unit, defaultText: "0", effectiveDay: firstDay).id
        }
        guard ids.count == variables.count else { return }
        let countIDs = adjusted ? [("Training effort", "reps"), ("Rare episodes", "episodes")].compactMap { name, unit in
            try? session.createLogVariable(name: name, kind: .count(unit: unit), startDay: firstDay).id
        } : []
        let walk = adjusted ? try? session.createLogVariable(name: "Evening walk", kind: .yesNo, startDay: firstDay) : nil
        let rested = adjusted ? try? session.createLogVariable(name: "Rested", kind: .yesNo, startDay: firstDay) : nil
        let energyLevels = ["Low", "Steady", "High"].map { LogOption(label: $0) }
        let recoveryLevels = ["Rough", "Fair", "Restored"].map { LogOption(label: $0) }
        let energy = adjusted ? try? session.createLogVariable(name: "Daily energy", kind: .rating(energyLevels), startDay: firstDay) : nil
        let recovery = adjusted ? try? session.createLogVariable(name: "Daily recovery", kind: .rating(recoveryLevels), startDay: firstDay) : nil
        let mood = adjusted ? try? session.createLogVariable(name: "Mood stability", kind: .rating(energyLevels), startDay: firstDay) : nil
        let energyPattern = [0, 0, 0, 0, 0, 1, 1, 1, 2, 2]
        let recoveryPattern = [0, 0, 1, 1, 0, 0, 1, 1, 2, 2]
        for index in 0..<Self.numericDays(for: count) {
            guard let date = calendar.date(byAdding: .day, value: index, to: first) else { continue }
            let day = LogDay(date, timeZone: calendar.timeZone)
            let (load, duration, effort) = Self.training(on: index)
            let values = adjusted ? [load, duration, load + duration] : [Self.caffeine(on: index)]
            for (id, value) in zip(ids, values) {
                session.editQuantity(id, on: day, text: String(value))
            }
            if let olderOutput {
                session.editQuantity(olderOutput.id, on: day, text: String(100 + 2 * Self.caffeine(on: index)))
            }
            if let walk, let rested {
                let walked = !index.isMultiple(of: 2)
                session.editTypedValue(walk.id, on: day, value: .yesNo(walked))
                session.editTypedValue(rested.id, on: day, value: .yesNo(walked ? index % 8 != 1 : index % 8 == 2))
            }
            if let energy, let recovery, let mood {
                session.editTypedValue(energy.id, on: day, value: .option(energyLevels[energyPattern[index % 10]].id))
                session.editTypedValue(recovery.id, on: day, value: .option(recoveryLevels[recoveryPattern[index % 10]].id))
                session.editTypedValue(mood.id, on: day, value: .option(energyLevels[index < 3 ? 0 : 1].id))
            }
            for (id, value) in zip(countIDs, [effort, index < 3 ? 1 : 0]) {
                session.editCount(id, on: day, text: String(value))
            }
        }
    }

    private nonisolated func seedCategoryLog(in session: inout HealthAnalysisSession, from first: Date, calendar: Calendar) {
        guard session.logVariables.isEmpty else { return }
        let day = LogDay(first, timeZone: calendar.timeZone)
        let places = ["Trail", "Office", "Studio", "Unused"].map { LogOption(label: $0) }
        let moods = ["Focused", "Relaxed", "Restless"].map { LogOption(label: $0) }
        guard let location = try? session.createLogVariable(name: "Work location", kind: .category(places), startDay: day),
              let mood = try? session.createLogVariable(name: "Evening mood", kind: .category(moods), startDay: day),
              let rare = try? session.createLogVariable(name: "Rare setting", kind: .category(places), startDay: day) else { return }
        let placePattern = [1, 1, 1, 1, 1, 0, 0, 0, 2, 2]
        let moodPattern = [0, 0, 1, 2, 0, 0, 1, 1, 2, 1]
        for index in 0..<Self.numericDays(for: count) {
            guard let date = calendar.date(byAdding: .day, value: index, to: first) else { continue }
            let day = LogDay(date, timeZone: calendar.timeZone)
            session.editTypedValue(location.id, on: day, value: .option(places[placePattern[index % 10]].id))
            session.editTypedValue(mood.id, on: day, value: .option(moods[moodPattern[index % 10]].id))
            session.editTypedValue(rare.id, on: day, value: .option(places[index < 3 ? 0 : 1].id))
        }
    }

    private func numericValue(on day: Int) -> Double {
        guard adjusted else { return 55 + 0.2 * Double(Self.caffeine(on: day)) }
        let (load, duration, effort) = Self.training(on: day)
        return Double(55 - 2 * load + 5 * duration + effort)
    }

    private static func training(on day: Int) -> (Int, Int, Int) {
        let load = day % 8
        let duration = load + day / 8 % 4
        let effort = 2 * duration + load + day / 16 % 3
        return (load, duration, effort)
    }

    private static func numericDays(for count: Int) -> Int { (count + 999) / 1_000 }
    private static func caffeine(on day: Int) -> Int { day % 5 * 10 }
}
#endif
