import Foundation
import HealthAnalysisCore
import Testing

@MainActor
struct NumericAnalysisTests {
    @Test func excludesVaryingHistoriesWithoutEnoughOverlappingDaysBeforeScreening() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let quantity = try session.createQuantity(name: "Morning", unit: "m", defaultText: "0", effectiveDay: day(0))
        let count = try session.createLogVariable(name: "Evening", kind: .count(unit: nil), startDay: day(0))
        for i in 0..<32 {
            session.editQuantity(quantity.id, on: day(i), text: String(i % 5))
            session.editCount(count.id, on: day(i + 24), text: String(i % 7))
        }
        let report = await session.discover(now: date(56))
        #expect(report.screenedPairs == 0)
        #expect(report.validatedPairs == 0)
    }

    @Test func discoversAFullHistoryAssociationAndSavesTheOrdinaryRun() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = NumericHistory()
        var session = open(store, reader: reader)
        let input = try session.createQuantity(name: "Activity", unit: "min", defaultText: "0", effectiveDay: day(0))
        for i in 0..<120 { session.editQuantity(input.id, on: day(i), text: String(i % 7)) }
        await session.refreshSavedAnalysesIfNeeded(now: date(120))
        #expect(await reader.probes.isEmpty)
        #expect(await reader.requests.isEmpty)
        let records = (0..<120).map { _ in UUID() }
        await reader.replace(records.enumerated().map { reading($0.offset + 1, value: Double(50 + $0.offset % 7), record: $0.element) })
        let cached = await session.runNumericAnalysis(inputs: [.log(input.id)], output: .health("resting"), now: date(121))
        #expect(abs(try #require(cached.effects.first).estimate - 1) < 1e-10)
        await reader.replace(records.enumerated().map { reading($0.offset + 1, value: Double(50 + 2 * ($0.offset % 7)), record: $0.element) })
        let report = await session.discover(now: date(121))
        let question = AnalysisConfiguration(inputs: [.log(input.id)], output: .health("resting"))
        let suggestion = try #require(report.suggestions.first { $0.configuration == question })
        #expect(suggestion.run.result.coverage?.observations == 120)
        #expect(suggestion.run.result.confidence == .high)
        #expect(abs(try #require(suggestion.run.result.effects.first).estimate - 2) < 1e-10)
        #expect(await reader.requests == ["resting", "resting"])
        #expect(session.savedAnalyses?.isEmpty == true)
        let title = session.defaultAnalysisTitle(for: question)
        try await session.saveAnalysis(title: title, configuration: question, run: suggestion.run)
        let reopened = open(store, reader: reader)
        await reopened.openSavedAnalyses()
        let saved = try #require(reopened.savedAnalyses?.first)
        #expect(saved.configuration == question)
        #expect(saved.title == "Resting heart rate by Activity")
        #expect(saved.lastRun?.completedAt == suggestion.run.completedAt)
        await reader.replace((0..<120).map { reading($0 + 1, value: Double(50 + 3 * ($0 % 7))) })
        await reopened.refreshSavedAnalysis(saved.id)
        let updated = try #require(reopened.savedAnalyses?.first?.lastRun?.result.effects.first)
        #expect(abs(updated.estimate - 3) < 1e-10)
        await reopened.refreshSavedAnalysesIfNeeded(now: date(122))
        #expect(await reader.probes == ["glucose", "resting"])
        #expect(await reader.requests == ["resting", "resting", "resting", "resting"])
    }

    @Test func fitsClockTimesAcrossMidnightInEitherRoleUsingTheEnteredDays() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let paris = try #require(TimeZone(identifier: "Europe/Paris"))
        var session = HealthAnalysisSession(storeURL: store, timeZone: paris)
        let bedtime = try session.createLogVariable(name: "Bedtime", kind: .time, startDay: day(75))
        let load = try session.createQuantity(name: "Load", unit: "kg", defaultText: "0", effectiveDay: day(75))
        for index in 0..<32 {
            let time = try #require(LocalTime(rawValue: index.isMultiple(of: 2) ? 1_410 : 30))
            let kg = [9, 13, 11, 15][index % 4]
            session.editTypedValue(bedtime.id, on: day(75 + index), value: .time(time))
            session.editQuantity(load.id, on: day(75 + index), text: String(kg))
        }

        session = HealthAnalysisSession(storeURL: store, timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        let result = await session.runNumericAnalysis(inputs: [.log(bedtime.id)], output: .log(load.id))
        #expect(result.coverage?.observations == 32)
        #expect(result.coverage?.firstDay == day(75))
        let effect = try #require(result.effects.first)
        #expect(abs(effect.estimate - 4) < 1e-10)
        #expect(abs(effect.interval.lowerBound - (4 - 1.96 * sqrt(4.0 / 30))) < 1e-8)
        #expect(abs(effect.interval.upperBound - (4 + 1.96 * sqrt(4.0 / 30))) < 1e-8)

        let discovered = await session.discover(now: date(108))
        let clockQuestion = AnalysisConfiguration(inputs: [.log(bedtime.id)], output: .log(load.id))
        let suggestion = try #require(discovered.suggestions.first { $0.configuration == clockQuestion })
        #expect(suggestion.run.result.effects.first?.estimate == effect.estimate)

        let reverse = await session.runNumericAnalysis(inputs: [.log(load.id)], output: .log(bedtime.id))
        #expect(reverse.coverage?.observations == 31)
        #expect(reverse.coverage?.firstDay == day(76))
        let reverseEffect = try #require(reverse.effects.first)
        #expect(abs(reverseEffect.estimate + 885.0 / 73) < 1e-10)
    }

    @Test func ordersSameDayClockInputsInTheirEnteredZonesAcrossTravelAndDST() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        var session = HealthAnalysisSession(storeURL: store, timeZone: losAngeles)
        let caffeine = try session.createLogVariable(name: "Last caffeine", kind: .time,
                                                    defaultValue: .time(LocalTime(hour: 20, minute: 0)!), startDay: day(0))
        let sleep = try session.createLogVariable(name: "Sleep time", kind: .time, startDay: day(0))
        // March 10 skips 02:30, November 3 repeats 01:15 and 01:45 in Los Angeles.
        for (index, input, output) in [(69, 150, 240), (307, 75, 105), (308, 75, 105), (309, 1_320, 1_260)] {
            session.editTypedValue(caffeine.id, on: day(index), value: .time(LocalTime(rawValue: input)!), eventTimeZone: losAngeles)
            session.editTypedValue(sleep.id, on: day(index), value: .time(LocalTime(rawValue: output)!), eventTimeZone: losAngeles)
        }
        for index in 310...311 {
            session.editTypedValue(sleep.id, on: day(index), value: .time(LocalTime(hour: 22, minute: 0)!), eventTimeZone: losAngeles)
        }
        session.confirmDay(day(310), eventTimeZone: losAngeles)
        session = HealthAnalysisSession(storeURL: store, timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        let result = await session.runNumericAnalysis(inputs: [.log(caffeine.id)], output: .log(sleep.id))
        #expect(result.coverage?.outputDays == 6)
        #expect(result.coverage?.observations == 2)
        #expect(result.coverage?.firstDay == day(308))
        #expect(result.coverage?.lastDay == day(310))
        #expect(result.coverage?.daysWithConfirmedDefaults == 1)
        #expect(session.typedObservation(for: caffeine.id, on: day(69))?.value.localTime?.rawValue == 150)
    }

    @Test func backdatingAfterTravelRequiresAnEventZoneForInstantComparisons() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let west = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let east = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let today = LogDay(.now, timeZone: west)
        let earlier = day(1)
        var session = HealthAnalysisSession(storeURL: store, timeZone: west)
        let time = LogValue.time(try #require(LocalTime(hour: 20, minute: 0)))
        let sleep = try session.createLogVariable(name: "Sleep", kind: .time, startDay: earlier)
        let tea = try session.createLogVariable(name: "Tea", kind: .time, defaultValue: time, startDay: earlier)
        session.editTypedValue(tea.id, on: today, value: .time(LocalTime(hour: 7, minute: 0)!))
        session.editTypedValue(sleep.id, on: today, value: .time(LocalTime(hour: 21, minute: 0)!))
        session = HealthAnalysisSession(storeURL: store, timeZone: east)
        session.editTypedValue(tea.id, on: today, value: .time(LocalTime(hour: 6, minute: 0)!))
        for index in 1...2 {
            session.editTypedValue(sleep.id, on: day(index), value: .time(LocalTime(hour: 21, minute: 0)!), eventTimeZone: west)
        }
        session.editTypedValue(tea.id, on: earlier, value: time)
        session.confirmDay(day(2))
        let result = await session.runNumericAnalysis(inputs: [.log(tea.id)], output: .log(sleep.id))
        #expect(result.coverage?.outputDays == 3)
        #expect(result.coverage?.observations == 1)
        #expect(result.coverage?.firstDay == today)
        #expect(session.typedObservation(for: tea.id, on: earlier)?.value == time)
        #expect(session.typedObservation(for: tea.id, on: day(2))?.origin == .confirmedDefault)
    }

    @Test func clipsHealthInputsAtTheClockOutputAndKeepsUntimedInputsOnThePreviousDay() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        var session = HealthAnalysisSession(storeURL: store, timeZone: tokyo)
        let sleep = try session.createLogVariable(name: "Sleep time", kind: .time, startDay: day(0))
        let load = try session.createQuantity(name: "Load", unit: "kg", defaultText: "0", effectiveDay: day(0))
        session.editQuantity(load.id, on: day(0), text: "12")
        session.editQuantity(load.id, on: day(1), text: "99")
        session.editTypedValue(sleep.id, on: day(1), value: .time(LocalTime(hour: 1, minute: 30)!), eventTimeZone: tokyo)
        let reader = NumericHistory()
        let early = date(0, hour: 16) // 01:00 on January 2 in Tokyo.
        await reader.replace([
            .init(variable: "resting", record: UUID(), start: early, end: early, contributor: NumericHistory.source,
                  value: .quantity(55, unit: "count/min")),
            .init(variable: "resting", record: UUID(), start: early, end: early.addingTimeInterval(3_600),
                  contributor: NumericHistory.source, value: .quantity(90, unit: "count/min")),
            reading(1, value: 100)
        ])
        session = open(store, reader: reader)
        let result = await session.runNumericAnalysis(inputs: [.health("resting"), .log(load.id)], output: .log(sleep.id))
        #expect(result.coverage?.observations == 1)
        let data = try #require(result.export).jsonData()
        let exported = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let row = try #require((exported["rows"] as? [[String: Any]])?.first)
        #expect(row["inputs"] as? [Double] == [12, 55])
        #expect(row["output"] as? Double == 90)
        let dates = try JSONSerialization.data(withJSONObject: try #require(row["inputDays"]))
        #expect(try JSONDecoder().decode([LogDay].self, from: dates) == [day(0), day(1)])
    }

    @Test func keepsClockInputsOnTheDayBeforeTheHealthIntervalAfterTravel() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        var session = HealthAnalysisSession(storeURL: store, timeZone: tokyo)
        let caffeine = try session.createLogVariable(name: "Last caffeine", kind: .time, startDay: day(0))
        session.editTypedValue(caffeine.id, on: day(0), value: .time(LocalTime(hour: 23, minute: 30)!), eventTimeZone: tokyo)
        let reader = NumericHistory()
        await reader.replace([
            .init(variable: "resting", record: UUID(), start: date(0, hour: 16), end: date(1, hour: 20),
                  contributor: NumericHistory.source, value: .quantity(55, unit: "count/min"))
        ])
        session = open(store, reader: reader)
        let result = await session.runNumericAnalysis(inputs: [.log(caffeine.id)], output: .health("resting"))
        #expect(result.coverage?.observations == 1)
        #expect(result.coverage?.firstDay == day(2))

        // The January 3 Los Angeles entry follows the January 4 Tokyo reading in absolute time.
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        session = HealthAnalysisSession(storeURL: store, timeZone: losAngeles)
        session.editTypedValue(caffeine.id, on: day(2), value: .time(LocalTime(hour: 23, minute: 30)!), eventTimeZone: losAngeles)
        let withZones = [(0, 1), (2, 2)].map { startDay, endDay in
            HealthObservation(variable: "resting", record: UUID(), start: date(startDay, hour: 16),
                              end: date(endDay, hour: 20), contributor: NumericHistory.source,
                              value: .quantity(55, unit: "count/min"), timeZoneIdentifier: tokyo.identifier)
        }
        await reader.replace(withZones)
        session = open(store, reader: reader)
        let mixedZones = await session.runNumericAnalysis(inputs: [.log(caffeine.id)], output: .health("resting"), refresh: true)
        #expect(mixedZones.coverage?.observations == 1)
        #expect(mixedZones.coverage?.outputDays == 2)
        #expect(mixedZones.coverage?.lastDay == day(2))
    }

    @Test func declinesAmbiguousHalfDayAndSparseClockComparisons() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let timing = try session.createLogVariable(name: "Sleep time", kind: .time, startDay: day(0))
        let load = try session.createQuantity(name: "Load", unit: "kg", defaultText: "0", effectiveDay: day(0))
        for index in 0..<32 {
            let time = LocalTime(rawValue: index.isMultiple(of: 2) ? 420 : 1_140)!
            session.editTypedValue(timing.id, on: day(index), value: .time(time))
            session.editQuantity(load.id, on: day(index), text: String(index % 3))
        }
        for (input, output) in [(timing.id, load.id), (load.id, timing.id)] {
            let result = await session.runNumericAnalysis(inputs: [.log(input)], output: .log(output))
            #expect(result.issue == .ambiguousClockRange)
            #expect(result.limitingVariable?.id == .log(timing.id))
            #expect(result.confidence == .insufficient)
        }
        for index in 0..<32 {
            session.editTypedValue(timing.id, on: day(index), value: .time(LocalTime(rawValue: index < 7 ? 30 : 1_410)!))
        }
        let sparse = await session.runNumericAnalysis(inputs: [.log(timing.id)], output: .log(load.id))
        #expect(sparse.issue == .sparseClock)
        for index in 0..<32 {
            session.editTypedValue(timing.id, on: day(index), value: .time(LocalTime(rawValue: index < 16 ? 30 : 1_410)!))
        }
        let separated = await session.runNumericAnalysis(inputs: [.log(timing.id)], output: .log(load.id))
        #expect(separated.singleTransitionVariable == timing.name)
        #expect(separated.confidence == .low)
    }

    @Test func comparesUnorderedCategoriesWithoutFittingAnOrdinalTrend() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = NumericHistory()
        var session = open(store, reader: reader)
        let locations = ["Trail", "Office", "Gym", "Unused"].map { LogOption(label: $0) }
        let moods = ["Focused", "Relaxed", "Restless"].map { LogOption(label: $0) }
        let location = try session.createLogVariable(name: "Work location", kind: .category(locations), startDay: day(0))
        let reversed = try session.createLogVariable(name: "Reordered location", kind: .category(locations.reversed()), startDay: day(0))
        let mood = try session.createLogVariable(name: "Evening mood", kind: .category(moods), startDay: day(0))
        let activity = try session.createQuantity(name: "Activity", unit: "min", defaultText: "0", effectiveDay: day(0))
        let places = [1, 1, 1, 1, 1, 0, 0, 0, 2, 2]
        let outcomes = [0, 0, 1, 2, 0, 0, 1, 1, 2, 1]
        let minutes = [0, 1, 2, 3, 7, 0, 1, 3, 2, 5]
        for index in 0..<80 {
            let place = LogValue.option(locations[places[index % places.count]].id)
            session.editTypedValue(location.id, on: day(index), value: place)
            session.editTypedValue(reversed.id, on: day(index), value: place)
            session.editTypedValue(mood.id, on: day(index), value: .option(moods[outcomes[index % outcomes.count]].id))
            session.editQuantity(activity.id, on: day(index), text: String(minutes[index % minutes.count]))
        }
        session = open(store, reader: reader)
        for variable in [location, reversed] {
            let result = await session.runNumericAnalysis(inputs: [.log(variable.id)], output: .log(mood.id))
            #expect(result.issue == nil)
            #expect(result.coverage?.observations == 80)
            #expect(result.effects.count == 6)
            #expect(result.chart == nil)
            #expect(Set(result.effects.map(\.id)).count == 6)
            let groups = try #require(result.categoryGroups.first)
            #expect(groups.reference?.id == locations[1].id)
            #expect(groups.groups.first { $0.id == locations[3].id }?.observations == 0)
            let focused = try #require(result.effects.first {
                $0.categoryComparison?.group.id == locations[2].id && $0.outputCategory?.id == moods[0].id
            })
            #expect(focused.categoryComparison?.reference.label == "Office")
            #expect(abs(focused.estimate + 0.6) < 1e-10)
            #expect(abs(focused.interval.lowerBound + 0.754750238655) < 1e-8)
            #expect(abs(focused.interval.upperBound + 0.352582036656) < 1e-8)
            let export = try #require(result.export)
            let json = try #require(JSONSerialization.jsonObject(with: export.jsonData()) as? [String: Any])
            let columns = try #require(json["inputs"] as? [[String: Any]])
            let options = try #require(columns.first?["categoryOptions"] as? [[String: String]])
            let rows = try #require(json["rows"] as? [[String: Any]])
            let firstRow = try #require(rows.first?["inputs"] as? [Int])
            #expect(options[firstRow[0]]["id"] == locations[1].id.uuidString)
        }
        let adjusted = await session.runNumericAnalysis(inputs: [.log(location.id), .log(activity.id)], output: .log(mood.id))
        let adjustedGroup = try #require(adjusted.effects.first {
            $0.categoryComparison?.group.id == locations[2].id && $0.outputCategory?.id == moods[0].id
        })
        #expect(abs(adjustedGroup.estimate + 0.573414422242) < 1e-8)
        #expect(abs(adjustedGroup.interval.lowerBound + 0.748989918790) < 1e-8)
        #expect(abs(adjustedGroup.interval.upperBound + 0.397838925693) < 1e-8)
        let adjustedActivity = try #require(adjusted.effects.first {
            $0.input.id == .log(activity.id) && $0.outputCategory?.id == moods[0].id
        })
        #expect(abs(adjustedActivity.estimate + 0.029539530843) < 1e-8)
        let aliased = await session.runNumericAnalysis(inputs: [.log(location.id), .log(reversed.id)], output: .log(mood.id))
        #expect(aliased.issue == .indistinguishableInputs)
    }

    @Test func reportsSparseNamedGroupsInBothRolesAndCountsOnlyRecordedOrConfirmedChoices() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let options = ["Office", "Home", "Travel", "Unused"].map { LogOption(label: $0) }
        let place = try session.createLogVariable(name: "Setting", kind: .category(options),
                                                  defaultValue: .option(options[2].id), startDay: day(0))
        let rested = try session.createLogVariable(name: "Rested", kind: .yesNo, startDay: day(0))
        for index in 0..<50 {
            if index < 48 {
                session.editTypedValue(place.id, on: day(index), value: .option(options[index < 7 ? 2 : index % 2].id))
            }
            session.editTypedValue(rested.id, on: day(index), value: .yesNo(index % 3 == 0))
        }
        for (input, output) in [(place.id, rested.id), (rested.id, place.id)] {
            let result = await session.runNumericAnalysis(inputs: [.log(input)], output: .log(output))
            #expect(result.issue == .sparseCategory)
            #expect(result.limitingVariable?.id == .log(place.id))
            #expect(result.categoryGroups[0].groups.first { $0.id == options[2].id }?.observations == 7)
            #expect(result.coverage?.observations == 48)
            #expect(result.effects.isEmpty)
        }
        session.confirmDay(day(48))
        let result = await session.runNumericAnalysis(inputs: [.log(place.id)], output: .log(rested.id))
        #expect(result.issue == nil)
        #expect(result.coverage?.observations == 49)
        #expect(result.coverage?.daysWithConfirmedDefaults == 1)
        #expect(result.categoryGroups[0].groups.first { $0.id == options[2].id }?.observations == 8)
    }

    @Test func limitsConfidenceForCategoryComparisonsSeparatedInTime() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let options = ["Office", "Studio", "Trail"].map { LogOption(label: $0) }
        let place = try session.createLogVariable(name: "Setting", kind: .category(options), startDay: day(0))
        let rested = try session.createLogVariable(name: "Rested", kind: .yesNo, startDay: day(0))
        for index in 0..<80 {
            let group = index % 4 == 0 ? 2 : (index < 40 ? 0 : 1)
            session.editTypedValue(place.id, on: day(index), value: .option(options[group].id))
            session.editTypedValue(rested.id, on: day(index), value: .yesNo(index % 3 == 0))
        }
        let result = await session.runNumericAnalysis(inputs: [.log(place.id)], output: .log(rested.id))
        #expect(result.categoryGroups.first?.reference?.label == "Office")
        #expect(result.effects.count == 2)
        #expect(result.singleTransitionVariable == "Setting")
        #expect(result.confidence == .low)
    }

    @Test func doesNotAssignHighConfidenceToAnImpreciseSmallCategoryGroup() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let options = ["Home", "Away"].map { LogOption(label: $0) }
        let place = try session.createLogVariable(name: "Setting", kind: .category(options), startDay: day(0))
        let rested = try session.createLogVariable(name: "Rested", kind: .yesNo, startDay: day(0))
        for index in 0..<320 {
            let group = index % 40 == 0 ? 1 : 0
            session.editTypedValue(place.id, on: day(index), value: .option(options[group].id))
            session.editTypedValue(rested.id, on: day(index), value: .yesNo((index + index / 40) % 2 == 0))
        }
        let result = await session.runNumericAnalysis(inputs: [.log(place.id)], output: .log(rested.id))
        let effect = try #require(result.effects.first)
        #expect(effect.interval.upperBound - effect.interval.lowerBound > 0.60)
        #expect(result.confidence == .low)
    }

    @Test func comparesOrderedRatingsUsingOnlyTheOrderOfObservedLevels() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = NumericHistory()
        var session = open(store, reader: reader)
        let levels = ["Low", "Unused", "Steady", "High", "Unused top"].map { LogOption(label: $0) }
        let outputLevels = ["Restless", "Okay", "Restful"].map { LogOption(label: $0) }
        let energy = try session.createLogVariable(name: "Energy", kind: .rating(levels),
                                                   defaultValue: .option(levels[0].id), startDay: day(0))
        let sleep = try session.createLogVariable(name: "Sleep quality", kind: .rating(outputLevels), startDay: day(0))
        let load = try session.createQuantity(name: "Load", unit: "W", defaultText: "0", effectiveDay: day(0))
        let x = [0, 0, 0, 0, 0, 2, 2, 2, 3, 3]
        let y = [0, 0, 1, 1, 0, 0, 1, 1, 2, 2]
        for index in 0...81 {
            if index < 80 {
                session.editTypedValue(energy.id, on: day(index), value: .option(levels[x[index % x.count]].id))
            }
            session.editTypedValue(sleep.id, on: day(index), value: .option(outputLevels[y[index % y.count]].id))
            session.editQuantity(load.id, on: day(index), text: String(x[index % x.count] + index / 10 % 3))
        }
        session.confirmDay(day(80))
        session = open(store, reader: reader)

        let result = await session.runNumericAnalysis(inputs: [.log(energy.id)], output: .log(sleep.id))
        #expect(result.issue == nil)
        #expect(result.coverage?.observations == 81)
        #expect(result.coverage?.outputDays == 82)
        #expect(result.coverage?.daysWithConfirmedDefaults == 1)
        let effect = try #require(result.effects.first)
        #expect(effect.input.ratingLevels == levels.map(\.label))
        #expect(effect.ratingComparison == 0...3)
        #expect(abs(effect.estimate - 0.445743989604) < 1e-8)
        #expect(abs(effect.interval.lowerBound - 0.349865217449) < 1e-8)
        #expect(abs(effect.interval.upperBound - 0.541622761758) < 1e-8)
        let chart = try #require(result.chart)
        #expect(Set(chart.observed.map(\.input)) == [0, 2, 3])
        #expect(Set(chart.observed.map(\.output)) == [0, 1, 2])
        #expect(chart.fitted.isEmpty)
        let data = try #require(result.export).jsonData()
        let exported = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let exportedOutput = exported?["output"] as? [String: Any]
        let exportedEstimates = exported?["estimatesInInputOrder"] as? [[String: Any]]
        #expect(exportedOutput?["ratingLevels"] as? [String] == outputLevels.map(\.label))
        #expect(exportedEstimates?.first?["ratingComparison"] as? [Int] == [0, 3])

        let adjusted = await session.runNumericAnalysis(inputs: [.log(energy.id), .log(load.id)], output: .log(sleep.id))
        let adjustedRating = try #require(adjusted.effects.first { $0.input.id == .log(energy.id) })
        let adjustedLoad = try #require(adjusted.effects.first { $0.input.id == .log(load.id) })
        #expect(abs(adjustedRating.estimate - 0.482215503544) < 1e-8)
        #expect(abs(adjustedRating.interval.lowerBound - 0.276277135569) < 1e-8)
        #expect(abs(adjustedRating.interval.upperBound - 0.688153871518) < 1e-8)
        #expect(abs(adjustedLoad.estimate + 0.012041388729) < 1e-8)
        #expect(abs(adjustedLoad.interval.lowerBound + 0.068811583644) < 1e-8)
        #expect(abs(adjustedLoad.interval.upperBound - 0.044728806185) < 1e-8)

        let reversed = await session.runNumericAnalysis(inputs: [.log(sleep.id)], output: .log(energy.id))
        let reversedEffect = try #require(reversed.effects.first)
        #expect(abs(reversedEffect.estimate - 0.465020576132) < 1e-8)
    }

    @Test func namesConstantAndSparseRatingHistoriesInEitherRole() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let levels = ["Low", "Steady", "High"].map { LogOption(label: $0) }
        let rating = try session.createLogVariable(name: "Energy", kind: .rating(levels), startDay: day(0))
        let exposure = try session.createQuantity(name: "Load", unit: "W", defaultText: "0", effectiveDay: day(0))
        let ratingID = AnalysisVariable.ID.log(rating.id)
        let exposureID = AnalysisVariable.ID.log(exposure.id)
        for index in 0..<40 {
            session.editTypedValue(rating.id, on: day(index), value: .option(levels[1].id))
            session.editQuantity(exposure.id, on: day(index), text: String(index % 6))
        }
        for (input, output) in [(ratingID, exposureID), (exposureID, ratingID)] {
            let result = await session.runNumericAnalysis(inputs: [input], output: output)
            #expect(result.issue == .inadequateVariation)
            #expect(result.limitingVariable?.id == ratingID)
        }
        for index in 0..<7 {
            session.editTypedValue(rating.id, on: day(index * 3), value: .option(levels[index % 2 * 2].id))
        }
        for (input, output) in [(ratingID, exposureID), (exposureID, ratingID)] {
            let result = await session.runNumericAnalysis(inputs: [input], output: output)
            #expect(result.issue == .sparseRating)
            #expect(result.limitingVariable?.id == ratingID)
            #expect(result.effects.isEmpty)
            #expect(result.confidence == .insufficient)
        }
        session.editTypedValue(rating.id, on: day(22), value: .option(levels[2].id))
        let sufficient = await session.runNumericAnalysis(inputs: [exposureID], output: ratingID)
        #expect(sufficient.issue == nil)
        #expect(sufficient.effects.count == 1)
    }

    @Test func keepsUncertaintyForPerfectTwoLevelRatingsAndRejectsImpossibleChances() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let levels = ["Low", "Mild", "Strong", "High"].map { LogOption(label: $0) }
        let rating = try session.createLogVariable(name: "Energy", kind: .rating(levels), startDay: day(0))
        let second = try session.createLogVariable(name: "Focus", kind: .rating(levels), startDay: day(0))
        let binary = try session.createLogVariable(name: "Rested", kind: .yesNo, startDay: day(0))
        for index in 0..<80 {
            let level = index % 4
            let endpoint = levels[level < 2 ? 0 : 3].id
            session.editTypedValue(rating.id, on: day(index), value: .option(endpoint))
            session.editTypedValue(second.id, on: day(index), value: .option(endpoint))
            session.editTypedValue(binary.id, on: day(index), value: .yesNo(level >= 2))
        }
        let perfect = await session.runNumericAnalysis(inputs: [.log(rating.id)], output: .log(second.id))
        let effect = try #require(perfect.effects.first)
        #expect(effect.ratingComparison == 0...3)
        #expect(abs(effect.estimate - 0.5) < 1e-10)
        #expect(abs(effect.interval.lowerBound - 0.438040094098) < 1e-8)
        #expect(abs(effect.interval.upperBound - 0.5) < 1e-10)
        for index in 0..<80 {
            session.editTypedValue(rating.id, on: day(index), value: .option(levels[index % 4].id))
        }
        let overshooting = await session.runNumericAnalysis(inputs: [.log(rating.id)], output: .log(binary.id))
        #expect(overshooting.issue == .ratingContrastOutOfRange)
        #expect(overshooting.effects.isEmpty)
    }

    @Test func alignsRecordedCaffeineWithTheNextDaysRestingHeartRate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = NumericHistory()
        let store = directory.appendingPathComponent("DailyLog.json")
        var session = open(store, reader: reader)
        let caffeine = try session.createQuantity(name: "Caffeine", unit: "mg", defaultText: "500", effectiveDay: day(0))
        for index in 0..<340 where index != 10 && index != 11 {
            session.editQuantity(caffeine.id, on: day(index), text: String(index % 5 * 10))
        }
        session.confirmDay(day(10))
        await reader.replace((0..<340).map { index in
            reading(index + 1, value: 55 + 0.1 * (index == 10 ? 500 : Double(index % 5 * 10)))
        })

        session = open(store, reader: reader)
        let result = await session.runNumericAnalysis(inputs: [.log(caffeine.id)], output: .health("resting"))
        #expect(await reader.requests == ["resting"])
        #expect(result.coverage?.observations == 339)
        #expect(result.coverage?.firstDay == day(1))
        #expect(result.coverage?.lastDay == day(340))
        #expect(result.coverage?.gapDays == 1)
        #expect(result.coverage?.daysWithConfirmedDefaults == 1)
        let data = try #require(result.export).jsonData()
        let report = try JSONDecoder().decode(ExportedReport.self, from: data)
        #expect(report.rows.count == 339)
        #expect(report.chart["observed"]?.count == 300)
        let confirmedRow = report.rows[10]
        #expect(confirmedRow.inputDay == day(10))
        #expect(confirmedRow.outputDay == day(11))
        #expect(confirmedRow.inputs == [500])
        #expect(confirmedRow.output == 105)
        #expect(confirmedRow.usesConfirmedDefault)
        #expect(report.confidence == result.confidence.rawValue)
        #expect(report.evidence["coverageFraction"] == 339.0 / 340)
        let effect = try #require(result.effects.first)
        #expect(report.estimatesInInputOrder.first?["slope"] == effect.estimate)
        #expect(abs(effect.estimate - 0.1) < 1e-10)
        #expect(effect.input.unit == "mg")
        #expect(result.output?.unit == "count/min")
    }

    @Test func usesIntervalStartsForBehaviorAndDurationWeightsForOutput() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = NumericHistory()
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: reader)
        let input = try session.createQuantity(name: "Exposure", unit: "mg", defaultText: "0", effectiveDay: day(0))
        var history: [HealthObservation] = []
        for index in 0..<40 {
            let x = index % 5
            session.editQuantity(input.id, on: day(index), text: String(x))
            let aggregate = 50 + Double(x) * 0.1
            for (endHour, value) in [(2, aggregate - 5 + Double(x)), (6, aggregate + (5 - Double(x)) / 2)] {
                history.append(HealthObservation(
                    variable: "resting", record: UUID(), start: date(index + 1, hour: 22), end: date(index + 2, hour: endHour),
                    contributor: NumericHistory.source, value: .quantity(value, unit: "count/min")
                ))
            }
        }
        await reader.replace(history)

        let result = await session.runNumericAnalysis(inputs: [.log(input.id)], output: .health("resting"))
        #expect(result.coverage?.firstDay == day(2))
        #expect(result.coverage?.lastDay == day(41))
        #expect(result.coverage?.observations == 40)
        let effect = try #require(result.effects.first)
        #expect(abs(effect.estimate - 0.1) < 1e-10)
    }

    @Test func estimatesAdjustedAssociationsAndRejectsIndistinguishableInputs() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let input = try session.createQuantity(name: "Intensity", unit: "W", defaultText: "0", effectiveDay: day(0))
        let adjustment = try session.createLogVariable(name: "Repeats", kind: .count(unit: "reps"), startDay: day(0))
        let duplicate = try session.createQuantity(name: "Copied intensity", unit: "W", defaultText: "0", effectiveDay: day(0))
        let output = try session.createQuantity(name: "Duration", unit: "min", defaultText: "0", effectiveDay: day(0))
        for index in 0..<72 {
            let x = index % 8
            let z = x + index / 8 % 3
            session.editQuantity(input.id, on: day(index), text: String(x))
            session.editCount(adjustment.id, on: day(index), text: String(z))
            session.editQuantity(duplicate.id, on: day(index), text: String(x))
            session.editQuantity(output.id, on: day(index), text: String(60 + 3 * x - 2 * z))
        }

        let fit = await session.runNumericAnalysis(inputs: [.log(input.id), .log(adjustment.id)], output: .log(output.id))
        #expect(fit.coverage?.observations == 72)
        #expect(fit.coverage?.firstDay == day(0))
        #expect(fit.chart == nil)
        let effects = Dictionary(uniqueKeysWithValues: fit.effects.map { ($0.input.id, $0) })
        let intensity = try #require(effects[.log(input.id)])
        let repeats = try #require(effects[.log(adjustment.id)])
        #expect(abs(intensity.estimate - 3) < 1e-10)
        #expect(abs(repeats.estimate + 2) < 1e-10)
        #expect(repeats.input.unit == "reps")

        let collinear = await session.runNumericAnalysis(inputs: [.log(input.id), .log(duplicate.id)], output: .log(output.id))
        #expect(collinear.issue == .indistinguishableInputs)
        #expect(collinear.confidence == .insufficient)
        #expect(collinear.effects.isEmpty)
    }

    @Test func comparesYesAndNoDaysUsingRecordedAndConfirmedObservations() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        var session = open(store, reader: NumericHistory())
        let walk = try session.createLogVariable(name: "Walk", kind: .yesNo, defaultValue: .yesNo(false), startDay: day(0))
        let rested = try session.createLogVariable(name: "Rested", kind: .yesNo, defaultValue: .yesNo(false), startDay: day(0))
        session.confirmDay(day(0))
        for index in 1...81 {
            let walked = !index.isMultiple(of: 2)
            let feltRested = walked ? index % 8 != 1 : index % 8 == 2
            if index != 80 { session.editTypedValue(walk.id, on: day(index), value: .yesNo(walked)) }
            if index != 81 { session.editTypedValue(rested.id, on: day(index), value: .yesNo(feltRested)) }
        }

        session = open(store, reader: NumericHistory())
        let result = await session.runNumericAnalysis(inputs: [.log(walk.id)], output: .log(rested.id))
        #expect(result.coverage?.observations == 80)
        #expect(result.coverage?.outputDays == 81)
        #expect(result.coverage?.daysWithConfirmedDefaults == 1)
        let effect = try #require(result.effects.first)
        #expect(abs(effect.estimate - 0.5) < 1e-10)
        #expect(abs(effect.interval.lowerBound - 0.285120727573) < 1e-8)
        #expect(abs(effect.interval.upperBound - 0.692193812435) < 1e-8)
        #expect(result.confidence == .high)

        let load = try session.createQuantity(name: "Load", unit: "W", defaultText: "0", effectiveDay: day(0))
        for index in 0..<80 {
            session.editQuantity(load.id, on: day(index), text: String(index % 2 + index / 2 % 2))
        }
        let numeric = await session.runNumericAnalysis(inputs: [.log(walk.id)], output: .log(load.id))
        let loadDifference = try #require(numeric.effects.first)
        #expect(abs(loadDifference.estimate - 1) < 1e-10)
        #expect(loadDifference.interval.lowerBound > 0)

        let adjusted = await session.runNumericAnalysis(inputs: [.log(walk.id), .log(load.id)], output: .log(rested.id))
        let walkEffect = try #require(adjusted.effects.first { $0.input.id == .log(walk.id) })
        let loadEffect = try #require(adjusted.effects.first { $0.input.id == .log(load.id) })
        #expect(abs(walkEffect.estimate) < 1e-10)
        #expect(abs(walkEffect.interval.lowerBound + 0.31588260) < 1e-8)
        #expect(abs(walkEffect.interval.upperBound - 0.31588260) < 1e-8)
        #expect(abs(loadEffect.estimate - 0.5) < 1e-10)

        for index in 0..<80 {
            session.editTypedValue(rested.id, on: day(index), value: .yesNo(!index.isMultiple(of: 2)))
        }
        let perfect = await session.runNumericAnalysis(inputs: [.log(walk.id)], output: .log(rested.id))
        let contrast = try #require(perfect.effects.first)
        #expect(abs(contrast.estimate - 1) < 1e-10)
        #expect(abs(contrast.interval.lowerBound - 0.876080188195) < 1e-8)
        #expect(contrast.interval.upperBound == 1)
        let exactAdjusted = await session.runNumericAnalysis(inputs: [.log(walk.id), .log(load.id)], output: .log(rested.id))
        #expect(exactAdjusted.issue == .binaryUncertaintyUnavailable)
        #expect(exactAdjusted.confidence == .insufficient)
    }

    @Test func flagsBinaryStatesSeparatedInTime() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let walk = try session.createLogVariable(name: "Walk", kind: .yesNo, startDay: day(0))
        let rested = try session.createLogVariable(name: "Rested", kind: .yesNo, startDay: day(0))
        for index in 0..<80 {
            for id in [walk.id, rested.id] {
                session.editTypedValue(id, on: day(index), value: .yesNo(index >= 40))
            }
        }
        let result = await session.runNumericAnalysis(inputs: [.log(walk.id)], output: .log(rested.id))
        #expect(result.effects.count == 1)
        #expect(result.singleTransitionVariable == "Rested")
        #expect(result.confidence == .low)
    }

    @Test func identifiesSparseAndConstantYesNoVariablesInEitherRole() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let walk = try session.createLogVariable(name: "Walk", kind: .yesNo, startDay: day(0))
        let load = try session.createQuantity(name: "Load", unit: "W", defaultText: "0", effectiveDay: day(0))
        for index in 0..<40 {
            session.editQuantity(load.id, on: day(index), text: String(index % 5))
            session.editTypedValue(walk.id, on: day(index), value: .yesNo(true))
        }
        let constant = await session.runNumericAnalysis(inputs: [.log(load.id)], output: .log(walk.id))
        #expect(constant.issue == .inadequateVariation)
        #expect(constant.limitingVariable?.id == .log(walk.id))
        for index in 0..<7 { session.editTypedValue(walk.id, on: day(index), value: .yesNo(false)) }
        for (input, output) in [(walk.id, load.id), (load.id, walk.id)] {
            let sparse = await session.runNumericAnalysis(inputs: [.log(input)], output: .log(output))
            #expect(sparse.issue == .sparseYesNo)
            #expect(sparse.limitingVariable?.id == .log(walk.id))
            #expect(sparse.confidence == .insufficient)
            #expect(sparse.effects.isEmpty)
        }
        session.editTypedValue(walk.id, on: day(7), value: .yesNo(false))
        let enough = await session.runNumericAnalysis(inputs: [.log(load.id)], output: .log(walk.id))
        #expect(enough.effects.count == 1)
    }

    @Test func reportsTooLittleVariationWhenAlmostAllRecordedCountsMatch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: NumericHistory())
        let dose = try session.createQuantity(name: "Dose", unit: "mg", defaultText: "0", effectiveDay: day(0))
        let episodes = try session.createLogVariable(name: "Episodes", kind: .count(unit: nil), startDay: day(0))
        for index in 0..<40 {
            session.editQuantity(dose.id, on: day(index), text: String(index % 5))
            session.editCount(episodes.id, on: day(index), text: index < 7 ? "1" : "0")
        }

        for (input, output) in [(dose.id, episodes.id), (episodes.id, dose.id)] {
            let result = await session.runNumericAnalysis(inputs: [.log(input)], output: .log(output))
            #expect(result.issue == .sparseCounts)
            #expect(result.limitingVariable?.id == .log(episodes.id))
            #expect(result.coverage?.observations == 40)
            #expect(result.confidence == .insufficient)
            #expect(result.effects.isEmpty)
            #expect(result.export != nil)
        }

        session.editCount(episodes.id, on: day(7), text: "1")
        let result = await session.runNumericAnalysis(inputs: [.log(dose.id)], output: .log(episodes.id))
        #expect(result.issue == nil)
        #expect(result.effects.count == 1)
    }

    @Test func estimatesAdjustedCountDifferencesAcrossFullHistoryWithoutImputingZeros() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        var session = open(store, reader: NumericHistory())
        let attemptsVariable = try session.createLogVariable(name: "Attempts", kind: .count(unit: "attempts"),
                                                             defaultValue: .count(0), startDay: day(0))
        let dose = try session.createQuantity(name: "Dose", unit: "mg", defaultText: "0", effectiveDay: day(0))
        let output = try session.createLogVariable(name: "Episodes", kind: .count(unit: nil),
                                                   defaultValue: .count(0), startDay: day(0))
        session.confirmDay(day(0))
        for index in 1...321 {
            let x = index % 6
            let z = x + index / 6 % 4
            session.editQuantity(dose.id, on: day(index), text: String(z))
            if index != 320 { session.editCount(attemptsVariable.id, on: day(index), text: String(x)) }
            if index != 321 { session.editCount(output.id, on: day(index), text: String(2 * x + z + index / 24 % 4)) }
        }

        session = open(store, reader: NumericHistory())
        let result = await session.runNumericAnalysis(inputs: [.log(attemptsVariable.id), .log(dose.id)], output: .log(output.id))
        #expect(result.issue == nil)
        #expect(result.coverage?.observations == 320)
        #expect(result.coverage?.outputDays == 321)
        #expect(result.coverage?.firstDay == day(0))
        #expect(result.coverage?.lastDay == day(319))
        #expect(result.coverage?.daysWithConfirmedDefaults == 1)
        #expect(result.output?.unit == "count")
        let effects = Dictionary(uniqueKeysWithValues: result.effects.map { ($0.input.id, $0) })
        let attempts = try #require(effects[.log(attemptsVariable.id)])
        let adjustment = try #require(effects[.log(dose.id)])
        #expect(attempts.input.unit == "attempts")
        // statsmodels OLS and the widest corrected HAC interval at lags 0, 14 and 28.
        #expect(abs(attempts.estimate - 1.99230204871108) < 1e-10)
        #expect(abs(attempts.interval.lowerBound - 1.73542406035959) < 1e-10)
        #expect(abs(attempts.interval.upperBound - 2.24918003706257) < 1e-10)
        #expect(abs(adjustment.estimate - 1.00928200624729) < 1e-10)
        #expect(abs(adjustment.interval.lowerBound - 0.72134459916946) < 1e-10)
        #expect(abs(adjustment.interval.upperBound - 1.29721941332513) < 1e-10)
    }

    @Test func estimatesThreeAdjustedAssociationsUsingOnlyJointHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = NumericHistory()
        var session = open(store, reader: reader)
        let load = try session.createQuantity(name: "Load", unit: "W", defaultText: "0", effectiveDay: day(0))
        let intensity = try session.createQuantity(name: "Intensity", unit: "W", defaultText: "0", effectiveDay: day(0))
        let duration = try session.createQuantity(name: "Duration", unit: "min", defaultText: "0", effectiveDay: day(0))
        let combined = try session.createQuantity(name: "Combined load", unit: "W", defaultText: "0", effectiveDay: day(0))
        let constant = try session.createQuantity(name: "Fixed dose", unit: "mg", defaultText: "0", effectiveDay: day(0))
        let sparse = try session.createQuantity(name: "Sparse dose", unit: "mg", defaultText: "0", effectiveDay: day(0))
        let output = try session.createQuantity(name: "Latency", unit: "min", defaultText: "0", effectiveDay: day(0))
        for index in 0..<104 {
            let x = index % 8
            let z = x + index / 8 % 4
            let w = 2 * z + x + index / 32 % 3
            let response = 60 - 2 * x + 5 * z + w + index / 4 % 5 - 2
            for (variable, value) in [(load, x), (intensity, z), (combined, x + z), (constant, 5), (output, response)] {
                session.editQuantity(variable.id, on: day(index), text: String(value))
            }
            if (4..<100).contains(index) {
                session.editQuantity(duration.id, on: day(index), text: String(w))
            }
            if index < 31 {
                session.editQuantity(sparse.id, on: day(index), text: String(w))
            }
        }

        session = open(store, reader: reader)
        let firstTwo: Set<AnalysisVariable.ID> = [.log(load.id), .log(intensity.id)]
        let outputID = AnalysisVariable.ID.log(output.id)
        var phases: [NumericAnalysisPhase] = []
        let fit = await session.runNumericAnalysis(inputs: firstTwo.union([.log(duration.id)]), output: outputID) {
            phases.append($0)
        }
        #expect(phases == [.calculating])
        #expect(fit.coverage?.observations == 96)
        #expect(fit.coverage?.outputDays == 104)
        #expect(fit.coverage?.firstDay == day(4))
        #expect(fit.coverage?.lastDay == day(99))
        #expect(fit.confidence == .moderate)
        #expect(fit.effectiveDays == 64)
        #expect(fit.chart == nil)
        #expect(fit.inputs.map(\.id) == fit.effects.map(\.input.id))

        // statsmodels OLS with the widest finite-sample corrected HAC interval at lags 0, 14 and 28.
        let references = [
            (load.id, -1.769246031746, -2.287918429052, -1.250573634441),
            (intensity.id, 4.925, 4.149243704706, 5.700756295294),
            (duration.id, 0.9375, 0.617001104811, 1.257998895189)
        ]
        #expect(fit.effects.count == references.count)
        for (id, slope, lower, upper) in references {
            let effect = try #require(fit.effects.first { $0.input.id == .log(id) })
            #expect(abs(effect.estimate - slope) < 1e-10)
            #expect(abs(effect.interval.lowerBound - lower) < 1e-10)
            #expect(abs(effect.interval.upperBound - upper) < 1e-10)
        }

        let collinear = await session.runNumericAnalysis(inputs: firstTwo.union([.log(combined.id)]), output: outputID)
        #expect(collinear.issue == .indistinguishableInputs)
        #expect(collinear.confidence == .insufficient)
        #expect(collinear.effects.isEmpty)
        #expect(Set(collinear.inputs.map(\.id)) == firstTwo.union([.log(combined.id)]))

        let noVariation = await session.runNumericAnalysis(inputs: firstTwo.union([.log(constant.id)]), output: outputID)
        #expect(noVariation.issue == .inadequateVariation)
        #expect(noVariation.limitingVariable?.id == .log(constant.id))

        let noOverlap = await session.runNumericAnalysis(inputs: firstTwo.union([.log(sparse.id)]), output: outputID)
        #expect(noOverlap.issue == .insufficientObservations)
        #expect(noOverlap.coverage?.observations == 31)
        #expect(noOverlap.minimumObservations == 32)
        let sparseCoverage = try #require(noOverlap.coverage?.variables.first { $0.id == .log(sparse.id) })
        #expect(sparseCoverage.daysMatchingOutput == 31)
        let loadCoverage = try #require(noOverlap.coverage?.variables.first { $0.id == .log(load.id) })
        #expect(loadCoverage.daysMatchingOutput == 104)
        #expect(loadCoverage.distinctAlignedValues == 8)
    }

    @Test func distinguishesAnUncertainEstimateFromAWellSupportedSmallAssociation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = NumericHistory()
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: reader)
        let input = try session.createQuantity(name: "Dose", unit: "mg", defaultText: "0", effectiveDay: day(0))
        for index in 0..<160 {
            session.editQuantity(input.id, on: day(index), text: index.isMultiple(of: 2) ? "-1" : "1")
        }

        func history(slope: Double = 0.005, withResidual amplitude: Double, blockLength: Int) -> [HealthObservation] {
            (0..<160).map { index in
                let x = index.isMultiple(of: 2) ? -1.0 : 1.0
                let block = (index / blockLength).isMultiple(of: 2) ? -1.0 : 1.0
                return reading(index + 1, value: 60 + x * (slope + amplitude * block))
            }
        }

        await reader.replace(history(withResidual: 1, blockLength: 40))
        let dependent = await session.runNumericAnalysis(inputs: [.log(input.id)], output: .health("resting"))
        let wide = try #require(dependent.effects.first)
        #expect(abs(wide.estimate - 0.005) < 1e-10)
        #expect(abs(wide.interval.lowerBound + 0.633167868079) < 1e-10)
        #expect(abs(wide.interval.upperBound - 0.643167868079) < 1e-10)
        #expect(wide.interval.contains(0))
        #expect(dependent.confidence == .low)
        let evidence = try #require(dependent.evidence)
        #expect(evidence.grade(for: .effectiveDays) == .low)
        #expect(evidence.grade(for: .overlap) == .high)
        #expect(evidence.grade(for: .confirmedDefaults) == .high)
        #expect(evidence.grade(for: .intervalWidth) == .low)

        await reader.replace(history(withResidual: 0.0001, blockLength: 2))
        let precise = await session.runNumericAnalysis(inputs: [.log(input.id)], output: .health("resting"), refresh: true)
        let narrow = try #require(precise.effects.first)
        #expect(abs(narrow.estimate - 0.005) < 1e-10)
        #expect(abs(narrow.interval.lowerBound - 0.00498440707732) < 1e-10)
        #expect(abs(narrow.interval.upperBound - 0.00501559292286) < 1e-10)
        #expect(precise.confidence == .high)
        #expect(narrow.interval.upperBound - narrow.interval.lowerBound < wide.interval.upperBound - wide.interval.lowerBound)
        #expect(narrow.standardizedInterval.lowerBound > 0.99)
        #expect(!wide.isWellSupportedNearZero(confidence: dependent.confidence))

        for slope in [0.0, 0.05] {
            await reader.replace(history(slope: slope, withResidual: 1, blockLength: 2))
            let small = await session.runNumericAnalysis(inputs: [.log(input.id)], output: .health("resting"), refresh: true)
            let effect = try #require(small.effects.first)
            #expect(abs(effect.estimate - slope) < 1e-10)
            #expect(abs(effect.standardizedEstimate - slope / sqrt(1 + slope * slope)) < 1e-10)
            #expect(effect.interval.contains(0))
            #expect(small.confidence == .high)
            #expect(effect.isWellSupportedNearZero(confidence: small.confidence))
        }
    }

    @Test func reportsSparseConstantAndFailedReadsWithoutEstimatingFromStaleHealthRecords() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = NumericHistory()
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: reader)
        let input = try session.createQuantity(name: "Exposure", unit: "mg", defaultText: "0", effectiveDay: day(0))
        for index in 0..<36 {
            session.editQuantity(input.id, on: day(index), text: String(index % 6))
        }
        let inputs: Set<AnalysisVariable.ID> = [.log(input.id)]
        await reader.replace([reading(1, value: 60), reading(3, value: 65)])
        let sparse = await session.runNumericAnalysis(inputs: inputs, output: .health("resting"))
        #expect(sparse.issue == .insufficientObservations)
        #expect(sparse.coverage?.observations == 2)
        #expect(sparse.coverage?.gapDays == 1)
        #expect(sparse.confidence == .insufficient)

        await reader.replace((1...36).map { reading($0, value: 60) })
        let constant = await session.runNumericAnalysis(inputs: inputs, output: .health("resting"), refresh: true)
        #expect(constant.issue == .inadequateVariation)
        #expect(constant.coverage?.observations == 36)
        #expect(constant.limitingVariable?.id == .health("resting"))

        await reader.fail(with: .locked)
        let locked = await session.runNumericAnalysis(inputs: inputs, output: .health("resting"), refresh: true)
        #expect(locked.issue == .healthReadFailed)
        #expect(locked.effects.isEmpty)
        #expect(locked.coverage == nil)
        #expect(locked.health.first?.status == .failed(.locked))
        #expect(locked.health.first?.measurementCount == 36)
    }

    @Test func invalidatesOnlyTheCorrectedInputsAndReusesUnchangedHealthHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = NumericHistory()
        var session = open(directory.appendingPathComponent("DailyLog.json"), reader: reader)
        let input = try session.createQuantity(name: "Caffeine", unit: "mg", defaultText: "0", effectiveDay: day(0))
        let unrelated = try session.createQuantity(name: "Water", unit: "ml", defaultText: "0", effectiveDay: day(0))
        for index in 0..<100 {
            session.editQuantity(input.id, on: day(index), text: String(index % 5 * 10))
        }
        var history = (0..<100).map { reading($0 + 1, value: 55 + Double($0 % 5 * 2)) }
        await reader.replace(history)
        let inputs: Set<AnalysisVariable.ID> = [.log(input.id)]
        let originalRevisions = session.analysisLogRevisions(for: inputs)
        let original = await session.runNumericAnalysis(inputs: inputs, output: .health("resting"))
        let originalEffect = try #require(original.effects.first)
        #expect(abs(originalEffect.estimate - 0.2) < 1e-10)

        #expect(original.confidence == .high)

        session.editQuantity(unrelated.id, on: day(0), text: "50")
        session.editQuantity(input.id, on: day(0), text: "-")
        #expect(session.analysisLogRevisions(for: inputs) == originalRevisions)
        session.editQuantity(input.id, on: day(0), text: "40")
        #expect(session.analysisLogRevisions(for: inputs) != originalRevisions)
        let edited = await session.runNumericAnalysis(inputs: inputs, output: .health("resting"))
        let editedEffect = try #require(edited.effects.first)
        #expect(editedEffect.estimate < 0.197)
        #expect(await reader.requests == ["resting"])

        let first = history[0]
        history[0] = reading(1, value: 63, record: first.record)
        await reader.replace(history)
        let corrected = await session.runNumericAnalysis(inputs: inputs, output: .health("resting"), refresh: true)
        let correctedEffect = try #require(corrected.effects.first)
        #expect(abs(correctedEffect.estimate - 0.2) < 1e-10)
        #expect(await reader.requests == ["resting", "resting"])
    }

    @Test func reopensSavedAnalysisWithItsTitleQuestionAndResult() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = NumericHistory()
        var session = open(store, reader: reader)
        let input = try session.createQuantity(name: "Caffeine", unit: "mg", defaultText: "0", effectiveDay: day(0))
        for index in 0..<50 {
            session.editQuantity(input.id, on: day(index), text: String(index % 5 * 10))
        }
        await reader.replace((0..<50).map { reading($0 + 1, value: 55 + Double($0 % 5 * 2)) })
        let question = AnalysisConfiguration(inputs: [.log(input.id)], output: .health("resting"))
        #expect(session.defaultAnalysisTitle(for: question) == "Resting heart rate by Caffeine")
        let run = await session.runAnalysis(question)
        let id = try await session.saveAnalysis(title: "Coffee and my pulse", configuration: question, run: run)
        session = open(store, reader: reader)
        await session.openSavedAnalyses()
        let saved = try #require(session.savedAnalyses?.first)
        #expect(saved.id == id)
        #expect(saved.title == "Coffee and my pulse")
        #expect(saved.configuration == question)
        let restored = try #require(saved.lastRun)
        #expect(restored.completedAt == run.completedAt)
        #expect(restored.logRevisions == session.analysisLogRevisions(for: question.inputs.union([question.output])))
        let effect = try #require(restored.result.effects.first)
        #expect(abs(effect.estimate - 0.2) < 1e-10)
        #expect(restored.result.coverage?.observations == 50)
        #expect(try restored.result.export?.jsonData() == run.result.export?.jsonData())
        #expect(await reader.requests == ["resting"])
    }

    @Test func editingASavedAnalysisKeepsItsIdentityAndOnlyItsOwnResult() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = NumericHistory()
        var session = open(store, reader: reader)
        let input = try session.createQuantity(name: "Resting heart rate", unit: "count/min", defaultText: "0", effectiveDay: day(0))
        let original = AnalysisConfiguration(inputs: [.log(input.id)], output: .health("glucose"))
        let changed = AnalysisConfiguration(inputs: [.health("resting")], output: .health("glucose"))
        let run = await session.runAnalysis(original)
        let first = try await session.saveAnalysis(title: "First", configuration: original, run: run)
        let other = try await session.saveAnalysis(title: "Second", configuration: original, run: run)
        try await session.saveAnalysis(id: first, title: "Renamed", configuration: original)
        #expect(session.savedAnalyses?.first?.lastRun?.completedAt == run.completedAt)
        await #expect(throws: SavedAnalysisError.resultMismatch) {
            try await session.saveAnalysis(id: first, title: "Changed", configuration: changed, run: run)
        }
        try await session.saveAnalysis(id: first, title: "Changed", configuration: changed)
        session = open(store, reader: reader)
        await session.openSavedAnalyses()
        #expect(session.savedAnalyses?.map(\.id) == [first, other])
        let edited = try #require(session.savedAnalyses?.first)
        #expect(edited.configuration == changed)
        #expect(edited.title == "Changed")
        #expect(edited.lastRun == nil)
        #expect(session.savedAnalyses?.last?.lastRun?.result.inputs.first?.id == .log(input.id))
    }

    @Test func manualRefreshUpdatesOnlyTheSelectedQuestionAndRetainsItsLastSuccessOnFailure() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = NumericHistory()
        var session = open(store, reader: reader)
        let input = try session.createQuantity(name: "Coffee", unit: "cups", defaultText: "0", effectiveDay: day(0))
        session.editQuantity(input.id, on: day(0), text: "1")
        let selected = try await session.saveAnalysis(title: "Pulse", configuration: .init(inputs: [.log(input.id)], output: .health("resting")))
        try await session.saveAnalysis(title: "Glucose", configuration: .init(inputs: [.log(input.id)], output: .health("glucose")))
        await reader.replace([reading(1, value: 60)])
        await session.refreshSavedAnalysis(selected)
        let previous = try #require(session.savedAnalyses?.first?.lastRun)
        #expect(previous.result.coverage?.observations == 1)
        await reader.replace([])
        let question = AnalysisConfiguration(inputs: [.log(input.id)], output: .health("resting"))
        let attempt = await session.runAnalysis(question, refresh: true)
        #expect(attempt.result.coverage?.observations == 0)
        try await session.saveAnalysis(id: selected, title: "Edited pulse", configuration: question, run: attempt)
        #expect(session.savedAnalyses?.first?.lastRun?.completedAt == previous.completedAt)
        #expect(session.refreshStatus(for: selected) == .needsRetry)
        await session.refreshSavedAnalysis(selected)
        #expect(session.savedAnalyses?.first?.lastRun?.completedAt == previous.completedAt)
        #expect(session.refreshStatus(for: selected) == .needsRetry)
        await reader.fail(with: .locked)
        await session.refreshSavedAnalysis(selected)
        #expect(session.savedAnalyses?.first?.lastRun?.completedAt == previous.completedAt)
        #expect(session.savedAnalyses?.last?.lastRun == nil)
        #expect(await reader.requests == ["resting", "resting", "resting", "resting"])
        let reopened = open(store, reader: reader)
        await reopened.openSavedAnalyses()
        #expect(reopened.savedAnalyses?.first?.lastRun?.completedAt == previous.completedAt)
        #expect(reopened.refreshStatus(for: selected) == .needsRetry)
        await reader.fail(with: nil)
        await reader.replace([reading(1, value: 70)])
        await reopened.refreshSavedAnalysis(selected)
        #expect(reopened.refreshStatus(for: selected) == .idle)
        #expect(reopened.savedAnalyses?.first?.lastRun?.completedAt != previous.completedAt)
    }

    @Test func malformedRefreshBookkeepingRecoversTheSavedRunButAnUnreadableFileCanBeRetried() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = NumericHistory()
        var session = open(store, reader: reader)
        let input = try session.createQuantity(name: "Coffee", unit: "cups", defaultText: "0", effectiveDay: day(0))
        let question = AnalysisConfiguration(inputs: [.log(input.id)], output: .health("resting"))
        let run = await session.runAnalysis(question)
        let id = try await session.saveAnalysis(title: "Pulse", configuration: question, run: run)
        let archive = store.appendingPathExtension("analyses")
        let saved = archive.appendingPathComponent("saved.json")
        let original = try Data(contentsOf: saved)
        let record = archive.appendingPathComponent("refresh.json")
        try FileManager.default.createDirectory(at: record, withIntermediateDirectories: false)
        session = open(store, reader: reader)
        await session.openSavedAnalyses()
        #expect(session.savedAnalyses == nil)
        try FileManager.default.removeItem(at: record)
        try Data("{".utf8).write(to: record)
        await session.openSavedAnalyses()
        #expect(session.savedAnalyses?.first?.lastRun?.completedAt == run.completedAt)
        #expect(session.refreshStatus(for: id) == .needsRetry)
        #expect(try Data(contentsOf: saved) == original)
        await session.refreshSavedAnalysesIfNeeded()
        #expect(session.refreshStatus(for: id) == .idle)
    }

    @Test func openingAndEditingALargeSavedArchiveAllowsMainActorWorkAndPreservesConcurrentEdits() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let reader = NumericHistory()
        var session = open(store, reader: reader)
        let input = try session.createQuantity(name: "Coffee", unit: "cups", defaultText: "0", effectiveDay: day(0))
        for index in 0..<120 { session.editQuantity(input.id, on: day(index), text: String(index % 7)) }
        await reader.replace((0..<120).map { reading($0 + 1, value: Double(50 + $0 % 7)) })
        let question = AnalysisConfiguration(inputs: [.log(input.id)], output: .health("resting"))
        let run = await session.runAnalysis(question)
        let id = try await session.saveAnalysis(title: "Pulse", configuration: question, run: run)
        let archive = store.appendingPathExtension("analyses").appendingPathComponent("saved.json")
        let object = try #require((JSONSerialization.jsonObject(with: Data(contentsOf: archive)) as? [[String: Any]])?.first)
        var entries = [object]
        for _ in 1..<64 {
            var copy = object
            copy["id"] = UUID().uuidString
            entries.append(copy)
        }
        let data = try JSONSerialization.data(withJSONObject: entries)
        try data.write(to: archive)

        var ticks = 0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                ticks += 1
                try await Task.sleep(for: .milliseconds(2))
            }
        }
        defer { heartbeat.cancel() }
        let start = ContinuousClock.now
        session = open(store, reader: reader)
        await session.openSavedAnalyses()
        let opened = ContinuousClock.now
        let openingTicks = ticks
        try await session.saveAnalysis(id: id, title: "First title", configuration: question)
        let renamed = ContinuousClock.now
        let renameTicks = ticks - openingTicks
        let editing = session
        let rename = Task { try await editing.saveAnalysis(id: id, title: "Renamed", configuration: question) }
        let created = try await session.saveAnalysis(title: "New", configuration: question, run: run)
        _ = try await rename.value
        let savingTicks = ticks - openingTicks - renameTicks
        print("Saved archive: \(data.count) bytes, open \(start.duration(to: opened)) (\(openingTicks) main-actor ticks), rename \(opened.duration(to: renamed)) (\(renameTicks) ticks), concurrent save and rename \(renamed.duration(to: .now)) (\(savingTicks) ticks)")
        #expect(openingTicks > 0)
        #expect(renameTicks > 0)
        #expect(savingTicks > 0)
        session = open(store, reader: reader)
        await session.openSavedAnalyses()
        #expect(session.savedAnalyses?.count == 65)
        #expect(session.savedAnalyses?.first { $0.id == id }?.title == "Renamed")
        #expect(session.savedAnalyses?.first { $0.id == created }?.lastRun?.completedAt == run.completedAt)
        try FileManager.default.removeItem(at: archive)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: false)
        await #expect(throws: CocoaError.self) {
            try await session.saveAnalysis(id: id, title: "Lost", configuration: question)
        }
        #expect(session.savedAnalyses?.first { $0.id == id }?.title == "Renamed")
    }

    private func open(_ store: URL, reader: NumericHistory) -> HealthAnalysisSession {
        HealthAnalysisSession(
            storeURL: store, timeZone: zone, locale: Locale(identifier: "en_US"),
            healthCatalog: [
                .init(identifier: "resting", sampleType: "resting", name: "Resting heart rate", unit: "count/min", dailySummary: .timeWeightedMean),
                .init(identifier: "glucose", sampleType: "glucose", name: "Blood glucose", unit: "mg/dL", dailySummary: .mean)
            ], healthReader: reader
        )
    }

    private var zone: TimeZone { TimeZone(secondsFromGMT: 0)! }

    private func date(_ offset: Int, hour: Int = 8) -> Date {
        Date(timeIntervalSince1970: Double(1_704_067_200 + offset * 86_400 + hour * 3_600))
    }

    private func day(_ offset: Int) -> LogDay { LogDay(date(offset), timeZone: zone) }

    private func reading(_ offset: Int, value: Double, record: UUID = UUID()) -> HealthObservation {
        HealthObservation(variable: "resting", record: record, start: date(offset), end: date(offset),
                          contributor: NumericHistory.source, value: .quantity(value, unit: "count/min"))
    }
}

