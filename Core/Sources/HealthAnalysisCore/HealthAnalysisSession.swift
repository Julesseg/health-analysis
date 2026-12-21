import Foundation

public struct HealthAnalysisSession {
    public enum Tab: Hashable {
        case analysis, log
    }

    private struct FieldKey: Hashable {
        let day: LogDay
        let variableID: UUID
    }

    private struct Draft {
        enum Content {
            case text(String)
            case value(LogValue?, eventZone: TimeZone?)
        }

        let content: Content
        let feedback: LogEditFeedback?

        var text: String? {
            if case .text(let text) = content { return text }
            return nil
        }

        var value: LogValue? {
            if case .value(let value, _) = content { return value }
            return nil
        }
    }

    private struct PendingDayReview {
        var assumedValues: [UUID: Decimal] = [:]
        var typedDefaults: [UUID: LogValue] = [:]
        var hasUnresolvedDraft = false
    }

    public private(set) var tab: Tab = .analysis
    public private(set) var logDay: LogDay
    private let healthImport: HealthImport?
    private let numericAnalysis = NumericAnalysisWorker()
    private let analysisTimeZone: TimeZone
    private let savedStore: SavedAnalysisStore
    public var savedAnalyses: [SavedAnalysis]? { savedStore.analyses }
    private let storeURL: URL
    private let quantityFormat: QuantityNumberFormat
    private var log: DailyLog?
    private var logRevision = UUID()
    private var drafts: [FieldKey: Draft] = [:]
    private var failedDayConfirmations: Set<LogDay> = []
    public var isLogAvailable: Bool { log != nil }
    public var needsFirstUseSetup: Bool { log?.needsFirstUseSetup == true }
    public var quantities: [LogQuantity] { log?.quantities ?? [] }

    public init(
        storeURL: URL,
        today: Date = .now,
        timeZone: TimeZone = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        healthCatalog: [ImportedHealthVariable] = [],
        healthReader: (any HealthHistoryReader)? = nil
    ) {
        self.storeURL = storeURL
        savedStore = SavedAnalysisStore(logURL: storeURL)
        analysisTimeZone = timeZone
        healthImport = healthReader.map { HealthImport(catalog: healthCatalog, reader: $0, logURL: storeURL, timeZone: timeZone) }
        logDay = LogDay(today, timeZone: timeZone)
        quantityFormat = QuantityNumberFormat(locale: locale)
        log = try? DailyLog.open(at: storeURL)
    }

    public mutating func retryOpeningLog() {
        guard log == nil else { return }
        log = try? DailyLog.open(at: storeURL)
    }

    public mutating func finishFirstUseSetup() throws {
        guard var updated = log, needsFirstUseSetup else { return }
        updated.needsFirstUseSetup = nil
        try persist(updated, changed: [])
    }

    public mutating func selectTab(_ tab: Tab, today: Date = .now, timeZone: TimeZone = .autoupdatingCurrent) {
        if self.tab != tab && tab == .log {
            selectLogDay(LogDay(today, timeZone: timeZone))
        }
        self.tab = tab
    }

    public mutating func selectLogDay(_ day: LogDay) {
        if logDay != day {
            drafts = drafts.filter { $0.value.feedback != nil }
        }
        logDay = day
    }

    @discardableResult
    public mutating func createQuantity(
        name: String,
        unit: String,
        defaultText: String,
        effectiveDay: LogDay
    ) throws(QuantitySettingsError) -> LogQuantity {
        guard var updated = log else { throw .saveFailed }
        let (name, unit) = try quantityLabels(name: name, unit: unit)
        guard let defaultValue = quantityFormat.parse(defaultText) else { throw .invalidDefault }

        let quantity = LogQuantity(
            id: UUID(), name: name, unit: unit, defaultValue: defaultValue, effectiveDay: effectiveDay, trackingStart: effectiveDay
        )
        updated.quantities.append(quantity)
        try saveQuantitySettings(updated, changed: quantity.id)
        return quantity
    }

