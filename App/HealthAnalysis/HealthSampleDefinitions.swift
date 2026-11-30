import HealthAnalysisCore
import HealthKit

struct HealthQuantityDefinition {
    let identifier: HKQuantityTypeIdentifier
    let name: String
    let unit: String
    let dailySummary: HealthDailySummary

    init(_ identifier: HKQuantityTypeIdentifier, _ name: String, _ unit: String, _ dailySummary: HealthDailySummary) {
        self.identifier = identifier
        self.name = name
        self.unit = unit
        self.dailySummary = dailySummary
    }

    static let all: [Self] = {
        var definitions: [Self] = [
            .init(.appleSleepingWristTemperature, "Sleeping wrist temperature", "degC", .mean),
            .init(.bodyFatPercentage, "Body fat percentage", "%", .mean),
            .init(.bodyMass, "Body weight", "kg", .mean),
            .init(.bodyMassIndex, "Body mass index (BMI)", "count", .mean),
            .init(.electrodermalActivity, "Electrodermal activity", "S", .mean),
            .init(.height, "Height", "m", .mean),
            .init(.leanBodyMass, "Lean body mass", "kg", .mean),
            .init(.waistCircumference, "Waist circumference", "m", .mean),
            .init(.activeEnergyBurned, "Active energy burned", "kcal", .sum),
            .init(.appleExerciseTime, "Apple exercise time", "min", .sum),
            .init(.appleMoveTime, "Apple move time", "min", .sum),
            .init(.appleStandTime, "Apple stand time", "min", .sum),
            .init(.basalEnergyBurned, "Basal energy burned", "kcal", .sum),
            .init(.crossCountrySkiingSpeed, "Cross country skiing speed", "m/s", .mean),
            .init(.cyclingCadence, "Cycling cadence", "count/min", .timeWeightedMean),
            .init(.cyclingFunctionalThresholdPower, "Cycling functional threshold power", "W", .mean),
            .init(.cyclingPower, "Cycling power", "W", .timeWeightedMean),
            .init(.cyclingSpeed, "Cycling speed", "m/s", .timeWeightedMean),
            .init(.distanceCrossCountrySkiing, "Cross country skiing distance", "m", .sum),
            .init(.distanceCycling, "Cycling distance", "m", .sum),
            .init(.distanceDownhillSnowSports, "Downhill snow sports distance", "m", .sum),
            .init(.distancePaddleSports, "Paddle sports distance", "m", .sum),
            .init(.distanceRowing, "Rowing distance", "m", .sum),
            .init(.distanceSkatingSports, "Skating sports distance", "m", .sum),
            .init(.distanceSwimming, "Swimming distance", "m", .sum),
            .init(.distanceWalkingRunning, "Walking and running distance", "m", .sum),
            .init(.distanceWheelchair, "Wheelchair distance", "m", .sum),
            .init(.estimatedWorkoutEffortScore, "Estimated workout effort score", "appleEffortScore", .mean),
            .init(.flightsClimbed, "Flights climbed", "count", .sum),
            .init(.nikeFuel, "NikeFuel", "count", .sum),
            .init(.paddleSportsSpeed, "Paddle sports speed", "m/s", .mean),
            .init(.physicalEffort, "Physical effort", "kcal/(kg*hr)", .mean),
            .init(.pushCount, "Push count", "count", .sum),
            .init(.rowingSpeed, "Rowing speed", "m/s", .mean),
            .init(.runningPower, "Running power", "W", .mean),
            .init(.runningSpeed, "Running speed", "m/s", .mean),
            .init(.stepCount, "Steps", "count", .sum),
            .init(.swimmingStrokeCount, "Swimming stroke count", "count", .sum),
            .init(.underwaterDepth, "Underwater depth", "m", .mean),
            .init(.workoutEffortScore, "Workout effort score", "appleEffortScore", .mean),
            .init(.environmentalAudioExposure, "Environmental audio exposure", "dBASPL", .equivalentContinuousLevel),
            .init(.environmentalSoundReduction, "Environmental sound reduction", "dBASPL", .equivalentContinuousLevel),
            .init(.headphoneAudioExposure, "Headphone audio exposure", "dBASPL", .equivalentContinuousLevel),
            .init(.atrialFibrillationBurden, "Atrial fibrillation burden", "%", .timeWeightedMean),
            .init(.heartRate, "Heart rate", "count/min", .timeWeightedMean),
            .init(.heartRateRecoveryOneMinute, "One-minute heart rate recovery", "count/min", .mean),
            .init(.heartRateVariabilitySDNN, "Heart rate variability (HRV SDNN)", "ms", .mean),
            .init(.peripheralPerfusionIndex, "Peripheral perfusion index", "%", .mean),
            .init(.restingHeartRate, "Resting heart rate", "count/min", .timeWeightedMean),
            .init(.vo2Max, "VO₂ max (VO2 max)", "mL/(kg*min)", .mean),
            .init(.walkingHeartRateAverage, "Walking heart rate average", "count/min", .timeWeightedMean),
            .init(.appleWalkingSteadiness, "Apple walking steadiness", "%", .mean),
            .init(.runningGroundContactTime, "Running ground contact time", "ms", .mean),
            .init(.runningStrideLength, "Running stride length", "m", .mean),
            .init(.runningVerticalOscillation, "Running vertical oscillation", "cm", .mean),
            .init(.sixMinuteWalkTestDistance, "Six minute walk test distance", "m", .mean),
            .init(.stairAscentSpeed, "Stair ascent speed", "m/s", .mean),
            .init(.stairDescentSpeed, "Stair descent speed", "m/s", .mean),
            .init(.walkingAsymmetryPercentage, "Walking asymmetry percentage", "%", .mean),
            .init(.walkingDoubleSupportPercentage, "Walking double support percentage", "%", .mean),
            .init(.walkingSpeed, "Walking speed", "m/s", .mean),
            .init(.walkingStepLength, "Walking step length", "m", .mean),
            .init(.dietaryBiotin, "Dietary biotin", "g", .sum),
            .init(.dietaryCaffeine, "Dietary caffeine", "mg", .sum),
            .init(.dietaryCalcium, "Dietary calcium", "g", .sum),
            .init(.dietaryCarbohydrates, "Dietary carbohydrates", "g", .sum),
            .init(.dietaryChloride, "Dietary chloride", "g", .sum),
            .init(.dietaryCholesterol, "Dietary cholesterol", "g", .sum),
            .init(.dietaryChromium, "Dietary chromium", "g", .sum),
            .init(.dietaryCopper, "Dietary copper", "g", .sum),
            .init(.dietaryEnergyConsumed, "Dietary energy", "kcal", .sum),
            .init(.dietaryFatMonounsaturated, "Dietary monounsaturated fat", "g", .sum),
            .init(.dietaryFatPolyunsaturated, "Dietary polyunsaturated fat", "g", .sum),
            .init(.dietaryFatSaturated, "Dietary saturated fat", "g", .sum),
            .init(.dietaryFatTotal, "Total dietary fat", "g", .sum),
            .init(.dietaryFiber, "Dietary fiber", "g", .sum),
            .init(.dietaryFolate, "Dietary folate", "g", .sum),
            .init(.dietaryIodine, "Dietary iodine", "g", .sum),
            .init(.dietaryIron, "Dietary iron", "g", .sum),
            .init(.dietaryMagnesium, "Dietary magnesium", "g", .sum),
            .init(.dietaryManganese, "Dietary manganese", "g", .sum),
            .init(.dietaryMolybdenum, "Dietary molybdenum", "g", .sum),
            .init(.dietaryNiacin, "Dietary niacin", "g", .sum),
            .init(.dietaryPantothenicAcid, "Dietary pantothenic acid", "g", .sum),
            .init(.dietaryPhosphorus, "Dietary phosphorus", "g", .sum),
            .init(.dietaryPotassium, "Dietary potassium", "g", .sum),
            .init(.dietaryProtein, "Dietary protein", "g", .sum),
            .init(.dietaryRiboflavin, "Dietary riboflavin", "g", .sum),
            .init(.dietarySelenium, "Dietary selenium", "g", .sum),
            .init(.dietarySodium, "Dietary sodium", "g", .sum),
            .init(.dietarySugar, "Dietary sugar", "g", .sum),
            .init(.dietaryThiamin, "Dietary thiamin", "g", .sum),
            .init(.dietaryVitaminA, "Dietary vitamin A", "g", .sum),
            .init(.dietaryVitaminB12, "Dietary vitamin B12", "g", .sum),
            .init(.dietaryVitaminB6, "Dietary vitamin B6", "g", .sum),
            .init(.dietaryVitaminC, "Dietary vitamin C", "g", .sum),
            .init(.dietaryVitaminD, "Dietary vitamin D", "g", .sum),
            .init(.dietaryVitaminE, "Dietary vitamin E", "g", .sum),
            .init(.dietaryVitaminK, "Dietary vitamin K", "g", .sum),
            .init(.dietaryWater, "Dietary water", "mL", .sum),
            .init(.dietaryZinc, "Dietary zinc", "g", .sum),
            .init(.bloodAlcoholContent, "Blood alcohol content", "%", .mean),
            .init(.bloodPressureDiastolic, "Diastolic blood pressure", "mmHg", .mean),
            .init(.bloodPressureSystolic, "Systolic blood pressure", "mmHg", .mean),
            .init(.insulinDelivery, "Insulin delivery", "IU", .sum),
            .init(.numberOfAlcoholicBeverages, "Alcoholic drinks", "count", .sum),
            .init(.numberOfTimesFallen, "Falls", "count", .sum),
            .init(.timeInDaylight, "Time in daylight", "min", .sum),
            .init(.uvExposure, "UV index", "count", .mean),
            .init(.waterTemperature, "Water temperature", "degC", .mean),
            .init(.basalBodyTemperature, "Basal body temperature", "degC", .mean),
            .init(.appleSleepingBreathingDisturbances, "Sleeping breathing disturbances", "count", .mean),
            .init(.forcedExpiratoryVolume1, "Forced expiratory volume in one second (FEV1)", "L", .mean),
            .init(.forcedVitalCapacity, "Forced vital capacity (FVC)", "L", .mean),
            .init(.inhalerUsage, "Inhaler usage", "count", .sum),
            .init(.oxygenSaturation, "Oxygen saturation", "%", .mean),
            .init(.peakExpiratoryFlowRate, "Peak expiratory flow rate", "L/min", .mean),
            .init(.respiratoryRate, "Respiratory rate", "count/min", .mean),
            .init(.bloodGlucose, "Blood glucose", "mg/dL", .mean),
            .init(.bodyTemperature, "Body temperature", "degC", .mean),
        ]
        if #available(iOS 27.0, *) {
            definitions += [
                .init(.heartRateVariabilityRMSSD, "Heart rate variability (HRV RMSSD)", "ms", .mean),
            ]
        }
        return definitions
    }()
}

