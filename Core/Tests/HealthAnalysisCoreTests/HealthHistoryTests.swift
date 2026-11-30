import Foundation
import HealthAnalysisCore
import Testing

struct HealthHistoryTests {
    @Test func preparationReadsOnlySelectedTypesAndKeepsContributorGaps() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let second = start.addingTimeInterval(2 * 86_400)
        let scope = HealthReadScope(sampleType: "resting-heart-rate", contributor: "watch")
        let fixture = HistoryFixture(observations: [
            observation("resting-heart-rate", start, "watch"),
            observation("resting-heart-rate", start.addingTimeInterval(86_400), "phone"),
            observation("resting-heart-rate", second, "watch"),
            observation("steps", start, "watch")
        ])
        let history = HealthHistory(reader: fixture)
        let prepared = await history.prepare([scope])

        #expect(await fixture.requests == [scope])
        #expect(prepared[scope]?.status == .available)
        #expect(prepared[scope]?.series["resting-heart-rate"]?.map(\.start) == [start, second])
        #expect(await history.prepare([scope])[scope]?.series["resting-heart-rate"]?.count == 2)
        #expect(await fixture.requests == [scope])
    }

    @Test func aFailedRefreshKeepsSuccessfulHistoryAndReadableEmptyRemainsDistinct() async {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let fixture = HistoryFixture(observations: [observation("steps", start, "watch")])
        let watch = HealthReadScope(sampleType: "steps", contributor: "watch")
        let phone = HealthReadScope(sampleType: "steps", contributor: "phone")
        let history = HealthHistory(reader: fixture)
        let first = await history.prepare([watch, phone])

        #expect(first[watch]?.series["steps"]?.count == 1)
        #expect(first[phone]?.status == .empty)
        await fixture.lock()
        let locked = await history.prepare([watch, phone], refresh: true)
        #expect(locked[watch]?.status == .failed(.locked))
        #expect(locked[watch]?.series["steps"]?.count == 1)
        #expect(locked[phone]?.status == .failed(.locked))
        #expect(locked[phone]?.series.isEmpty == true)
        #expect(await history.cached([watch])[watch]?.status == .available)
    }

    @MainActor
    @Test func sessionSearchesMetadataThenPreparesOnlySelectedFields() async throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let fixture = HistoryFixture(observations: [
            observation("workout/duration", start, "watch"),
            observation("workout/heart-rate", start, "watch")
        ])
        var session = HealthAnalysisSession(
            storeURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            healthCatalog: [
                .init(identifier: "workout/duration", sampleType: "workout", name: "Workout duration", unit: "min", dailySummary: .sum),
                .init(identifier: "workout/heart-rate", sampleType: "workout", name: "Workout heart rate", unit: "count/min", dailySummary: .mean),
                .init(identifier: "steps", sampleType: "steps", name: "Steps", unit: "count", dailySummary: .sum)
            ],
            healthReader: fixture
        )
        let custom = try session.createQuantity(
            name: "Workout duration", unit: "min", defaultText: "0", effectiveDay: session.logDay
        )
        let catalog = session.healthAnalysisVariables + session.customAnalysisVariables
        let matching = AnalysisVariable.matching("workout duration", in: catalog)
        let duration = AnalysisVariable.ID.health("workout/duration")
        let heartRate = AnalysisVariable.ID.health("workout/heart-rate")

        #expect(matching.map(\.id) == [duration, .log(custom.id)])
        #expect(AnalysisVariable.matching("steps", in: catalog).map(\.id) == [.health("steps")])
        #expect(await fixture.requests.isEmpty)
        #expect(await fixture.authorizations.isEmpty)

        let results = await session.prepareHealthHistory(inputs: [.log(custom.id)], output: duration)
        #expect(results.map(\.id) == [duration])
        #expect(results.first?.measurements.count == 1)
        #expect(await fixture.authorizations == [["workout/duration"]])
        #expect(await fixture.requests == [HealthReadScope(sampleType: "workout", fields: ["workout/duration"])])

        let reused = await session.prepareHealthHistory(inputs: [.log(custom.id)], output: duration)
        #expect(reused.first?.measurements == results.first?.measurements)
        #expect(await fixture.requests.count == 1)

        await fixture.lock()
        let locked = await session.prepareHealthHistory(inputs: [duration], output: heartRate, refresh: true)
        #expect(locked.map(\.failure) == [.locked, .locked])
        #expect(locked.map { $0.measurements.count } == [1, 0])
    }

    private func observation(_ variable: String, _ date: Date, _ contributor: String) -> HealthObservation {
        HealthObservation(
            variable: variable, record: UUID(), start: date, end: date,
            contributor: .init(id: contributor, name: contributor),
            value: .quantity(58, unit: "count/min")
        )
    }
}

private actor HistoryFixture: HealthHistoryReader {
    private let observations: [HealthObservation]
    private var locked = false
    private(set) var authorizations: [Set<String>] = []
    private(set) var requests: [HealthReadScope] = []

    init(observations: [HealthObservation]) {
        self.observations = observations
    }

    func authorize(_ variables: Set<String>) async throws { authorizations.append(variables) }

    func lock() { locked = true }

    func read(_ scope: HealthReadScope) async throws -> [HealthObservation] {
        requests.append(scope)
        if locked { throw HealthReadFailure.locked }
        return observations.filter {
            (scope.fields?.contains($0.variable) ?? ($0.variable == scope.sampleType))
                && (scope.contributor == nil || $0.contributor.id == scope.contributor)
        }
    }
}
