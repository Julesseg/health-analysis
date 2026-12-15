import HealthAnalysisCore
import HealthKit

enum HealthStructuredSamples {
    static let families: [HealthSampleFamily] = [
        workout, workoutRoute, bloodPressure, food, electrocardiogram, audiogram, stateOfMind, visionPrescription,
        assessment(HKSamplePredicate<HKGAD7Assessment>.gad7Assessment().sampleType, "GAD-7 score"),
        assessment(HKSamplePredicate<HKPHQ9Assessment>.phq9Assessment().sampleType, "PHQ-9 score"),
        HealthSampleFamily(type: HKSeriesType.heartbeat(), category: .heart, fields: [
            HealthSampleField("", "Heartbeat interval", "ms", .mean) { (_: HKHeartbeatSeriesSample) in nil }
        ])
    ]

    private static let workout = HealthSampleFamily(type: .workoutType(), category: .activity, fields: [
        HealthSampleField("duration", "Workout duration", "min", .sum) { (sample: HKWorkout) in
            .quantity(sample.duration / 60, unit: "min")
        },
        HealthSampleField("activity-type", "Workout activity type", nil, .categories) { (sample: HKWorkout) in
            healthCategory(Int(sample.workoutActivityType.rawValue), labels: HealthStructuredLabels.workoutActivities)
        },
        HealthSampleField("event", "Workout event", nil, .events) { (sample: HKWorkout, limit: Int) in
            (sample.workoutEvents ?? []).prefix(limit).enumerated().map { index, event in
                HealthSampleComponent(
                    value: healthCategory(event.type.rawValue, labels: HealthStructuredLabels.workoutEvents),
                    identity: String(index), interval: event.dateInterval
                )
            }
        },
        HealthSampleField("segment-type", "Workout segment activity type", nil, .categories) { (sample: HKWorkout, limit: Int) in
            sample.workoutActivities.prefix(limit).compactMap { activity in
                guard let end = activity.endDate else { return nil }
                return HealthSampleComponent(
                    value: healthCategory(Int(activity.workoutConfiguration.activityType.rawValue),
                                          labels: HealthStructuredLabels.workoutActivities),
                    identity: activity.uuid.uuidString, interval: DateInterval(start: activity.startDate, end: end)
                )
            }
        },
        HealthSampleField("segment-duration", "Workout segment duration", "min", .sum) { (sample: HKWorkout, limit: Int) in
            sample.workoutActivities.prefix(limit).compactMap { activity in
                guard let end = activity.endDate else { return nil }
                return HealthSampleComponent(
                    value: .quantity(activity.duration / 60, unit: "min"),
                    identity: activity.uuid.uuidString, interval: DateInterval(start: activity.startDate, end: end)
                )
            }
        }
    ] + workoutStatistics, additionalReadTypes: [.workoutType()], sourceName: "Workout")

    private static let workoutRoute = HealthSampleFamily(
        type: HKSeriesType.workoutRoute(), category: .activity, fields: [
            HealthSampleField("speed", "Workout route speed", "m/s", .mean) { (_: HKWorkoutRoute) in nil },
            HealthSampleField("altitude", "Workout route altitude", "m", .mean) { (_: HKWorkoutRoute) in nil }
        ], additionalReadTypes: [.workoutType()], sourceName: "Workout route"
    )

    private static let workoutStatistics: [HealthSampleField] = {
        let identifiers: Set<HKQuantityTypeIdentifier> = [
            .activeEnergyBurned, .basalEnergyBurned, .stepCount, .flightsClimbed,
            .distanceCycling, .distanceWalkingRunning, .distanceSwimming, .distanceWheelchair,
            .distanceDownhillSnowSports, .distanceCrossCountrySkiing, .distancePaddleSports,
            .distanceRowing, .distanceSkatingSports, .swimmingStrokeCount, .pushCount,
            .heartRate, .heartRateRecoveryOneMinute, .respiratoryRate, .oxygenSaturation,
            .runningSpeed, .runningPower, .runningGroundContactTime, .runningStrideLength,
            .runningVerticalOscillation, .cyclingCadence, .cyclingPower, .cyclingSpeed,
            .rowingSpeed, .paddleSportsSpeed, .crossCountrySkiingSpeed, .physicalEffort,
            .underwaterDepth, .waterTemperature
        ]
        return HealthQuantityDefinition.all.filter { identifiers.contains($0.identifier) }.flatMap { definition in
            let type = HKQuantityType(definition.identifier)
            let isTotal = definition.dailySummary == .sum
            let summary = isTotal ? "total" : "average"
            let name = definition.name.lowercased()
            let extract: @Sendable (HKStatistics?) -> HealthMeasurementValue? = { statistics in
                let quantity = isTotal ? statistics?.sumQuantity() : statistics?.averageQuantity()
                return healthQuantity(quantity, unit: definition.unit)
            }
            return [
                HealthSampleField(
                    type.identifier, "Workout \(summary) \(name)", definition.unit, definition.dailySummary, readType: type
                ) { (sample: HKWorkout) in
                    extract(sample.statistics(for: type))
                },
                HealthSampleField(
                    "segment/\(type.identifier)", "Workout segment \(summary) \(name)",
                    definition.unit, definition.dailySummary, readType: type
                ) { (sample: HKWorkout, limit: Int) in
                    sample.workoutActivities.prefix(limit).compactMap { activity in
                        guard let end = activity.endDate,
                              let value = extract(activity.statistics(for: type)) else { return nil }
                        return HealthSampleComponent(
                            value: value, identity: activity.uuid.uuidString,
                            interval: DateInterval(start: activity.startDate, end: end)
                        )
                    }
                }
            ]
        }
    }()

