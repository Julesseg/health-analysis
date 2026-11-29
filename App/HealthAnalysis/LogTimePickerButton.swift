import HealthAnalysisCore
import SwiftUI

struct LogTimePickerButton: View {
    let label: Text
    let value: LocalTime?
    let emptyLabel: LocalizedStringKey
    let clear: (() -> Void)?
    let select: (LocalTime) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @State private var isPicking = false
    @State private var selection = Date()

    var body: some View {
        let displayedValue = value?.label(locale: locale) ?? Text(emptyLabel)
        Button {
            selection = (value ?? LocalTime(pickerDate: .now, timeZone: timeZone))?.pickerDate ?? .now
            isPicking = true
        } label: {
            HStack {
                label.foregroundStyle(.primary)
                Spacer()
                displayedValue.foregroundStyle(.tint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(displayedValue)
        .sheet(isPresented: $isPicking) {
            NavigationStack {
                Form {
                    DatePicker("Time", selection: $selection, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .environment(\.timeZone, .gmt)
                    if let clear {
                        Button("Clear Time", role: .destructive) {
                            isPicking = false
                            clear()
                        }
                    }
                }
                .navigationTitle(label)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { isPicking = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            if let time = LocalTime(pickerDate: selection, timeZone: .gmt) {
                                isPicking = false
                                select(time)
                            }
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

extension LocalTime {
    fileprivate var pickerDate: Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(hour * 3_600 + minute * 60))
    }

    fileprivate init?(pickerDate: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.hour, .minute], from: pickerDate)
        guard let hour = components.hour, let minute = components.minute else { return nil }
        self.init(hour: hour, minute: minute)
    }

    func label(locale: Locale) -> Text {
        let format = Date.FormatStyle(time: .shortened, locale: locale, timeZone: .gmt)
        return Text(verbatim: pickerDate.formatted(format))
    }
}
