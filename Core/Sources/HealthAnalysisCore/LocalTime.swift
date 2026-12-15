import Foundation

struct ClockEvent {
    let earliest: Date
    let latest: Date
    let dayStart: Date
    let zone: TimeZone

    init?(time: LocalTime, day: LogDay, zoneID: String?) {
        guard let zoneID, let zone = TimeZone(identifier: zoneID) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = day.date(in: zone)
        func instant(_ policy: Calendar.RepeatedTimePolicy) -> Date? {
            calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: date,
                          matchingPolicy: .strict, repeatedTimePolicy: policy)
        }
        guard let first = instant(.first), let last = instant(.last), LogDay(first, timeZone: zone) == day else { return nil }
        earliest = first
        latest = last
        dayStart = calendar.startOfDay(for: date)
        self.zone = zone
    }
}

public struct LocalTime: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: Int

    public var hour: Int { rawValue / 60 }
    public var minute: Int { rawValue % 60 }

    public init?(rawValue: Int) {
        guard (0..<1_440).contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    public init?(hour: Int, minute: Int) {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        self.init(rawValue: hour * 60 + minute)
    }
}
