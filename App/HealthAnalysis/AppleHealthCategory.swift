import SwiftUI

enum AppleHealthCategory: CaseIterable, Hashable, Sendable {
    case activity, bodyMeasurements, cycleTracking, hearing, heart, medications
    case mentalWellbeing, mobility, nutrition, respiratory, sleep, symptoms, otherData

    var title: LocalizedStringKey {
        switch self {
        case .activity: "Activity"
        case .bodyMeasurements: "Body Measurements"
        case .cycleTracking: "Cycle Tracking"
        case .hearing: "Hearing"
        case .heart: "Heart"
        case .medications: "Medications"
        case .mentalWellbeing: "Mental Wellbeing"
        case .mobility: "Mobility"
        case .nutrition: "Nutrition"
        case .respiratory: "Respiratory"
        case .sleep: "Sleep"
        case .symptoms: "Symptoms"
        case .otherData: "Other Data"
        }
    }

    var icon: (symbol: String, tint: Color) {
        switch self {
        case .activity: ("flame.fill", .orange)
        case .bodyMeasurements: ("figure.arms.open", .purple)
        case .cycleTracking: ("circle.dotted", .pink)
        case .hearing: ("ear.fill", .blue)
        case .heart: ("heart.fill", .red)
        case .medications: ("pills.fill", .teal)
        case .mentalWellbeing: ("brain.head.profile.fill", .mint)
        case .mobility: ("arrow.left.arrow.right", .orange)
        case .nutrition: ("fork.knife", .green)
        case .respiratory: ("lungs.fill", .cyan)
        case .sleep: ("bed.double.fill", .indigo)
        case .symptoms: ("stethoscope", .indigo)
        case .otherData: ("cross.fill", .blue)
        }
    }
}

struct AppleHealthCategorySections<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let category: (Item) -> AppleHealthCategory
    @ViewBuilder let row: (Item, AppleHealthCategory) -> Row

    var body: some View {
        let groups = Dictionary(grouping: items, by: category)
        ForEach(AppleHealthCategory.allCases, id: \.self) { category in
            if let items = groups[category] {
                Section(category.title) {
                    ForEach(items) { item in
                        row(item, category)
                    }
                }
            }
        }
    }
}

struct AppleHealthCategoryIcon: View {
    let category: AppleHealthCategory
    @ScaledMetric(relativeTo: .body) private var width = 24.0

    var body: some View {
        let icon = category.icon
        Image(systemName: icon.symbol)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(icon.tint)
            .frame(width: width)
            .accessibilityHidden(true)
    }
}
