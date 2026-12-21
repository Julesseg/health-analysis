import Foundation

public struct DailyLogExport: Sendable {
    let log: DailyLog

    public func csvData() throws -> Data {
        let typed = log.typed ?? TypedLog()
        var days = Set(log.entries.keys).union(typed.entries.keys)
        for (day, defaults) in log.confirmedDays ?? [:] where !defaults.isEmpty {
            days.insert(day)
        }
        for (day, defaults) in typed.confirmedDefaults where !defaults.isEmpty {
            days.insert(day)
        }
        let dates = days.sorted()
        let headers = dates.map(\.isoDate)
        var csv = row(["name", "type", "unit", "choices", "confirmed_default_dates"] + headers)

        func append<Value>(
            name: String, type: String, unit: String = "", choices: String = "",
            observation: (LogDay) -> LogObservation<Value>?, format: (Value) throws -> String
        ) rethrows {
            var confirmed: [String] = []
            let values = try dates.map { day -> String in
                guard let entry = observation(day) else { return "" }
                if entry.origin == .confirmedDefault { confirmed.append(day.isoDate) }
                return try format(entry.value)
            }
            guard values.contains(where: { !$0.isEmpty }) else { return }
            csv += row([name, type, unit, choices, confirmed.joined(separator: " ")] + values)
        }

        for quantity in log.quantities {
            append(name: quantity.name, type: "quantity", unit: quantity.unit,
                   observation: { log.observation(for: quantity.id, on: $0) }, format: { $0.description })
        }
        for variable in typed.variables {
            let (type, unit) = variable.kind.csvDefinition
            let options = variable.kind.options
            let choices = options.isEmpty ? "" : try String(decoding: JSONEncoder().encode(options.map(\.label)), as: UTF8.self)
            try append(name: variable.name, type: type, unit: unit, choices: choices,
                       observation: { typed.observation(for: variable.id, on: $0) }) { value in
                switch value {
                case .count(let count): return String(count)
                case .yesNo(let answer): return answer ? "yes" : "no"
                case .time(let time): return String(format: "%02d:%02d", time.hour, time.minute)
                case .option(let id):
                    guard let option = options.first(where: { $0.id == id }) else { throw CocoaError(.fileReadCorruptFile) }
                    return option.label
                }
            }
        }
        return Data(csv.utf8)
    }

    private func row(_ fields: [String]) -> String {
        fields.map { field in
            guard field.rangeOfCharacter(from: CharacterSet(charactersIn: ",\"\r\n")) != nil else { return field }
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",") + "\n"
    }
}

extension LogVariable.Kind {
    var csvDefinition: (type: String, unit: String) {
        switch self {
        case .count(let unit): ("count", unit ?? "")
        case .yesNo: ("yes_no", "")
        case .rating: ("rating", "")
        case .category: ("category", "")
        case .time: ("time", "")
        }
    }
}
