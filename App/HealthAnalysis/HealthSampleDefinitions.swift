import HealthAnalysisCore
import HealthKit

struct HealthQuantityDefinition {
    let identifier: HKQuantityTypeIdentifier
    let name: String
    let unit: String
    let dailySummary: HealthDailySummary
    let category: AppleHealthCategory

    init(
        _ identifier: HKQuantityTypeIdentifier, _ name: String, _ unit: String,
        _ dailySummary: HealthDailySummary, _ category: AppleHealthCategory
    ) {
        self.identifier = identifier
        self.name = name
        self.unit = unit
        self.dailySummary = dailySummary
        self.category = category
    }

    static let all: [Self] = {
        var definitions: [Self] = [
            .init(.appleSleepingWristTemperature, "Sleeping wrist temperature", "degC", .mean, .bodyMeasurements),
            .init(.bodyFatPercentage, "Body fat percentage", "%", .mean, .bodyMeasurements),
            .init(.bodyMass, "Body weight", "kg", .mean, .bodyMeasurements),
            .init(.bodyMassIndex, "Body mass index (BMI)", "count", .mean, .bodyMeasurements),
            .init(.electrodermalActivity, "Electrodermal activity", "S", .mean, .otherData),
            .init(.height, "Height", "m", .mean, .bodyMeasurements),
            .init(.leanBodyMass, "Lean body mass", "kg", .mean, .bodyMeasurements),
            .init(.waistCircumference, "Waist circumference", "m", .mean, .bodyMeasurements),
            .init(.activeEnergyBurned, "Active energy burned", "kcal", .sum, .activity),
            .init(.appleExerciseTime, "Apple exercise time", "min", .sum, .activity),
            .init(.appleMoveTime, "Apple move time", "min", .sum, .activity),
            .init(.appleStandTime, "Apple stand time", "min", .sum, .activity),
            .init(.basalEnergyBurned, "Basal energy burned", "kcal", .sum, .activity),
            .init(.crossCountrySkiingSpeed, "Cross country skiing speed", "m/s", .mean, .activity),
            .init(.cyclingCadence, "Cycling cadence", "count/min", .timeWeightedMean, .activity),
            .init(.cyclingFunctionalThresholdPower, "Cycling functional threshold power", "W", .mean, .activity),
            .init(.cyclingPower, "Cycling power", "W", .timeWeightedMean, .activity),
            .init(.cyclingSpeed, "Cycling speed", "m/s", .timeWeightedMean, .activity),
            .init(.distanceCrossCountrySkiing, "Cross country skiing distance", "m", .sum, .activity),
            .init(.distanceCycling, "Cycling distance", "m", .sum, .activity),
            .init(.distanceDownhillSnowSports, "Downhill snow sports distance", "m", .sum, .activity),
            .init(.distancePaddleSports, "Paddle sports distance", "m", .sum, .activity),
            .init(.distanceRowing, "Rowing distance", "m", .sum, .activity),
            .init(.distanceSkatingSports, "Skating sports distance", "m", .sum, .activity),
            .init(.distanceSwimming, "Swimming distance", "m", .sum, .activity),
            .init(.distanceWalkingRunning, "Walking and running distance", "m", .sum, .activity),
            .init(.distanceWheelchair, "Wheelchair distance", "m", .sum, .activity),
            .init(.estimatedWorkoutEffortScore, "Estimated workout effort score", "appleEffortScore", .mean, .activity),
            .init(.flightsClimbed, "Flights climbed", "count", .sum, .activity),
            .init(.nikeFuel, "NikeFuel", "count", .sum, .activity),
            .init(.paddleSportsSpeed, "Paddle sports speed", "m/s", .mean, .activity),
            .init(.physicalEffort, "Physical effort", "kcal/(kg*hr)", .mean, .activity),
            .init(.pushCount, "Push count", "count", .sum, .activity),
            .init(.rowingSpeed, "Rowing speed", "m/s", .mean, .activity),
            .init(.runningPower, "Running power", "W", .mean, .activity),
            .init(.runningSpeed, "Running speed", "m/s", .mean, .activity),
            .init(.stepCount, "Steps", "count", .sum, .activity),
            .init(.swimmingStrokeCount, "Swimming stroke count", "count", .sum, .activity),
            .init(.underwaterDepth, "Underwater depth", "m", .mean, .activity),
            .init(.workoutEffortScore, "Workout effort score", "appleEffortScore", .mean, .activity),
            .init(.environmentalAudioExposure, "Environmental audio exposure", "dBASPL", .equivalentContinuousLevel, .hearing),
            .init(.environmentalSoundReduction, "Environmental sound reduction", "dBASPL", .equivalentContinuousLevel, .hearing),
            .init(.headphoneAudioExposure, "Headphone audio exposure", "dBASPL", .equivalentContinuousLevel, .hearing),
            .init(.atrialFibrillationBurden, "Atrial fibrillation burden", "%", .timeWeightedMean, .heart),
            .init(.heartRate, "Heart rate", "count/min", .timeWeightedMean, .heart),
            .init(.heartRateRecoveryOneMinute, "One-minute heart rate recovery", "count/min", .mean, .heart),
            .init(.heartRateVariabilitySDNN, "Heart rate variability (HRV SDNN)", "ms", .mean, .heart),
            .init(.peripheralPerfusionIndex, "Peripheral perfusion index", "%", .mean, .heart),
            .init(.restingHeartRate, "Resting heart rate", "count/min", .timeWeightedMean, .heart),
            .init(.vo2Max, "VO₂ max (VO2 max)", "mL/(kg*min)", .mean, .heart),
            .init(.walkingHeartRateAverage, "Walking heart rate average", "count/min", .timeWeightedMean, .heart),
            .init(.appleWalkingSteadiness, "Apple walking steadiness", "%", .mean, .mobility),
            .init(.runningGroundContactTime, "Running ground contact time", "ms", .mean, .activity),
            .init(.runningStrideLength, "Running stride length", "m", .mean, .activity),
            .init(.runningVerticalOscillation, "Running vertical oscillation", "cm", .mean, .activity),
            .init(.sixMinuteWalkTestDistance, "Six minute walk test distance", "m", .mean, .mobility),
            .init(.stairAscentSpeed, "Stair ascent speed", "m/s", .mean, .mobility),
            .init(.stairDescentSpeed, "Stair descent speed", "m/s", .mean, .mobility),
            .init(.walkingAsymmetryPercentage, "Walking asymmetry percentage", "%", .mean, .mobility),
            .init(.walkingDoubleSupportPercentage, "Walking double support percentage", "%", .mean, .mobility),
            .init(.walkingSpeed, "Walking speed", "m/s", .mean, .mobility),
            .init(.walkingStepLength, "Walking step length", "m", .mean, .mobility),
            .init(.dietaryBiotin, "Dietary biotin", "g", .sum, .nutrition),
            .init(.dietaryCaffeine, "Dietary caffeine", "mg", .sum, .nutrition),
            .init(.dietaryCalcium, "Dietary calcium", "g", .sum, .nutrition),
            .init(.dietaryCarbohydrates, "Dietary carbohydrates", "g", .sum, .nutrition),
            .init(.dietaryChloride, "Dietary chloride", "g", .sum, .nutrition),
            .init(.dietaryCholesterol, "Dietary cholesterol", "g", .sum, .nutrition),
            .init(.dietaryChromium, "Dietary chromium", "g", .sum, .nutrition),
            .init(.dietaryCopper, "Dietary copper", "g", .sum, .nutrition),
            .init(.dietaryEnergyConsumed, "Dietary energy", "kcal", .sum, .nutrition),
            .init(.dietaryFatMonounsaturated, "Dietary monounsaturated fat", "g", .sum, .nutrition),
            .init(.dietaryFatPolyunsaturated, "Dietary polyunsaturated fat", "g", .sum, .nutrition),
            .init(.dietaryFatSaturated, "Dietary saturated fat", "g", .sum, .nutrition),
            .init(.dietaryFatTotal, "Total dietary fat", "g", .sum, .nutrition),
            .init(.dietaryFiber, "Dietary fiber", "g", .sum, .nutrition),
            .init(.dietaryFolate, "Dietary folate", "g", .sum, .nutrition),
            .init(.dietaryIodine, "Dietary iodine", "g", .sum, .nutrition),
            .init(.dietaryIron, "Dietary iron", "g", .sum, .nutrition),
            .init(.dietaryMagnesium, "Dietary magnesium", "g", .sum, .nutrition),
            .init(.dietaryManganese, "Dietary manganese", "g", .sum, .nutrition),
            .init(.dietaryMolybdenum, "Dietary molybdenum", "g", .sum, .nutrition),
            .init(.dietaryNiacin, "Dietary niacin", "g", .sum, .nutrition),
            .init(.dietaryPantothenicAcid, "Dietary pantothenic acid", "g", .sum, .nutrition),
            .init(.dietaryPhosphorus, "Dietary phosphorus", "g", .sum, .nutrition),
            .init(.dietaryPotassium, "Dietary potassium", "g", .sum, .nutrition),
            .init(.dietaryProtein, "Dietary protein", "g", .sum, .nutrition),
            .init(.dietaryRiboflavin, "Dietary riboflavin", "g", .sum, .nutrition),
            .init(.dietarySelenium, "Dietary selenium", "g", .sum, .nutrition),
            .init(.dietarySodium, "Dietary sodium", "g", .sum, .nutrition),
            .init(.dietarySugar, "Dietary sugar", "g", .sum, .nutrition),
            .init(.dietaryThiamin, "Dietary thiamin", "g", .sum, .nutrition),
            .init(.dietaryVitaminA, "Dietary vitamin A", "g", .sum, .nutrition),
            .init(.dietaryVitaminB12, "Dietary vitamin B12", "g", .sum, .nutrition),
            .init(.dietaryVitaminB6, "Dietary vitamin B6", "g", .sum, .nutrition),
            .init(.dietaryVitaminC, "Dietary vitamin C", "g", .sum, .nutrition),
            .init(.dietaryVitaminD, "Dietary vitamin D", "g", .sum, .nutrition),
            .init(.dietaryVitaminE, "Dietary vitamin E", "g", .sum, .nutrition),
            .init(.dietaryVitaminK, "Dietary vitamin K", "g", .sum, .nutrition),
            .init(.dietaryWater, "Dietary water", "mL", .sum, .nutrition),
            .init(.dietaryZinc, "Dietary zinc", "g", .sum, .nutrition),
            .init(.bloodAlcoholContent, "Blood alcohol content", "%", .mean, .otherData),
            .init(.bloodPressureDiastolic, "Diastolic blood pressure", "mmHg", .mean, .heart),
            .init(.bloodPressureSystolic, "Systolic blood pressure", "mmHg", .mean, .heart),
            .init(.insulinDelivery, "Insulin delivery", "IU", .sum, .medications),
            .init(.numberOfAlcoholicBeverages, "Alcoholic drinks", "count", .sum, .otherData),
            .init(.numberOfTimesFallen, "Falls", "count", .sum, .otherData),
            .init(.timeInDaylight, "Time in daylight", "min", .sum, .mentalWellbeing),
            .init(.uvExposure, "UV index", "count", .mean, .otherData),
            .init(.waterTemperature, "Water temperature", "degC", .mean, .activity),
            .init(.basalBodyTemperature, "Basal body temperature", "degC", .mean, .bodyMeasurements),
            .init(.appleSleepingBreathingDisturbances, "Sleeping breathing disturbances", "count", .mean, .respiratory),
            .init(.forcedExpiratoryVolume1, "Forced expiratory volume in one second (FEV1)", "L", .mean, .respiratory),
            .init(.forcedVitalCapacity, "Forced vital capacity (FVC)", "L", .mean, .respiratory),
            .init(.inhalerUsage, "Inhaler usage", "count", .sum, .respiratory),
            .init(.oxygenSaturation, "Oxygen saturation", "%", .mean, .respiratory),
            .init(.peakExpiratoryFlowRate, "Peak expiratory flow rate", "L/min", .mean, .respiratory),
            .init(.respiratoryRate, "Respiratory rate", "count/min", .mean, .respiratory),
            .init(.bloodGlucose, "Blood glucose", "mg/dL", .mean, .otherData),
            .init(.bodyTemperature, "Body temperature", "degC", .mean, .bodyMeasurements),
        ]
        if #available(iOS 27.0, *) {
            definitions += [
                .init(.heartRateVariabilityRMSSD, "Heart rate variability (HRV RMSSD)", "ms", .mean, .heart),
            ]
        }
        return definitions
    }()
}

