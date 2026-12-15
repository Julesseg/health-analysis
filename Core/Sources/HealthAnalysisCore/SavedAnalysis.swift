import Foundation
import Observation

public enum AnalysisTiming: String, Codable, Sendable {
    case ordered, sameDay
}

public struct AnalysisConfiguration: Codable, Hashable, Sendable {
    public let inputs: Set<AnalysisVariable.ID>
    public let output: AnalysisVariable.ID
    public let timing: AnalysisTiming
    public var supportsSameDay: Bool {
        guard inputs.count == 1, let input = inputs.first, case .health = input, case .health = output else { return false }
        return input != output
    }
    public var variables: Set<AnalysisVariable.ID> { inputs.union([output]) }

    public init(inputs: Set<AnalysisVariable.ID>, output: AnalysisVariable.ID, timing: AnalysisTiming = .ordered) {
        self.inputs = inputs
        self.output = output
        self.timing = timing
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        inputs = try values.decode(Set<AnalysisVariable.ID>.self, forKey: .inputs)
        output = try values.decode(AnalysisVariable.ID.self, forKey: .output)
        timing = try values.decodeIfPresent(AnalysisTiming.self, forKey: .timing) ?? .ordered
    }
}

public struct AnalysisRun: Codable, Sendable {
    public let result: NumericAnalysisResult
    public let completedAt: Date
    public let logRevisions: [UUID: UUID]

    public var canReplaceResult: Bool {
        result.coverage != nil && result.issue != .cancelled &&
            !result.health.contains { $0.status == .empty && $0.measurementCount > 0 }
    }
}

public enum SavedAnalysisError: Error, Equatable {
    case missingTitle, invalidConfiguration, missingAnalysis, resultMismatch
}

public struct SavedAnalysis: Identifiable, Codable, Sendable {
    public let id: UUID
    public let title: String
    public let configuration: AnalysisConfiguration
    public let lastRun: AnalysisRun?
}

public enum SavedAnalysisRefreshStatus: Equatable, Sendable {
    case idle, updating(NumericAnalysisPhase), needsRetry
}

@Observable
final class SavedAnalysisStore {
    private struct RefreshRecord: Codable {
        var day: LogDay?
        var needsRetry: Set<UUID> = []
    }

    private(set) var analyses: [SavedAnalysis]? {
        didSet { generation += 1 }
    }
    private var opening: Task<([SavedAnalysis], RefreshRecord), Error>?
    private var edits: [UUID: UUID] = [:]
    private var generation = 0
    private var record = RefreshRecord()
    private var active: [UUID: (token: UUID, phase: NumericAnalysisPhase)] = [:]
    private let url: URL
    private var directory: URL { url.deletingLastPathComponent() }
    private var recordURL: URL { directory.appendingPathComponent("refresh.json") }

    init(logURL: URL) {
        url = logURL.appendingPathExtension("analyses").appendingPathComponent("saved.json")
    }

