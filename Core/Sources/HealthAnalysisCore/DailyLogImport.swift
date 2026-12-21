import Foundation

public struct DailyLogImport: Sendable {
    public private(set) var newNames: [String] = []
    public private(set) var additions = 0
    public private(set) var replacements = 0
    let revision: UUID
    private(set) var log: DailyLog
    private(set) var changed: [UUID: Set<LogDay>] = [:]

    init(_ data: Data, log: DailyLog, revision: UUID) throws {
        self.log = log
        self.revision = revision
        let csv = try DailyLogCSV(data)
        let numbers = QuantityNumberFormat(locale: Locale(identifier: "en_US_POSIX"))
        let quantities = Dictionary(grouping: log.quantities.indices) { log.quantities[$0].name.csvKey }
        let variables = log.typed?.variables ?? []
        let typed = Dictionary(grouping: variables.indices) { variables[$0].name.csvKey }
        var seen = Set<String>()
        for (index, cells) in csv.rows.enumerated() {
            let fields = Dictionary(uniqueKeysWithValues: zip(csv.fields, cells))
            let name = (fields["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let row = "Row \(index + 2)" + (name.isEmpty ? "" : " (\(name))")
            guard cells.count == csv.fields.count + csv.dates.count else { throw LogCSVError("\(row): Wrong number of columns.") }
            guard !name.isEmpty else { throw LogCSVError("\(row): Missing variable name.") }
            let key = name.csvKey
            guard seen.insert(key).inserted else { throw LogCSVError("\(row): Duplicate variable.") }
            let quantityMatches = quantities[key] ?? []
            let typedMatches = typed[key] ?? []
            guard quantityMatches.count + typedMatches.count <= 1 else {
                throw LogCSVError("\(row): Multiple Log variables match this name.")
            }

            let values = zip(csv.dates, cells.dropFirst(csv.fields.count)).filter { !$0.1.isEmpty }
            var confirmed = Set<String>()
            for token in (fields["confirmed_default_dates"] ?? "").split(separator: " ") {
                let date = String(token)
                guard confirmed.insert(date).inserted else { throw LogCSVError("\(row): Repeated confirmed default on \(date).") }
            }
            let earliest = values.map(\.0).min()
            if quantityMatches.isEmpty && typedMatches.isEmpty {
                guard earliest != nil else { throw LogCSVError("\(row): A new variable needs an observation.") }
                newNames.append(name)
            }
            let type = fields["type"] ?? ""
            let unit = (fields["unit"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let choices = fields["choices"] ?? ""
            if !quantityMatches.isEmpty || (typedMatches.isEmpty && type == "quantity") {
                guard type.isEmpty || type == "quantity" else { throw LogCSVError("\(row): Expected type quantity.") }
                guard choices.isEmpty else { throw LogCSVError("\(row): A quantity cannot have choices.") }
                let quantity: LogQuantity
                if let index = quantityMatches.first {
                    let existing = log.quantities[index]
                    guard unit.isEmpty || unit == existing.unit else { throw LogCSVError("\(row): Expected unit \(existing.unit).") }
                    if let earliest, earliest < existing.startDay {
                        self.log.quantities[index].trackingStart = earliest
                    }
                    quantity = existing
                } else {
                    guard !unit.isEmpty, let earliest else { throw LogCSVError("\(row): A quantity needs a unit.") }
                    quantity = LogQuantity(id: UUID(), name: name, unit: unit, defaultValue: nil,
                                           effectiveDay: earliest, trackingStart: earliest)
                    self.log.quantities.append(quantity)
                }
                for (day, text) in values {
                    if let end = quantity.endDay, day > end {
                        throw LogCSVError("\(row), \(day.isoDate): Last logging day is \(end.isoDate).")
                    }
                    guard !text.contains(","), let value = numbers.parse(text) else {
                        throw LogCSVError("\(row), \(day.isoDate): Expected a decimal number.")
                    }
                    let isDefault = confirmed.remove(day.isoDate) != nil
                    let old = log.observation(for: quantity.id, on: day)
                    guard recordChange(quantity.id, day, old, value, isDefault) else { continue }
                    self.log.entries.set(isDefault ? nil : value, for: quantity.id, on: day)
                    if isDefault && self.log.confirmedDays == nil { self.log.confirmedDays = [:] }
                    self.log.confirmedDays?.set(isDefault ? value : nil, for: quantity.id, on: day)
                }
            } else {
                let variable: LogVariable
                if let index = typedMatches.first {
                    variable = variables[index]
                    try variable.kind.checkDefinition(type: type, unit: unit, choices: choices, row: row)
                    if let earliest { self.log.typed?.variables[index].extendTracking(to: earliest) }
                } else {
                    guard let earliest else { throw LogCSVError("\(row): Missing observation.") }
                    let kind = try LogVariable.Kind(type: type, unit: unit, choices: choices, row: row)
                    variable = LogVariable(id: UUID(), name: name, kind: kind, startDay: earliest, defaultValue: nil)
                    if self.log.typed == nil { self.log.typed = TypedLog() }
                    self.log.typed?.variables.append(variable)
                }
                for (day, text) in values {
                    guard let value = variable.kind.csvValue(text) else {
                        throw LogCSVError("\(row), \(day.isoDate): Invalid \(variable.kind.csvDefinition.type) value.")
                    }
                    let isDefault = confirmed.remove(day.isoDate) != nil
                    let old = log.typed?.observation(for: variable.id, on: day)
                    guard recordChange(variable.id, day, old, value, isDefault) else { continue }
                    self.log.typed?.entries.set(isDefault ? nil : value, for: variable.id, on: day)
                    self.log.typed?.confirmedDefaults.set(isDefault ? value : nil, for: variable.id, on: day)
                    if old?.value.localTime != nil, old?.value != value {
                        self.log.typed?.recordClockZone(nil, for: variable.id, on: day)
                    }
                }
            }
            if let missing = confirmed.first { throw LogCSVError("\(row): Confirmed default \(missing) needs a populated date cell.") }
        }
    }

    private mutating func recordChange<Value>(_ id: UUID, _ day: LogDay, _ old: LogObservation<Value>?,
                                              _ value: Value, _ confirmed: Bool) -> Bool {
        guard old != LogObservation(value: value, origin: confirmed ? .confirmedDefault : .recorded) else { return false }
        if old == nil { additions += 1 } else { replacements += 1 }
        changed[id, default: []].insert(day)
        return true
    }
}

private extension String {
    var csvKey: String {
        trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .caseInsensitive, locale: nil)
    }
}

private extension Dictionary where Key == LogDay {
    mutating func set<Entry>(_ value: Entry?, for id: UUID, on day: LogDay) where Value == [UUID: Entry] {
        if let value {
            self[day, default: [:]][id] = value
        } else {
            self[day]?[id] = nil
            if self[day]?.isEmpty == true { self[day] = nil }
        }
    }
}

private extension LogVariable.Kind {
    init(type: String, unit: String, choices: String, row: String) throws {
        guard unit.isEmpty || type == "count" else { throw LogCSVError("\(row): Unexpected unit.") }
        guard choices.isEmpty || type == "rating" || type == "category" else { throw LogCSVError("\(row): Unexpected choices.") }
        switch type {
        case "count": self = .count(unit: unit.isEmpty ? nil : unit)
        case "yes_no": self = .yesNo
        case "time": self = .time
        case "rating", "category":
            guard let labels = try? JSONDecoder().decode([String].self, from: Data(choices.utf8)) else {
                throw LogCSVError("\(row): Supply choices as a JSON array of labels.")
            }
            let options = labels.map { LogOption(label: $0) }
            let kind: Self = type == "rating" ? .rating(options) : .category(options)
            guard let valid = try? kind.validated() else {
                throw LogCSVError("\(row): Supply at least two distinct, nonempty choices.")
            }
            self = valid
        default: throw LogCSVError("\(row): Missing or invalid type.")
        }
    }

    func checkDefinition(type: String, unit: String, choices: String, row: String) throws {
        guard type.isEmpty || type == csvDefinition.type else { throw LogCSVError("\(row): Expected type \(csvDefinition.type).") }
        guard unit.isEmpty || unit == csvDefinition.unit else { throw LogCSVError("\(row): Unit conflicts with Log.") }
        guard !choices.isEmpty else { return }
        let expected = options.map(\.label)
        guard !expected.isEmpty,
              let labels = try? JSONDecoder().decode([String].self, from: Data(choices.utf8)),
              labels.count == expected.count,
              csvDefinition.type == "rating" ? labels == expected : Set(labels) == Set(expected) else {
            throw LogCSVError("\(row): The choices conflict with Log.")
        }
    }

    func csvValue(_ text: String) -> LogValue? {
        switch self {
        case .count:
            guard text.utf8.allSatisfy({ (48...57).contains($0) }), let count = Int(text) else { return nil }
            return .count(count)
        case .yesNo:
            guard text == "yes" || text == "no" else { return nil }
            return .yesNo(text == "yes")
        case .rating(let options), .category(let options):
            return options.first { $0.label == text }.map { .option($0.id) }
        case .time:
            guard text.utf8.count == 5, text.dropFirst(2).first == ":",
                  let hour = Int(text.prefix(2)), let minute = Int(text.suffix(2)),
                  let time = LocalTime(hour: hour, minute: minute),
                  text == String(format: "%02d:%02d", hour, minute) else { return nil }
            return .time(time)
        }
    }
}
