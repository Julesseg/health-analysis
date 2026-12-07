import Foundation

struct HealthImportStorage: Sendable {
    private let directory: URL

    init(logURL: URL) {
        directory = logURL.appendingPathExtension("health")
    }

    var exists: Bool { FileManager.default.fileExists(atPath: directory.path) }

    func load<Value: Decodable>(
        _ type: Value.Type, category: String, file: String, recoveringInvalidData: Bool = false
    ) throws -> Value? {
        do {
            let url = categoryDirectory(category).appendingPathComponent(file)
            return try JSONDecoder().decode(type, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch is DecodingError where recoveringInvalidData {
            return nil
        } catch {
            throw HealthReadFailure.storageFailed
        }
    }

    func save(_ value: some Encodable, category: String, file: String) throws {
        do {
            try Self.write(value, to: categoryDirectory(category).appendingPathComponent(file), excludingFromBackup: directory)
        } catch {
            throw HealthReadFailure.storageFailed
        }
    }

    static func write(_ value: some Encodable, to url: URL, excludingFromBackup directory: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        var directory = directory
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try directory.setResourceValues(resourceValues)
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        #endif
    }

    private func categoryDirectory(_ category: String) -> URL {
        let encoded = Data(category.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent(encoded, isDirectory: true)
    }
}
