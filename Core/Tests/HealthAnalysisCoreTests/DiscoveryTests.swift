import Foundation
import HealthAnalysisCore
import Testing

@MainActor
struct DiscoveryTests {
    @Test func fullSearchStreamsOlderAssociationsAndStopsBeforeReadingTheNextCategory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DiscoveryHistory(signal: .olderOnly)
        let session = reader.open(directory.appendingPathComponent("DailyLog.json"), variables: 4)
        let ordinary = await session.discover(now: reader.now)
        #expect(ordinary.suggestions.isEmpty)
        #expect(await reader.fullReads.isEmpty)

        var published: [AnalysisConfiguration] = []
        let result = await session.discoverFullHistory(now: reader.now) { partial in
            if partial.suggestions.count > published.count {
                #expect(partial.suggestions.count == published.count + 1)
                published = partial.suggestions.map(\.configuration)
            }
        }
        let targets = ["1", "2"].map { AnalysisConfiguration(inputs: [.health("0")], output: .health($0)) }
        #expect(published == targets)
        #expect(result.suggestions.map(\.configuration) == targets)
        #expect(await reader.fullReads == ["0", "1", "2"])
        #expect(await reader.authorizations.isEmpty)
        #expect(await reader.categoryAuthorizations.isEmpty)
        let first = try #require(result.suggestions.first)
        let saved = try await session.saveAnalysis(title: "Older association", configuration: first.configuration, run: first.run)
        #expect(session.savedAnalyses?.first { $0.id == saved }?.lastRun?.result.confidence == .high)
    }

    @Test func expandingQuickResultsKeepsThemAndStreamsTwoNewPairs() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DiscoveryHistory(signal: .olderOnly)
        var session = reader.open(directory.appendingPathComponent("DailyLog.json"), variables: 4)
        let first = reader.now.addingTimeInterval(-56 * 86_400)
        let start = LogDay(first, timeZone: .gmt)
        let a = try session.createQuantity(name: "Water", unit: "mL", defaultText: "0", effectiveDay: start)
        let b = try session.createQuantity(name: "Tea", unit: "mL", defaultText: "0", effectiveDay: start)
        for i in 0..<56 {
            let day = LogDay(first.addingTimeInterval(Double(i * 86_400)), timeZone: .gmt)
            session.editQuantity(a.id, on: day, text: String(i % 7))
            session.editQuantity(b.id, on: day, text: String(2 * (i % 7)))
        }
        let quick = await session.discover(now: reader.now)
        let initial = quick.suggestions
        #expect(!initial.isEmpty)
        var publishedCounts: [Int] = []
        let full = await session.discoverFullHistory(now: reader.now, keeping: initial) { partial in
            #expect(partial.suggestions.prefix(initial.count).map(\.id) == initial.map(\.id))
            if publishedCounts.last != partial.suggestions.count { publishedCounts.append(partial.suggestions.count) }
        }
        let newPairs = full.suggestions.dropFirst(initial.count).map { $0.configuration.variables }
        #expect(publishedCounts == [initial.count, initial.count + 1, initial.count + 2])
        #expect(Set(newPairs).count == 2)
        #expect(Set(newPairs).isDisjoint(with: initial.map { $0.configuration.variables }))
        #expect(full.suggestions.prefix(initial.count).map(\.run.completedAt) == initial.map(\.run.completedAt))
        #expect(await reader.fullReads == ["0", "1", "2"])
    }

    @Test func sameDayHealthAssociationSurvivesSavingReopeningAndRefreshing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = DiscoveryHistory(signal: .sameDay)
        let session = reader.open(store, variables: 2)
        let quick = await session.discover(now: reader.now)
        let full = await session.discoverFullHistory(now: reader.now)
        let question = AnalysisConfiguration(inputs: [.health("0")], output: .health("1"), timing: .sameDay)
        #expect(quick.suggestions.map(\.configuration) == [question])
        #expect(full.suggestions.map(\.configuration) == [question])
        let suggestion = try #require(full.suggestions.first)
        let id = try await session.saveAnalysis(title: "Daily values", configuration: question, run: suggestion.run)
        let reopened = reader.open(store, variables: 2)
        await reopened.openSavedAnalyses()
        #expect(reopened.savedAnalyses?.first?.configuration == question)
        await reopened.refreshSavedAnalysis(id)
        let refreshed = try #require(reopened.savedAnalyses?.first?.lastRun)
        #expect(refreshed.completedAt > suggestion.run.completedAt)
        #expect(refreshed.result.coverage?.observations == 360)
        #expect(abs(try #require(refreshed.result.effects.first).estimate - 2) < 1e-8)
        let data = try #require(refreshed.result.export).jsonData()
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["timing"] as? String == "sameDay")
        let rows = try #require(json["rows"] as? [[String: Any]])
        #expect(rows.count == 360)
        #expect(rows.allSatisfy { ($0["inputDay"] as? NSDictionary)?.isEqual($0["outputDay"]) == true })
        let legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(question)) as? [String: Any] ?? [:]
        let previous = try JSONDecoder().decode(AnalysisConfiguration.self, from: JSONSerialization.data(withJSONObject: legacy.filter { $0.key != "timing" }))
        #expect(previous == AnalysisConfiguration(inputs: question.inputs, output: question.output))
        let orderedRun = await reopened.runAnalysis(previous)
        #expect(orderedRun.result.coverage?.observations == 359)
        await #expect(throws: SavedAnalysisError.resultMismatch) {
            try await reopened.saveAnalysis(title: "Different days", configuration: previous, run: refreshed)
        }
    }

    @Test func stoppingFullSearchKeepsThePublishedResultAndSkipsFurtherReads() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DiscoveryHistory(signal: .olderOnly)
        let session = reader.open(directory.appendingPathComponent("DailyLog.json"), variables: 4)
        let search = Task {
            await session.discoverFullHistory(now: reader.now) { partial in
                if !partial.suggestions.isEmpty { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let result = await search.value
        #expect(result.suggestions.count == 1)
        #expect(await reader.fullReads == ["0", "1"])
    }

    @Test func oppositeDirectionsOfAnOlderLogAssociationUseOneResultSlot() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        var session = HealthAnalysisSession(storeURL: directory.appendingPathComponent("DailyLog.json"), today: now, timeZone: .gmt)
        let first = now.addingTimeInterval(-190 * 86_400)
        let start = LogDay(first, timeZone: .gmt)
        let caffeine = try session.createQuantity(name: "Caffeine", unit: "mg", defaultText: "0", effectiveDay: start)
        let water = try session.createQuantity(name: "Water", unit: "mL", defaultText: "0", effectiveDay: start)
        for i in 0..<100 {
            let day = LogDay(first.addingTimeInterval(Double(i * 86_400)), timeZone: .gmt)
            let value = i % 5 * 10
            session.editQuantity(caffeine.id, on: day, text: String(value))
            session.editQuantity(water.id, on: day, text: String(100 + 2 * value))
        }
        let recent = await session.discover(now: now)
        #expect(recent.suggestions.isEmpty)
        let full = await session.discoverFullHistory(now: now)
        #expect(full.suggestions.count == 1)
        #expect(full.suggestions.first?.run.result.coverage?.observations == 100)
    }

    @Test func stoppingDuringAFullHistoryReadCancelsTheReader() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (started, reading) = AsyncStream<Void>.makeStream()
        var readCancelled = false
        let reader = DiscoveryHistory(signal: .olderOnly) {
            reading.yield(())
            reading.finish()
            defer { readCancelled = Task.isCancelled }
            try await Task.sleep(for: .seconds(10))
        }
        let session = reader.open(directory.appendingPathComponent("DailyLog.json"), variables: 4)
        let search = Task { await session.discoverFullHistory(now: reader.now) }
        for await _ in started { search.cancel() }
        let report = await search.value
        #expect(readCancelled)
        #expect(report.validatedPairs == 0)
        #expect(await reader.fullReads == ["0"])
    }

    @Test func fullSearchExhaustsUnrelatedHistoriesWithoutSuggestingThem() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DiscoveryHistory(signal: .null)
        let session = reader.open(directory.appendingPathComponent("DailyLog.json"), variables: 13)
        let report = await session.discoverFullHistory(now: reader.now)
        let previousDayComparisons = 13 * 12
        let sameDayComparisons = previousDayComparisons / 2
        let expectedComparisons = previousDayComparisons + sameDayComparisons
        #expect(report.validatedPairs == expectedComparisons)
        #expect(report.suggestions.isEmpty)
        #expect(await reader.fullReads.count == 13)
    }

    @Test func discoversWithExistingAccessWithoutRequestingMoreRecords() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DiscoveryHistory(signal: .planted)
        let catalog = ["0", "1", "visionPrescription"].map {
            ImportedHealthVariable(identifier: $0, sampleType: $0, name: $0, unit: "m", dailySummary: .mean)
        }
        let session = HealthAnalysisSession(storeURL: directory.appendingPathComponent("DailyLog.json"), today: reader.now,
                                            timeZone: .gmt, healthCatalog: catalog, healthReader: reader)
        let report = await session.discover(now: reader.now)
        let target = AnalysisConfiguration(inputs: [.health("0")], output: .health("1"))
        #expect(report.suggestions.contains { $0.configuration == target })
        #expect(Set(await reader.fullReads) == ["0", "1"])
        #expect(await reader.authorizations.isEmpty)
        #expect(await reader.categoryAuthorizations.isEmpty)

        _ = try await session.healthSourceOptions(for: "visionPrescription", now: reader.now)
        #expect(await reader.categoryAuthorizations == ["visionPrescription"])
    }

    @Test func boundsLargeHistorySearchAndAllowsLogEditsDuringValidation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var loadingFullHistory = false
        let reader = DiscoveryHistory(signal: .planted, readingsPerDay: 160) { loadingFullHistory = true }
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
                if case let .validating(done, total) = phase { validating = done < total }
            }
        }
        var largestWakeDelay = Duration.zero
        var logLatency: Duration?
        while !finished {
            let wake = ContinuousClock.now + .milliseconds(10)
            try await Task.sleep(until: wake, clock: .continuous)
            largestWakeDelay = max(largestWakeDelay, wake.duration(to: .now))
            if validating && loadingFullHistory && !finished && logLatency == nil {
                let edit = ContinuousClock.now
                session.selectTab(.log, today: reader.now, timeZone: .gmt)
                session.editQuantity(field.id, on: day, text: "12")
                #expect(session.recordedQuantity(field.id, on: day) == 12)
                logLatency = edit.duration(to: .now)
            }
        }
        let report = await discovery.value
        let latency = try #require(logLatency)
        #expect(reader.open(store, variables: 16).recordedQuantity(field.id, on: day) == 12)
        let signal = AnalysisConfiguration(inputs: [.health("0")], output: .health("1"))
        let suggestion = try #require(report.suggestions.first { $0.configuration == signal })
        #expect(suggestion.run.result.confidence == .high)
        #expect(suggestion.run.result.coverage?.observations == 359)
        #expect(report.suggestions.count <= 3)
        #expect(report.validatedPairs == 8)
        #expect(report.screenedPairs == 128)
        #expect(await reader.probed.count == 16)
        #expect(await reader.sampleSize == 16 * 56 * 8)
        let reads = await reader.fullReads
        #expect(reads.count == Set(reads).count)
        #expect(latency < .seconds(1))
        print("Discovery fixture: 16 fields × 360 days × 160 measurements; \(await reader.sampleSize) sampled; \(reads.count * 360 * 160) full readings; \(report.screenedPairs) sampled pairs; \(report.validatedPairs) full fits; elapsed \(start.duration(to: .now)); Log save/read \(latency); max 10 ms main-actor wake delay \(largestWakeDelay)")
    }

    @Test func checksWeakSampledEffectsAgainstFullHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = DiscoveryHistory(signal: .weakRecent)
        let session = reader.open(directory.appendingPathComponent("DailyLog.json"), variables: 2)
        let report = await session.discover(now: reader.now)
        #expect(report.screenedPairs == 3)
        #expect(report.validatedPairs == 3)
        #expect(Set(await reader.fullReads) == ["0", "1"])
        let target = AnalysisConfiguration(inputs: [.health("0")], output: .health("1"))
        #expect(report.suggestions.map(\.configuration) == [target])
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

    @Test func measuresSelectionAcrossRepeatedDependentNullAndPlantedFamilies() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = AnalysisConfiguration(inputs: [.health("0")], output: .health("1"))
        var nullFamiliesSelected = 0
        var nullFits = 0
        var plantedSelected = 0
        var borderlineSelected = 0
        for seed in 1...6 {
            for signal in [DiscoveryHistory.Signal.null, .planted, .borderline] {
                let reader = DiscoveryHistory(signal: signal, dependentSeed: seed)
                let session = reader.open(directory.appendingPathComponent("\(seed)-\(signal).json"), variables: 8)
                let report = await session.discover(now: reader.now)
                let selected = report.suggestions.contains { $0.configuration == target }
                switch signal {
                case .null:
                    nullFits += report.validatedPairs
                    if !report.suggestions.isEmpty { nullFamiliesSelected += 1 }
                case .planted: if selected { plantedSelected += 1 }
                case .borderline: if selected { borderlineSelected += 1 }
                case .sameDay, .recentOnly, .weakRecent, .olderOnly: break
                }
            }
        }
        print("Dependent families (6 seeds, 8 variables, 360 days): null families selected \(nullFamiliesSelected), null full fits \(nullFits), planted target selected \(plantedSelected), borderline target selected \(borderlineSelected)")
        #expect(nullFits > 0)
        #expect(nullFamiliesSelected == 0)
        #expect(plantedSelected == 6)
        #expect(borderlineSelected < plantedSelected)
    }
}