    public mutating func updateQuantity(
        _ id: UUID,
        name: String,
        unit: String,
        startDay: LogDay,
        endDay: LogDay?,
        defaultChange: (text: String, effectiveDay: LogDay)? = nil,
        applyDefaultToEarlierDays: Bool = false,
        removeEntriesAfterEnd: Bool = false,
        today: LogDay = LogDay(.now, timeZone: .autoupdatingCurrent)
    ) throws(QuantitySettingsError) {
        guard var updated = log, let index = updated.quantities.firstIndex(where: { $0.id == id }) else { throw .saveFailed }
        let (name, unit) = try quantityLabels(name: name, unit: unit)
        if let endDay, endDay < startDay { throw .invalidTrackingPeriod }
        var quantity = updated.quantities[index]
        quantity.name = name
        quantity.unit = unit
        quantity.trackingStart = startDay
        quantity.endDay = endDay
        let recordedDays = updated.recordedDays(for: id)
        guard !recordedDays.contains(where: { $0 < startDay }) else { throw .rangeExcludesEntries }
        if let defaultChange {
            guard let value = quantityFormat.parse(defaultChange.text) else { throw .invalidDefault }
            guard defaultChange.effectiveDay >= today || applyDefaultToEarlierDays else {
                throw .earlierDefaultRequiresConfirmation
            }
            var changes = quantity.defaultChanges ?? [:]
            changes[defaultChange.effectiveDay] = value
            quantity.defaultChanges = changes
        }
        let excludedDays = endDay.map { end in recordedDays.filter { $0 > end } } ?? []
        if !excludedDays.isEmpty && !removeEntriesAfterEnd { throw .endDateWouldRemoveEntries(excludedDays.count) }
        updated.removeEntries(for: id, on: excludedDays)
        updated.quantities[index] = quantity
        try saveQuantitySettings(updated, changed: id)
        if removeEntriesAfterEnd, let endDay {
            drafts = drafts.filter { $0.key.variableID != id || $0.key.day <= endDay }
        }
    }

    public mutating func removeQuantity(_ id: UUID) throws(QuantitySettingsError) {
        guard var updated = log, let index = updated.quantities.firstIndex(where: { $0.id == id }) else { throw .saveFailed }
        updated.quantities.remove(at: index)
        let recordedDays = updated.recordedDays(for: id)
        updated.removeEntries(for: id, on: recordedDays)
        try saveQuantitySettings(updated, changed: id)
        drafts = drafts.filter { $0.key.variableID != id }
    }

    public func latestDefaultText(for quantity: LogQuantity) -> String {
        quantity.latestDefaultValue.map(quantityFormat.format) ?? ""
    }

