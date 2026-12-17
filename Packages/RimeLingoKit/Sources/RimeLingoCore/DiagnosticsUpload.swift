public import Foundation

/// Sends a diagnostic zip (`Diagnostics.export`) to the developer, only when the user asks
/// for it, and returns the code under which it is found there.
public struct DiagnosticsUpload: Sendable {
    public static let endpoint = URL(string: "https://rimelingo.keworks.dev/api/diagnostics")!
    /// The server refuses more than this.
    public static let maximumBytes = 10 * 1024 * 1024

    public enum Failure: Error, Equatable, LocalizedError {
        case tooLarge
        case busy
        case rejected(Int)
        case unreachable

        public var errorDescription: String? {
            switch self {
            case .tooLarge: "日志太大，发不出去。可以改用「导出诊断信息…」保存成文件再发给开发者"
            case .busy: "刚刚发送得太频繁，请过一分钟再试"
            case let .rejected(status): "服务器没有收下（\(status)），请稍后再试"
            case .unreachable: "连不上服务器，请检查网络后再试"
            }
        }
    }

    private let endpoint: URL
    private let protocolClasses: [AnyClass]?

    /// The arguments let tests answer requests without a network.
    public init(endpoint: URL = Self.endpoint, protocolClasses: [AnyClass]? = nil) {
        self.endpoint = endpoint
        self.protocolClasses = protocolClasses
    }

    public func send(_ zip: Data) async throws -> String {
        guard zip.count <= Self.maximumBytes else { throw Failure.tooLarge }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 600
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        let body: Data, response: URLResponse
        do {
            (body, response) = try await session.upload(for: request, from: zip)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw Failure.unreachable
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 201: break
        case 413: throw Failure.tooLarge
        case 429: throw Failure.busy
        default: throw Failure.rejected(status)
        }
        // Shown to the user as it is, so only the form the server gives out.
        guard let code = (try? JSONDecoder().decode(Receipt.self, from: body))?.code,
              code.range(of: "^[0-9A-Z]{4}-[0-9A-Z]{4}$", options: .regularExpression) != nil else { throw Failure.rejected(status) }
        return code
    }

    private struct Receipt: Decodable { let code: String }

    /// The report goes to the endpoint and nowhere else.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
