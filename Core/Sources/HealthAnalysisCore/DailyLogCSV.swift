import Foundation

struct LogCSVError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

struct DailyLogCSV {
    let fields: [String]
    let dates: [LogDay]
    let rows: ArraySlice<[String]>

    init(_ data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw LogCSVError("Choose a UTF-8 CSV file.") }
        let records = try Self.records(text)
        guard let header = records.first else { throw LogCSVError("Row 1: Missing CSV header.") }
        var fields: [String] = []
        var dates: [LogDay] = []
        var seen = Set<String>()
        for key in header {
            guard seen.insert(key).inserted else { throw LogCSVError("Row 1: Duplicate column “\(key)”.") }
            if dates.isEmpty, ["name", "type", "unit", "choices", "confirmed_default_dates"].contains(key) {
                fields.append(key)
            } else if let day = LogDay(isoDate: key) {
                dates.append(day)
            } else {
                throw LogCSVError("Row 1: Invalid column “\(key)”. Put YYYY-MM-DD dates after the definitions.")
            }
        }
        guard fields.contains("name"), !dates.isEmpty else { throw LogCSVError("Row 1: Include name and at least one date.") }
        guard records.count > 1 else { throw LogCSVError("Row 2: Include at least one variable.") }
        self.fields = fields
        self.dates = dates
        rows = records.dropFirst()
    }

    private static func records(_ text: String) throws -> [[String]] {
        var records: [[String]] = []
        var row: [String] = []
        var field = ""
        enum State { case unquoted, quoted, closed }
        var state = State.unquoted
        var afterCR = false

        func malformed(_ reason: String) -> LogCSVError {
            var location = "Row \(records.count + 1)"
            if let header = records.first {
                if let name = header.firstIndex(of: "name"), name < row.count { location += " (\(row[name]))" }
                if row.count < header.count { location += ", \(header[row.count])" }
            }
            return LogCSVError("\(location): \(reason)")
        }

        for scalar in text.unicodeScalars.dropFirst(text.hasPrefix("\u{feff}") ? 1 : 0) {
            if afterCR && scalar == "\n" {
                afterCR = false
                continue
            }
            afterCR = false
            if scalar == "\"" {
                switch state {
                case .quoted: state = .closed
                case .closed:
                    field += "\""
                    state = .quoted
                case .unquoted:
                    guard field.isEmpty else { throw malformed("Unexpected quote.") }
                    state = .quoted
                }
            } else if state != .quoted && (scalar == "," || scalar == "\r" || scalar == "\n") {
                row.append(field)
                field = ""
                state = .unquoted
                if scalar != "," {
                    records.append(row)
                    row = []
                    afterCR = scalar == "\r"
                }
            } else {
                guard state != .closed else { throw malformed("Unexpected text after closing quote.") }
                field.unicodeScalars.append(scalar)
            }
        }
        guard state != .quoted else { throw malformed("Missing closing quote.") }
        if !row.isEmpty || state == .closed || !field.isEmpty {
            row.append(field)
            records.append(row)
        }
        return records
    }
}

private extension LogDay {
    init?(isoDate: String) {
        let parts = isoDate.split(separator: "-")
        guard isoDate.utf8.count == 10, parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        self.init(date, timeZone: .gmt)
        guard self.isoDate == isoDate else { return nil }
    }
}
