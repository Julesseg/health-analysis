import HealthAnalysisCore
import HealthKit
import XCTest

final class HealthAnalysisUITests: XCTestCase {
    @MainActor
    func testChoosesAndReopensOneAppleHealthSourceInSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "5"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_ALTERNATE_SOURCE"] = "1"
        app.launch()

        XCTAssertTrue(app.navigationBars["Welcome"].waitForExistence(timeout: 5))
        app.buttons["Request Apple Health Access"].tap()
        XCTAssertTrue(app.staticTexts["Manage access in Health under Profile → Privacy → Apps → Health Analysis."].waitForExistence(timeout: 5))
        app.buttons["Continue to Analysis"].tap()

        let sourceCategories = app.buttons["Apple Health Sources"]
        let restingHeartRate = app.buttons["health-source-category-HKQuantityTypeIdentifierRestingHeartRate"]
        let watch = app.buttons["health-contributor-fixture.watch"]
        let phone = app.buttons["health-contributor-fixture.phone"]
        app.buttons["Settings"].tap()
        XCTAssertTrue(sourceCategories.waitForExistence(timeout: 5))
        capture("Settings With Apple Health Sources", app)
        app.buttons["Request Apple Health Access"].tap()
        XCTAssertTrue(app.staticTexts["Manage access in Health under Profile → Privacy → Apps → Health Analysis."].waitForExistence(timeout: 5))
        capture("Apple Health Access Requested", app)
        sourceCategories.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        capture("Apple Health Source Categories", app)
        search.tap()
        search.typeText("resting heart")
        XCTAssertTrue(restingHeartRate.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Heart"].exists)
        restingHeartRate.tap()
        XCTAssertTrue(watch.waitForExistence(timeout: 5))
        XCTAssertTrue(watch.isSelected)
        XCTAssertFalse(phone.isSelected)
        capture("Apple Health Initial Source", app)

        phone.tap()
        XCTAssertTrue(phone.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(watch.isSelected)
        capture("Apple Health Switched Source", app)

        app.terminate()
        app.launch()
        app.buttons["Settings"].tap()
        sourceCategories.tap()
        search.tap()
        search.typeText("resting heart")
        restingHeartRate.tap()
        XCTAssertTrue(phone.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertFalse(watch.isSelected)

        app.navigationBars["Resting heart rate"].buttons.firstMatch.tap()
        let closeSearch = app.navigationBars.buttons["Close"]
        if closeSearch.exists { closeSearch.tap() }
        app.navigationBars["Apple Health Sources"].buttons.firstMatch.tap()
        app.buttons["Done"].tap()
        app.buttons["New Analysis"].tap()
        app.buttons["analysis-inputs"].tap()
        search.tap()
        search.typeText("resting heart")
        app.buttons["health-variable-HKQuantityTypeIdentifierRestingHeartRate"].tap()
        app.navigationBars.buttons["Close"].tap()
        app.navigationBars.buttons["Done"].tap()
        app.buttons["analysis-output"].tap()
        search.tap()
        search.typeText("blood glucose")
        app.buttons["health-variable-HKQuantityTypeIdentifierBloodGlucose"].tap()
        XCTAssertTrue(app.buttons["Previous day"].isSelected)
        app.buttons["Same day"].tap()
        app.buttons["Analyze"].tap()
        XCTAssertTrue(app.navigationBars["Analysis Result"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Need at least 30 aligned observations with a value for every Input and the Output."].exists)
        capture("Insufficient Analysis", app)
        for _ in 0..<4 where !app.staticTexts["2 measurements ready"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["2 measurements ready"].isHittable)
        XCTAssertFalse(app.staticTexts["Fixture watch"].exists)
        XCTAssertFalse(app.staticTexts["Fixture phone"].exists)
        capture("Prepared History After Source Switch", app)

        app.buttons["Save"].tap()
        let save = app.navigationBars["Save Analysis"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        let title = "Blood glucose by Resting heart rate (same day)"
        XCTAssertEqual(app.textFields["Title"].value as? String, title)
        save.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        app.buttons[title].tap()
        XCTAssertTrue(app.staticTexts["analysis-issue"].waitForExistence(timeout: 5))
        let updated = app.descendants(matching: .any)["analysis-last-updated"].firstMatch
        let previous = updated.value as? String
        XCTAssertNotNil(previous)
        app.buttons["Refresh"].tap()
        let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let current = updated.value as? String else { return false }
            return current != previous
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [refreshed], timeout: 10), .completed)
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.buttons["analysis-inputs"].label.contains("Resting heart rate"))
        XCTAssertTrue(app.buttons["analysis-output"].label.contains("Blood glucose"))
        XCTAssertTrue(app.buttons["Same day"].isSelected)
    }

    @MainActor
    func testSearchesRunsAndCorrectsAFullHistoryNumericAnalysis() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "100000"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"] = "1"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_PENDING_READ"] = "1"
        app.launch()
        app.buttons["Continue to Analysis"].tap()

        app.buttons["New Analysis"].tap()
        let analyze = app.buttons["Analyze"]
        XCTAssertFalse(analyze.isEnabled)
        app.buttons["analysis-inputs"].tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Activity"].exists)
        capture("Inputs by Category", app)
        search.tap()
        search.typeText("caffeine")
        let caffeine = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "log-variable-", "Caffeine"
        )).firstMatch
        XCTAssertTrue(caffeine.waitForExistence(timeout: 5))
        let dietaryCaffeine = app.buttons["health-variable-HKQuantityTypeIdentifierDietaryCaffeine"]
        XCTAssertTrue(dietaryCaffeine.exists)
        capture("Inputs Search", app)
        caffeine.tap()
        XCTAssertTrue(caffeine.isSelected)
        dietaryCaffeine.tap()
        XCTAssertEqual(app.buttons.matching(identifier: dietaryCaffeine.identifier).count, 1)
        app.navigationBars.buttons["Close"].tap()
        XCTAssertTrue(caffeine.isHittable && dietaryCaffeine.isHittable)
        capture("Selected Inputs", app)
        dietaryCaffeine.tap()
        XCTAssertTrue(caffeine.isSelected)
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["analysis-inputs"].label.contains("Caffeine"))
        XCTAssertFalse(analyze.isEnabled)

        app.buttons["analysis-output"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        capture("Output by Category", app)
        search.tap()
        search.typeText("resting heart")
        let restingHeartRate = app.buttons["health-variable-HKQuantityTypeIdentifierRestingHeartRate"]
        XCTAssertTrue(restingHeartRate.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Heart"].exists)
        capture("Output Search", app)
        restingHeartRate.tap()

        XCTAssertTrue(analyze.waitForExistence(timeout: 5))
        XCTAssertTrue(analyze.isEnabled)
        capture("Selected Variables", app)
        let started = ContinuousClock.now
        analyze.tap()
        let progress = app.descendants(matching: .any).matching(identifier: "numeric-analysis-progress").firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        capture("Reading Selected History", app)
        app.tabBars.buttons["Log"].tap()
        XCTAssertTrue(app.buttons["Log Categories"].waitForExistence(timeout: 5))
        let logReachable = ContinuousClock.now
        app.buttons["logDay-2"].tap()
        let field = app.textFields["Caffeine (mg)"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "40")
        field.doubleTap()
        field.typeText("0")
        XCTAssertEqual(app.buttons["logDay-2"].value as? String, "Edits saved")
        XCTAssertEqual(field.value as? String, "0")
        let logEdited = ContinuousClock.now
        app.buttons["logDay-1"].tap()
        XCTAssertTrue(app.tabBars.buttons["Analysis"].wait(for: \.isHittable, toEqual: true, timeout: 3))
        app.tabBars.buttons["Analysis"].tap()
        XCTAssertTrue(progress.exists)
        let resumeRead = app.buttons["resume-fixture-read"]
        XCTAssertTrue(resumeRead.isHittable)
        resumeRead.tap()

        let effect = app.staticTexts["analysis-effect"]
        XCTAssertTrue(effect.waitForExistence(timeout: 20))
        let finished = ContinuousClock.now
        let conclusion = app.staticTexts["analysis-conclusion"]
        XCTAssertEqual(conclusion.label, "Higher Resting heart rate with higher Caffeine")
        XCTAssertTrue(conclusion.isHittable)
        XCTAssertEqual(effect.label, "0.2 count/min per mg")
        XCTAssertTrue(app.staticTexts["analysis-stale"].exists)
        let confidence = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND (label CONTAINS %@ OR value == %@)", "analysis-confidence", "High", "High"
        )).firstMatch
        XCTAssertTrue(confidence.exists, app.debugDescription)
        let aligned = app.descendants(matching: .any).matching(identifier: "analysis-observations").firstMatch
        XCTAssertEqual(aligned.value as? String, "100")
        capture("Numeric Analysis Result", app)
        let chart = revealResultChart(in: app)
        XCTAssertEqual(chart.label, "Observed days and fitted association for Caffeine (mg) and Resting heart rate (count/min)")
        XCTAssertTrue((chart.value as? String ?? "").contains("0.2 count/min per mg"))
        capture("Observed and Fitted Association", app)
        let runAgain = app.buttons["Run again"]
        if !runAgain.isHittable { app.swipeUp() }
        XCTAssertTrue(runAgain.isHittable)
        runAgain.tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 3))
        let progressFrame = progress.frame
        XCTAssertFalse(progressFrame.isEmpty)
        XCTAssertTrue(app.frame.contains(progressFrame))
        capture("Refreshing from Coverage", app)
        XCTAssertTrue(progress.waitForNonExistence(timeout: 15))
        for _ in 0..<4 {
            if effect.exists && app.frame.contains(effect.frame) && !effect.frame.isEmpty { break }
            app.swipeDown()
        }
        XCTAssertTrue(effect.waitForExistence(timeout: 15))
        XCTAssertFalse(effect.frame.isEmpty)
        XCTAssertTrue(app.frame.contains(effect.frame))
        XCTAssertTrue(effect.wait(for: \.label, toEqual: "0.1922 count/min per mg", timeout: 15))
        XCTAssertFalse(app.staticTexts["analysis-stale"].exists)
        capture("Updated Numeric Result", app)

        let export = app.buttons["analysis-export"]
        for _ in 0..<4 where !export.isHittable { app.swipeUp() }
        XCTAssertTrue(export.isHittable)

        app.navigationBars["Analysis Result"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["analysis-inputs"].label.contains("Caffeine"))
        XCTAssertTrue(app.buttons["analysis-output"].label.contains("Resting heart rate"))
        app.buttons["analysis-inputs"].tap()
        XCTAssertTrue(caffeine.waitForExistence(timeout: 5))
        XCTAssertTrue(caffeine.isHittable && caffeine.isSelected)
        XCTAssertLessThan(caffeine.frame.maxY, app.staticTexts["Activity"].frame.minY)
        caffeine.tap()
        XCTAssertFalse(app.staticTexts["Selected"].exists)
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["analysis-inputs"].label.contains("None selected"))
        XCTAssertFalse(analyze.isEnabled)

        app.buttons["analysis-output"].tap()
        XCTAssertTrue(restingHeartRate.waitForExistence(timeout: 5))
        XCTAssertTrue(restingHeartRate.isHittable && restingHeartRate.isSelected)
        XCTAssertLessThan(restingHeartRate.frame.maxY, app.staticTexts["Activity"].frame.minY)
        restingHeartRate.tap()
        XCTAssertTrue(app.buttons["analysis-output"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["analysis-output"].label.contains("None selected"))
        let timing = XCTAttachment(string: """
            100,000 fixture samples across 100 aligned days. The test releases the read after checking the Log edit
            and progress on return to Analysis. Timings include XCTest automation.
            Analyze tap to Log reachable: \(started.duration(to: logReachable)).
            Log reachable through selecting a day and editing Caffeine: \(logReachable.duration(to: logEdited)).
            Analyze through return to visible result: \(started.duration(to: finished)).
            """)
        timing.name = "Numeric Analysis Fixture Timing"
        timing.lifetime = .keepAlways
        add(timing)
    }

    @MainActor
    func testShowsAdjustedAssociationsAndExplainsCollinearity() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "40000"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"] = "adjusted"
        app.launch()
        app.buttons["Continue to Analysis"].tap()

        app.buttons["New Analysis"].tap()
        let inputs = app.buttons["analysis-inputs"]
        let search = app.searchFields.firstMatch
        let done = app.navigationBars.buttons["Done"]
        let names = ["Training load", "Training duration", "Training effort"]
        func selectInputs(_ names: [String]) {
            inputs.tap()
            search.tap()
            search.typeText("training")
            for name in names {
                let row = app.buttons.matching(NSPredicate(
                    format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "log-variable-", name
                )).firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 5))
                row.tap()
                XCTAssertTrue(row.isSelected)
            }
            app.navigationBars.buttons["Close"].tap()
            done.tap()
        }

        selectInputs(names)
        capture("Three Selected Inputs", app)
        app.buttons["analysis-output"].tap()
        search.tap()
        search.typeText("resting heart")
        app.buttons["health-variable-HKQuantityTypeIdentifierRestingHeartRate"].tap()

        let analyze = app.buttons["Analyze"]
        let result = app.navigationBars["Analysis Result"]
        let resultInputs = app.descendants(matching: .any).matching(identifier: "analysis-result-inputs").firstMatch
        analyze.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        for name in names {
            XCTAssertTrue((resultInputs.value as? String ?? "").contains(name))
        }
        capture("Adjusted Analysis Result", app)
        let estimates = app.staticTexts.matching(identifier: "analysis-effect")
        let expected: Set<String> = ["-2 count/min per W", "5 count/min per min", "1 count/min per reps"]
        var visibleEstimates = Set<String>()
        for page in 0..<4 {
            for estimate in estimates.allElementsBoundByIndex where estimate.isHittable {
                visibleEstimates.insert(estimate.label)
            }
            if visibleEstimates == expected || page == 3 { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertEqual(visibleEstimates, expected)
        capture("Adjusted Estimates and Intervals", app)

        result.buttons.firstMatch.tap()
        selectInputs(["Training sum"])
        analyze.tap()
        let issue = app.staticTexts["analysis-issue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 15))
        XCTAssertTrue(issue.label.contains("vary too closely together"))
        for name in names + ["Training sum"] {
            XCTAssertTrue((resultInputs.value as? String ?? "").contains(name))
        }
        XCTAssertFalse(estimates.firstMatch.exists)
        capture("Collinear Analysis Result", app)
    }

    @MainActor
    func testShowsCountUnitsAndExplainsSparseCountOutput() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "40000"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"] = "adjusted"
        app.launch()
        app.buttons["Continue to Analysis"].tap()

        app.buttons["New Analysis"].tap()
        let inputs = app.buttons["analysis-inputs"]
        let output = app.buttons["analysis-output"]
        let analyze = app.buttons["Analyze"]
        let result = app.navigationBars["Analysis Result"]
        let effect = app.staticTexts["analysis-effect"]
        selectLogVariable("Training load", from: inputs, in: app)
        app.navigationBars.buttons["Close"].tap()
        app.navigationBars.buttons["Done"].tap()
        selectLogVariable("Training effort", from: output, in: app)
        XCTAssertTrue(analyze.waitForExistence(timeout: 5))
        analyze.tap()
        XCTAssertTrue(effect.waitForExistence(timeout: 5))
        XCTAssertEqual(effect.label, "3 reps per W")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "best-fit differences in daily counts")).firstMatch.exists)
        capture("Count Result", app)

        result.buttons.firstMatch.tap()
        selectLogVariable("Rare episodes", from: output, in: app)
        analyze.tap()
        let issue = app.staticTexts["analysis-issue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        XCTAssertEqual(issue.label, "Too little count variation in Rare episodes.")
        XCTAssertFalse(effect.exists)
        capture("Sparse Count Result", app)
    }

    @MainActor
    func testComparesWalkAndRestedYesNoDays() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "40000"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"] = "adjusted"
        app.launch()
        app.buttons["Continue to Analysis"].tap()

        app.buttons["New Analysis"].tap()
        let inputs = app.buttons["analysis-inputs"]
        let output = app.buttons["analysis-output"]
        let analyze = app.buttons["Analyze"]
        selectLogVariable("Evening walk", from: inputs, in: app)
        app.navigationBars.buttons["Close"].tap()
        app.navigationBars.buttons["Done"].tap()
        selectLogVariable("Rested", from: output, in: app)
        analyze.tap()

        let effect = app.staticTexts["analysis-effect"]
        XCTAssertTrue(effect.waitForExistence(timeout: 5))
        XCTAssertEqual(effect.label, "50 percentage points for Yes versus No")
        XCTAssertEqual(app.staticTexts["analysis-conclusion"].label, "Higher chance of Yes for Rested on Evening walk Yes days versus No days")
        let interval = app.staticTexts.containing(NSPredicate(
            format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Approx. 95% interval", "percentage points"
        )).firstMatch
        XCTAssertTrue(interval.exists)
        let confidence = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND (label CONTAINS %@ OR value == %@)", "analysis-confidence", "Moderate", "Moderate"
        )).firstMatch
        XCTAssertTrue(confidence.exists)
    }

    @MainActor
    func testComparesLabeledCategoriesAndExplainsSparseGroups() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "80000"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"] = "categories"
        app.launch()
        app.buttons["Continue to Analysis"].tap()

        app.buttons["New Analysis"].tap()
        let output = app.buttons["analysis-output"]
        selectLogVariable("Work location", from: app.buttons["analysis-inputs"], in: app)
        app.navigationBars.buttons["Close"].tap()
        app.navigationBars.buttons["Done"].tap()
        selectLogVariable("Evening mood", from: output, in: app)
        app.buttons["Analyze"].tap()

        let conclusion = app.staticTexts["Lower chance of Focused for Evening mood with Work location recorded as Studio versus Office"]
        XCTAssertTrue(conclusion.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["-60 percentage points for Studio versus Office"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Approx. 95% interval")).firstMatch.exists)
        capture("Named Category Comparisons", app)

        let reference = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "40 aligned days · Reference")).firstMatch
        for _ in 0..<7 where !reference.isHittable { app.swipeUp() }
        XCTAssertTrue(reference.isHittable, app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Not observed")).firstMatch.exists)
        capture("Category Coverage", app)

        app.navigationBars["Analysis Result"].buttons.firstMatch.tap()
        selectLogVariable("Rare setting", from: output, in: app)
        app.buttons["Analyze"].tap()
        let issue = app.staticTexts["analysis-issue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        XCTAssertEqual(issue.label, "Too few days in a category for Rare setting.")
        XCTAssertFalse(app.staticTexts["analysis-effect"].exists)
        capture("Sparse Category Result", app)
    }

    @MainActor
    func testComparesOrderedRatingsAndExplainsSparseVariation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "40000"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"] = "adjusted"
        app.launch()
        app.buttons["Continue to Analysis"].tap()

        app.buttons["New Analysis"].tap()
        let inputs = app.buttons["analysis-inputs"]
        let output = app.buttons["analysis-output"]
        let analyze = app.buttons["Analyze"]
        selectLogVariable("Daily energy", from: inputs, in: app)
        app.navigationBars.buttons["Close"].tap()
        app.navigationBars.buttons["Done"].tap()
        selectLogVariable("Daily recovery", from: output, in: app)
        analyze.tap()

        let effect = app.staticTexts["analysis-effect"]
        XCTAssertTrue(effect.waitForExistence(timeout: 5))
        XCTAssertTrue(effect.label.contains("percentile points for High versus Low"))
        let conclusion = app.staticTexts["analysis-conclusion"]
        XCTAssertTrue(conclusion.isHittable)
        XCTAssertEqual(conclusion.label, "Higher Daily recovery ratings for Daily energy rated High versus Low")
        let interval = app.staticTexts.containing(NSPredicate(
            format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Approx. 95% interval", "percentile points"
        )).firstMatch
        XCTAssertTrue(interval.exists)
        capture("Ordered Rating Result", app)

        let chart = revealResultChart(in: app)
        XCTAssertEqual(chart.label, "Observed ratings for Daily energy and Daily recovery")
        XCTAssertEqual(chart.value as? String, "Daily energy levels, Low, Steady, and High. Daily recovery levels, Rough, Fair, and Restored.")
        capture("Ordered Rating Chart", app)

        app.navigationBars["Analysis Result"].buttons.firstMatch.tap()
        selectLogVariable("Mood stability", from: output, in: app)
        analyze.tap()
        let issue = app.staticTexts["analysis-issue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        XCTAssertEqual(issue.label, "Too little rating variation in Mood stability.")
        XCTAssertFalse(effect.exists)
        capture("Sparse Rating Result", app)
    }

    @MainActor
    private func revealResultChart(in app: XCUIApplication) -> XCUIElement {
        let chart = app.descendants(matching: .any).matching(identifier: "analysis-chart").firstMatch
        for _ in 0..<8 {
            if chart.exists && chart.isHittable { return chart }
            let above = chart.exists && !chart.frame.isEmpty && chart.frame.midY < app.frame.midY
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.85 : 0.35))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(chart.isHittable, app.debugDescription)
        return chart
    }

    @MainActor
    private func selectLogVariable(_ name: String, from picker: XCUIElement, in app: XCUIApplication) {
        let search = app.searchFields.firstMatch
        picker.tap()
        search.tap()
        search.typeText(name)
        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "log-variable-", name
        )).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
    }

    #if DEBUG
    @MainActor
    func testLogSaveOverlapsFullHistoryDiscoveryOnDevice() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appendingPathComponent("DailyLog.json")
        let fixture = AnalysisHealthFixture(count: 100_000, hasAlternateSource: false, numeric: true,
                                            adjusted: false, categories: false, holdsReadForProgress: false)
        let pulse = HKQuantityTypeIdentifier.restingHeartRate.rawValue
        let catalog = [ImportedHealthVariable(identifier: pulse, sampleType: pulse, name: "Pulse",
                                               unit: "count/min", dailySummary: .mean)]
        var session = HealthAnalysisSession(storeURL: store, healthCatalog: catalog, healthReader: fixture)
        fixture.seedNumericLog(in: &session)
        try await session.requestHealthAccess()
        let caffeine = try XCTUnwrap(session.quantities.first)
        let snapshot = session
        var finished = false
        let discovery = Task {
            defer { finished = true }
            return await snapshot.discover()
        }
        var edit: Range<ContinuousClock.Instant>?
        var maximumWakeDelay = Duration.zero
        while !finished {
            let wake = ContinuousClock.now + .milliseconds(5)
            try await Task.sleep(until: wake, clock: .continuous)
            maximumWakeDelay = max(maximumWakeDelay, wake.duration(to: .now))
            if edit == nil, await fixture.generationStarted != nil, !finished {
                let started = ContinuousClock.now
                session.selectTab(.log)
                session.editQuantity(caffeine.id, on: session.logDay, text: "12")
                XCTAssertEqual(session.recordedQuantity(caffeine.id, on: session.logDay), 12)
                edit = started..<ContinuousClock.now
            }
        }
        let report = await discovery.value
        let question = AnalysisConfiguration(inputs: [.log(caffeine.id)], output: .health(pulse))
        let suggestion = try XCTUnwrap(report.suggestions.first { $0.configuration == question })
        XCTAssertEqual(suggestion.run.result.coverage?.observations, 100)
        let start = await fixture.generationStarted
        let end = await fixture.generationFinished
        let generation = try XCTUnwrap(start)..<XCTUnwrap(end)
        let interval = try XCTUnwrap(edit)
        XCTAssertTrue(generation.overlaps(interval))
        let latency = interval.lowerBound.duration(to: interval.upperBound)
        XCTAssertLessThan(latency, .seconds(1))
        XCTAssertEqual(HealthAnalysisSession(storeURL: store).recordedQuantity(caffeine.id, on: session.logDay), 12)
        print("100000-measurement session fixture: Log select/edit/read during full Health generation \(latency), maximum 5 ms main-actor wake delay \(maximumWakeDelay)")
    }
    #endif

    @MainActor
    func testStopsFullHistorySearchAndOpensItsFirstResult() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "100000"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"] = "older"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_PENDING_READ"] = "1"
        app.launch()
        app.buttons["Request Apple Health Access"].tap()
        app.buttons["Continue to Analysis"].tap()
        app.buttons["Discover"].tap()
        let fullSearch = app.buttons["Search Full History"]
        XCTAssertTrue(fullSearch.waitForExistence(timeout: 20))
        fullSearch.tap()
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Caffeine", "Water")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["Stop Search"].tap()
        XCTAssertTrue(app.staticTexts["Search stopped."].exists)
        result.tap()
        XCTAssertTrue(app.navigationBars["Analysis Result"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Save"].exists)
    }

    @MainActor
    func testDiscoversAndSavesAFullHistorySuggestionWhileLogStaysAvailable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "100000"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_NUMERIC"] = "1"
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_PENDING_READ"] = "1"
        app.launch()
        app.buttons["Request Apple Health Access"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Manage access in Health")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["Continue to Analysis"].tap()
        let discover = app.buttons["Discover"]
        discover.tap()
        let resume = app.buttons["resume-fixture-read"]
        XCTAssertTrue(resume.waitForExistence(timeout: 20))
        resume.tap()
        let started = ContinuousClock.now
        app.tabBars.buttons["Log"].tap()
        XCTAssertTrue(app.buttons["logDay-0"].waitForExistence(timeout: 5))
        app.buttons["logDay-1"].tap()
        XCTAssertTrue(app.buttons["logDay-1"].isSelected)
        let field = app.textFields["Caffeine (mg)"]
        field.tap()
        field.typeText("12")
        XCTAssertEqual(app.buttons["logDay-1"].value as? String, "Edits saved")
        app.buttons["logDay-2"].tap()
        let logLatency = started.duration(to: .now)
        app.tabBars.buttons["Analysis"].tap()
        XCTAssertTrue(discover.waitForExistence(timeout: 5))
        let searchStarted = ContinuousClock.now
        discover.tap()
        let title = "Resting heart rate by Caffeine"
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 120))
        let elapsed = searchStarted.duration(to: .now)
        print("100000-measurement UI fixture: leaving Discover, navigating Log and editing \(logLatency), separate Discover request through visible suggestion \(elapsed)")
        let more = app.buttons["Find More Associations"]
        XCTAssertTrue(more.isHittable)
        more.tap()
        XCTAssertTrue(app.buttons[title].isHittable)
        app.buttons[title].tap()
        XCTAssertTrue(app.navigationBars["Analysis Result"].waitForExistence(timeout: 5))
        app.buttons["Save"].tap()
        XCTAssertEqual(app.textFields["Title"].value as? String, title)
        app.navigationBars["Save Analysis"].buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons[title].exists)
    }

    @MainActor
    func testAnalysisNavigationAndDailyQuantityLog() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_HISTORY"] = "0"
        app.launch()

        app.buttons["Set Up Custom Tracking"].tap()
        XCTAssertTrue(app.navigationBars["Log Categories"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["Continue to Analysis"].tap()

        let tabs = app.tabBars
        XCTAssertTrue(tabs.buttons["Analysis"].isSelected)
        XCTAssertEqual(tabs.buttons.count, 2)
        XCTAssertTrue(app.staticTexts["No saved analyses yet."].exists)
        try app.performAccessibilityAudit(for: [.dynamicType, .textClipped, .sufficientElementDescription])
        capture("Analysis", app)

        app.buttons["New Analysis"].tap()
        XCTAssertTrue(app.navigationBars["New Analysis"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["analysis-inputs"].label.contains("None selected"))
        XCTAssertTrue(app.buttons["analysis-output"].label.contains("None selected"))
        capture("New Analysis", app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Discover"].tap()
        XCTAssertTrue(app.navigationBars["Discover"].waitForExistence(timeout: 5))
        capture("Discover", app)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        capture("Settings", app)
        app.buttons["Done"].tap()
        tabs.buttons["Log"].tap()
        let today = app.buttons["logDay-0"]
        XCTAssertTrue(today.isSelected)
        XCTAssertEqual(today.value as? String, "No saved edits")
        XCTAssertTrue(app.staticTexts["No tracking variables configured."].exists)
        capture("Log", app)

        let dateHeader = app.staticTexts["selectedLogDate"]
        let todayLabel = dateHeader.label
        showPreviousWeek(in: app)
        let earlier = app.buttons["logDay-7"]
        earlier.tap()
        XCTAssertTrue(earlier.isSelected)
        XCTAssertNotEqual(dateHeader.label, todayLabel)

        let categories = app.buttons["Log Categories"]
        categories.tap()
        XCTAssertTrue(app.navigationBars["Log Categories"].waitForExistence(timeout: 5))
        capture("Empty Log Categories", app)
        app.buttons["Add Variable"].tap()
        app.buttons["Add Quantity"].tap()
        XCTAssertTrue(app.navigationBars["New Quantity"].waitForExistence(timeout: 5))
        capture("New Quantity", app)
        let name = app.textFields["quantityName"]
        name.tap()
        name.typeText("Caffeine")
        let unit = app.textFields["quantityUnit"]
        unit.tap()
        unit.typeText("mg")
        let defaultValue = app.textFields["Default value"]
        defaultValue.tap()
        defaultValue.typeText("0")
        app.buttons["Save"].tap()
        let caffeine = categoryButton(labeled: "Caffeine (mg)", in: app)
        XCTAssertTrue(caffeine.waitForExistence(timeout: 5))
        capture("Log Categories", app)
        app.buttons["Done"].tap()

        let field = app.textFields["Caffeine (mg)"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["logDay-8"].tap()
        XCTAssertTrue(app.staticTexts["No tracking variables for this day."].exists)
        XCTAssertFalse(field.exists)
        earlier.tap()
        XCTAssertTrue(earlier.isSelected)
        XCTAssertEqual(field.placeholderValue, "0")
        XCTAssertEqual(earlier.value as? String, "No saved edits")
        field.tap()
        field.typeText("12.5")
        let decimalEntered = NSPredicate(format: "value == %@", "12.5")
        expectation(for: decimalEntered, evaluatedWith: field)
        waitForExpectations(timeout: 5)
        field.typeKey(".", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Enter a valid number."].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "12.5.")
        field.typeText("\n")
        capture("Invalid Entry", app)
        field.tap()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("7.25")
        XCTAssertEqual(field.value as? String, "7.25")
        XCTAssertTrue(app.staticTexts["Enter a valid number."].waitForNonExistence(timeout: 5))
        field.typeText("\n")
        XCTAssertEqual(field.value as? String, "7.25")
        XCTAssertEqual(earlier.value as? String, "Edits saved")
        capture("Backdated Log", app)

        tabs.buttons["Analysis"].tap()
        tabs.buttons["Log"].tap()
        XCTAssertTrue(today.isSelected)
        XCTAssertEqual(field.placeholderValue, "0")
        XCTAssertTrue(app.staticTexts["Default value"].exists)
        XCTAssertEqual(today.value as? String, "No saved edits")
        capture("Assumed Default", app)

        let yesterday = app.buttons["logDay-1"]
        yesterday.tap()
        XCTAssertEqual(yesterday.value as? String, "No saved edits")
        app.buttons["Confirm Day"].tap()
        XCTAssertEqual(yesterday.value as? String, "Day confirmed")
        XCTAssertEqual(field.value as? String, "0")
        XCTAssertTrue(app.staticTexts["Confirmed default"].exists)
        capture("Confirmed Default", app)

        today.tap()
        field.tap()
        field.typeText("0")
        XCTAssertEqual(today.value as? String, "Edits saved")
        XCTAssertFalse(app.staticTexts["Default value"].exists)
        field.typeText("\n")
        capture("Explicit Zero", app)

        app.terminate()
        app.launch()
        tabs.buttons["Log"].tap()
        XCTAssertTrue(today.isSelected)
        XCTAssertEqual(field.value as? String, "0")
        XCTAssertEqual(today.value as? String, "Edits saved")
        yesterday.tap()
        XCTAssertEqual(yesterday.value as? String, "Day confirmed")
        XCTAssertEqual(field.value as? String, "0")
        XCTAssertTrue(app.staticTexts["Confirmed default"].exists)
        showPreviousWeek(in: app)
        earlier.tap()
        XCTAssertEqual(field.value as? String, "7.25")
        XCTAssertEqual(earlier.value as? String, "Edits saved")

        categories.tap()
        caffeine.tap()
        XCTAssertTrue(app.navigationBars["Edit Quantity"].waitForExistence(timeout: 5))
        let changeDefault = app.switches["Change Default"]
        changeDefault.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(changeDefault.value as? String, "1")
        let historicalDefault = app.switches["Apply to Earlier Dates"]
        XCTAssertEqual(historicalDefault.value as? String, "0")
        capture("Default Effective Date", app)
        historicalDefault.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(historicalDefault.value as? String, "1")
        let editingDefault = app.textFields["Default value"]
        editingDefault.tap()
        editingDefault.typeText(XCUIKeyboardKey.delete.rawValue + "10")
        editingDefault.typeText("\n")
        capture("Earlier Default Effective Date", app)
        app.buttons["Save"].tap()
        XCTAssertTrue(caffeine.waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertEqual(field.value as? String, "7.25")

        tabs.buttons["Analysis"].tap()
        tabs.buttons["Log"].tap()
        XCTAssertEqual(field.value as? String, "0")
        XCTAssertEqual(today.value as? String, "Edits saved")
        let skipped = app.buttons["logDay-2"]
        skipped.tap()
        XCTAssertEqual(field.placeholderValue, "10")
        XCTAssertEqual(skipped.value as? String, "No saved edits")
        capture("Earlier Day With Revised Prefill", app)
        yesterday.tap()
        XCTAssertEqual(yesterday.value as? String, "Day confirmed")
        XCTAssertEqual(field.value as? String, "0")
        XCTAssertTrue(app.staticTexts["Confirmed default"].exists)
        field.tap()
        XCTAssertTrue(app.staticTexts["Confirmed default"].exists)
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(app.staticTexts["Enter a valid number."].exists)
        XCTAssertTrue(app.staticTexts["Saved confirmed default (0)"].exists)
        XCTAssertEqual(yesterday.value as? String, "Day confirmed")
        field.typeText("\n")
        capture("Incomplete Correction", app)
        field.tap()
        field.typeText("5")
        field.typeText("\n")
        XCTAssertEqual(field.value as? String, "5")
        XCTAssertEqual(yesterday.value as? String, "Day confirmed")
        XCTAssertFalse(app.staticTexts["Confirmed default"].exists)
        capture("Corrected Confirmed Day", app)

        showPreviousWeek(in: app)
        earlier.tap()
        categories.tap()
        caffeine.tap()
        XCTAssertTrue(app.navigationBars["Edit Quantity"].waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" intake")
        name.typeText("\n")
        let endDate = app.switches["Set End Date"]
        endDate.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(endDate.value as? String, "1")
        capture("Edit Tracking Period", app)
        app.buttons["Save"].tap()
        let warning = app.alerts["Remove entries after the end date?"]
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        capture("Confirm End Date", app)
        warning.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Edit Quantity"].exists)
        app.buttons["Save"].tap()
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        warning.buttons["Remove Entries and Save"].tap()
        let archived = categoryButton(labeled: "Caffeine intake (mg)", in: app)
        XCTAssertTrue(archived.waitForExistence(timeout: 5))
        capture("Archived Category", app)
        app.buttons["Done"].tap()
        XCTAssertEqual(app.textFields["Caffeine intake (mg)"].value as? String, "7.25")
        tabs.buttons["Analysis"].tap()
        tabs.buttons["Log"].tap()
        XCTAssertTrue(today.isSelected)
        XCTAssertEqual(today.value as? String, "No saved edits")
        XCTAssertTrue(app.staticTexts["No tracking variables for this day."].exists)
        capture("Day After Tracking End", app)

        categories.tap()
        archived.tap()
        app.buttons["Remove Quantity"].tap()
        let removal = app.alerts["Remove Caffeine intake?"]
        XCTAssertTrue(removal.waitForExistence(timeout: 5))
        capture("Confirm Quantity Removal", app)
        removal.buttons["Remove"].tap()
        XCTAssertTrue(app.staticTexts["No tracking variables"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        showPreviousWeek(in: app)
        earlier.tap()
        XCTAssertEqual(earlier.value as? String, "No saved edits")
    }

    @MainActor
    func testDailyLogCSVPreviewCancelImportAndReopen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_CSV"] = """
            name,type,unit,2026-03-08
            Still water,quantity,mL,1500
            Coffee,count,cups,0
            Walk,yes_no,,no
            """
        app.launch()
        app.buttons["Continue to Analysis"].tap()
        app.tabBars.buttons["Log"].tap()

        func chooseCSV() {
            app.buttons["Import Daily Log CSV"].tap()
            app.buttons["Choose CSV File"].tap()
        }
        chooseCSV()
        XCTAssertTrue(app.staticTexts["Coffee"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["No tracking variables configured."].waitForExistence(timeout: 5))
        chooseCSV()
        XCTAssertTrue(app.staticTexts["Still water"].waitForExistence(timeout: 5))
        app.buttons["Import"].tap()
        XCTAssertTrue(app.textFields["Still water (mL)"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        app.buttons["New Analysis"].tap()
        selectLogVariable("Coffee", from: app.buttons["analysis-inputs"], in: app)
        app.navigationBars.buttons["Close"].tap()
        app.navigationBars.buttons["Done"].tap()
        selectLogVariable("Still water", from: app.buttons["analysis-output"], in: app)
        XCTAssertTrue(app.buttons["Analyze"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Analyze"].isEnabled)
        app.tabBars.buttons["Log"].tap()
        app.buttons["Import Daily Log CSV"].tap()
        app.buttons["Copy Prompt"].tap()
        XCTAssertTrue(app.buttons["Prompt Copied"].waitForExistence(timeout: 5))
        app.buttons["Choose CSV File"].tap()
        XCTAssertTrue(app.staticTexts["No changes to import."].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTypedDailyLogControlsAndBackdatedValues() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launch()
        app.buttons["Continue to Analysis"].tap()
        app.tabBars.buttons["Log"].tap()
        capture("Log Before Tracking", app)

        let earlier = app.buttons["logDay-1"]
        let today = app.buttons["logDay-0"]
        earlier.tap()
        app.buttons["Log Categories"].tap()

        app.buttons["Add Variable"].tap()
        capture("Add Tracking Variable", app)
        app.buttons["Add Count"].tap()
        capture("New Count", app)
        enter("Coffee", in: app.textFields["logVariableName"])
        enter("cups", in: app.textFields["Unit (optional)"])
        enter("0", in: app.textFields["Default value (optional)"])
        app.navigationBars.buttons["Save"].tap()

        startVariable("Add Yes/No", named: "Exercised", in: app, captureAs: "New Yes No")
        choose("No", from: app.buttons["logVariableDefault"], in: app)
        app.navigationBars.buttons["Save"].tap()

        startVariable("Add Rating", named: "Energy", in: app, captureAs: "New Rating")
        enter("Steady", in: app.textFields["Option 1"])
        enter("Strong", in: app.textFields["Option 2"])
        app.navigationBars.buttons["Save"].tap()

        startVariable("Add Category", named: "Location", in: app, captureAs: "New Category")
        enter("Office", in: app.textFields["Option 1"])
        enter("Home", in: app.textFields["Option 2"])
        app.navigationBars.buttons["Save"].tap()

        XCTAssertTrue(app.navigationBars["Log Categories"].waitForExistence(timeout: 5))
        capture("Typed Log Categories", app)
        app.buttons["Done"].tap()

        let count = app.textFields["Coffee (cups)"]
        let exercised = app.buttons["Exercised"]
        let energy = app.buttons["Energy"]
        let location = app.buttons["Location"]
        XCTAssertEqual(earlier.value as? String, "No saved edits")
        XCTAssertEqual(count.placeholderValue, "0")
        XCTAssertEqual(exercised.value as? String, "No")
        XCTAssertEqual(energy.value as? String, "Choose")
        capture("Typed Defaults", app)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription])

        enter("0", in: count)
        XCTAssertEqual(earlier.value as? String, "Edits saved")
        choose("No", from: exercised, in: app)
        energy.tap()
        XCTAssertLessThan(app.buttons["Steady"].frame.minY, app.buttons["Strong"].frame.minY)
        capture("Ordered Rating Options", app)
        app.buttons["Strong"].tap()
        choose("Home", from: location, in: app)
        XCTAssertEqual(earlier.value as? String, "Edits saved")
        XCTAssertFalse(app.staticTexts["Default value"].exists)
        capture("Backdated Typed Values", app)

        today.tap()
        XCTAssertEqual(today.value as? String, "No saved edits")
        XCTAssertEqual(count.placeholderValue, "0")
        XCTAssertEqual(energy.value as? String, "Choose")
        app.buttons["Confirm Day"].tap()
        XCTAssertEqual(today.value as? String, "Day confirmed")
        XCTAssertEqual(count.value as? String, "0")
        XCTAssertEqual(location.value as? String, "Choose")
        capture("Confirmed Typed Defaults", app)

        app.buttons["Log Categories"].tap()
        categoryButton(labeled: "Energy", in: app).tap()
        XCTAssertTrue(app.navigationBars["Energy"].waitForExistence(timeout: 5))
        choose("Steady", from: app.buttons["logVariableDefault"], in: app)
        capture("Change Rating Default", app)
        app.navigationBars.buttons["Save"].tap()
        app.buttons["Done"].tap()
        XCTAssertEqual(today.value as? String, "Day confirmed")
        XCTAssertEqual(energy.value as? String, "Steady")
        app.buttons["Confirm New Values"].tap()

        app.terminate()
        app.launch()
        app.tabBars.buttons["Log"].tap()
        XCTAssertEqual(today.value as? String, "Day confirmed")
        XCTAssertEqual(exercised.value as? String, "No")
        XCTAssertEqual(energy.value as? String, "Steady")
        earlier.tap()
        XCTAssertEqual(earlier.value as? String, "Edits saved")
        XCTAssertEqual(count.value as? String, "0")
        XCTAssertEqual(exercised.value as? String, "No")
        XCTAssertEqual(energy.value as? String, "Strong")
        XCTAssertEqual(location.value as? String, "Home")

        app.buttons["Export Daily Log CSV"].tap()
        XCTAssertTrue(app.cells["Save to Files"].waitForExistence(timeout: 10), app.debugDescription)
    }

    @MainActor
    func testRecordingAndClearingABackdatedLocalTime() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launchEnvironment["HEALTH_ANALYSIS_UI_TEST_STORE"] = UUID().uuidString
        app.launchEnvironment["TZ"] = "Pacific/Kiritimati"
        app.launch()
        app.buttons["Continue to Analysis"].tap()
        app.tabBars.buttons["Log"].tap()

        let earlier = app.buttons["logDay-1"]
        let today = app.buttons["logDay-0"]
        earlier.tap()
        XCTAssertEqual(app.staticTexts["selectedLogDate"].label, earlier.label)
        app.buttons["Log Categories"].tap()
        startVariable("Add Time", named: "Last caffeine", in: app, captureAs: "New Time")
        XCTAssertEqual(app.buttons["logVariableDefault"].value as? String, "No default")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Log Categories"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()

        let time = app.buttons["Last caffeine"]
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        XCTAssertEqual(time.value as? String, "Set Time")
        time.tap()
        let picker = app.navigationBars["Last caffeine"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons["Cancel"].tap()
        XCTAssertEqual(time.value as? String, "Set Time")
        XCTAssertEqual(earlier.value as? String, "No saved edits")

        time.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let wheels = app.pickerWheels
        XCTAssertEqual(wheels.count, 2)
        wheels.element(boundBy: 0).adjust(toPickerWheelValue: "14")
        wheels.element(boundBy: 1).adjust(toPickerWheelValue: "37")
        picker.buttons["Done"].tap()
        XCTAssertEqual(time.value as? String, "14:37")
        XCTAssertEqual(earlier.value as? String, "Edits saved")
        app.buttons["Confirm Day"].tap()
        XCTAssertEqual(earlier.value as? String, "Day confirmed")
        XCTAssertEqual(time.value as? String, "14:37")

        app.terminate()
        app.launch()
        app.tabBars.buttons["Log"].tap()
        XCTAssertTrue(today.isSelected)
        XCTAssertEqual(time.value as? String, "Set Time")
        earlier.tap()
        XCTAssertTrue(earlier.isSelected)
        XCTAssertEqual(app.staticTexts["selectedLogDate"].label, earlier.label)
        XCTAssertEqual(earlier.value as? String, "Day confirmed")
        XCTAssertEqual(time.value as? String, "14:37")
        time.tap()
        app.buttons["Clear Time"].tap()
        XCTAssertEqual(time.value as? String, "Set Time")
        XCTAssertEqual(earlier.value as? String, "Day confirmed")
    }

    @MainActor
    private func startVariable(_ type: String, named name: String, in app: XCUIApplication, captureAs title: String) {
        app.buttons["Add Variable"].tap()
        app.buttons[type].tap()
        let field = app.textFields["logVariableName"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        capture(title, app)
        enter(name, in: field)
    }

    @MainActor
    private func enter(_ text: String, in field: XCUIElement) {
        field.tap()
        field.typeText(text)
    }

    @MainActor
    private func choose(_ title: String, from menu: XCUIElement, in app: XCUIApplication) {
        menu.tap()
        app.buttons[title].tap()
    }

    @MainActor
    private func categoryButton(labeled label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    @MainActor
    private func showPreviousWeek(in app: XCUIApplication) {
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = app.buttons["logDay-5"].coordinate(withNormalizedOffset: center)
        let end = app.buttons["logDay-1"].coordinate(withNormalizedOffset: center)
        start.press(forDuration: 0.1, thenDragTo: end)
    }

    @MainActor
    private func capture(_ screen: String, _ app: XCUIApplication) {
        guard ProcessInfo.processInfo.environment["CAPTURE_SCREENSHOTS"] == "true" else { return }
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = screen
        image.lifetime = .keepAlways
        add(image)
    }
}
