import Foundation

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