struct HealthCategoryDefinition {
    let identifier: HKCategoryTypeIdentifier
    let name: String
    let values: HealthCategoryValues
    let category: AppleHealthCategory

    init(
        _ identifier: HKCategoryTypeIdentifier, _ name: String, _ values: HealthCategoryValues, _ category: AppleHealthCategory
    ) {
        self.identifier = identifier
        self.name = name
        self.values = values
        self.category = category
    }

    static let all: [Self] = {
        var definitions: [Self] = [
            .init(.appleStandHour, "Apple stand hour", .standHour, .activity),
            .init(.environmentalAudioExposureEvent, "Environmental audio exposure event", .environmentalAudioExposure, .hearing),
            .init(.headphoneAudioExposureEvent, "Headphone audio exposure event", .headphoneAudioExposure, .hearing),
            .init(.highHeartRateEvent, "High heart rate event", .event, .heart),
            .init(.irregularHeartRhythmEvent, "Irregular heart rhythm event", .event, .heart),
            .init(.lowCardioFitnessEvent, "Low cardio fitness event", .lowCardioFitness, .heart),
            .init(.lowHeartRateEvent, "Low heart rate event", .event, .heart),
            .init(.mindfulSession, "Mindful session", .event, .mentalWellbeing),
            .init(.appleWalkingSteadinessEvent, "Apple walking steadiness event", .walkingSteadiness, .mobility),
            .init(.handwashingEvent, "Handwashing event", .event, .otherData),
            .init(.toothbrushingEvent, "Toothbrushing event", .event, .otherData),
            .init(.bleedingAfterPregnancy, "Bleeding after pregnancy", .vaginalBleeding, .cycleTracking),
            .init(.bleedingDuringPregnancy, "Bleeding during pregnancy", .vaginalBleeding, .cycleTracking),
            .init(.cervicalMucusQuality, "Cervical mucus quality", .cervicalMucusQuality, .cycleTracking),
            .init(.contraceptive, "Contraceptive", .contraceptive, .cycleTracking),
            .init(.infrequentMenstrualCycles, "Infrequent menstrual cycles", .event, .cycleTracking),
            .init(.intermenstrualBleeding, "Intermenstrual bleeding", .event, .cycleTracking),
            .init(.irregularMenstrualCycles, "Irregular menstrual cycles", .event, .cycleTracking),
            .init(.lactation, "Lactation", .event, .cycleTracking),
            .init(.menstrualFlow, "Menstrual flow", .vaginalBleeding, .cycleTracking),
            .init(.ovulationTestResult, "Ovulation test result", .ovulationTestResult, .cycleTracking),
            .init(.persistentIntermenstrualBleeding, "Persistent intermenstrual bleeding", .event, .cycleTracking),
            .init(.pregnancy, "Pregnancy", .event, .cycleTracking),
            .init(.pregnancyTestResult, "Pregnancy test result", .pregnancyTestResult, .cycleTracking),
            .init(.progesteroneTestResult, "Progesterone test result", .progesteroneTestResult, .cycleTracking),
            .init(.prolongedMenstrualPeriods, "Prolonged menstrual periods", .event, .cycleTracking),
            .init(.sexualActivity, "Sexual activity", .event, .cycleTracking),
            .init(.sleepApneaEvent, "Sleep apnea event", .event, .respiratory),
            .init(.sleepAnalysis, "Sleep stage", .sleep, .sleep),
            .init(.abdominalCramps, "Abdominal cramps", .severity, .symptoms),
            .init(.acne, "Acne", .severity, .symptoms),
            .init(.appetiteChanges, "Appetite changes", .appetiteChanges, .symptoms),
            .init(.bladderIncontinence, "Bladder incontinence", .severity, .symptoms),
            .init(.bloating, "Bloating", .severity, .symptoms),
            .init(.breastPain, "Breast pain", .severity, .symptoms),
            .init(.chestTightnessOrPain, "Chest tightness or pain", .severity, .symptoms),
            .init(.chills, "Chills", .severity, .symptoms),
            .init(.constipation, "Constipation", .severity, .symptoms),
            .init(.coughing, "Coughing", .severity, .symptoms),
            .init(.diarrhea, "Diarrhea", .severity, .symptoms),
            .init(.dizziness, "Dizziness", .severity, .symptoms),
            .init(.drySkin, "Dry skin", .severity, .symptoms),
            .init(.fainting, "Fainting", .severity, .symptoms),
            .init(.fatigue, "Fatigue", .severity, .symptoms),
            .init(.fever, "Fever", .severity, .symptoms),
            .init(.generalizedBodyAche, "Generalized body ache", .severity, .symptoms),
            .init(.hairLoss, "Hair loss", .severity, .symptoms),
            .init(.headache, "Headache", .severity, .symptoms),
            .init(.heartburn, "Heartburn", .severity, .symptoms),
            .init(.hotFlashes, "Hot flashes", .severity, .symptoms),
            .init(.lossOfSmell, "Loss of smell", .severity, .symptoms),
            .init(.lossOfTaste, "Loss of taste", .severity, .symptoms),
            .init(.lowerBackPain, "Lower back pain", .severity, .symptoms),
            .init(.memoryLapse, "Memory lapse", .severity, .symptoms),
            .init(.moodChanges, "Mood changes", .presence, .symptoms),
            .init(.nausea, "Nausea", .severity, .symptoms),
            .init(.nightSweats, "Night sweats", .severity, .symptoms),
            .init(.pelvicPain, "Pelvic pain", .severity, .symptoms),
            .init(.rapidPoundingOrFlutteringHeartbeat, "Rapid pounding or fluttering heartbeat", .severity, .symptoms),
            .init(.runnyNose, "Runny nose", .severity, .symptoms),
            .init(.shortnessOfBreath, "Shortness of breath", .severity, .symptoms),
            .init(.sinusCongestion, "Sinus congestion", .severity, .symptoms),
            .init(.skippedHeartbeat, "Skipped heartbeat", .severity, .symptoms),
            .init(.sleepChanges, "Sleep changes", .presence, .symptoms),
            .init(.soreThroat, "Sore throat", .severity, .symptoms),
            .init(.vaginalDryness, "Vaginal dryness", .severity, .symptoms),
            .init(.vomiting, "Vomiting", .severity, .symptoms),
            .init(.wheezing, "Wheezing", .severity, .symptoms),
        ]
        if #available(iOS 26.2, *) {
            definitions += [
                .init(.hypertensionEvent, "Hypertension event", .event, .heart),
            ]
        }
        if #available(iOS 27.0, *) {
            definitions += [
                .init(.bleedingAfterMenopause, "Bleeding after menopause", .vaginalBleeding, .cycleTracking),
                .init(.menopausalState, "Menopausal state", .menopausalState, .cycleTracking),
            ]
        }
        return definitions
    }()
}
