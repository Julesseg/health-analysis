import Foundation
import Observation

public struct AnalysisConfiguration: Codable, Hashable, Sendable {
    public let inputs: Set<AnalysisVariable.ID>
    public let output: AnalysisVariable.ID
    public var variables: Set<AnalysisVariable.ID> { inputs.union([output]) }

    public init(inputs: Set<AnalysisVariable.ID>, output: AnalysisVariable.ID) {
        self.inputs = inputs
        self.output = output
    }
}

public struct AnalysisRun: Codable, Sendable {
    public let result: NumericAnalysisResult
    public let completedAt: Date
    public let logRevisions: [UUID: UUID]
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
    private var generation = 0
    private var record = RefreshRecord()
    private var active: [UUID: (token: UUID, phase: NumericAnalysisPhase)] = [:]
    private let url: URL
    private var directory: URL { url.deletingLastPathComponent() }
    private var recordURL: URL { directory.appendingPathComponent("refresh.json") }

    init(logURL: URL) {
        url = logURL.appendingPathExtension("analyses").appendingPathComponent("saved.json")
    }

    func open() {
        guard analyses == nil else { return }
        do {
            record = try load(RefreshRecord.self, from: recordURL) ?? .init()
            analyses = try load([SavedAnalysis].self, from: url) ?? []
        } catch {
            analyses = nil
        }
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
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

    func clearRetry(_ id: UUID) {
        interrupt(id)
        guard record.needsRetry.contains(id) else { return }
        var updated = record
        updated.needsRetry.remove(id)
        try? setRecord(updated)
    }

    private func setRecord(_ updated: RefreshRecord) throws {
        try HealthImportStorage.write(updated, to: recordURL, excludingFromBackup: directory)
        record = updated
    }

    func write(_ updated: [SavedAnalysis]) throws {
        try HealthImportStorage.write(updated, to: url, excludingFromBackup: directory)
        analyses = updated
    }

    @MainActor
    func commit(_ run: AnalysisRun, to id: UUID, token: UUID) async throws {
        let directory = directory
        let temporary = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                    appropriateFor: url, create: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let staging = temporary.appendingPathComponent(url.lastPathComponent)
        while !Task.isCancelled, isActive(id, token: token),
              var updated = analyses, let index = updated.firstIndex(where: { $0.id == id }) {
            let existing = updated[index]
            updated[index] = SavedAnalysis(id: id, title: existing.title, configuration: existing.configuration, lastRun: run)
            let version = generation
            try await Task.detached { [updated] in
                try HealthImportStorage.write(updated, to: staging, excludingFromBackup: directory)
            }.value
            guard !Task.isCancelled, isActive(id, token: token) else { return }
            if generation != version { continue }
            guard rename(staging.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            analyses = updated
            clearRetry(id)
            return
        }
    }
}
