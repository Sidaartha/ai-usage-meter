import Foundation
@testable import AIUsageCore
import XCTest

final class MemoryFiles: FileReading {
    var files: [String: Data] = [:]
    var listed: [FileEntry] = []
    var missingDirectories: Set<String> = []

    func read(path: String) throws -> Data {
        guard let data = files[path] else { throw FileAccessError(path: path) }
        return data
    }

    func tail(path: String, maxBytes: Int) throws -> Data {
        let data = try read(path: path)
        if data.count <= maxBytes { return data }
        return data.suffix(maxBytes)
    }

    func listFiles(directory: String, pathExtension: String) throws -> [FileEntry] {
        if missingDirectories.contains(directory) { throw FileAccessError(path: directory) }
        return listed.filter { $0.path.hasSuffix("." + pathExtension) || pathExtension.isEmpty }
    }
}

final class ScriptedHTTP: HTTPTransport {
    var calls: [HTTPCall] = []
    var responder: (HTTPCall) throws -> HTTPResult

    init(responder: @escaping (HTTPCall) throws -> HTTPResult = { _ in
        HTTPResult(status: 500, body: Data())
    }) {
        self.responder = responder
    }

    func send(_ request: HTTPCall) async throws -> HTTPResult {
        calls.append(request)
        return try responder(request)
    }
}

func context(
    now: Date = Date(timeIntervalSince1970: 1_765_350_000),
    config: MeterConfig = MeterConfig(),
    secrets: ProviderSecrets = ProviderSecrets(),
    files: MemoryFiles = MemoryFiles(),
    http: ScriptedHTTP = ScriptedHTTP()
) -> (CollectContext, MemoryFiles, ScriptedHTTP) {
    let expanded = config.expanded(home: "/Users/meter")
    return (
        CollectContext(now: now, config: expanded, secrets: secrets, files: files, http: http),
        files,
        http
    )
}

func json(_ name: String, in object: [String: Any]) -> Any? {
    object[name]
}
