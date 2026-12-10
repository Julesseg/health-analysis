import Foundation
import HealthAnalysisCore
import Testing

struct HealthHistoryTests {
    @MainActor
    @Test(arguments: [Set<String>(), ["steps"]])
    func skippingFirstUseSetupKeepsTheWholeCatalogWithoutReadingHistory(sharedFields: Set<String>) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let measurements = [observation("steps", .now, "phone"), observation("workout/duration", .now, "watch")]
        let fixture = HistoryFixture(observations: measurements.filter { sharedFields.contains($0.variable) })
        let catalog: [ImportedHealthVariable] = [
            .init(identifier: "steps", sampleType: "steps", name: "Steps", unit: "count", dailySummary: .sum),
            .init(identifier: "workout/duration", sampleType: "workout", name: "Workout duration", unit: "min", dailySummary: .sum),
            .init(identifier: "workout/heart-rate", sampleType: "workout", name: "Workout heart rate", unit: "count/min", dailySummary: .mean)
        ]
        func open() -> HealthAnalysisSession {
            HealthAnalysisSession(storeURL: directory.appendingPathComponent("DailyLog.json"), healthCatalog: catalog, healthReader: fixture)
        }

        var session = open()
        #expect(session.needsFirstUseSetup)
        #expect(await fixture.authorizations.isEmpty)
        try await session.requestHealthAccess()
        try session.finishFirstUseSetup()

        #expect(!session.needsFirstUseSetup)
        let reopened = open()
        #expect(!reopened.needsFirstUseSetup)
        #expect(reopened.tab == .analysis)
        #expect(reopened.customAnalysisVariables.isEmpty)
        #expect(AnalysisVariable.matching("workout", in: reopened.healthAnalysisVariables).count == 2)
        #expect(await fixture.authorizations == [["steps", "workout/duration", "workout/heart-rate"]])
        #expect(await fixture.categoryAuthorizations.isEmpty)
        #expect(await fixture.sourceRequests.isEmpty)
        #expect(await fixture.requests.isEmpty)

