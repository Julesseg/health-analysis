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
            let folder = categoryDirectory(category)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(file)
            #if os(iOS)
            var backupExcludedDirectory = directory
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            try backupExcludedDirectory.setResourceValues(resourceValues)
            try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
            #endif
        } catch {
            throw HealthReadFailure.storageFailed
        }
    }

    private func categoryDirectory(_ category: String) -> URL {
        let encoded = Data(category.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent(encoded, isDirectory: true)
    }
}