    @MainActor
    func open() async {
        guard analyses == nil else { return }
        if opening == nil {
            opening = Task.detached { @Sendable [url, recordURL] in
                let saved = try Self.load([SavedAnalysis].self, from: url) ?? []
                do {
                    return (saved, try Self.load(RefreshRecord.self, from: recordURL) ?? .init())
                } catch is DecodingError {
                    return (saved, RefreshRecord(needsRetry: Set(saved.map(\.id))))
                }
            }
        }
        let loaded = try? await opening?.value
        if let (saved, bookkeeping) = loaded, analyses == nil {
            record = bookkeeping
            analyses = saved
        }
        opening = nil
    }

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        do {
            return try JSONDecoder().decode(type, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func status(for id: UUID) -> SavedAnalysisRefreshStatus {
        if let phase = active[id]?.phase { return .updating(phase) }
        return record.needsRetry.contains(id) ? .needsRetry : .idle
    }

    func begin(_ analyses: [SavedAnalysis], day: LogDay?) -> UUID? {
        guard !Task.isCancelled, day == nil || day != record.day else { return nil }
        var pending = record
        if let day { pending.day = day }
        let ids = analyses.map(\.id)
        pending.needsRetry.formUnion(ids)
        do {
            try setRecord(pending)
        } catch {
            record.needsRetry.formUnion(ids)
            for id in ids { interrupt(id) }
            return nil
        }
        let token = UUID()
        for analysis in analyses {
            let hasHealth = analysis.configuration.variables.contains { $0.logID == nil }
            active[analysis.id] = (token, hasHealth ? .reading : .calculating)
        }
        return token
    }

    func isActive(_ id: UUID, token: UUID) -> Bool { active[id]?.token == token }

    func calculating(_ id: UUID, token: UUID) {
        if isActive(id, token: token) { active[id]?.phase = .calculating }
    }

    func interruptRefreshes(using logVariables: [UUID]) {
        guard !active.isEmpty, !logVariables.isEmpty else { return }
        let changed = Set(logVariables.map(AnalysisVariable.ID.log))
        for analysis in analyses ?? [] where !analysis.configuration.variables.isDisjoint(with: changed) {
            interrupt(analysis.id)
        }
    }

    private func interrupt(_ id: UUID) { active[id] = nil }

    func finish(_ ids: [UUID], token: UUID) {
        for id in ids where isActive(id, token: token) { interrupt(id) }
    }

    private func setRecord(_ updated: RefreshRecord) throws {
        try HealthImportStorage.write(updated, to: recordURL, excludingFromBackup: directory)
        record = updated
    }

    @MainActor
    func save(id: UUID, change: (SavedAnalysis?) throws -> (SavedAnalysis, Bool?)) async throws {
        let token = UUID()
        edits[id] = token
        defer { if edits[id] == token { edits[id] = nil } }
        let refreshAtStart = active[id]?.token
        try await write(id: id, current: { edits[id] == token }) { previous in
            let (analysis, retry) = try change(previous)
            if let refresh = active[id]?.token, refresh != refreshAtStart, previous?.configuration == analysis.configuration {
                return (analysis, nil)
            }
            return (analysis, retry)
        }
    }

    @MainActor
    func commit(_ run: AnalysisRun, to id: UUID, token: UUID) async throws {
        try await write(id: id, current: { isActive(id, token: token) }) { existing in
            guard let existing else { throw SavedAnalysisError.missingAnalysis }
            return (SavedAnalysis(id: id, title: existing.title, configuration: existing.configuration, lastRun: run), false)
        }
    }

    @MainActor
    private func write(id: UUID, current: () -> Bool, change: (SavedAnalysis?) throws -> (SavedAnalysis, Bool?)) async throws {
        let directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                    appropriateFor: directory, create: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let staging = temporary.appendingPathComponent(url.lastPathComponent)
        while current(), !Task.isCancelled {
            guard var updated = analyses else { throw CocoaError(.fileReadUnknown) }
            let version = generation
            let index = updated.firstIndex { $0.id == id }
            let (analysis, retry) = try change(index.map { updated[$0] })
            if let index { updated[index] = analysis } else { updated.append(analysis) }
            try await Task.detached { [updated] in
                try HealthImportStorage.write(updated, to: staging, excludingFromBackup: directory)
            }.value
            guard current(), !Task.isCancelled else { throw CancellationError() }
            if generation != version { continue }
            if retry == true, !record.needsRetry.contains(id) {
                var pending = record
                pending.needsRetry.insert(id)
                try setRecord(pending)
            }
            guard rename(staging.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            analyses = updated
            if let retry {
                interrupt(id)
                if !retry, record.needsRetry.contains(id) {
                    var updated = record
                    updated.needsRetry.remove(id)
                    try? setRecord(updated)
                }
            }
            return
        }
        throw CancellationError()
    }
}