    private func quantityLabels(name: String, unit: String) throws(QuantitySettingsError) -> (String, String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let unit = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw .missingName }
        guard !unit.isEmpty else { throw .missingUnit }
        return (name, unit)
    }

    private mutating func saveQuantitySettings(_ updated: DailyLog, changed id: UUID) throws(QuantitySettingsError) {
        do {
            try persist(updated, changed: [id])
        } catch {
            throw .saveFailed
        }
    }

    public func logFields(on day: LogDay) -> [LogQuantityField] {
        quantities.compactMap { quantity in
            guard quantity.tracks(day) else { return nil }
            let observation = observation(for: quantity.id, on: day)
            let assumed = observation == nil ? quantity.applicableDefault(on: day) : nil
            let draft = drafts[FieldKey(day: day, variableID: quantity.id)]
            return LogQuantityField(
                quantity: quantity,
                assumedDefault: assumed.map(quantityFormat.format),
                savedValue: observation.map { quantityFormat.format($0.value) },
                observationOrigin: observation?.origin,
                feedback: draft?.feedback
            )
        }
    }

    public func quantityText(_ id: UUID, on day: LogDay) -> String {
        drafts[FieldKey(day: day, variableID: id)]?.text
            ?? observation(for: id, on: day).map { quantityFormat.format($0.value) } ?? ""
    }

    public mutating func editQuantity(_ id: UUID, on day: LogDay, text: String) {
        guard var updated = log,
              updated.quantities.contains(where: { $0.id == id && $0.tracks(day) }) else { return }
        let key = FieldKey(day: day, variableID: id)
        guard let value = quantityFormat.parse(text) else {
            drafts[key] = Draft(content: .text(text), feedback: .invalidNumber)
            return
        }

        do {
            if updated.entries[day]?[id] != value {
                updated.entries[day, default: [:]][id] = value
                updated.confirmedDays?[day]?[id] = nil
                try persist(updated, changed: [id])
            }
            drafts[key] = Draft(content: .text(text), feedback: nil)
        } catch {
            drafts[key] = Draft(content: .text(text), feedback: .saveFailed)
        }
    }

    public mutating func retryQuantity(_ id: UUID, on day: LogDay) {
        guard let draft = drafts[FieldKey(day: day, variableID: id)],
              draft.feedback == .saveFailed, let text = draft.text else { return }
        editQuantity(id, on: day, text: text)
    }

    public func recordedQuantity(_ id: UUID, on day: LogDay) -> Decimal? {
        log?.entries[day]?[id]
    }

    public func observation(for id: UUID, on day: LogDay) -> LogQuantityObservation? {
        log?.observation(for: id, on: day)
    }

    public var dailyLogExport: DailyLogExport? { log.map(DailyLogExport.init) }

    public var previewDailyLogImport: @Sendable (Data) throws -> DailyLogImport {
        { [log, logRevision] data in
            guard let log else { throw CocoaError(.fileReadUnknown) }
            return try DailyLogImport(data, log: log, revision: logRevision)
        }
    }

    public mutating func importDailyLog(_ preview: DailyLogImport) throws {
        guard preview.revision == logRevision else { throw LogCSVError("The Log changed. Choose the file again to refresh the preview.") }
        guard !preview.changed.isEmpty else { return }
        try persist(preview.log, changed: Array(preview.changed.keys))
        drafts = drafts.filter { preview.changed[$0.key.variableID]?.contains($0.key.day) != true }
    }

    public func hasSavedEdits(on day: LogDay) -> Bool {
        log?.entries[day]?.isEmpty == false || log?.typed?.entries[day]?.isEmpty == false
    }

    public func logStatus(on day: LogDay) -> LogDayStatus {
        if log?.reviewedDays?.contains(day) == true { return .confirmed }
        let hasDefaults = log?.confirmedDays?[day]?.isEmpty == false || log?.typed?.confirmedDefaults[day]?.isEmpty == false
        return hasSavedEdits(on: day) || hasDefaults ? .editsSaved : .unmarked
    }

    public func dayConfirmation(on day: LogDay) -> LogDayConfirmation? {
        guard let review = pendingDayReview(on: day) else { return nil }
        return LogDayConfirmation(
            canSave: !review.hasUnresolvedDraft,
            saveFailed: failedDayConfirmations.contains(day)
        )
    }

    public mutating func confirmDay(_ day: LogDay, eventTimeZone: TimeZone? = nil) {
        guard var updated = log, let review = pendingDayReview(on: day), !review.hasUnresolvedDraft else { return }
        var reviews = updated.confirmedDays ?? [:]
        reviews[day, default: [:]].merge(review.assumedValues) { existing, _ in existing }
        updated.confirmedDays = reviews
        updated.reviewedDays?.insert(day)
        if !review.typedDefaults.isEmpty {
            for (id, value) in review.typedDefaults where value.localTime != nil {
                updated.typed?.recordClockZone(eventTimeZone ?? currentEventZone(on: day), for: id, on: day)
            }
            updated.typed?.confirmedDefaults[day, default: [:]].merge(review.typedDefaults) { existing, _ in existing }
        }
        do {
            try persist(updated, changed: Array(review.assumedValues.keys) + Array(review.typedDefaults.keys))
            failedDayConfirmations.remove(day)
        } catch {
            failedDayConfirmations.insert(day)
        }
    }

    private func pendingDayReview(on day: LogDay) -> PendingDayReview? {
        var review = PendingDayReview()
        for quantity in quantities where quantity.tracks(day) {
            if drafts[FieldKey(day: day, variableID: quantity.id)]?.feedback != nil {
                review.hasUnresolvedDraft = true
            }
            if observation(for: quantity.id, on: day) == nil {
                review.assumedValues[quantity.id] = quantity.applicableDefault(on: day)
            }
        }
        for variable in logVariables where day >= variable.startDay {
            if drafts[FieldKey(day: day, variableID: variable.id)]?.feedback != nil {
                review.hasUnresolvedDraft = true
            }
            if typedObservation(for: variable.id, on: day) == nil {
                review.typedDefaults[variable.id] = variable.applicableDefault(on: day)
            }
        }
        let hasDefaults = !review.assumedValues.isEmpty || !review.typedDefaults.isEmpty
        return hasDefaults || logStatus(on: day) == .editsSaved ? review : nil
    }

    private mutating func persist(_ updated: DailyLog, changed: [UUID]) throws {
        var updated = updated
        if updated.analysisRevisions == nil { updated.analysisRevisions = [:] }
        for id in changed { updated.analysisRevisions?[id] = UUID() }
        try updated.save(to: storeURL)
        log = updated
        logRevision = UUID()
        savedStore.interruptRefreshes(using: changed)
        failedDayConfirmations = failedDayConfirmations.filter { pendingDayReview(on: $0) != nil }
    }
}