        let history = await reopened.prepareHealthHistory(inputs: [.health("steps")], output: .health("workout/duration"))
        #expect(history.map(\.status) == [sharedFields.contains("steps") ? .available : .empty, .empty])
    }

    @MainActor
    @Test func sessionResolvesOneContributorLazilyAndKeepsThatChoiceWhenReopened() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let old = now.addingTimeInterval(-120 * 86_400)
        let yesterday = now.addingTimeInterval(-86_400)
        let fixture = HistoryFixture(observations: [
            observation("sdnn", old, "watch"), observation("sdnn", now, "watch"),
            observation("sdnn", yesterday, "phone"), observation("sdnn", now, "phone"),
            observation("rmssd", now, "watch"), observation("rmssd", now.addingTimeInterval(-30), "watch"),
            observation("rmssd", now.addingTimeInterval(-60), "watch"), observation("rmssd", yesterday, "phone"),
            observation("rmssd", now, "phone")
        ], preferred: ["sdnn": "watch"])
        let catalog: [ImportedHealthVariable] = [
            .init(identifier: "sdnn", sampleType: "sdnn", name: "HRV (SDNN)", unit: "ms", dailySummary: .mean),
            .init(identifier: "rmssd", sampleType: "rmssd", name: "HRV (RMSSD)", unit: "ms", dailySummary: .mean)
        ]
        let sdnn = AnalysisVariable.ID.health("sdnn")
        let rmssd = AnalysisVariable.ID.health("rmssd")
        func open() -> HealthAnalysisSession {
            HealthAnalysisSession(storeURL: directory.appendingPathComponent("DailyLog.json"),
                                  healthCatalog: catalog, healthReader: fixture)
        }

        let session = open()
        #expect(session.healthSourceCategories.map(\.name) == ["HRV (RMSSD)", "HRV (SDNN)"])
        #expect(await fixture.sourceRequests.isEmpty)
        let result = await session.prepareHealthHistory(inputs: [sdnn], output: rmssd, now: now)
        #expect(result[0].measurements.map(\.start) == [old, now])
        #expect(result[0].measurements.map(\.contributor.id) == ["watch", "watch"])
        #expect(result[1].measurements.map(\.contributor.id) == ["phone", "phone"])

        await fixture.setPreferred(["sdnn": "phone"])
        let returningSession = open()
        #expect(!returningSession.needsFirstUseSetup)
        let reopened = await returningSession.prepareHealthHistory(inputs: [sdnn], output: rmssd, refresh: true, now: now)
        #expect(reopened[0].measurements == result[0].measurements)
        #expect(await fixture.sourceRequests.sorted() == ["rmssd", "sdnn"])
    }

    @MainActor
    @Test func switchingSourceRebuildsTheWholeCategoryWithoutFillingItsGaps() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let old = now.addingTimeInterval(-120 * 86_400)
        let yesterday = now.addingTimeInterval(-86_400)
        let fixture = HistoryFixture(observations: [
            observation("workout/duration", yesterday, "watch"), observation("workout/heart-rate", yesterday, "watch"),
            observation("workout/duration", old, "phone"), observation("workout/duration", now, "phone"),
            observation("workout/heart-rate", old, "phone"), observation("workout/heart-rate", now, "phone"),
            observation("steps", yesterday, "watch")
        ], preferred: ["workout": "watch"])
        let catalog: [ImportedHealthVariable] = [
            .init(identifier: "workout/duration", sampleType: "workout", name: "Workout duration", unit: "min", dailySummary: .sum),
            .init(identifier: "workout/heart-rate", sampleType: "workout", name: "Workout heart rate", unit: "count/min", dailySummary: .mean),
            .init(identifier: "steps", sampleType: "steps", name: "Steps", unit: "count", dailySummary: .sum)
        ]
        func open() -> HealthAnalysisSession {
            HealthAnalysisSession(storeURL: directory.appendingPathComponent("DailyLog.json"),
                                  healthCatalog: catalog, healthReader: fixture)
        }
        let session = open()
        let options = try await session.healthSourceOptions(for: "workout", now: now)
        #expect(options.selected?.id == "watch")
        #expect(options.contributors.map(\.id) == ["phone", "watch"])
        #expect(await fixture.requests.isEmpty)

        let duration = AnalysisVariable.ID.health("workout/duration")
        let heartRate = AnalysisVariable.ID.health("workout/heart-rate")
        let before = await session.prepareHealthHistory(inputs: [], output: duration, now: now)
        #expect(before.first?.measurements.map(\.start) == [yesterday])
        await fixture.lock()
        #expect(try await session.selectHealthContributor("phone", for: "workout", now: now) == .failed(.locked))
        let failedSwitch = await open().prepareHealthHistory(inputs: [], output: duration, now: now)
        #expect(failedSwitch.first?.status == .failed(.locked))
        #expect(failedSwitch.first?.measurements.isEmpty == true)
        await fixture.unlock()
        let retry = try await open().healthSourceOptions(for: "workout", now: now)
        #expect(retry.selected?.id == "phone")
        #expect(retry.lastRefreshStatus == .failed(.locked))
        #expect(try await session.selectHealthContributor("phone", for: "workout", now: now) == .available)
        #expect(await fixture.requests.last == HealthReadScope(sampleType: "workout", contributor: "phone"))

        let after = await session.prepareHealthHistory(inputs: [duration], output: heartRate, now: now)
        #expect(after.map { $0.measurements.map(\.start) } == [[old, now], [old, now]])
        #expect(await fixture.requests.count == 4)
        #expect(await fixture.sourceRequests == ["workout", "workout"])
        let reopened = try await open().healthSourceOptions(for: "workout", now: now)
        #expect(reopened.selected?.id == "phone")
    }

    @MainActor
    @Test func sessionReconcilesRecordIdentityAndKeepsDurableHistoryUntilThereIsEvidenceOfDeletion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let first = observation("steps", now.addingTimeInterval(-86_400), "watch")
        let second = observation("steps", now, "watch")
        let corrected = HealthObservation(
            variable: second.variable, record: second.record, start: second.start, end: second.end,
            contributor: second.contributor, value: .quantity(321, unit: "count")
        )
        let fixture = HistoryFixture(observations: [first, second, second])
        let steps = AnalysisVariable.ID.health("steps")
        func open() -> HealthAnalysisSession {
            HealthAnalysisSession(
                storeURL: directory.appendingPathComponent("DailyLog.json"),
                healthCatalog: [.init(identifier: "steps", sampleType: "steps", name: "Steps", unit: "count", dailySummary: .sum)],
                healthReader: fixture
            )
        }

        let initial = try #require(await open().prepareHealthHistory(inputs: [], output: steps, now: now).first)
        #expect(initial.measurements == [first, second])
        #expect(initial.status == .available)
        #expect(initial.lastSuccessfulRead != nil)

        let session = open()
        let reused = await session.prepareHealthHistory(inputs: [], output: steps, now: now)
        #expect(reused.first?.measurements == initial.measurements)
        #expect(await fixture.requests.count == 1)

        await fixture.lock()
        let failed = await session.prepareHealthHistory(inputs: [], output: steps, refresh: true, now: now)
        #expect(failed.first?.status == .failed(.locked))
        #expect(failed.first?.measurements == initial.measurements)
        #expect(failed.first?.lastSuccessfulRead == initial.lastSuccessfulRead)

        await fixture.replaceRead(observations: [])
        let empty = await open().prepareHealthHistory(inputs: [], output: steps, now: now)
        #expect(empty.first?.status == .empty)
        #expect(empty.first?.measurements == initial.measurements)
        #expect(empty.first?.lastSuccessfulRead == initial.lastSuccessfulRead)

        await fixture.replaceRead(observations: [corrected, corrected], deletedRecords: [first.record])
        let updated = await session.prepareHealthHistory(inputs: [], output: steps, refresh: true, now: now)
        #expect(updated.first?.measurements == [corrected])

        await fixture.replaceRead(observations: [], deletedRecords: [second.record])
        let deleted = await open().prepareHealthHistory(inputs: [], output: steps, refresh: true, now: now)
        #expect(deleted.first?.measurements.isEmpty == true)
        let afterReopening = await open().prepareHealthHistory(inputs: [], output: steps, now: now)
        #expect(afterReopening.first?.measurements.isEmpty == true)
        #expect(await fixture.requests.count == 5)

        let nextDay = now.addingTimeInterval(86_400)
        let newest = observation("steps", nextDay, "watch")
        await fixture.replaceRead(observations: [newest])
        let nextAnalysis = await open().prepareHealthHistory(inputs: [], output: steps, now: nextDay)
        #expect(nextAnalysis.first?.measurements == [newest])
        #expect(await fixture.requests.count == 6)
    }

    @MainActor
    @Test func aRefreshOnlyMarksFieldsWithReadEvidenceAsCurrent() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let yesterday = Date(timeIntervalSince1970: 1_700_000_000)
        let today = yesterday.addingTimeInterval(86_400)
        let earlierDuration = observation("workout/duration", yesterday, "watch")
        let earlierHeartRate = observation("workout/heart-rate", yesterday, "watch")
        let laterDuration = observation("workout/duration", today, "watch")
        let fixture = HistoryFixture(observations: [earlierDuration, earlierHeartRate])
        let session = HealthAnalysisSession(
            storeURL: directory.appendingPathComponent("DailyLog.json"),
            healthCatalog: [
                .init(identifier: "workout/duration", sampleType: "workout", name: "Workout duration", unit: "min", dailySummary: .sum),
                .init(identifier: "workout/heart-rate", sampleType: "workout", name: "Workout heart rate", unit: "count/min", dailySummary: .mean)
            ],
            healthReader: fixture
        )
        let duration = AnalysisVariable.ID.health("workout/duration")
        let heartRate = AnalysisVariable.ID.health("workout/heart-rate")
        _ = await session.prepareHealthHistory(inputs: [duration], output: heartRate, now: yesterday)
        await fixture.replaceRead(observations: [laterDuration])
        _ = await session.prepareHealthHistory(inputs: [], output: duration, now: today)
        let mixed = await session.prepareHealthHistory(inputs: [duration], output: heartRate, now: today)
        #expect(await fixture.requests.count == 3)
        #expect(mixed.map(\.measurements) == [[laterDuration], [earlierHeartRate]])
        #expect(mixed.map(\.status) == [.available, .empty])
        #expect(mixed.map(\.lastSuccessfulRead) == [today, yesterday])
    }

    @MainActor
    @Test func aSourceChangeWhileAnotherCategoryIsReadingCannotReturnTheOldSource() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let watch = observation("heart", now, "watch")
        let phone = observation("heart", now, "phone")
        let steps = observation("steps", now, "watch")
        let fixture = HistoryFixture(observations: [watch, phone, steps], preferred: ["heart": "watch"])
        let session = HealthAnalysisSession(
            storeURL: directory.appendingPathComponent("DailyLog.json"),
            healthCatalog: [
                .init(identifier: "heart", sampleType: "heart", name: "Heart rate", unit: "count/min", dailySummary: .mean),
                .init(identifier: "steps", sampleType: "steps", name: "Steps", unit: "count", dailySummary: .sum)
            ],
            healthReader: fixture
        )
        _ = try await session.healthSourceOptions(for: "heart", now: now)
        await fixture.blockRead(for: "steps")
        let running = Task {
            await session.prepareHealthHistory(inputs: [.health("heart")], output: .health("steps"), now: now)
        }
        await fixture.waitForBlockedRead()
        #expect(try await session.selectHealthContributor("phone", for: "heart", now: now) == .available)
        await fixture.resumeBlockedRead()
        #expect(await running.value.map(\.measurements) == [[phone], [steps]])
    }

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
            observation("workout/heart-rate", start, "watch"),
            observation("steps", start, "watch")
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
        #expect(await fixture.requests == [HealthReadScope(sampleType: "workout", contributor: "watch", fields: ["workout/duration"])])

        let reused = await session.prepareHealthHistory(inputs: [.log(custom.id)], output: duration)
        #expect(reused.first?.measurements == results.first?.measurements)
        #expect(await fixture.requests.count == 1)

        await fixture.lock()
        let locked = await session.prepareHealthHistory(inputs: [duration], output: heartRate, refresh: true)
        #expect(locked.map(\.failure) == [.locked, .locked])
        #expect(locked.map { $0.measurements.count } == [1, 0])

        await fixture.unlock()
        await fixture.denyCategoryAuthorization(for: "workout")
        let denied = await session.prepareHealthHistory(inputs: [duration], output: .health("steps"), refresh: true)
        #expect(denied.map(\.status) == [.failed(.unavailable), .available])
        #expect(denied.map { $0.measurements.count } == [1, 1])
    }

    @MainActor
    @Test func firstUseAfterLocalMidnightRefreshesOnlySavedQuestionsAndSharesCategoryReads() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let beforeMidnight = Date(timeIntervalSince1970: 1_704_067_200 + 14 * 3600 + 59 * 60)
        let fixture = HistoryFixture(observations: [observation("workout/duration", beforeMidnight, "watch"),
                                                    observation("workout/pulse", beforeMidnight, "watch")])
        func open() -> HealthAnalysisSession {
            HealthAnalysisSession(storeURL: directory.appendingPathComponent("log.json"), timeZone: zone, healthCatalog:
                ["workout/duration", "workout/pulse", "steps"].map { field in
                    .init(identifier: field, sampleType: String(field.split(separator: "/")[0]), name: field, unit: "count", dailySummary: .mean)
                }, healthReader: fixture)
        }
        var session = open()
        let input = try session.createQuantity(name: "Coffee", unit: "cups", defaultText: "0", effectiveDay: session.logDay)
        for field in ["workout/duration", "workout/pulse"] {
            try await session.saveAnalysis(title: field, configuration: .init(inputs: [.log(input.id)], output: .health(field)))
        }
        await session.refreshSavedAnalysesIfNeeded(now: beforeMidnight)
        let first = try #require(session.savedAnalyses?.compactMap { $0.lastRun?.completedAt })
        #expect(first.count == 2)
        session = open()
        await session.refreshSavedAnalysesIfNeeded(now: beforeMidnight.addingTimeInterval(30))
        #expect(session.savedAnalyses?.compactMap { $0.lastRun?.completedAt } == first)
        let active = session
        let midnight = beforeMidnight.addingTimeInterval(60)
        let dayChange = Task { await active.refreshSavedAnalysesIfNeeded(now: midnight) }
        await active.refreshSavedAnalysesIfNeeded(now: midnight)
        await dayChange.value
        let scope = HealthReadScope(sampleType: "workout", contributor: "watch", fields: ["workout/duration", "workout/pulse"])
        #expect(await fixture.requests == [scope, scope])
        #expect(session.savedAnalyses?.compactMap { $0.lastRun?.completedAt } != first)
    }

    @MainActor
    @Test func aPendingDailyRefreshCannotOverwriteAManualRefreshOrAnEditedQuestion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date.now
        let heart = observation("heart", now, "watch")
        let steps = observation("steps", now, "watch")
        let fixture = HistoryFixture(observations: [heart, steps])
        var session = HealthAnalysisSession(storeURL: directory.appendingPathComponent("log.json"),
            healthCatalog: ["heart", "steps"].map { .init(identifier: $0, sampleType: $0, name: $0, unit: "count", dailySummary: .mean) },
            healthReader: fixture)
        let input = try session.createQuantity(name: "Coffee", unit: "cups", defaultText: "0", effectiveDay: session.logDay)
        let unrelated = try session.createQuantity(name: "Water", unit: "cups", defaultText: "0", effectiveDay: session.logDay)
        let pulse = AnalysisConfiguration(inputs: [.log(input.id)], output: .health("heart"))
        let activity = AnalysisConfiguration(inputs: [.log(input.id)], output: .health("steps"))
        let first = try await session.saveAnalysis(title: "Pulse", configuration: pulse)
        let second = try await session.saveAnalysis(title: "Activity", configuration: activity)
        await fixture.blockRead(for: "steps")
        let snapshot = session
        let daily = Task { await snapshot.refreshSavedAnalysesIfNeeded() }
        await fixture.waitForBlockedRead()
        #expect(session.refreshStatus(for: first) == .updating(.reading))
        session.selectTab(.log)
        session.editQuantity(unrelated.id, on: session.logDay, text: "2")
        #expect(session.recordedQuantity(unrelated.id, on: session.logDay) == 2)
        try await session.saveAnalysis(id: second, title: "Edited", configuration: pulse)
        await fixture.replaceRead(observations: [heart, observation("heart", now.addingTimeInterval(-86_400), "watch"), steps])
        await session.refreshSavedAnalysis(first)
        let current = try #require(session.savedAnalyses?.first?.lastRun)
        #expect(current.result.health.first?.measurementCount == 2)
        await fixture.resumeBlockedRead()
        await daily.value
        #expect(session.savedAnalyses?.first?.lastRun?.completedAt == current.completedAt)
        #expect(session.savedAnalyses?.last?.configuration == pulse)
        #expect(session.savedAnalyses?.last?.lastRun == nil)
    }

    @MainActor
    @Test func savedQuestionsFollowTheirSelectedSourceAndReconcileItsCorrectedAndDeletedRecords() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let watch = observation("heart", now, "watch")
        let older = observation("heart", now.addingTimeInterval(-86_400), "phone")
        let newer = observation("heart", now, "phone")
        let fixture = HistoryFixture(observations: [watch, older, newer], preferred: ["heart": "watch"])
        var session = HealthAnalysisSession(storeURL: directory.appendingPathComponent("log.json"), timeZone: .gmt,
            healthCatalog: ["heart", "steps"].map { .init(identifier: $0, sampleType: $0, name: $0, unit: "count/min", dailySummary: .mean) },
            healthReader: fixture)
        let day = LogDay(now.addingTimeInterval(-86_400), timeZone: .gmt)
        let input = try session.createQuantity(name: "Coffee", unit: "cups", defaultText: "0", effectiveDay: day)
        session.editQuantity(input.id, on: day, text: "1")
        let first = try await session.saveAnalysis(title: "Pulse", configuration: .init(inputs: [.log(input.id)], output: .health("heart")))
        try await session.saveAnalysis(title: "Activity", configuration: .init(inputs: [.log(input.id)], output: .health("steps")))
        await session.refreshSavedAnalysis(first)
        #expect(session.savedAnalyses?.first?.lastRun?.result.health.first?.measurementCount == 1)
        #expect(try await session.selectHealthContributor("phone", for: "heart") == .available)
        #expect(session.savedAnalyses?.first?.lastRun?.result.health.first?.measurementCount == 2)
        let corrected = HealthObservation(variable: "heart", record: newer.record, start: newer.start, end: newer.end,
                                          contributor: newer.contributor, value: .quantity(72, unit: "count/min"))
        await fixture.replaceRead(observations: [watch, corrected], deletedRecords: [older.record])
        await session.refreshSavedAnalysis(first)
        let run = try #require(session.savedAnalyses?.first?.lastRun)
        #expect(run.result.health.first?.measurementCount == 1)
        let data = try #require(try run.result.export?.jsonData())
        let export = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try #require(export["rows"] as? [[String: Any]])
        #expect(rows.compactMap { $0["output"] as? Double } == [72])
        #expect(session.savedAnalyses?.last?.lastRun == nil)
        #expect(await fixture.requests.map(\.sampleType) == ["heart", "heart", "heart"])

        for cancel in [true, false] {
            await fixture.blockRead(for: "heart")
            let snapshot = session
            let refresh = Task { await snapshot.refreshSavedAnalysis(first) }
            await fixture.waitForBlockedRead()
            if cancel {
                refresh.cancel()
            } else {
                session.editQuantity(input.id, on: day, text: "2")
            }
            await fixture.resumeBlockedRead()
            await refresh.value
            #expect(session.refreshStatus(for: first) == .needsRetry)
            #expect(session.savedAnalyses?.first?.lastRun?.completedAt == run.completedAt)
        }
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
    private var observations: [HealthObservation]
    private var deletedRecords: Set<UUID> = []
    private var preferred: [String: String]
    private var locked = false
    private var deniedCategories: Set<String> = []
    private var blockedType: String?
    private var blockedRead: CheckedContinuation<Void, Never>?
    private var blockedReadObserver: CheckedContinuation<Void, Never>?
    private(set) var authorizations: [Set<String>] = []
    private(set) var categoryAuthorizations: [String] = []
    private(set) var requests: [HealthReadScope] = []
    private(set) var sourceRequests: [String] = []

    init(observations: [HealthObservation], preferred: [String: String] = [:]) {
        self.observations = observations
        self.preferred = preferred
    }

    func authorize(_ variables: Set<String>) async throws { authorizations.append(variables) }

    func authorizeCategory(_ sampleType: String) async throws {
        categoryAuthorizations.append(sampleType)
        if deniedCategories.contains(sampleType) { throw HealthReadFailure.unavailable }
    }

    func denyCategoryAuthorization(for type: String) { deniedCategories.insert(type) }

    func lock() { locked = true }
    func unlock() { locked = false }

    func blockRead(for type: String) { blockedType = type }

    func waitForBlockedRead() async {
        if blockedRead != nil { return }
        await withCheckedContinuation { blockedReadObserver = $0 }
    }

    func resumeBlockedRead() {
        blockedType = nil
        blockedRead?.resume()
        blockedRead = nil
    }

    func replaceRead(observations: [HealthObservation], deletedRecords: Set<UUID> = []) {
        self.observations = observations
        self.deletedRecords = deletedRecords
        locked = false
    }

    func setPreferred(_ preferred: [String: String]) { self.preferred = preferred }

    func contributors(for sampleType: String, recentDays: DateInterval?, timeZone: TimeZone) async throws -> HealthContributorInventory {
        sourceRequests.append(sampleType)
        let matching = observations.filter { $0.variable == sampleType || $0.variable.hasPrefix(sampleType + "/") }
        let grouped = Dictionary(grouping: matching, by: \.contributor)
        return HealthContributorInventory(
            contributors: grouped.map { contributor, readings in
                let days = Set(readings.filter { recentDays?.contains($0.start) == true }.map { LogDay($0.start, timeZone: timeZone) })
                return .init(contributor: contributor, recentDayCount: days.count)
            },
            preferredID: preferred[sampleType]
        )
    }

    func read(_ scope: HealthReadScope) async throws -> HealthReadBatch {
        requests.append(scope)
        if scope.sampleType == blockedType {
            await withCheckedContinuation { continuation in
                blockedRead = continuation
                blockedReadObserver?.resume()
                blockedReadObserver = nil
            }
        }
        if locked { throw HealthReadFailure.locked }
        let selected = observations.filter {
            (scope.fields?.contains($0.variable) ?? ($0.variable == scope.sampleType || $0.variable.hasPrefix(scope.sampleType + "/")))
                && (scope.contributor == nil || $0.contributor.id == scope.contributor)
        }
        return HealthReadBatch(observations: selected, deletedRecords: deletedRecords)
    }
}