private struct ExportedReport: Decodable {
    struct Row: Decodable {
        let inputDay: LogDay
        let outputDay: LogDay
        let inputs: [Double]
        let output: Double
        let usesConfirmedDefault: Bool
    }

    let rows: [Row]
    let chart: [String: [[String: Double]]]
    let confidence: String
    let evidence: [String: Double]
    let estimatesInInputOrder: [[String: Double]]
}

private actor NumericHistory: DiscoveryHealthReader {
    static let source = HealthContributor(id: "watch", name: "Watch")
    private(set) var requests: [String] = []
    private(set) var probes: [String] = []
    private var observations: [HealthObservation] = []
    private var failure: HealthReadFailure?

    func replace(_ values: [HealthObservation]) { observations = values }
    func fail(with failure: HealthReadFailure?) { self.failure = failure }
    func authorize(_ variables: Set<String>) async throws {}

    func contributors(for sampleType: String, recentDays: DateInterval?, timeZone: TimeZone) async throws -> HealthContributorInventory {
        .init(contributors: [.init(contributor: Self.source, recentDayCount: 1)])
    }

    func probe(_ scope: HealthReadScope, days: [DateInterval], limitPerDay: Int) -> [HealthObservation] {
        probes.append(scope.sampleType)
        return days.flatMap { day in
            self.observations.lazy.filter { $0.variable == scope.sampleType && $0.end >= day.start && $0.end < day.end }.prefix(limitPerDay)
        }
    }

    func read(_ scope: HealthReadScope) async throws -> HealthReadBatch {
        requests.append(scope.sampleType)
        if let failure { throw failure }
        return .init(observations: observations.filter { $0.variable == scope.sampleType })
    }
}