extension HealthAnalysisSession {
    public var logVariables: [LogVariable] { log?.typed?.variables ?? [] }

    @discardableResult
    public mutating func createLogVariable(
        name: String,
        kind: LogVariable.Kind,
        defaultValue: LogValue? = nil,
        startDay: LogDay
    ) throws(LogVariableSettingsError) -> LogVariable {
        guard let log else { throw .saveFailed }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw .missingName }
        let kind = try kind.validated()
        if let defaultValue, !kind.accepts(defaultValue) { throw .invalidDefault }

        var typed = log.typed ?? TypedLog()
        let variable = LogVariable(id: UUID(), name: name, kind: kind, startDay: startDay, defaultValue: defaultValue)
        typed.variables.append(variable)
        try saveTypedSettings(typed, changed: variable.id)
        return variable
    }

    public mutating func changeLogDefault(
        _ id: UUID,
        to value: LogValue?,
        effectiveDay: LogDay,
        applyToEarlierDays: Bool = false,
        today: LogDay = LogDay(.now, timeZone: .autoupdatingCurrent)
    ) throws(LogVariableSettingsError) {
        guard var typed = log?.typed, let index = typed.variables.firstIndex(where: { $0.id == id }) else { throw .saveFailed }
        let variable = typed.variables[index]
        if let value, !variable.kind.accepts(value) { throw .invalidDefault }
        guard effectiveDay >= variable.startDay else { throw .defaultBeforeTracking }
        guard effectiveDay >= today || applyToEarlierDays else { throw .earlierDefaultRequiresConfirmation }

        var defaults = variable.defaultChanges ?? [:]
        defaults[effectiveDay] = LogVariable.DefaultChange(value: value)
        typed.variables[index].defaultChanges = defaults
        try saveTypedSettings(typed, changed: id)
    }

    private mutating func saveTypedSettings(_ typed: TypedLog, changed id: UUID) throws(LogVariableSettingsError) {
        guard var updated = log else { throw .saveFailed }
        updated.typed = typed
        do {
            try persist(updated, changed: [id])
        } catch {
            throw .saveFailed
        }
    }

    public func typedLogFields(on day: LogDay) -> [TypedLogField] {
        logVariables.compactMap { variable in
            guard day >= variable.startDay else { return nil }
            let observation = typedObservation(for: variable.id, on: day)
            let draft = drafts[FieldKey(day: day, variableID: variable.id)]
            return TypedLogField(
                variable: variable,
                assumedDefault: observation == nil ? variable.applicableDefault(on: day) : nil,
                observation: observation,
                pendingValue: draft?.value,
                feedback: draft?.feedback
            )
        }
    }

    public func typedObservation(for id: UUID, on day: LogDay) -> LogObservation<LogValue>? {
        log?.typed?.observation(for: id, on: day)
    }

    public func parseCount(_ text: String) -> Int? {
        quantityFormat.parseCount(text)
    }

    public func formatCount(_ count: Int) -> String {
        quantityFormat.formatCount(count)
    }

    public func countText(_ id: UUID, on day: LogDay) -> String {
        if let text = drafts[FieldKey(day: day, variableID: id)]?.text { return text }
        if case .count(let count) = typedObservation(for: id, on: day)?.value {
            return formatCount(count)
        }
        return ""
    }

    public mutating func editCount(_ id: UUID, on day: LogDay, text: String) {
        guard let variable = logVariables.first(where: { $0.id == id }), day >= variable.startDay,
              case .count = variable.kind else { return }
        let key = FieldKey(day: day, variableID: id)
        guard let count = parseCount(text) else {
            drafts[key] = Draft(content: .text(text), feedback: .invalidNumber)
            return
        }
        saveTypedEdit(.count(count), for: key, draft: .text(text))
    }

    private func currentEventZone(on day: LogDay) -> TimeZone? {
        let zone = TimeZone(identifier: analysisTimeZone.identifier) ?? analysisTimeZone
        return day == LogDay(.now, timeZone: zone) ? zone : nil
    }

    public mutating func editTypedValue(_ id: UUID, on day: LogDay, value: LogValue, eventTimeZone: TimeZone? = nil) {
        guard let variable = logVariables.first(where: { $0.id == id }), day >= variable.startDay,
              variable.kind.accepts(value) else { return }
        let key = FieldKey(day: day, variableID: id)
        let zone = value.localTime == nil ? nil : eventTimeZone ?? currentEventZone(on: day)
        saveTypedEdit(value, for: key, draft: .value(value, eventZone: zone))
    }

    public mutating func clearLogTime(_ id: UUID, on day: LogDay) {
        guard let variable = logVariables.first(where: { $0.id == id }), day >= variable.startDay,
              variable.kind == .time else { return }
        saveTypedEdit(nil, for: FieldKey(day: day, variableID: id), draft: .value(nil, eventZone: nil))
    }

    public mutating func retryTypedEdit(_ id: UUID, on day: LogDay) {
        guard let draft = drafts[FieldKey(day: day, variableID: id)], draft.feedback == .saveFailed else { return }
        switch draft.content {
        case .text(let text): editCount(id, on: day, text: text)
        case .value(let value?, let zone): editTypedValue(id, on: day, value: value, eventTimeZone: zone)
        case .value(nil, _): clearLogTime(id, on: day)
        }
    }

    private mutating func saveTypedEdit(_ value: LogValue?, for key: FieldKey, draft: Draft.Content) {
        guard var updated = log, var typed = updated.typed else { return }
        do {
            let previous = typed.observation(for: key.variableID, on: key.day)?.value
            var newZone: TimeZone?
            if case .value(_, let zone) = draft, value?.localTime != nil, typed.clockZones?[key.day]?[key.variableID] == nil {
                newZone = zone
            }
            if typed.entries[key.day]?[key.variableID] != value || newZone != nil {
                if let newZone {
                    typed.recordClockZone(newZone, for: key.variableID, on: key.day)
                } else if previous?.localTime != nil, value == nil {
                    typed.recordClockZone(nil, for: key.variableID, on: key.day)
                }
                typed.entries[key.day, default: [:]][key.variableID] = value
                if typed.entries[key.day]?.isEmpty == true { typed.entries[key.day] = nil }
                typed.confirmedDefaults[key.day]?[key.variableID] = nil
                updated.typed = typed
                try persist(updated, changed: [key.variableID])
            }
            if case .text = draft {
                drafts[key] = Draft(content: draft, feedback: nil)
            } else {
                drafts[key] = nil
            }
        } catch {
            drafts[key] = Draft(content: draft, feedback: .saveFailed)
        }
    }
}

