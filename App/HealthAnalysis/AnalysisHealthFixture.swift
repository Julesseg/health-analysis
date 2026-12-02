#if DEBUG
import Foundation
import HealthAnalysisCore
import HealthKit

actor AnalysisHealthFixture: HealthHistoryReader {
    let count: Int
    let hasAlternateSource: Bool
    nonisolated let numericStart: Date?
    private let watch = HealthContributor(id: "fixture.watch", name: "Fixture watch")
    private let phone = HealthContributor(id: "fixture.phone", name: "Fixture phone")
    private var authorizedTypes = Set<String>()
    private var firstReadDelay: Duration?

    static var configured: AnalysisHealthFixture? {
        guard let value = ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_HISTORY"],
              let count = Int(value), (0...200_000).contains(count) else { return nil }
        let numeric = ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"] == "1"
        return AnalysisHealthFixture(
            count: count,
            hasAlternateSource: ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_ALTERNATE_SOURCE"] == "1",
            numeric: numeric,
            firstReadDelay: ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_PENDING_READ"] == "1" ? .seconds(18) : nil
        )
    }

    init(count: Int, hasAlternateSource: Bool, numeric: Bool, firstReadDelay: Duration?) {
        self.count = count
        self.hasAlternateSource = hasAlternateSource
        self.firstReadDelay = firstReadDelay
        numericStart = numeric ? Calendar.current.date(byAdding: .day, value: -Self.numericDays(for: count),
                                                       to: Calendar.current.startOfDay(for: .now)) : nil
    }

    func authorize(_ variables: Set<String>) async throws {
        authorizedTypes.formUnion(variables)
    }

    func contributors(for sampleType: String, recentDays: DateInterval?, timeZone: TimeZone) async throws -> HealthContributorInventory {
        let identifier = HKQuantityTypeIdentifier.restingHeartRate.rawValue
        guard authorizedTypes.contains(sampleType) else { throw HealthReadFailure.queryFailed }
        guard sampleType == identifier, count > 0 else { return HealthContributorInventory(contributors: []) }
        var contributors = [HealthContributorInventory.Entry(contributor: watch, recentDayCount: 0)]
        if hasAlternateSource { contributors.append(.init(contributor: phone, recentDayCount: 0)) }
        return HealthContributorInventory(contributors: contributors, preferredID: watch.id)
    }

    func read(_ scope: HealthReadScope) async throws -> HealthReadBatch {
        let identifier = HKQuantityTypeIdentifier.restingHeartRate.rawValue
        guard authorizedTypes.contains(scope.sampleType) else { throw HealthReadFailure.queryFailed }
        guard scope.sampleType == identifier else { return HealthReadBatch(observations: []) }
        if let delay = firstReadDelay {
            firstReadDelay = nil
            try await Task.sleep(for: delay)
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
        for batch in stride(from: 0, to: count, by: 512) {
            for index in batch..<min(batch + 512, count) {
                let day = index / 1_000
                let timestamp = numericDates?[day].addingTimeInterval(Double(8 * 3_600 + index % 1_000))
                    ?? start.addingTimeInterval(Double(index * (source == phone ? 172_800 : 60)))
                let value = numericDates == nil ? 58 : 55 + 0.2 * Double(Self.caffeine(on: day))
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
        return HealthReadBatch(observations: observations)
    }

    nonisolated func seedNumericLog(in session: inout HealthAnalysisSession) {
        guard let start = numericStart, session.quantities.isEmpty else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        guard let first = calendar.date(byAdding: .day, value: -1, to: start),
              let quantity = try? session.createQuantity(
                  name: "Caffeine", unit: "mg", defaultText: "0", effectiveDay: LogDay(first, timeZone: calendar.timeZone)
              ) else { return }
        for index in 0..<Self.numericDays(for: count) {
            guard let date = calendar.date(byAdding: .day, value: index, to: first) else { continue }
            session.editQuantity(quantity.id, on: LogDay(date, timeZone: calendar.timeZone), text: String(Self.caffeine(on: index)))
        }
    }

    private static func numericDays(for count: Int) -> Int { (count + 999) / 1_000 }
    private static func caffeine(on day: Int) -> Int { day % 5 * 10 }
}
#endif
