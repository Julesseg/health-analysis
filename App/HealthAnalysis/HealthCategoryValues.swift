import HealthAnalysisCore

enum HealthCategoryValues {
    case event, sleep, severity, presence, appetiteChanges, standHour, walkingSteadiness
    case environmentalAudioExposure, headphoneAudioExposure, lowCardioFitness
    case vaginalBleeding, cervicalMucusQuality, contraceptive, menopausalState
    case ovulationTestResult, pregnancyTestResult, progesteroneTestResult

    var labels: [Int: String] {
        switch self {
        case .event: [0: "Recorded event"]
        case .sleep: [0: "In bed", 1: "Asleep (unspecified)", 2: "Awake", 3: "Core sleep", 4: "Deep sleep", 5: "REM sleep"]
        case .severity: [0: "Unspecified", 1: "Not present", 2: "Mild", 3: "Moderate", 4: "Severe"]
        case .presence: [0: "Present", 1: "Not present"]
        case .appetiteChanges: [0: "Unspecified", 1: "No change", 2: "Decreased", 3: "Increased"]
        case .standHour: [0: "Stood", 1: "Idle"]
        case .walkingSteadiness: [1: "Initial low", 2: "Initial very low", 3: "Repeat low", 4: "Repeat very low"]
        case .environmentalAudioExposure: [1: "Momentary limit"]
        case .headphoneAudioExposure: [1: "Seven-day limit"]
        case .lowCardioFitness: [1: "Low fitness"]
        case .vaginalBleeding: [1: "Unspecified", 2: "Light", 3: "Medium", 4: "Heavy", 5: "None"]
        case .cervicalMucusQuality: [1: "Dry", 2: "Sticky", 3: "Creamy", 4: "Watery", 5: "Egg white"]
        case .contraceptive: [
            1: "Unspecified", 2: "Implant", 3: "Injection", 4: "Intrauterine device",
            5: "Intravaginal ring", 6: "Oral", 7: "Patch"
        ]
        case .menopausalState: [1: "Menopause", 2: "Perimenopause", 3: "None"]
        case .ovulationTestResult: [1: "Negative", 2: "LH surge", 3: "Indeterminate", 4: "Estrogen surge"]
        case .pregnancyTestResult, .progesteroneTestResult: [1: "Negative", 2: "Positive", 3: "Indeterminate"]
        }
    }

    var dailySummary: HealthDailySummary {
        switch self {
        case .event: .events
        default: .categories
        }
    }
}

func healthCategory(_ code: Int, labels: [Int: String]) -> HealthMeasurementValue {
    .category(code, label: labels[code] ?? "Unrecognized value (\(code))")
}
