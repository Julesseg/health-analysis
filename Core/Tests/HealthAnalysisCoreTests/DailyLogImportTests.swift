import Foundation
import HealthAnalysisCore
import Testing

@Suite struct DailyLogImportTests {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var url: URL { directory.appending(path: "DailyLog.json") }

    @Test func emptyLogPromptIncludesAnImportableFictionalExample() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = HealthAnalysisSession(storeURL: url)
        let prompt = try #require(session.dailyLogExport).importPrompt()
        #expect(prompt.contains("HH:mm"))
        #expect(prompt.contains("ask me to clarify"))
        let example = try #require(prompt.components(separatedBy: "\n\n").first {
            $0.hasPrefix("name,type,unit,choices,confirmed_default_dates,")
        })
        let preview = try session.previewDailyLogImport(Data(example.utf8))
        #expect(preview.newNames == ["Coffee", "Water", "Exercise", "Migraine severity", "Last coffee"])
        #expect(preview.additions == 10)
    }

    @Test @MainActor func mixedImportRoundTripsLocalDaysAndFeedsAnalysis() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let csv = #"""
            name,type,unit,choices,confirmed_default_dates,2026-03-07,2026-03-08,2026-03-09
            Water,quantity,mL,,2026-03-08,1.25,0,3
            "Café, ""filtre""",count,cups,,,0,2,
            Exercise,yes_no,,,,no,,yes
            Mood,rating,,"[""Poor"",""OK"",""Good""]",,Good,,Poor
            Place,category,,"[""Work"",""Home, office""]",,,"Home, office",
            Last coffee,time,,,,23:59,02:30,00:00

            """#
        let data = Data(("\u{feff}" + csv.replacingOccurrences(of: "\n", with: "\r\n")).utf8)
        var session = HealthAnalysisSession(storeURL: url, timeZone: TimeZone(identifier: "America/Los_Angeles")!,
                                            locale: Locale(identifier: "fr_FR"))
        let emptyPrompt = try #require(session.dailyLogExport).importPrompt()
        let preview = try session.previewDailyLogImport(data)
        #expect(preview.newNames == ["Water", "Café, \"filtre\"", "Exercise", "Mood", "Place", "Last coffee"])
        #expect(preview.additions == 13)
        #expect(preview.replacements == 0)
        #expect(session.customAnalysisVariables.isEmpty)
        #expect(HealthAnalysisSession(storeURL: url).customAnalysisVariables.isEmpty)
        try session.importDailyLog(preview)

        try session.createLogVariable(name: "Breaks", kind: .count(unit: nil), startDay: session.logDay)
        let definitions = #"""
            Water,quantity,mL,
            "Café, ""filtre""",count,cups,
            Exercise,yes_no,,
            Mood,rating,,"[""Poor"",""OK"",""Good""]"
            Place,category,,"[""Work"",""Home, office""]"
            Last coffee,time,,
            Breaks,count,,

            """#
        #expect(try session.dailyLogExport?.importPrompt() == emptyPrompt + definitions)

        var reopened = HealthAnalysisSession(storeURL: url, timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        let water = try #require(reopened.quantities.first)
        let coffee = try #require(reopened.logVariables.first)
        let sunday = try #require(reopened.logVariables.first { $0.name == "Place" }?.startDay)
        #expect(reopened.logStatus(on: sunday) == .editsSaved)
        #expect(water.endDay == nil)
        #expect(reopened.latestDefaultText(for: water).isEmpty)
        #expect(try reopened.dailyLogExport?.csvData() == Data(csv.utf8))
        let result = await reopened.runNumericAnalysis(inputs: [.log(coffee.id)], output: .log(water.id))
        #expect(result.coverage?.observations == 2)
        #expect(result.coverage?.daysWithConfirmedDefaults == 1)
        let repeatImport = try reopened.previewDailyLogImport(data)
        #expect(repeatImport.newNames.isEmpty)
        #expect(repeatImport.additions == 0)
        #expect(repeatImport.replacements == 0)
        try reopened.importDailyLog(repeatImport)
        #expect(try reopened.dailyLogExport?.csvData() == Data(csv.utf8))
    }

    @Test func backfillPreservesReviewsDefaultsAndBlankCells() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = HealthAnalysisSession(storeURL: url, timeZone: .gmt)
        func day(_ date: String) throws -> LogDay {
            LogDay(try Date(date + "T12:00:00Z", strategy: .iso8601), timeZone: .gmt)
        }
        let first = try day("2026-03-01")
        let gap = try day("2026-03-02")
        let start = try day("2026-03-03")
        let end = try day("2026-03-04")
        let water = try session.createQuantity(name: "Water", unit: "mL", defaultText: "10", effectiveDay: start)
        try session.updateQuantity(water.id, name: "Water", unit: "mL", startDay: start, endDay: end)
        let walk = try session.createLogVariable(name: "Walk", kind: .yesNo, defaultValue: .yesNo(false), startDay: start)
        session.editQuantity(water.id, on: end, text: "0")
        session.confirmDay(end)
        let file = """
            name,confirmed_default_dates,2026-03-04,2026-03-03,2026-03-01
             WATER ,2026-03-04 2026-03-01,0,,50
            walk,,no,,yes
            """
        let preview = try session.previewDailyLogImport(Data(file.utf8))
        #expect(preview.newNames.isEmpty)
        #expect(preview.additions == 2)
        #expect(preview.replacements == 2)
        try session.importDailyLog(preview)
        let reopened = HealthAnalysisSession(storeURL: url)
        #expect(reopened.quantities.first?.startDay == first)
        #expect(reopened.logVariables.first?.startDay == first)
        #expect(reopened.quantities.first?.endDay == end)
        #expect(reopened.logFields(on: gap).first?.assumedDefault == nil)
        #expect(reopened.typedLogFields(on: gap).first?.assumedDefault == nil)
        #expect(reopened.logFields(on: start).first?.assumedDefault == "10")
        #expect(reopened.typedLogFields(on: start).first?.assumedDefault == .yesNo(false))
        #expect(reopened.logStatus(on: end) == .confirmed)
        #expect(reopened.logStatus(on: first) == .editsSaved)
        #expect(reopened.quantityText(water.id, on: end) == "0")
        #expect(reopened.observation(for: water.id, on: end)?.origin == .confirmedDefault)
        #expect(reopened.typedObservation(for: walk.id, on: end)?.origin == .recorded)
        let patch = try session.previewDailyLogImport(Data("name,2026-03-01,2026-03-04\nWater,,2".utf8))
        #expect(patch.replacements == 1)
        try session.importDailyLog(patch)
        #expect(session.observation(for: water.id, on: first)?.value == 50)
        #expect(session.quantityText(water.id, on: end) == "2")
        #expect(session.logStatus(on: end) == .confirmed)
    }

    @Test func rejectsInvalidFilesBeforeOfferingImport() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = HealthAnalysisSession(storeURL: url)
        let day = LogDay(try Date("2026-03-01T12:00:00Z", strategy: .iso8601), timeZone: .gmt)
        let water = try session.createQuantity(name: "Water", unit: "mL", defaultText: "10", effectiveDay: day)
        try session.updateQuantity(water.id, name: "Water", unit: "mL", startDay: day, endDay: day)
        try session.createLogVariable(name: "Coffee", kind: .count(unit: "cups"), startDay: day)
        try session.createLogVariable(name: "Mood", kind: .rating([.init(label: "Low"), .init(label: "High")]), startDay: day)
        try session.createLogVariable(name: "Rest", kind: .yesNo, startDay: day)
        try session.createQuantity(name: "REST", unit: "h", defaultText: "0", effectiveDay: day)
        let header = "name,type,unit,choices,confirmed_default_dates,2026-03-02\nWalk,yes_no,,,,yes\n"
        for (row, detail) in [
            ("Coffee,time,,,,2", "type"), ("Coffee,count,kg,,,2", "unit"),
            (#"Mood,rating,,"[""High"",""Low""]",,Low"#, "choices"),
            ("Rest,,,,,1", "match"), ("Water,,,,,1", "2026-03-01"),
            ("Coffee,,,,,-1", "2026-03-02"), ("Coffee,,,,,1\"2", "2026-03-02"), ("Coffee,,,,2026-03-02,", "2026-03-02"),
            ("New,time,,,,24:00", "2026-03-02"), ("New,yes_no,,,,0", "2026-03-02"),
            ("New,quantity,kg,,,2x", "2026-03-02"), (#"New,quantity,kg,,,"1,234""#, "2026-03-02"),
            ("Mood,,,,,Bad", "2026-03-02"), ("New,quantity,,,,1", "unit"),
            ("New,count,,,,", "observation"), ("New,,,,,2", "type"), (" WALK ,,,,,no", "duplicate"),
            ("New,time,h,,,01:30", "unit"), ("New,count,,[], ,1", "choices"),
            (#"New,category,,"[""a"",""A""]",,a"#, "choices"), ("New,count,,,", "columns")
        ] {
            do {
                _ = try session.previewDailyLogImport(Data((header + row).utf8))
                Issue.record("Accepted \(row)")
            } catch {
                let message = error.localizedDescription
                #expect(message.contains("Row 3"), "\(message)")
                #expect(message.localizedCaseInsensitiveContains(detail), "\(message)")
                #expect(message.contains(row.split(separator: ",")[0].trimmingCharacters(in: .whitespaces)), "\(message)")
            }
        }
        for file in ["name,2026-03-01,2026-03-01\nCoffee,1,2", "name,2026-02-29\nCoffee,2",
                     "name,2026-03-02,type\nCoffee,1,count", "name,2026-03-02\n\"Coffee,1",
                     "name,2026-03-02\n\"Coffee\"x,1", "name,2026-03-02\nCoff\"ee,1"] {
            #expect(throws: (any Error).self) { try session.previewDailyLogImport(Data(file.utf8)) }
        }
        #expect(throws: (any Error).self) { try session.previewDailyLogImport(Data([0xff])) }
        #expect(HealthAnalysisSession(storeURL: url).customAnalysisVariables.count == 5)
    }

    @Test func failedOrStaleImportLeavesTheWholeLogUntouched() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = HealthAnalysisSession(storeURL: url)
        let day = LogDay(try Date("2026-03-01T12:00:00Z", strategy: .iso8601), timeZone: .gmt)
        let coffee = try session.createLogVariable(name: "Coffee", kind: .count(unit: nil), startDay: day)
        session.editCount(coffee.id, on: day, text: "1")
        let csv = Data("name,type,unit,2026-03-01\nCoffee,count,,2\n\"Water\nintake\",quantity,mL,300".utf8)
        let preview = try session.previewDailyLogImport(csv)
        let backup = url.appendingPathExtension("backup")
        try FileManager.default.moveItem(at: url, to: backup)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try session.importDailyLog(preview) }
        #expect(session.quantities.isEmpty)
        #expect(session.typedObservation(for: coffee.id, on: day)?.value == .count(1))
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: backup, to: url)
        session.editCount(coffee.id, on: day, text: "3")
        #expect(throws: (any Error).self) { try session.importDailyLog(preview) }
        let reopened = HealthAnalysisSession(storeURL: url)
        #expect(reopened.quantities.isEmpty)
        #expect(reopened.countText(coffee.id, on: day) == "3")
        try session.importDailyLog(session.previewDailyLogImport(csv))
        #expect(session.countText(coffee.id, on: day) == "2")
        #expect(session.quantities.first?.name == "Water\nintake")
    }

    @Test @MainActor func changingOnlyClockOriginKeepsKnownEventOrder() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = HealthAnalysisSession(storeURL: url)
        let day = LogDay(try Date("2026-03-01T12:00:00Z", strategy: .iso8601), timeZone: .gmt)
        let input = try session.createLogVariable(name: "Straße", kind: .time, startDay: day)
        let output = try session.createLogVariable(name: "Sleep", kind: .time, startDay: day)
        session.editTypedValue(input.id, on: day, value: .time(LocalTime(rawValue: 600)!), eventTimeZone: .gmt)
        session.editTypedValue(output.id, on: day, value: .time(LocalTime(rawValue: 900)!), eventTimeZone: .gmt)
        let csv = "name,confirmed_default_dates,2026-03-01\n STRASSE ,2026-03-01,10:00"
        try session.importDailyLog(session.previewDailyLogImport(Data(csv.utf8)))
        let result = await session.runNumericAnalysis(inputs: [.log(input.id)], output: .log(output.id))
        #expect(result.coverage?.observations == 1)
        #expect(result.coverage?.daysWithConfirmedDefaults == 1)
    }
}
