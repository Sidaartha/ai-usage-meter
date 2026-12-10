import Foundation

public struct FileEntry: Equatable, Sendable {
    public var path: String
    public var modified: Date
    public var size: Int

    public init(path: String, modified: Date, size: Int) {
        self.path = path
        self.modified = modified
        self.size = size
    }
}

public protocol FileReading {
    func read(path: String) throws -> Data
    func tail(path: String, maxBytes: Int) throws -> Data
    func listFiles(directory: String, pathExtension: String) throws -> [FileEntry]
}

public struct LocalFileReader: FileReading {
    public init() {}

    public func read(path: String) throws -> Data {
        guard let data = FileManager.default.contents(atPath: path) else {
            throw FileAccessError(path: path)
        }
        return data
    }

    public func tail(path: String, maxBytes: Int) throws -> Data {
        let url = URL(fileURLWithPath: path)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        let capped = max(0, maxBytes)
        let start = end > UInt64(capped) ? end - UInt64(capped) : 0
        try handle.seek(toOffset: start)
        let data = try handle.readToEnd() ?? Data()
        guard start > 0, let newline = data.firstIndex(of: 0x0A), newline < data.index(before: data.endIndex) else {
            return data
        }
        return Data(data[data.index(after: newline)...])
    }

    public func listFiles(directory: String, pathExtension: String) throws -> [FileEntry] {
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw FileAccessError(path: directory)
        }
        var entries: [FileEntry] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            if !pathExtension.isEmpty, url.pathExtension.lowercased() != pathExtension.lowercased() {
                continue
            }
            entries.append(FileEntry(
                path: url.path,
                modified: values.contentModificationDate ?? .distantPast,
                size: values.fileSize ?? 0
            ))
        }
        return entries
    }
}

public struct FileAccessError: Error, Equatable {
    public var path: String
    public init(path: String) { self.path = path }
}
