import Foundation
import RimeLingoCore
import Testing

/// Answers by the last path component: "<status>" with the receipt, "bad" with a malformed
/// one, "down" with a connection error.
private final class UploadStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!, name = url.lastPathComponent
        guard name != "down" else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let isUpload = request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Content-Type") == "application/zip"
        let status = isUpload ? Int(name) ?? 201 : 400
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((name == "bad" ? #"{"code":"<b>hello</b>"}"# : #"{"code":"7K3F-9Q2M"}"#).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct DiagnosticsUploadTests {
    private func send(_ answer: String, _ data: Data = Data("PK".utf8)) async throws -> String {
        try await DiagnosticsUpload(endpoint: URL(string: "https://example.invalid/\(answer)")!, protocolClasses: [UploadStub.self]).send(data)
    }

    @Test func returnsTheCode() async throws {
        #expect(try await send("201") == "7K3F-9Q2M")
    }

    @Test func namesWhatWentWrong() async {
        await #expect(throws: DiagnosticsUpload.Failure.tooLarge) { try await send("413") }
        await #expect(throws: DiagnosticsUpload.Failure.busy) { try await send("429") }
        await #expect(throws: DiagnosticsUpload.Failure.rejected(503)) { try await send("503") }
        await #expect(throws: DiagnosticsUpload.Failure.rejected(201)) { try await send("bad") }
        await #expect(throws: DiagnosticsUpload.Failure.unreachable) { try await send("down") }
    }

    @Test func refusesTooMuchBeforeSending() async {
        await #expect(throws: DiagnosticsUpload.Failure.tooLarge) {
            try await send("201", Data(count: DiagnosticsUpload.maximumBytes + 1))
        }
    }
}