    private static let bloodPressure = correlation(.bloodPressure) {
        $0.identifier == .bloodPressureSystolic || $0.identifier == .bloodPressureDiastolic
    }

    private static let food = correlation(.food, namePrefix: "Meal") { $0.identifier.rawValue.hasPrefix("HKQuantityTypeIdentifierDietary") }

    private static func correlation(
        _ identifier: HKCorrelationTypeIdentifier, namePrefix: String? = nil,
        including: (HealthQuantityDefinition) -> Bool
    ) -> HealthSampleFamily {
        let fields = HealthQuantityDefinition.all.filter(including).map { definition in
            let type = HKQuantityType(definition.identifier)
            let name = namePrefix.map { "\($0) \(definition.name.lowercased())" } ?? "\(definition.name) (paired)"
            return HealthSampleField(type.identifier, name, definition.unit, definition.dailySummary, readType: type) {
                (sample: HKCorrelation, limit: Int) in
                sample.objects(for: type).prefix(limit).compactMap { object in
                    guard let quantity = object as? HKQuantitySample,
                          let value = healthQuantity(quantity.quantity, unit: definition.unit) else { return nil }
                    return HealthSampleComponent(
                        value: value, identity: quantity.uuid.uuidString,
                        interval: DateInterval(start: quantity.startDate, end: quantity.endDate),
                        contributor: HealthContributor(quantity)
                    )
                }
            }
        }
        return HealthSampleFamily(
            type: HKCorrelationType(identifier), category: identifier == .food ? .nutrition : .heart, fields: fields,
            sourceName: identifier == .food ? "Meal" : "Blood pressure (paired)"
        )
    }

    private static let electrocardiogram = HealthSampleFamily(type: .electrocardiogramType(), category: .heart, fields: [
        HealthSampleField("heart-rate", "ECG average heart rate", "count/min", .mean) { (sample: HKElectrocardiogram) in
            healthQuantity(sample.averageHeartRate, unit: "count/min")
        },
        HealthSampleField("classification", "ECG classification", nil, .categories) { (sample: HKElectrocardiogram) in
            healthCategory(sample.classification.rawValue, labels: [
                0: "Not set", 1: "Sinus rhythm", 2: "Atrial fibrillation", 3: "Inconclusive (low heart rate)",
                4: "Inconclusive (high heart rate)", 5: "Inconclusive (poor reading)",
                6: "Inconclusive (other)", 100: "Unrecognized"
            ])
        },
        HealthSampleField("symptoms", "ECG symptoms", nil, .categories) { (sample: HKElectrocardiogram) in
            healthCategory(sample.symptomsStatus.rawValue, labels: [0: "Not set", 1: "None", 2: "Present"])
        }
    ], sourceName: "Electrocardiogram")

    private static let audiogram = HealthSampleFamily(type: .audiogramSampleType(), category: .hearing, fields: [
        audiogramField(side: .left, key: "left-air", name: "Left ear air conduction"),
        audiogramField(side: .right, key: "right-air", name: "Right ear air conduction")
    ], sourceName: "Audiogram")

