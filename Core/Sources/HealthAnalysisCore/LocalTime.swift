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
