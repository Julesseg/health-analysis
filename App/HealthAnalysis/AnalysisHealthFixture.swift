#if DEBUG
import Foundation
import HealthAnalysisCore
import HealthKit

actor AnalysisHealthFixture: HealthHistoryReader {
    let count: Int
    private var authorizedTypes = Set<String>()

    static var configured: AnalysisHealthFixture? {
        guard let value = ProcessInfo.processInfo.environment["HEALTH_ANALYSIS_UI_TEST_HISTORY"],
              let count = Int(value), (0...200_000).contains(count) else { return nil }
        return AnalysisHealthFixture(count: count)
    }

    init(count: Int) {
        self.count = count
    }

    func authorize(_ variables: Set<String>) async throws {
        authorizedTypes = variables
    }

    func read(_ scope: HealthReadScope) async throws -> [HealthObservation] {
        let identifier = HKQuantityTypeIdentifier.restingHeartRate.rawValue
        guard authorizedTypes.contains(scope.sampleType) else { throw HealthReadFailure.queryFailed }
        guard scope.sampleType == identifier else { return [] }
        let source = HealthContributor(id: "fixture.watch", name: "Fixture watch")
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var observations: [HealthObservation] = []
        observations.reserveCapacity(count)
        for batch in stride(from: 0, to: count, by: 512) {
            for index in batch..<min(batch + 512, count) {
                let timestamp = start.addingTimeInterval(Double(index * 60))
                observations.append(HealthObservation(
                    variable: identifier, record: UUID(), start: timestamp, end: timestamp,
                    contributor: source, value: .quantity(58, unit: "count/min")
                ))
            }
            await Task.yield()
        }
        return observations
    }
}
#endif
