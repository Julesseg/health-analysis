import Foundation
import HealthAnalysisCore
import Testing

@MainActor
struct DiscoveryTests {
    @Test func boundsLargeHistorySearchAndAllowsLogEditsDuringValidation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DiscoveryHistory(signal: .planted, readingsPerDay: 160)
        let store = directory.appendingPathComponent("DailyLog.json")
        var session = reader.open(store, variables: 16)
        let day = LogDay(reader.now, timeZone: .gmt)
        let field = try session.createQuantity(name: "Today", unit: "m", defaultText: "0", effectiveDay: day)
        let snapshot = session
        let start = ContinuousClock.now
        var validating = false
        var finished = false
        let discovery = Task {
            defer { finished = true }
            return await snapshot.discover(now: reader.now) { phase in
                if case .validating(0, _) = phase { validating = true }
            }
        }
        var largestWakeDelay = Duration.zero
        var logLatency: Duration?
        while !finished {
            let wake = ContinuousClock.now + .milliseconds(10)
            try await Task.sleep(until: wake, clock: .continuous)
            largestWakeDelay = max(largestWakeDelay, wake.duration(to: .now))
            if validating && !finished && logLatency == nil {
                let edit = ContinuousClock.now
                session.selectTab(.log, today: reader.now, timeZone: .gmt)
                session.editQuantity(field.id, on: day, text: "12")
                #expect(session.recordedQuantity(field.id, on: day) == 12)
                logLatency = edit.duration(to: .now)
            }
        }
        let report = await discovery.value
        let latency = try #require(logLatency)
        let signal = AnalysisConfiguration(inputs: [.health("0")], output: .health("1"))
        let suggestion = try #require(report.suggestions.first { $0.configuration == signal })
        #expect(suggestion.run.result.confidence == .high)
        #expect(suggestion.run.result.coverage?.observations == 359)
        #expect(report.suggestions.count <= 3)
        #expect(report.validatedPairs <= 8)
        #expect(report.screenedPairs == 128)
        #expect(await reader.probed.count == 16)
        #expect(await reader.sampleSize == 16 * 56 * 8)
        let reads = await reader.fullReads
        #expect(reads.count == Set(reads).count)
        #expect(latency < .seconds(1))
        print("Discovery fixture: 16 fields × 360 days × 160 measurements; \(await reader.sampleSize) sampled; \(reads.count * 360 * 160) full readings; \(report.screenedPairs) sampled pairs; \(report.validatedPairs) full fits; elapsed \(start.duration(to: .now)); Log save/read \(latency); max 10 ms main-actor wake delay \(largestWakeDelay)")
        let probeCount = await reader.probed.count
        _ = await session.runAnalysis(signal, refresh: true)
        #expect(await reader.probed.count == probeCount)
    }

    @Test func rejectsAnAssociationPlantedOnlyInTheScreeningWindowAmongNullSeries() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DiscoveryHistory(signal: .recentOnly)
        let session = reader.open(directory.appendingPathComponent("DailyLog.json"), variables: 12)
        let report = await session.discover(now: reader.now)
        #expect(report.screenedPairs == 128)
        #expect(report.validatedPairs > 0)
        #expect(report.suggestions.isEmpty)
    }

    @Test func accountsForSearchingAcrossComparisonsBeforeSuggestingTheSameEffect() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DiscoveryHistory(signal: .borderline)
        let small = reader.open(directory.appendingPathComponent("small.json"), variables: 2)
        let wide = reader.open(directory.appendingPathComponent("wide.json"), variables: 16)
        let signal = AnalysisConfiguration(inputs: [.health("0")], output: .health("1"))
        let focused = await small.discover(now: reader.now)
        let broad = await wide.discover(now: reader.now)
        #expect(focused.suggestions.contains { $0.configuration == signal })
        #expect(!broad.suggestions.contains { $0.configuration == signal })
        #expect(await reader.fullReads.filter { $0 == "1" }.count == 2)
    }
}

private actor DiscoveryHistory: DiscoveryHealthReader {
    enum Signal { case planted, recentOnly, borderline }
    private let signal: Signal
    private let readingsPerDay: Int
    private let source = HealthContributor(id: "fixture", name: "Fixture")
    private(set) var probed: [String] = []
    private(set) var fullReads: [String] = []
    private(set) var sampleSize = 0
    nonisolated let now = Date(timeIntervalSince1970: 1_704_067_200 + 360 * 86_400)

    init(signal: Signal, readingsPerDay: Int = 1) {
        self.signal = signal
        self.readingsPerDay = readingsPerDay
    }

    nonisolated func open(_ store: URL, variables: Int) -> HealthAnalysisSession {
        let catalog = (0..<variables).map {
            ImportedHealthVariable(identifier: String($0), sampleType: String($0), name: "Field \($0)", unit: "m", dailySummary: .mean)
        }
        return HealthAnalysisSession(storeURL: store, today: now, timeZone: .gmt, healthCatalog: catalog, healthReader: self)
    }

    func authorize(_ variables: Set<String>) {}
    func contributors(for sampleType: String, recentDays: DateInterval?, timeZone: TimeZone) -> HealthContributorInventory {
        .init(contributors: [.init(contributor: source, recentDayCount: 90)])
    }

    func probe(_ scope: HealthReadScope, days: [DateInterval], limitPerDay: Int) -> [HealthObservation] {
        probed.append(scope.sampleType)
        let sample = days.flatMap { day in
            points(scope.sampleType, day: 360 + Int(day.start.timeIntervalSince(now) / 86_400),
                   count: min(limitPerDay, readingsPerDay))
        }
        sampleSize += sample.count
        return sample
    }

    func read(_ scope: HealthReadScope) -> HealthReadBatch {
        fullReads.append(scope.sampleType)
        return .init(observations: (0..<360).flatMap { points(scope.sampleType, day: $0, count: readingsPerDay) })
    }

    private func points(_ field: String, day: Int, count: Int) -> [HealthObservation] {
        let id = Int(field)!
        let noise = Self.noise(id, day: day)
        let prior = Self.noise(0, day: day - 1)
        let value: Double
        switch (id, signal) {
        case (1, .planted): value = 2 * prior + 0.1 * noise
        case (1, .recentOnly) where day >= 304: value = prior
        case (1, .borderline): value = 0.55 * prior + noise
        default: value = noise
        }
        let start = now.addingTimeInterval(Double((day - 360) * 86_400 + 32_400))
        return (0..<count).map { offset in
            let time = start.addingTimeInterval(Double(offset))
            return .init(variable: field, record: UUID(), start: time, end: time, contributor: source, value: .quantity(value, unit: "m"))
        }
    }

    private static func noise(_ field: Int, day: Int) -> Double {
        var bits = UInt64(1 + field * 1000 + day + 1) &+ 0x9E3779B97F4A7C15
        bits = (bits ^ (bits >> 30)) &* 0xBF58476D1CE4E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D049BB133111EB
        return Double((bits ^ (bits >> 31)) >> 11) / 9_007_199_254_740_992 - 0.5
    }
}
