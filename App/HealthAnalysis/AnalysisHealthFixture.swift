#if DEBUG
import Foundation
import HealthAnalysisCore
import HealthKit

actor AnalysisHealthFixture: HealthHistoryReader {
    let count: Int
    let hasAlternateSource: Bool
    private let watch = HealthContributor(id: "fixture.watch", name: "Fixture watch")
    private let phone = HealthContributor(id: "fixture.phone", name: "Fixture phone")
    private var authorizedTypes = Set<String>()

    static var configured: AnalysisHealthFixture? {
        guard let value = ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_HISTORY"],
              let count = Int(value), (0...200_000).contains(count) else { return nil }
        return AnalysisHealthFixture(
            count: count,
            hasAlternateSource: ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_ALTERNATE_SOURCE"] == "1"
        )
    }

    init(count: Int, hasAlternateSource: Bool) {
        self.count = count
        self.hasAlternateSource = hasAlternateSource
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
        let source = scope.contributor == phone.id ? phone : watch
        let count = source == phone ? 2 : count
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var observations: [HealthObservation] = []
        observations.reserveCapacity(count)
        for batch in stride(from: 0, to: count, by: 512) {
            for index in batch..<min(batch + 512, count) {
                let timestamp = start.addingTimeInterval(Double(index * (source == phone ? 172_800 : 60)))
                let record = UUID(uuid: (
                    source == phone ? 1 : 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                    UInt8(truncatingIfNeeded: index >> 16), UInt8(truncatingIfNeeded: index >> 8), UInt8(truncatingIfNeeded: index)
                ))
                observations.append(HealthObservation(
                    variable: identifier, record: record, start: timestamp, end: timestamp,
                    contributor: source, value: .quantity(58, unit: "count/min")
                ))
            }
            await Task.yield()
        }
        return HealthReadBatch(observations: observations)
    }
}
#endif
