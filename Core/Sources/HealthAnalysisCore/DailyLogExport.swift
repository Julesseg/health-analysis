import Foundation

public struct DailyLogExport: Sendable {
    let log: DailyLog

    public func importPrompt() throws -> String {
        var prompt = #"""
        Convert my source data into Daily Log CSV. If a date, unit, scale, value or variable match is ambiguous, ask me to clarify before generating the CSV. Once clear, return only the CSV.

        Use UTF-8 and commas. Follow the example header with one row per variable and one column per local Gregorian date (YYYY-MM-DD). Quote fields containing commas, double quotes or line breaks and double any quotes inside them.

        Match my existing variables by name, ignoring case and surrounding spaces. Keep their definitions. For each new variable, supply a name, type, any required unit or choices, and at least one observation. Leave unused fields blank.
        - quantity: decimal with a point and no grouping separators. Supply the unit.
        - count: nonnegative whole number. The unit is optional.
        - yes_no: yes or no.
        - rating or category: use one exact label. Put at least two distinct, nonempty labels in choices as a JSON array of strings. Order ratings from lowest to highest.
        - time: exact local 24-hour time in HH:mm format.

        Leave missing observations blank. Preserve recorded zeros and no answers. In confirmed_default_dates, list space-separated dates only when the source explicitly identifies a confirmed default. Fill in the value for each listed date. All other populated cells are explicit observations.

        Fictional example (do not include these records in the result)

        name,type,unit,choices,confirmed_default_dates,2026-03-02,2026-03-05,2026-03-08
        Coffee,count,,,2026-03-05,2,0,
        Water,quantity,mL,,,1500,,1800
        Exercise,yes_no,,,,yes,,no
        Migraine severity,rating,,"[""0"",""1"",""2"",""3""]",,1,,0
        Last coffee,time,,,,14:30,,09:00

        My existing variable definitions (reference only, empty if there are no rows)

        name,type,unit,choices

        """#
        for quantity in log.quantities {
            prompt += row([quantity.name, "quantity", quantity.unit, ""])
        }
        for variable in log.typed?.variables ?? [] {
            let (type, unit) = variable.kind.csvDefinition
            prompt += try row([variable.name, type, unit, variable.kind.csvChoices()])
        }
        return prompt
    }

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
            try append(name: variable.name, type: type, unit: unit, choices: variable.kind.csvChoices(),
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
    func csvChoices() throws -> String {
        guard !options.isEmpty else { return "" }
        return try String(decoding: JSONEncoder().encode(options.map(\.label)), as: UTF8.self)
    }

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