struct HealthCategoryDefinition {
    let identifier: HKCategoryTypeIdentifier
    let name: String
    let values: HealthCategoryValues

    init(_ identifier: HKCategoryTypeIdentifier, _ name: String, _ values: HealthCategoryValues) {
        self.identifier = identifier
        self.name = name
        self.values = values
    }

    static let all: [Self] = {
        var definitions: [Self] = [
            .init(.appleStandHour, "Apple stand hour", .standHour),
            .init(.environmentalAudioExposureEvent, "Environmental audio exposure event", .environmentalAudioExposure),
            .init(.headphoneAudioExposureEvent, "Headphone audio exposure event", .headphoneAudioExposure),
            .init(.highHeartRateEvent, "High heart rate event", .event),
            .init(.irregularHeartRhythmEvent, "Irregular heart rhythm event", .event),
            .init(.lowCardioFitnessEvent, "Low cardio fitness event", .lowCardioFitness),
            .init(.lowHeartRateEvent, "Low heart rate event", .event),
            .init(.mindfulSession, "Mindful session", .event),
            .init(.appleWalkingSteadinessEvent, "Apple walking steadiness event", .walkingSteadiness),
            .init(.handwashingEvent, "Handwashing event", .event),
            .init(.toothbrushingEvent, "Toothbrushing event", .event),
            .init(.bleedingAfterPregnancy, "Bleeding after pregnancy", .vaginalBleeding),
            .init(.bleedingDuringPregnancy, "Bleeding during pregnancy", .vaginalBleeding),
            .init(.cervicalMucusQuality, "Cervical mucus quality", .cervicalMucusQuality),
            .init(.contraceptive, "Contraceptive", .contraceptive),
            .init(.infrequentMenstrualCycles, "Infrequent menstrual cycles", .event),
            .init(.intermenstrualBleeding, "Intermenstrual bleeding", .event),
            .init(.irregularMenstrualCycles, "Irregular menstrual cycles", .event),
            .init(.lactation, "Lactation", .event),
            .init(.menstrualFlow, "Menstrual flow", .vaginalBleeding),
            .init(.ovulationTestResult, "Ovulation test result", .ovulationTestResult),
            .init(.persistentIntermenstrualBleeding, "Persistent intermenstrual bleeding", .event),
            .init(.pregnancy, "Pregnancy", .event),
            .init(.pregnancyTestResult, "Pregnancy test result", .pregnancyTestResult),
            .init(.progesteroneTestResult, "Progesterone test result", .progesteroneTestResult),
            .init(.prolongedMenstrualPeriods, "Prolonged menstrual periods", .event),
            .init(.sexualActivity, "Sexual activity", .event),
            .init(.sleepApneaEvent, "Sleep apnea event", .event),
            .init(.sleepAnalysis, "Sleep stage", .sleep),
            .init(.abdominalCramps, "Abdominal cramps", .severity),
            .init(.acne, "Acne", .severity),
            .init(.appetiteChanges, "Appetite changes", .appetiteChanges),
            .init(.bladderIncontinence, "Bladder incontinence", .severity),
            .init(.bloating, "Bloating", .severity),
            .init(.breastPain, "Breast pain", .severity),
            .init(.chestTightnessOrPain, "Chest tightness or pain", .severity),
            .init(.chills, "Chills", .severity),
            .init(.constipation, "Constipation", .severity),
            .init(.coughing, "Coughing", .severity),
            .init(.diarrhea, "Diarrhea", .severity),
            .init(.dizziness, "Dizziness", .severity),
            .init(.drySkin, "Dry skin", .severity),
            .init(.fainting, "Fainting", .severity),
            .init(.fatigue, "Fatigue", .severity),
            .init(.fever, "Fever", .severity),
            .init(.generalizedBodyAche, "Generalized body ache", .severity),
            .init(.hairLoss, "Hair loss", .severity),
            .init(.headache, "Headache", .severity),
            .init(.heartburn, "Heartburn", .severity),
            .init(.hotFlashes, "Hot flashes", .severity),
            .init(.lossOfSmell, "Loss of smell", .severity),
            .init(.lossOfTaste, "Loss of taste", .severity),
            .init(.lowerBackPain, "Lower back pain", .severity),
            .init(.memoryLapse, "Memory lapse", .severity),
            .init(.moodChanges, "Mood changes", .presence),
            .init(.nausea, "Nausea", .severity),
            .init(.nightSweats, "Night sweats", .severity),
            .init(.pelvicPain, "Pelvic pain", .severity),
            .init(.rapidPoundingOrFlutteringHeartbeat, "Rapid pounding or fluttering heartbeat", .severity),
            .init(.runnyNose, "Runny nose", .severity),
            .init(.shortnessOfBreath, "Shortness of breath", .severity),
            .init(.sinusCongestion, "Sinus congestion", .severity),
            .init(.skippedHeartbeat, "Skipped heartbeat", .severity),
            .init(.sleepChanges, "Sleep changes", .presence),
            .init(.soreThroat, "Sore throat", .severity),
            .init(.vaginalDryness, "Vaginal dryness", .severity),
            .init(.vomiting, "Vomiting", .severity),
            .init(.wheezing, "Wheezing", .severity),
        ]
        if #available(iOS 26.2, *) {
            definitions += [
                .init(.hypertensionEvent, "Hypertension event", .event),
            ]
        }
        if #available(iOS 27.0, *) {
            definitions += [
                .init(.bleedingAfterMenopause, "Bleeding after menopause", .vaginalBleeding),
                .init(.menopausalState, "Menopausal state", .menopausalState),
            ]
        }
        return definitions
    }()
}
