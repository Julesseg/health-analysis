import Foundation
import HealthAnalysisCore
import HealthKit

@main
struct HealthKitMappingCheck {
    static func main() throws {
        let catalog = HealthCatalog.current
        let headerIDs = Set(try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n").map(String.init))
            .subtracting(["HKCategoryTypeIdentifierEnvironmentalAudioExposureEvent"])
        let mappedIDs = Set(HealthQuantityDefinition.all.map(\.identifier.rawValue))
            .union(HealthCategoryDefinition.all.map(\.identifier.rawValue))
        precondition(mappedIDs == headerIDs, "Missing: \(headerIDs.subtracting(mappedIDs)), extra: \(mappedIDs.subtracting(headerIDs))")
        for definition in HealthQuantityDefinition.all {
            let type = HKQuantityType(definition.identifier)
            precondition(type.is(compatibleWith: HKUnit(from: definition.unit)), "Bad unit for \(type.identifier): \(definition.unit)")
        }

        let source = HealthContributor(id: "fixture.watch", name: "Fixture Watch")
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let end = start.addingTimeInterval(600)
        for (type, quantity, expected) in [
            (HKQuantityTypeIdentifier.restingHeartRate, HKQuantity(unit: HKUnit(from: "count/s"), doubleValue: 1), HealthMeasurementValue.quantity(60, unit: "count/min")),
            (.heartRateVariabilitySDNN, HKQuantity(unit: .second(), doubleValue: 0.045), .quantity(45, unit: "ms")),
            (.heartRateVariabilityRMSSD, HKQuantity(unit: .second(), doubleValue: 0.06), .quantity(60, unit: "ms")),
            (.oxygenSaturation, HKQuantity(unit: .percent(), doubleValue: 0.97), .quantity(97, unit: "%"))
        ] {
            let sample = HKQuantitySample(type: HKQuantityType(type), quantity: quantity, start: start, end: start)
            let observations = HealthKitHistoryReader.mapSample(sample, in: catalog.families[type.rawValue]!, contributor: source)
            precondition(observations.count == 1, "Missing mapping for \(type)")
            let observation = observations[0]
            precondition(observation.variable == type.rawValue && observation.record == sample.uuid)
            precondition(observation.start == start && observation.end == start && observation.contributor == source)
            precondition(observation.value == expected, "Wrong mapping for \(type)")
        }

        let sleep = HKCategoryType(.sleepAnalysis)
        let asleep = HKCategorySample(type: sleep, value: HKCategoryValueSleepAnalysis.asleepDeep.rawValue, start: start, end: end)
        let observations = HealthKitHistoryReader.mapSample(asleep, in: catalog.families[sleep.identifier]!, contributor: source)
        precondition(observations.map(\.value) == [.category(4, label: "Deep sleep"), .quantity(10, unit: "min")])
        precondition(observations.allSatisfy { $0.start == start && $0.end == end && $0.contributor == source })
        precondition(Set(observations.map(\.variable)).count == 2)

        let workout = HKWorkout(
            activityType: .running, start: start, end: end, duration: 540,
            totalEnergyBurned: HKQuantity(unit: .kilocalorie(), doubleValue: 100),
            totalDistance: HKQuantity(unit: .meter(), doubleValue: 1500), metadata: nil
        )
        let workoutType = HKObjectType.workoutType().identifier
        let workoutValues = Dictionary(uniqueKeysWithValues:
            HealthKitHistoryReader.mapSample(workout, in: catalog.families[workoutType]!, contributor: source)
                .map { ($0.variable, $0.value) }
        )
        precondition(workoutValues["\(workoutType)/duration"] == .quantity(9, unit: "min"))
        precondition(workoutValues["\(workoutType)/activity-type"] == .category(37, label: "Running"))
        precondition(workoutValues["\(workoutType)/HKQuantityTypeIdentifierActiveEnergyBurned"] == .quantity(100, unit: "kcal"))
        precondition(workoutValues["\(workoutType)/HKQuantityTypeIdentifierDistanceWalkingRunning"] == .quantity(1500, unit: "m"))

        print("Checked \(mappedIDs.count) SDK identifiers and \(HealthQuantityDefinition.all.count) quantity units.")
        print("Resting heart rate, SDNN, RMSSD, oxygen saturation, sleep stage/duration, and workout fixtures passed.")
    }
}
