import HealthAnalysisCore
import HealthKit

struct HealthSampleComponent {
    let value: HealthMeasurementValue
    var identity: String?
    var interval: DateInterval?
    var contributor: HealthContributor?
    var dimensions: [String: HealthMeasurementValue] = [:]
}

struct HealthSampleField: Sendable {
    let key: String
    let name: String
    let unit: String?
    let dailySummary: HealthDailySummary
    let readType: HKObjectType?
    let extract: @Sendable (HKSample, Int) -> [HealthSampleComponent]

    init<Sample: HKSample>(
        _ key: String, _ name: String, _ unit: String?,
        _ dailySummary: HealthDailySummary, readType: HKObjectType? = nil,
        components: @escaping @Sendable (Sample, Int) -> [HealthSampleComponent]
    ) {
        self.key = key
        self.name = name
        self.unit = unit
        self.dailySummary = dailySummary
        self.readType = readType
        self.extract = { sample, limit in
            guard let sample = sample as? Sample else { return [] }
            return components(sample, limit)
        }
    }

    init<Sample: HKSample>(
        _ key: String, _ name: String, _ unit: String?,
        _ dailySummary: HealthDailySummary, readType: HKObjectType? = nil,
        value: @escaping @Sendable (Sample) -> HealthMeasurementValue?
    ) {
        self.init(key, name, unit, dailySummary, readType: readType) { (sample: Sample, _: Int) in
            value(sample).map { [HealthSampleComponent(value: $0)] } ?? []
        }
    }
}

struct HealthSampleFamily: Sendable {
    let type: HKSampleType
    let category: AppleHealthCategory
    var fields: [HealthSampleField]
    var additionalReadTypes: Set<HKObjectType> = []
    var sourceName: String? = nil

    func id(for field: HealthSampleField) -> String {
        field.key.isEmpty ? type.identifier : "\(type.identifier)/\(field.key)"
    }
}

struct HealthCatalog: Sendable {
    static let current = Self()
    let variables: [ImportedHealthVariable]
    let families: [String: HealthSampleFamily]
    let readTypes: [String: Set<HKObjectType>]
    let categories: [String: AppleHealthCategory]

    private init() {
        let families = HealthQuantityDefinition.all.map(Self.quantityFamily)
            + HealthCategoryDefinition.all.map(Self.categoryFamily)
            + HealthStructuredSamples.families
        self.families = Dictionary(uniqueKeysWithValues: families.map { ($0.type.identifier, $0) })
        let entries = families.flatMap { family in
            family.fields.map { field in
                (
                    ImportedHealthVariable(
                        identifier: family.id(for: field), sampleType: family.type.identifier,
                        name: field.name, unit: field.unit, dailySummary: field.dailySummary,
                        categoryName: family.sourceName ?? family.fields.first?.name
                    ),
                    family.additionalReadTypes.union([field.readType ?? family.type])
                )
            }
        }
        categories = Dictionary(uniqueKeysWithValues: families.flatMap { family in
            family.fields.map { (family.id(for: $0), family.category) }
        })
        variables = entries.map(\.0).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        readTypes = Dictionary(uniqueKeysWithValues: entries.map { ($0.0.identifier, $0.1) })
    }

    private static func quantityFamily(_ definition: HealthQuantityDefinition) -> HealthSampleFamily {
        let unit = HKUnit(from: definition.unit)
        let field = HealthSampleField("", definition.name, definition.unit, definition.dailySummary) { (sample: HKQuantitySample) in
            healthQuantity(sample.quantity, unit: definition.unit, healthUnit: unit)
        }
        return HealthSampleFamily(type: HKQuantityType(definition.identifier), category: definition.category, fields: [field])
    }

    private static func categoryFamily(_ definition: HealthCategoryDefinition) -> HealthSampleFamily {
        let labels = definition.values.labels
        var fields = [
            HealthSampleField("", definition.name, nil, definition.values.dailySummary) { (sample: HKCategorySample) in
                healthCategory(sample.value, labels: labels)
            }
        ]
        switch definition.identifier {
        case .sleepAnalysis:
            fields.append(categoryDuration("asleep-duration", "Sleep duration") { [1, 3, 4, 5].contains($0) })
        case .mindfulSession:
            fields.append(categoryDuration("duration", "Mindful session duration"))
        case .appleStandHour:
            fields.append(categoryDuration("stood-hours", "Standing hours", unit: "hr") { $0 == 0 })
        default:
            break
        }
        return HealthSampleFamily(type: HKCategoryType(definition.identifier), category: definition.category, fields: fields)
    }

    private static func categoryDuration(
        _ key: String, _ name: String, unit: String = "min", including: @escaping @Sendable (Int) -> Bool = { _ in true }
    ) -> HealthSampleField {
        HealthSampleField(key, name, unit, .sum) { (sample: HKCategorySample) in
            guard including(sample.value) else { return nil }
            let duration = sample.endDate.timeIntervalSince(sample.startDate)
            return .quantity(duration / (unit == "hr" ? 3600 : 60), unit: unit)
        }
    }
}

func healthQuantity(_ quantity: HKQuantity?, unit: String, healthUnit: HKUnit? = nil) -> HealthMeasurementValue? {
    guard let quantity else { return nil }
    let healthUnit = healthUnit ?? HKUnit(from: unit)
    guard quantity.is(compatibleWith: healthUnit) else { return nil }
    let value = quantity.doubleValue(for: healthUnit) * (unit == "%" ? 100 : 1)
    guard value.isFinite else { return nil }
    return .quantity(value, unit: unit)
}

extension HealthContributor {
    init(_ sample: HKSample) {
        let source = sample.sourceRevision.source
        self.init(id: source.bundleIdentifier, name: source.name)
    }
}