private actor DiscoveryHistory: DiscoveryHealthReader {
    enum Signal { case sameDay, null, planted, recentOnly, weakRecent, borderline, olderOnly }
    private let dependentSeed: Int?
    private let startedFullRead: (@MainActor @Sendable () async throws -> Void)?
    private let signal: Signal
    private let readingsPerDay: Int
    private let source = HealthContributor(id: "fixture", name: "Fixture")
    private(set) var probed: [String] = []
    private(set) var fullReads: [String] = []
    private(set) var sampleSize = 0
    private(set) var authorizations: [Set<String>] = []
    private(set) var categoryAuthorizations: [String] = []
    nonisolated let now = Date(timeIntervalSince1970: 1_704_067_200 + 360 * 86_400)

    init(signal: Signal, readingsPerDay: Int = 1, dependentSeed: Int? = nil,
         startedFullRead: (@MainActor @Sendable () async throws -> Void)? = nil) {
        self.startedFullRead = startedFullRead
        self.dependentSeed = dependentSeed
        self.signal = signal
        self.readingsPerDay = readingsPerDay
    }

    nonisolated func open(_ store: URL, variables: Int) -> HealthAnalysisSession {
        let catalog = (0..<variables).map {
            ImportedHealthVariable(identifier: String($0), sampleType: String($0), name: "Field \($0)", unit: "m", dailySummary: .mean)
        }
        return HealthAnalysisSession(storeURL: store, today: now, timeZone: .gmt, healthCatalog: catalog, healthReader: self)
    }

    func authorize(_ variables: Set<String>) { authorizations.append(variables) }
    func authorizeCategory(_ sampleType: String) { categoryAuthorizations.append(sampleType) }
    func contributors(for sampleType: String, recentDays: DateInterval?, timeZone: TimeZone) -> HealthContributorInventory {
        .init(contributors: sampleType == "visionPrescription" ? [] : [.init(contributor: source, recentDayCount: 90)])
    }

    func probe(_ scope: HealthReadScope, days: [DateInterval], limitPerDay: Int) -> [HealthObservation] {
        probed.append(scope.sampleType)
        if signal == .olderOnly { return [] }
        let sample = days.flatMap { day in
            points(scope.sampleType, day: 360 + Int(day.start.timeIntervalSince(now) / 86_400),
                   count: min(limitPerDay, readingsPerDay))
        }
        sampleSize += sample.count
        return sample
    }

    func read(_ scope: HealthReadScope) async throws -> HealthReadBatch {
        fullReads.append(scope.sampleType)
        var observations = points(scope.sampleType, day: 0, count: readingsPerDay)
        if fullReads.count == 1 { try await startedFullRead?() }
        observations.reserveCapacity(360 * readingsPerDay)
        for day in 1..<360 {
            observations += points(scope.sampleType, day: day, count: readingsPerDay)
        }
        return .init(observations: observations)
    }

    private func points(_ field: String, day: Int, count: Int) -> [HealthObservation] {
        let id = Int(field)!
        let noise = series(id, day: day)
        let prior = series(0, day: day - 1)
        let value: Double
        switch (id, signal) {
        case (1, .olderOnly), (2, .olderOnly): value = 2 * prior + 0.1 * noise
        case (1, .sameDay): value = 2 * series(0, day: day)
        case (1, .planted): value = 2 * prior + 0.1 * noise
        case (1, .recentOnly) where day >= 304: value = prior
        case (1, .weakRecent): value = day >= 304 ? 0.2 * prior + noise : 2 * prior + 0.1 * noise
        case (1, .borderline): value = 0.55 * prior + noise
        default: value = noise
        }
        let start = now.addingTimeInterval(Double((day - 360) * 86_400 + 32_400))
        if signal == .olderOnly && day >= 304 { return [] }
        return (0..<count).map { offset in
            let time = start.addingTimeInterval(Double(offset))
            return .init(variable: field, record: UUID(), start: time, end: time, contributor: source, value: .quantity(value, unit: "m"))
        }
    }

    private func series(_ field: Int, day: Int) -> Double {
        guard let dependentSeed else { return Self.noise(field, day: day) }
        return (0..<4).reduce(0) { $0 + Self.noise(field + dependentSeed * 16, day: day - $1) } / 4
    }

    private static func noise(_ field: Int, day: Int) -> Double {
        var bits = UInt64(1 + field * 1000 + day + 1) &+ 0x9E3779B97F4A7C15
        bits = (bits ^ (bits >> 30)) &* 0xBF58476D1CE4E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D049BB133111EB
        return Double((bits ^ (bits >> 31)) >> 11) / 9_007_199_254_740_992 - 0.5
    }
}