extension HealthAnalysisSession {
    public var healthAnalysisVariables: [AnalysisVariable] {
        healthImport?.catalog.map(\.analysisVariable) ?? []
    }

    public var healthSourceCategories: [HealthSourceCategory] { healthImport?.categories ?? [] }

    @MainActor
    public func requestHealthAccess() async throws {
        guard let healthImport else { throw HealthReadFailure.unavailable }
        try await healthImport.requestAccess()
    }

    @MainActor
    public func healthSourceOptions(for category: String, now: Date = .now) async throws -> HealthSourceOptions {
        guard let healthImport else { throw HealthReadFailure.unavailable }
        return try await healthImport.sourceOptions(for: category, now: now)
    }

    @MainActor
    public func selectHealthContributor(
        _ contributor: String, for category: String, now: Date = .now
    ) async throws -> PreparedHealthHistory.Status {
        guard let healthImport else { throw HealthReadFailure.unavailable }
        let fields = Set(healthImport.catalog.filter { $0.sampleType == category }.map { AnalysisVariable.ID.health($0.identifier) })
        await openSavedAnalyses()
        let affected = (savedAnalyses ?? []).filter { !$0.configuration.variables.isDisjoint(with: fields) }
        let token = affected.isEmpty ? nil : savedStore.begin(affected, day: nil)
        defer { if let token { savedStore.finish(affected.map(\.id), token: token) } }
        let status = try await healthImport.selectContributor(contributor, for: category, now: now)
        if let token {
            switch status {
            case .available, .empty: await update(affected, token: token, refreshHistory: false, now: now)
            case .failed: break
            }
        }
        return status
    }

