import SwiftUI

enum AppleHealthCategory: Sendable {
    case activity, bodyMeasurements, cycleTracking, hearing, heart, medications
    case mentalWellbeing, mobility, nutrition, respiratory, sleep, symptoms, otherData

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
