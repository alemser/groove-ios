import XCTest
@testable import Groove

/// The board's support log: groove-updater's `GET /logs`, through the catalog's
/// `/system/logs`, as the app downloads it.
final class SupportLogTests: XCTestCase {
    override func tearDown() {
        StubProtocol.reset()
        super.tearDown()
    }

    /// The catalog route CatalogService.supportLog reads.
    private func download() async throws -> URL {
        try await StubProtocol.api().download(
            "/system/logs", into: StubProtocol.scratch("support-log"), fallbackName: "oceano.log.gz", timeout: 5
        )
    }

    /// `CatalogService.supportLog()` as Settings calls it, against the stub.
    private func catalogSupportLog() async throws -> URL {
        try await StubProtocol.withCatalog { try await $0.supportLog(into: StubProtocol.scratch("support-log")) }
    }

    func testTheLogKeepsItsBytesAndTheBoardsFileName() async throws {
        let gzip = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff])
        StubProtocol.answer = (200, ["Content-Type": "application/gzip",
            "Content-Disposition": "attachment; filename=oceano-4bf2-20261126-101230.log.gz"], gzip)
        let log = try await download()
        XCTAssertEqual(StubProtocol.lastPath, "/system/logs")
        XCTAssertEqual(log.lastPathComponent, "oceano-4bf2-20261126-101230.log.gz")
        XCTAssertEqual(try Data(contentsOf: log), gzip)
    }

    /// groove-catalog's answers without the updater: updater off or down (503, 502).
    func testABoardWithoutTheUpdaterSaysInPlainWordsItCantMakeALog() async {
        for status in [502, 503] {
            StubProtocol.answer = (status, [:], Data("updater unreachable\n".utf8))
            do {
                _ = try await catalogSupportLog()
                XCTFail("a \(status) read as a log")
            } catch {
                XCTAssertEqual(error.localizedForDisplay, "This Oceano can't make a support log right now: its update service isn't running.", "\(status)")
            }
        }
    }

    /// Each try makes the board gather two days of its journal again; Share Logs has its own Retry.
    func testTheLogIsAskedForOnceEvenAfterATransportFailure() async {
        StubProtocol.answer = nil // the connection fails
        do {
            _ = try await download()
            XCTFail("a failed connection read as a log")
        } catch {
            XCTAssertEqual(StubProtocol.requestCount, 1)
        }
    }

    func testAFileNameThatCouldLeaveTheDirectoryIsDropped() {
        XCTAssertEqual(attachmentName("attachment; filename=\"a.log.gz\""), "a.log.gz")
        for header in ["attachment; filename=..", "attachment; filename=\"../x\"", "attachment", nil] {
            XCTAssertNil(attachmentName(header), String(describing: header))
        }
    }
}

/// Answers every request to `host` with `answer` (no answer: the connection fails), and
/// records the request: its path, method, content type and body, and how many came.
/// Shared by the tests that drive the app's calls to the board (support log, backup,
/// the pressing playing).
final class StubProtocol: URLProtocol {
    static let host = "oceano.test"
    /// Another board, for what must not reach it.
    static let otherHost = "other.test"
    nonisolated(unsafe) static var answer: (status: Int, headers: [String: String], body: Data)?
    /// An answer for one path, ahead of `answer`: a screen that reads several routes at once.
    nonisolated(unsafe) static var answers: [String: (status: Int, headers: [String: String], body: Data)] = [:]
    /// Runs once a request arrived and before it is answered: what the app does meanwhile.
    nonisolated(unsafe) static var beforeAnswer: (() -> Void)?
    nonisolated(unsafe) static var lastPath: String?
    nonisolated(unsafe) static var lastMethod: String?
    nonisolated(unsafe) static var lastContentType: String?
    nonisolated(unsafe) static var lastBody: Data?
    nonisolated(unsafe) static var requestCount = 0
    /// Every request so far, in order: a model that reads again after it writes makes two.
    nonisolated(unsafe) static var requests: [(method: String?, path: String?, body: Data?)] = []

    /// An APIClient whose session answers through the stub.
    static func api() -> APIClient {
        var api = APIClient(baseURL: URL(string: "http://\(host):7073")!)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        api.session = URLSession(configuration: config)
        return api
    }

    /// A CatalogService as the screens make it, against the stub. The settings live in
    /// the test host's defaults, so the host there before is put back.
    @MainActor
    static func withCatalog<T>(_ call: (CatalogService) async throws -> T) async throws -> T {
        try await withSettings { try await call(CatalogService(settings: $0)) }
    }

    /// App settings pointing at the stub, for a model that makes its own CatalogService.
    @MainActor
    static func withSettings<T>(_ call: (AppSettings) async throws -> T) async throws -> T {
        let settings = AppSettings()
        let previousHost = settings.host
        settings.host = host
        URLProtocol.registerClass(StubProtocol.self)
        defer {
            URLProtocol.unregisterClass(StubProtocol.self)
            settings.host = previousHost
        }
        return try await call(settings)
    }

    /// A directory of its own under the test's temporary directory.
    static func scratch(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("tests-\(name)", isDirectory: true)
    }

    static func reset() {
        answer = nil
        answers = [:]
        beforeAnswer = nil
        lastPath = nil
        lastMethod = nil
        lastContentType = nil
        lastBody = nil
        requestCount = 0
        requests = []
    }

    override class func canInit(with request: URLRequest) -> Bool { [host, otherHost].contains(request.url?.host) }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastPath = request.url?.path
        Self.lastMethod = request.httpMethod
        Self.lastContentType = request.value(forHTTPHeaderField: "Content-Type")
        Self.lastBody = request.httpBody ?? request.httpBodyStream.map(Self.read)
        Self.requestCount += 1
        Self.requests.append((Self.lastMethod, Self.lastPath, Self.lastBody))
        Self.beforeAnswer?()
        guard let answer = request.url.flatMap({ Self.answers[$0.path] }) ?? Self.answer, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        var data = Data()
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}