    @MainActor
    public func prepareHealthHistory(
        inputs: Set<AnalysisVariable.ID>, output: AnalysisVariable.ID, refresh: Bool = false, now: Date = .now
    ) async -> [PreparedHealthVariable] {
        await healthImport?.prepare(inputs.union([output]), refresh: refresh, now: now) ?? []
    }

    public var customAnalysisVariables: [AnalysisVariable] {
        quantities.map { AnalysisVariable(id: .log($0.id), name: $0.name, unit: $0.unit) }
            + logVariables.map { variable in
                switch variable.kind {
                case .count(let unit):
                    AnalysisVariable(id: .log(variable.id), name: variable.name, unit: unit ?? "count", isCount: true)
                case .rating(let options):
                    AnalysisVariable(id: .log(variable.id), name: variable.name, kind: .rating(options.map(\.label)))
                case .yesNo:
                    AnalysisVariable(id: .log(variable.id), name: variable.name, kind: .yesNo)
                case .category(let options):
                    AnalysisVariable(id: .log(variable.id), name: variable.name, kind: .category(options))
                case .time:
                    AnalysisVariable(id: .log(variable.id), name: variable.name, kind: .clockTime)
                }
            }
    }
}

extension HealthAnalysisSession {
    public func analysisLogRevisions(for selection: Set<AnalysisVariable.ID>) -> [UUID: UUID] {
        var revisions: [UUID: UUID] = [:]
        for case .log(let id) in selection { revisions[id] = log?.analysisRevisions?[id] }
        return revisions
    }

    @MainActor
    public func runNumericAnalysis(
        inputs: Set<AnalysisVariable.ID>, output: AnalysisVariable.ID, refresh: Bool = false, now: Date = .now,
        progress: (NumericAnalysisPhase) -> Void = { _ in }
    ) async -> NumericAnalysisResult {
        await calculate(.init(inputs: inputs, output: output), progress: progress) {
            await prepareHealthHistory(inputs: inputs, output: output, refresh: refresh, now: now)
        }
    }

    @MainActor
    private func calculate(
        _ configuration: AnalysisConfiguration,
        progress: (NumericAnalysisPhase) -> Void, read: () async -> [PreparedHealthVariable]
    ) async -> NumericAnalysisResult {
        let inputs = configuration.inputs
        let output = configuration.output
        let catalog = customAnalysisVariables + healthAnalysisVariables
        let inputVariables = catalog.filter { inputs.contains($0.id) }
        let outputVariable = catalog.first { $0.id == output }
        let selection = inputs.union([output])
        if log == nil, selection.contains(where: { $0.logID != nil }) {
            return .init(inputs: inputVariables, output: outputVariable, issue: .logUnavailable)
        }
        guard configuration.timing == .ordered || configuration.supportsSameDay, !inputs.isEmpty, !inputs.contains(output),
              inputVariables.count == inputs.count, let outputVariable else {
            return .init(inputs: inputVariables, output: outputVariable, issue: .invalidSelection)
        }
        guard outputVariable.supportsAnalysis, inputVariables.allSatisfy(\.supportsAnalysis) else {
            return .init(inputs: inputVariables, output: outputVariable, issue: .unsupportedVariables)
        }
        let timeZone = TimeZone(identifier: analysisTimeZone.identifier) ?? analysisTimeZone
        let hasHealth = selection.contains { $0.logID == nil }
        let health: [PreparedHealthVariable]
        if hasHealth {
            progress(.reading)
            health = await read()
        } else {
            health = []
        }
        progress(.calculating)
        return await numericAnalysis.run(inputs: inputVariables, output: outputVariable, log: log, health: health, timeZone: timeZone, timing: configuration.timing)
    }
}

