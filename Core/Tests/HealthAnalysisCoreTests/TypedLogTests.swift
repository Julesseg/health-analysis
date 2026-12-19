import Foundation
import HealthAnalysisCore
import Testing

@Suite struct TypedLogTests {
    let zone = TimeZone(identifier: "America/Los_Angeles")!
    let today = Date(timeIntervalSince1970: 1_710_072_000)

    @Test func dailyLogCSVPreservesChoicesUnitsAndConfirmedDefaults() throws {
        try withStore { url in
            let date = try Date("2026-03-02T12:00:00Z", strategy: .iso8601)
            var session = HealthAnalysisSession(storeURL: url, today: date, timeZone: zone)
            let first = session.logDay
            let coffee = try session.createLogVariable(name: "Coffee", kind: .count(unit: "cups"), defaultValue: .count(0), startDay: first)
            let walk = try session.createLogVariable(name: "Walk", kind: .yesNo, defaultValue: .yesNo(false), startDay: first)
            let scale = [LogOption(label: "Low"), LogOption(label: "High")]
            let energy = try session.createLogVariable(name: "Energy", kind: .rating(scale), startDay: first)
            let places = [LogOption(label: "Home"), LogOption(label: "Office, HQ")]
            let place = try session.createLogVariable(name: "Work\nlocation", kind: .category(places), startDay: first)
            session.confirmDay(LogDay(date.addingTimeInterval(6 * 86_400), timeZone: zone))
            session.confirmDay(LogDay(date.addingTimeInterval(3 * 86_400), timeZone: zone))
            session.editTypedValue(coffee.id, on: first, value: .count(0))
            session.editTypedValue(walk.id, on: first, value: .yesNo(false))
            session.editTypedValue(energy.id, on: first, value: .option(scale[1].id))
            session.editTypedValue(place.id, on: first, value: .option(places[1].id))

            let export = try #require(session.dailyLogExport)
            let expected = #"""
                name,type,unit,choices,confirmed_default_dates,2026-03-02,2026-03-05,2026-03-08
                Coffee,count,cups,,2026-03-05 2026-03-08,0,0,0
                Walk,yes_no,,,2026-03-05 2026-03-08,no,no,no
                Energy,rating,,"[""Low"",""High""]",,High,,
                "Work
                location",category,,"[""Home"",""Office, HQ""]",,"Office, HQ",,

                """#
            #expect(try export.csvData() == Data(expected.utf8))
        }
    }

    @Test func backdatedWallClockTimeSurvivesDaylightSavingAndReopeningAfterTravel() throws {
        try withStore { url in
            let springForward = try Date("2024-03-10T12:00:00Z", strategy: .iso8601)
            let nextDay = springForward.addingTimeInterval(86_400)
            let day = LogDay(springForward, timeZone: zone)
            var session = HealthAnalysisSession(storeURL: url, today: nextDay, timeZone: zone)
            let time = try #require(LocalTime(hour: 2, minute: 30))
            let caffeine = try session.createLogVariable(name: "Last caffeine", kind: .time, startDay: day)
            let otherDay = session.logDay
            #expect(otherDay != day)
            session.selectLogDay(day)
            #expect(session.typedObservation(for: caffeine.id, on: day) == nil)
            session.editTypedValue(caffeine.id, on: session.logDay, value: .time(time))

            let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
            let travelInstant = try Date("2024-03-10T21:00:00Z", strategy: .iso8601)
            var reopened = HealthAnalysisSession(storeURL: url, today: travelInstant, timeZone: tokyo)
            #expect(reopened.logDay == otherDay)
            #expect(reopened.typedObservation(for: caffeine.id, on: day) == LogObservation(value: .time(time), origin: .recorded))
            #expect(reopened.typedObservation(for: caffeine.id, on: reopened.logDay) == nil)
            #expect(reopened.logStatus(on: day) == .editsSaved)
            reopened.confirmDay(day)

            let confirmed = HealthAnalysisSession(storeURL: url, today: travelInstant, timeZone: tokyo)
            #expect(confirmed.logStatus(on: day) == .confirmed)
            #expect(confirmed.typedObservation(for: caffeine.id, on: day) == LogObservation(value: .time(time), origin: .recorded))
            let export = try #require(confirmed.dailyLogExport)
            let csv = try String(decoding: export.csvData(), as: UTF8.self)
            #expect(csv == "name,type,unit,choices,confirmed_default_dates,2024-03-10\nLast caffeine,time,,,,02:30\n")
        }
    }

    @Test func invalidTimesAndFailedEditsPreserveTheSavedTimeUntilRetry() throws {
        #expect(LocalTime(hour: 24, minute: 0) == nil)
        #expect(LocalTime(hour: 23, minute: 60) == nil)
        #expect(LocalTime(hour: -1, minute: 0) == nil)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(LocalTime.self, from: Data("1440".utf8))
        }

        try withStore { url in
            var session = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            let day = session.logDay
            let lastMinute = LogValue.time(try #require(LocalTime(hour: 23, minute: 59)))
            let midnight = LogValue.time(try #require(LocalTime(hour: 0, minute: 0)))
            let caffeine = try session.createLogVariable(name: "Last caffeine", kind: .time, startDay: day)
            session.editTypedValue(caffeine.id, on: day, value: lastMinute)
            session.editTypedValue(caffeine.id, on: day, value: .count(60))
            #expect(session.typedObservation(for: caffeine.id, on: day)?.value == lastMinute)

            let backup = url.appendingPathExtension("backup")
            try FileManager.default.moveItem(at: url, to: backup)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            session.editTypedValue(caffeine.id, on: day, value: midnight)
            let failed = try #require(session.typedLogFields(on: day).first)
            #expect(failed.pendingValue == midnight)
            #expect(failed.feedback == .saveFailed)
            #expect(failed.observation?.value == lastMinute)
            #expect(session.dayConfirmation(on: day)?.canSave == false)
            session.confirmDay(day)
            #expect(session.logStatus(on: day) == .editsSaved)

            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: backup, to: url)
            session.retryTypedEdit(caffeine.id, on: day)
            #expect(session.typedLogFields(on: day).first?.feedback == nil)
            let reopened = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            #expect(reopened.typedObservation(for: caffeine.id, on: day) == LogObservation(value: midnight, origin: .recorded))
        }
    }

    @Test func clearingATimeRestoresItsDefaultAndKeepsTheDayReviewed() throws {
        try withStore { url in
            var session = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            let day = session.logDay
            let defaultTime = LogValue.time(try #require(LocalTime(hour: 13, minute: 0)))
            let caffeine = try session.createLogVariable(
                name: "Last caffeine", kind: .time, defaultValue: defaultTime, startDay: day
            )
            #expect(session.typedObservation(for: caffeine.id, on: day) == nil)
            session.confirmDay(day)
            #expect(session.typedObservation(for: caffeine.id, on: day) == LogObservation(value: defaultTime, origin: .confirmedDefault))

            let recordedTime = LogValue.time(try #require(LocalTime(hour: 11, minute: 30)))
            session.editTypedValue(caffeine.id, on: day, value: recordedTime)
            let backup = url.appendingPathExtension("backup")
            try FileManager.default.moveItem(at: url, to: backup)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            session.clearLogTime(caffeine.id, on: day)
            #expect(session.typedLogFields(on: day).first?.feedback == .saveFailed)
            #expect(session.typedObservation(for: caffeine.id, on: day)?.value == recordedTime)
            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: backup, to: url)
            session.retryTypedEdit(caffeine.id, on: day)

            var reopened = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            #expect(reopened.typedObservation(for: caffeine.id, on: day) == nil)
            #expect(reopened.typedLogFields(on: day).first?.assumedDefault == defaultTime)
            #expect(reopened.logStatus(on: day) == .confirmed)
            reopened.confirmDay(day)
            #expect(reopened.typedObservation(for: caffeine.id, on: day) == LogObservation(value: defaultTime, origin: .confirmedDefault))
        }
    }

    @Test func explicitCountZeroSurvivesInvalidInputAndReopeningOnTheOriginalDay() throws {
        try withStore { url in
            var session = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone, locale: Locale(identifier: "fr_FR"))
            let day = session.logDay
            let earlier = LogDay(today.addingTimeInterval(-86_400), timeZone: zone)
            let count = try session.createLogVariable(name: "Coffee", kind: .count(unit: "cups"), defaultValue: .count(0), startDay: earlier)
            let quantity = try session.createQuantity(name: "Coffee", unit: "mg", defaultText: "12,5", effectiveDay: earlier)
            #expect(session.typedLogFields(on: earlier).first?.assumedDefault == .count(0))
            #expect(session.typedObservation(for: count.id, on: earlier) == nil)
            #expect(session.logStatus(on: earlier) == .unmarked)

            session.selectLogDay(earlier)
            session.editCount(count.id, on: session.logDay, text: "٠")
            for invalid in ["", "-1", "1,5", "1,0", "1b", "9223372036854775808"] {
                session.editCount(count.id, on: session.logDay, text: invalid)
                #expect(session.countText(count.id, on: earlier) == invalid)
                #expect(session.typedLogFields(on: earlier).first?.feedback == .invalidNumber)
                #expect(session.typedObservation(for: count.id, on: earlier) == LogObservation(value: .count(0), origin: .recorded))
            }
            #expect(session.dayConfirmation(on: earlier)?.canSave == false)
            session.editCount(count.id, on: session.logDay, text: "0")
            session.editQuantity(quantity.id, on: earlier, text: "82,5")
            session.selectLogDay(day)
            session.editCount(count.id, on: session.logDay, text: "1 234")

            let reopened = HealthAnalysisSession(
                storeURL: url, today: today, timeZone: TimeZone(identifier: "Asia/Tokyo")!, locale: Locale(identifier: "ar_EG")
            )
            #expect(reopened.typedLogFields(on: earlier).first?.id == count.id)
            #expect(reopened.typedLogFields(on: earlier).first?.variable.kind == .count(unit: "cups"))
            #expect(reopened.typedObservation(for: count.id, on: earlier) == LogObservation(value: .count(0), origin: .recorded))
            #expect(reopened.typedObservation(for: count.id, on: day)?.value == .count(1234))
            #expect(reopened.countText(count.id, on: earlier) == "٠")
            #expect(reopened.countText(count.id, on: day) == "١٢٣٤")
            #expect(reopened.observation(for: quantity.id, on: earlier)?.value == Decimal(string: "82.5"))
            #expect(reopened.logStatus(on: earlier) == .editsSaved)
        }
    }

    @Test func confirmingADayRecordsItsDisplayedDefaultsAndKeepsExplicitChoices() throws {
        try withStore { url in
            var session = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            let day = session.logDay
            let earlier = LogDay(today.addingTimeInterval(-86_400), timeZone: zone)
            let count = try session.createLogVariable(name: "Coffee", kind: .count(unit: nil), defaultValue: .count(0), startDay: earlier)
            let exercised = try session.createLogVariable(name: "Exercised", kind: .yesNo, defaultValue: .yesNo(false), startDay: earlier)
            let meditated = try session.createLogVariable(name: "Meditated", kind: .yesNo, defaultValue: .yesNo(false), startDay: earlier)
            let low = LogOption(label: "Low")
            let high = LogOption(label: "High")
            let rating = try session.createLogVariable(name: "Energy", kind: .rating([low, high]), defaultValue: .option(low.id), startDay: earlier)
            let office = LogOption(label: "Office")
            let home = LogOption(label: "Home")
            let location = try session.createLogVariable(name: "Location", kind: .category([office, home]), startDay: earlier)
            let quantity = try session.createQuantity(name: "Coffee", unit: "mg", defaultText: "0", effectiveDay: day)

            #expect(session.typedLogFields(on: earlier).map(\.id) == [count.id, exercised.id, meditated.id, rating.id, location.id])
            #expect(session.typedObservation(for: exercised.id, on: day) == nil)
            #expect(session.typedObservation(for: rating.id, on: day) == nil)
            session.editTypedValue(exercised.id, on: day, value: .yesNo(false))
            session.editTypedValue(rating.id, on: day, value: .option(office.id))
            #expect(session.logStatus(on: day) == .editsSaved)
            #expect(session.typedObservation(for: rating.id, on: day) == nil)

            session.confirmDay(day)
            #expect(session.logStatus(on: day) == .confirmed)
            let confirmed = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            #expect(confirmed.observation(for: quantity.id, on: day)?.origin == .confirmedDefault)
            #expect(confirmed.typedObservation(for: count.id, on: day) == LogObservation(value: .count(0), origin: .confirmedDefault))
            #expect(confirmed.typedObservation(for: exercised.id, on: day) == LogObservation(value: .yesNo(false), origin: .recorded))
            #expect(confirmed.typedObservation(for: meditated.id, on: day) == LogObservation(value: .yesNo(false), origin: .confirmedDefault))
            #expect(confirmed.typedObservation(for: rating.id, on: day) == LogObservation(value: .option(low.id), origin: .confirmedDefault))
            #expect(confirmed.typedObservation(for: location.id, on: day) == nil)

            session.editTypedValue(meditated.id, on: day, value: .yesNo(false))
            session.editTypedValue(rating.id, on: day, value: .option(high.id))
            session.editTypedValue(location.id, on: earlier, value: .option(home.id))
            let reopened = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            #expect(reopened.logVariables.first(where: { $0.id == rating.id })?.kind == .rating([low, high]))
            #expect(reopened.logVariables.first(where: { $0.id == location.id })?.kind == .category([office, home]))
            #expect(reopened.typedObservation(for: meditated.id, on: day) == LogObservation(value: .yesNo(false), origin: .recorded))
            #expect(reopened.typedObservation(for: rating.id, on: day) == LogObservation(value: .option(high.id), origin: .recorded))
            #expect(reopened.typedObservation(for: rating.id, on: earlier) == nil)
            #expect(reopened.typedObservation(for: location.id, on: earlier) == LogObservation(value: .option(home.id), origin: .recorded))
            #expect(reopened.typedObservation(for: location.id, on: day) == nil)
            #expect(reopened.logStatus(on: day) == .confirmed)
            #expect(reopened.logStatus(on: earlier) == .editsSaved)
        }
    }

    @Test func failedChoiceStaysOnItsOriginalDayUntilRetried() throws {
        try withStore { url in
            var session = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            let day = session.logDay
            let earlier = LogDay(today.addingTimeInterval(-86_400), timeZone: zone)
            let exercised = try session.createLogVariable(name: "Exercised", kind: .yesNo, defaultValue: .yesNo(true), startDay: earlier)
            session.selectLogDay(earlier)

            let backup = url.appendingPathExtension("backup")
            try FileManager.default.moveItem(at: url, to: backup)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            session.editTypedValue(exercised.id, on: session.logDay, value: .yesNo(false))
            session.selectLogDay(day)

            let failed = try #require(session.typedLogFields(on: earlier).first)
            #expect(failed.pendingValue == .yesNo(false))
            #expect(failed.feedback == .saveFailed)
            #expect(failed.observation == nil)
            #expect(session.dayConfirmation(on: earlier)?.canSave == false)
            #expect(session.typedLogFields(on: day).first?.pendingValue == nil)
            #expect(session.logStatus(on: earlier) == .unmarked)

            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: backup, to: url)
            session.retryTypedEdit(exercised.id, on: earlier)
            #expect(session.typedLogFields(on: earlier).first?.pendingValue == nil)
            #expect(session.typedLogFields(on: earlier).first?.feedback == nil)
            let reopened = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            #expect(reopened.typedObservation(for: exercised.id, on: earlier) == LogObservation(value: .yesNo(false), origin: .recorded))
            #expect(reopened.typedObservation(for: exercised.id, on: day) == nil)
            #expect(reopened.logStatus(on: earlier) == .editsSaved)
        }
    }

    @Test func changingTypedDefaultsKeepsConfirmedHistoryAndRequiresAnExplicitBackdate() throws {
        try withStore { url in
            var session = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            let day = session.logDay
            let reviewed = LogDay(today.addingTimeInterval(-86_400), timeZone: zone)
            let effective = LogDay(today.addingTimeInterval(-172_800), timeZone: zone)
            let start = LogDay(today.addingTimeInterval(-259_200), timeZone: zone)
            let exercise = try session.createLogVariable(name: "Exercised", kind: .yesNo, defaultValue: .yesNo(false), startDay: start)
            session.confirmDay(reviewed)

            #expect(throws: LogVariableSettingsError.earlierDefaultRequiresConfirmation) {
                try session.changeLogDefault(exercise.id, to: .yesNo(true), effectiveDay: effective, today: day)
            }
            #expect(session.typedLogFields(on: effective).first?.assumedDefault == .yesNo(false))
            try session.changeLogDefault(
                exercise.id, to: .yesNo(true), effectiveDay: effective, applyToEarlierDays: true, today: day
            )
            try session.changeLogDefault(exercise.id, to: nil, effectiveDay: day, today: day)

            let reopened = HealthAnalysisSession(storeURL: url, today: today, timeZone: zone)
            #expect(reopened.logVariables.first?.id == exercise.id)
            #expect(reopened.logVariables.first?.latestDefaultDay == day)
            #expect(reopened.logVariables.first?.latestDefaultValue == nil)
            #expect(reopened.typedLogFields(on: start).first?.assumedDefault == .yesNo(false))
            #expect(reopened.typedLogFields(on: effective).first?.assumedDefault == .yesNo(true))
            #expect(reopened.typedObservation(for: exercise.id, on: effective) == nil)
            #expect(reopened.typedObservation(for: exercise.id, on: reviewed) == LogObservation(value: .yesNo(false), origin: .confirmedDefault))
            #expect(reopened.typedLogFields(on: day).first?.assumedDefault == nil)
            #expect(reopened.logStatus(on: day) == .unmarked)
        }
    }

    private func withStore(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("DailyLog.json"))
    }
}