    private static func audiogramField(
        side: HKAudiogramSensitivityTestSide,
        key: String, name: String
    ) -> HealthSampleField {
        HealthSampleField(key, "Audiogram: \(name)", "dBHL", .mean) { (sample: HKAudiogramSample, limit: Int) in
            sample.sensitivityPoints.prefix(limit).enumerated().flatMap { pointIndex, point in
                point.tests.prefix(limit).enumerated().compactMap { testIndex, test in
                    guard test.side == side, test.type == .air,
                          let sensitivity = healthQuantity(test.sensitivity, unit: "dBHL"),
                          let frequency = healthQuantity(point.frequency, unit: "Hz") else { return nil }
                    var dimensions: [String: HealthMeasurementValue] = [
                        "frequency": frequency, "masked": .category(test.masked ? 1 : 0, label: test.masked ? "Masked" : "Unmasked")
                    ]
                    dimensions["lower-clamp"] = healthQuantity(test.clampingRange?.lowerBound, unit: "dBHL")
                    dimensions["upper-clamp"] = healthQuantity(test.clampingRange?.upperBound, unit: "dBHL")
                    return HealthSampleComponent(value: sensitivity, identity: "\(pointIndex)/\(testIndex)", dimensions: dimensions)
                }
            }
        }
    }

    private static let stateOfMind = HealthSampleFamily(type: .stateOfMindType(), category: .mentalWellbeing, fields: [
        HealthSampleField("daily-mood", "Daily mood valence", "count", .mean) { (sample: HKStateOfMind) in
            sample.kind == .dailyMood ? .quantity(sample.valence, unit: "count") : nil
        },
        HealthSampleField("momentary-emotion", "Momentary emotion valence", "count", .mean) { (sample: HKStateOfMind) in
            sample.kind == .momentaryEmotion ? .quantity(sample.valence, unit: "count") : nil
        },
        HealthSampleField("label", "State of mind label", nil, .categories) { (sample: HKStateOfMind, limit: Int) in
            sample.labels.prefix(limit).map { label in
                HealthSampleComponent(
                    value: healthCategory(label.rawValue, labels: HealthStructuredLabels.moodLabels),
                    identity: String(label.rawValue), dimensions: ["kind": moodKind(sample)]
                )
            }
        },
        HealthSampleField("association", "State of mind association", nil, .categories) { (sample: HKStateOfMind, limit: Int) in
            sample.associations.prefix(limit).map { association in
                HealthSampleComponent(
                    value: healthCategory(association.rawValue, labels: HealthStructuredLabels.moodAssociations),
                    identity: String(association.rawValue), dimensions: ["kind": moodKind(sample)]
                )
            }
        }
    ], sourceName: "State of mind")

    private static func moodKind(_ sample: HKStateOfMind) -> HealthMeasurementValue {
        healthCategory(sample.kind.rawValue, labels: [1: "Momentary emotion", 2: "Daily mood"])
    }

    private static func assessment(_ type: HKSampleType, _ name: String) -> HealthSampleFamily {
        HealthSampleFamily(type: type, category: .mentalWellbeing, fields: [
            HealthSampleField("", name, "count", .mean) { (sample: HKScoredAssessment) in
                .quantity(Double(sample.score), unit: "count")
            }
        ])
    }

    private static let visionPrescription = HealthSampleFamily(
        type: .visionPrescriptionType(), category: .otherData,
        fields: lensFields("glasses", "Glasses", "left", "left eye", lens: { ($0 as? HKGlassesPrescription)?.leftEye })
            + lensFields("glasses", "Glasses", "right", "right eye", lens: { ($0 as? HKGlassesPrescription)?.rightEye })
            + lensFields("contacts", "Contacts", "left", "left eye", lens: { ($0 as? HKContactsPrescription)?.leftEye })
            + lensFields("contacts", "Contacts", "right", "right eye", lens: { ($0 as? HKContactsPrescription)?.rightEye }),
        sourceName: "Vision prescription"
    )

    private static func lensFields(
        _ kind: String, _ name: String, _ side: String, _ eye: String,
        lens: @escaping @Sendable (HKVisionPrescription) -> HKLensSpecification?
    ) -> [HealthSampleField] {
        let components: [(String, String, @Sendable (HKLensSpecification) -> HKQuantity?)] = [
            ("sphere", "D", { $0.sphere }), ("cylinder", "D", { $0.cylinder }),
            ("axis", "deg", { $0.axis }), ("add power", "D", { $0.addPower })
        ]
        return components.map { component, unit, quantity in
            let key = component.replacingOccurrences(of: " ", with: "-")
            return HealthSampleField("\(kind)/\(side)/\(key)", "\(name) \(eye) \(component)", unit, .mean) {
                (sample: HKVisionPrescription, _: Int) in
                guard let lens = lens(sample), let value = healthQuantity(quantity(lens), unit: unit) else { return [] }
                return [HealthSampleComponent(value: value, interval: DateInterval(start: sample.dateIssued, duration: 0))]
            }
        }
    }
}