extension HealthAnalysisSession {
    @MainActor
    public func openSavedAnalyses() async {
        await savedStore.open()
    }

    public func defaultAnalysisTitle(for configuration: AnalysisConfiguration) -> String {
        let variables = customAnalysisVariables + healthAnalysisVariables
        let names = variables.filter { configuration.inputs.contains($0.id) }.map(\.name)
        guard let output = variables.first(where: { $0.id == configuration.output }) else { return "" }
        let title = "\(output.name) by \(names.formatted(.list(type: .and)))"
        return configuration.timing == .sameDay ? "\(title) (same day)" : title
    }

    @MainActor
    public func runAnalysis(
        _ configuration: AnalysisConfiguration, refresh: Bool = false,
        progress: (NumericAnalysisPhase) -> Void = { _ in }
    ) async -> AnalysisRun {
        let revisions = analysisLogRevisions(for: configuration.variables)
        let result = await calculate(configuration, progress: progress) {
            await prepareHealthHistory(inputs: configuration.inputs, output: configuration.output, refresh: refresh, now: .now)
        }
        return AnalysisRun(result: result, completedAt: .now, logRevisions: revisions)
    }

    @MainActor
    @discardableResult
    public func saveAnalysis(
        id: UUID? = nil, title: String, configuration: AnalysisConfiguration, run: AnalysisRun? = nil,
        failedAttemptAt: Date? = nil
    ) async throws -> UUID {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw SavedAnalysisError.missingTitle }
        if let run {
            guard Set(run.result.inputs.map(\.id)) == configuration.inputs,
                  run.result.output?.id == configuration.output,
                  run.result.export.map({ ($0.timing ?? .ordered) == configuration.timing }) ?? true else { throw SavedAnalysisError.resultMismatch }
        }
        await openSavedAnalyses()
        let savedID = id ?? UUID()
        try await savedStore.save(id: savedID) { previous in
            if id != nil && previous == nil { throw SavedAnalysisError.missingAnalysis }
            let changed = previous?.configuration != configuration
            if changed {
                let ids = Set((customAnalysisVariables + healthAnalysisVariables).map(\.id))
                guard configuration.timing == .ordered || configuration.supportsSameDay,
                      !configuration.inputs.isEmpty, !configuration.inputs.contains(configuration.output),
                      configuration.variables.isSubset(of: ids) else { throw SavedAnalysisError.invalidConfiguration }
            }
            var lastRun = changed ? nil : previous?.lastRun
            if let run, run.canReplaceResult, run.completedAt >= (lastRun?.completedAt ?? .distantPast) {
                lastRun = run
            }
            let failure = failedAttemptAt ?? run.flatMap { $0.canReplaceResult ? nil : $0.completedAt }
            let retry: Bool?
            if let failure, failure >= (lastRun?.completedAt ?? .distantPast) {
                retry = true
            } else if changed || previous?.lastRun?.completedAt != lastRun?.completedAt {
                retry = false
            } else {
                retry = nil
            }
            return (SavedAnalysis(id: savedID, title: title, configuration: configuration, lastRun: lastRun), retry)
        }
        return savedID
    }

    public func refreshStatus(for id: UUID) -> SavedAnalysisRefreshStatus { savedStore.status(for: id) }

    @MainActor
    public func refreshSavedAnalysis(_ id: UUID) async {
        await openSavedAnalyses()
        guard let analysis = savedAnalyses?.first(where: { $0.id == id }) else { return }
        await refresh([analysis], now: .now)
    }

    @MainActor
    public func refreshSavedAnalysesIfNeeded(now: Date = .now) async {
        await openSavedAnalyses()
        let day = LogDay(now, timeZone: analysisTimeZone)
        guard let analyses = savedAnalyses else { return }
        await refresh(analyses, now: now, day: day)
    }

    @MainActor
    private func refresh(_ analyses: [SavedAnalysis], now: Date, day: LogDay? = nil) async {
        guard let token = savedStore.begin(analyses, day: day) else { return }
        defer { savedStore.finish(analyses.map(\.id), token: token) }
        await update(analyses, token: token, refreshHistory: true, now: now)
    }

    @MainActor
    private func update(_ analyses: [SavedAnalysis], token: UUID, refreshHistory: Bool, now: Date) async {
        guard !analyses.isEmpty, !Task.isCancelled else { return }
        let variables = Set(analyses.flatMap { $0.configuration.variables })
        let health = await healthImport?.prepare(variables, refresh: refreshHistory, now: now) ?? []
        for analysis in analyses {
            guard !Task.isCancelled else { return }
            guard savedStore.isActive(analysis.id, token: token) else { continue }
            defer { savedStore.finish([analysis.id], token: token) }
            savedStore.calculating(analysis.id, token: token)
            let question = analysis.configuration
            let selected = health.filter { question.variables.contains($0.id) }
            let result = await calculate(question, progress: { _ in }) { selected }
            guard !Task.isCancelled else { return }
            let update = AnalysisRun(result: result, completedAt: .now, logRevisions: analysisLogRevisions(for: question.variables))
            if update.canReplaceResult {
                try? await savedStore.commit(update, to: analysis.id, token: token)
            }
        }
    }
}

extension HealthAnalysisSession {
    @MainActor
    public func discoverFullHistory(now: Date = .now, keeping suggestions: [DiscoverySuggestion] = [],
                                    update: @MainActor @Sendable (DiscoveryReport) -> Void = { _ in }) async -> DiscoveryReport {
        await NumericAnalysisWorker().discoverFullHistory(logVariables: customAnalysisVariables.filter(\.supportsAnalysis),
                                                          log: log, healthImport: healthImport, timeZone: analysisTimeZone,
                                                          now: now, keeping: suggestions, update: update)
    }

    @MainActor
    public func discover(now: Date = .now,
                         progress: @MainActor @Sendable (DiscoveryProgress) -> Void = { _ in }) async -> DiscoveryReport {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: analysisTimeZone.identifier) ?? analysisTimeZone
        let today = calendar.startOfDay(for: now)
        let intervals = (-56..<0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).flatMap { calendar.dateInterval(of: .day, for: $0) }
        }
        let imported = (healthImport?.catalog ?? []).filter { $0.analysisVariable.supportsAnalysis }
        let variables = customAnalysisVariables.filter(\.supportsAnalysis) + imported.map(\.analysisVariable)
        let sample = await healthImport?.probe(imported, days: intervals, now: now, progress: progress) ?? []
        let days = intervals.map { LogDay($0.start, timeZone: calendar.timeZone) }
        let (candidates, screened) = await NumericAnalysisWorker().shortlist(
            variables: variables, log: log, days: days, health: sample, timeZone: calendar.timeZone, progress: progress)
        var report = DiscoveryReport()
        report.screenedPairs = screened
        let unavailable = Set(sample.filter { $0.failure != nil }.map(\.variable.sampleType))
        report.unavailableCategories = unavailable.count
        guard !candidates.isEmpty, !Task.isCancelled else { return report }
        progress(.validating(0, candidates.count))
        let selection = Set(candidates.flatMap { $0.configuration.variables })
        let histories = await healthImport?.prepare(selection, refresh: true, now: now, requestAuthorization: false) ?? []
        report.unavailableCategories = unavailable.union(histories.filter { $0.failure != nil }.map(\.variable.sampleType)).count
        return await numericAnalysis.validate(candidates, variables: variables, log: log, health: histories,
                                              timeZone: calendar.timeZone, report: report, progress: progress)
    }
}
