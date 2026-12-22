import CryptoKit
import Foundation
@testable import RimeLingoCore
import Synchronization
import Testing

struct LocalTranslationModelTests {
    @Test func catalogIsPinnedAndOrdered() {
        #expect(Set(LocalTranslationModel.all.map(\.id)).count == 3)
        #expect(Set(LocalTranslationModel.all.flatMap(\.files).map(\.sha256)).count == 12)
        for model in LocalTranslationModel.all {
            #expect(model.files.allSatisfy { $0.sha256.count == 64 })
            #expect(Set(model.files.map(\.name)).isSuperset(of: ["config.json", "tokenizer.json"]))
            #expect(model.sources.count == 2)
            // A commit, not a branch that moves.
            #expect(model.sources.allSatisfy { $0.scheme == "https" && $0.lastPathComponent.count == 40 })
            #expect(model.minimumMemory <= model.recommendedMemory)
            #expect(LocalTranslationModel.model(id: model.id) == model)
        }
        #expect(LocalTranslationModel.model(id: "") == nil)
    }

    @Test(arguments: [(8, "hy-mt3-1.8b"), (16, "hy-mt3-7b"), (32, "hy-mt3-7b"), (36, "hy-mt3-30b-a3b"), (128, "hy-mt3-30b-a3b")])
    func recommendsByMemory(gigabytes: UInt64, id: String) {
        let model = LocalTranslationModel.recommended(memory: gigabytes << 30)
        #expect(model.id == id)
        #expect(model.fits(memory: gigabytes << 30))
    }

    @Test func largeModelNeedsMemory() {
        #expect(!LocalTranslationModel.large.fits(memory: 24 << 30))
        #expect(LocalTranslationModel.large.fits(memory: 32 << 30))
    }

    @Test func modelsStayOutsideTheRimeDirectory() {
        let paths = RimeLingoPaths(userDataDir: URL(fileURLWithPath: "/tmp/library/RimeLingo/Rime", isDirectory: true))
        #expect(LocalTranslationModelStore(paths: paths).directory.path == "/tmp/library/RimeLingo/Models")
    }
}

/// Serves one file per host name: what the host does is in its name.
private final class ModelStub: URLProtocol, @unchecked Sendable {
    static let content = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let content = Self.content, host = request.url!.host()!
        let range = request.value(forHTTPHeaderField: "Range")
        let start = range.flatMap { Int($0.dropFirst("bytes=".count).dropLast()) } ?? 0
        func respond(_ status: Int, _ fields: [String: String], _ body: Data) {
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for offset in stride(from: 0, to: body.count, by: 30_000) {
                client?.urlProtocol(self, didLoad: body.subdata(in: offset..<min(offset + 30_000, body.count)))
            }
        }
        func respondRest(length: Int? = nil) {
            let rest = content.dropFirst(start)
            respond(start > 0 ? 206 : 200, [
                "Content-Length": "\(rest.count)", "Content-Range": "bytes \(start)-\(content.count - 1)/\(content.count)"
            ], Data(length.map { rest.prefix($0) } ?? rest))
        }
        switch host {
        case "whole": respondRest()
        // Breaks off after a part, every time.
        case "breaking":
            respondRest(length: 60_000)
            // An error right behind the data would overtake it.
            Thread.sleep(forTimeInterval: 0.1)
            return client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) ?? ()
        case "norange": respond(200, ["Content-Length": "\(content.count)"], content)
        // What ModelScope does with small files.
        case "okrange":
            let rest = Data(content.dropFirst(start))
            respond(200, ["Content-Length": "\(rest.count)", "Content-Range": "bytes \(start)-\(content.count - 1)/\(content.count)"], rest)
        case "page": respond(200, ["Content-Length": "5"], Data("hello".utf8))
        case "other": respond(200, ["Content-Length": "\(content.count)"], Data(content.reversed()))
        case "missing": respond(404, [:], Data())
        case "hanging": return
        default: return client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)) ?? ()
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class LocalTranslationModelStoreTests: Sendable {
    private let store = LocalTranslationModelStore(
        directory: FileManager.default.temporaryDirectory.appendingPathComponent("models-\(UUID().uuidString)", isDirectory: true))

    deinit { try? FileManager.default.removeItem(at: store.directory) }

    /// Both files have the same content.
    private func model(_ hosts: String..., files: [String] = ["a"]) -> LocalTranslationModel {
        let sha256 = SHA256.hash(data: ModelStub.content).map { String(format: "%02x", $0) }.joined()
        return LocalTranslationModel(
            id: "test", name: "Test", summary: "",
            files: files.map { .init(name: $0, byteCount: Int64(ModelStub.content.count), sha256: sha256) },
            sources: hosts.map { URL(string: "https://\($0)/test")! },
            minimumMemory: 8, recommendedMemory: 8, promptHead: "", promptTail: "")
    }

    private func content(_ model: LocalTranslationModel, _ index: Int = 0) throws -> Data {
        try Data(contentsOf: store.url(of: model.files[index], in: model))
    }

    private func download(_ model: LocalTranslationModel, progress: @escaping @Sendable (LocalTranslationModelStore.Progress) -> Void = { _ in }) async throws {
        let configuration = LocalTranslationModelStore.configuration
        configuration.protocolClasses = [ModelStub.self]
        try await store.download(model, configuration: configuration, progress: progress)
    }

    private func leavePart(_ data: Data) throws {
        let model = model()
        try FileManager.default.createDirectory(at: store.directory(of: model), withIntermediateDirectories: true)
        try data.write(to: store.partialURL(of: model.files[0], in: model))
    }

    @Test func downloadsAndDeletes() async throws {
        let model = model("whole")
        #expect(store.state(of: model) == .absent)
        try await download(model)
        #expect(store.state(of: model) == .ready)
        #expect(try content(model) == ModelStub.content)
        #expect(try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        try store.delete(model)
        #expect(store.state(of: model) == .absent)
    }

    @Test func continuesWhatIsThere() async throws {
        try leavePart(ModelStub.content.prefix(150_000))
        #expect(store.state(of: model()) == .partial(150_000))
        try await confirmation("starts at what is there") { confirmed in
            try await download(model("whole")) { if $0 == .init(phase: .receiving, completed: 150_000, total: 200_000) { confirmed() } }
        }
        #expect(try content(model()) == ModelStub.content)
    }

    @Test func continuesWhateverThePartIsCalled() async throws {
        try leavePart(ModelStub.content.prefix(150_000))
        try await download(model("okrange"))
        #expect(try content(model()) == ModelStub.content)
    }

    @Test func downloadsEveryFile() async throws {
        let model = model("unreachable", "whole", files: ["a", "b", "c"]), total = Int64(ModelStub.content.count) * 3
        let progress = Mutex<[Int64]>([])
        try await download(model) { update in
            #expect(update.total == total)
            progress.withLock { $0.append(update.completed) }
        }
        for index in 0..<3 { #expect(try content(model, index) == ModelStub.content) }
        #expect(progress.withLock { $0 == $0.sorted() && $0.last == total })
    }

    @Test func keepsTheFilesThatAreComplete() async throws {
        let model = model("whole", files: ["a", "b"]), size = Int64(ModelStub.content.count)
        try await download(model)
        let second = store.url(of: model.files[1], in: model)
        try FileManager.default.removeItem(at: second)
        #expect(store.state(of: model) == .partial(size))
        await #expect(throws: LocalTranslationModelStore.DownloadError.connection) {
            try await download(self.model("unreachable", files: ["a", "b"]))
        }
        #expect(store.state(of: model) == .partial(size))
        try await download(model)
        #expect(store.state(of: model) == .ready)
    }

    @Test func startsOverWhenTheServerSendsEverything() async throws {
        try leavePart(ModelStub.content.prefix(150_000))
        try await download(model("norange"))
        #expect(try content(model()) == ModelStub.content)
    }

    @Test(arguments: ["unreachable", "missing", "page"])
    func fallsBackToTheNextSource(first: String) async throws {
        try leavePart(ModelStub.content.prefix(1000))
        try await download(model(first, "whole"))
        #expect(store.state(of: model()) == .ready)
    }

    @Test func asksAgainAfterAnInterruption() async throws {
        try await download(model("breaking"))
        #expect(try content(model()) == ModelStub.content)
    }

    @Test func namesWhatWentWrongAndKeepsThePart() async throws {
        try leavePart(ModelStub.content.prefix(1000))
        await #expect(throws: LocalTranslationModelStore.DownloadError.connection) { try await download(model("unreachable", "unreachable")) }
        await #expect(throws: LocalTranslationModelStore.DownloadError.server(404)) { try await download(model("unreachable", "missing")) }
        await #expect(throws: LocalTranslationModelStore.DownloadError.damaged) { try await download(model("page")) }
        #expect(store.state(of: model()) == .partial(1000))
    }

    @Test func discardsAnotherFile() async throws {
        await #expect(throws: LocalTranslationModelStore.DownloadError.damaged) { try await download(model("other")) }
        #expect(store.state(of: model()) == .absent)
    }

    @Test func takesTheNextSourceWhenOneSendsAnotherFile() async throws {
        try await download(model("other", "whole"))
        #expect(try content(model()) == ModelStub.content)
    }

    @Test func aDamagedPartIsNotTheFaultOfTheSource() async throws {
        try leavePart(Data(repeating: 7, count: 1000))
        try await download(model("whole"))
        #expect(try content(model()) == ModelStub.content)
    }

    @Test func onlyOneDownloadWritesAModel() async throws {
        let hanging = model("hanging")
        let task = Task { try await download(hanging) }
        try await Task.sleep(for: .milliseconds(200))
        // Another handle on the file is refused the lock in the same process as well.
        await #expect(throws: LocalTranslationModelStore.DownloadError.busy) { try await download(model("whole")) }
        #expect(throws: LocalTranslationModelStore.DownloadError.busy) { try store.delete(hanging) }
        task.cancel()
        _ = await task.result
        try await download(model("whole"))
        #expect(store.state(of: model()) == .ready)
    }

    @Test(.timeLimit(.minutes(1))) func cancellationIsNoticedAtAnyMoment() async throws {
        let hanging = model("hanging")
        for step in 0..<60 {
            let task = Task { try await download(hanging) }
            try await Task.sleep(for: .microseconds(step * 50))
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }

    @Test func cancellationKeepsThePart() async throws {
        try leavePart(ModelStub.content.prefix(1000))
        let hanging = model("hanging")
        let task = Task { try await download(hanging) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(store.state(of: hanging) == .partial(1000))
    }
}

struct TranslationHelperMessagesTests {
    @Test func linesAreCutAtLineFeedsOnly() throws {
        let commands = [TranslationHelperCommand(id: 1, prompt: "一\n二\u{2028}三"), .init(id: 1), .init(id: 2, prompt: "")]
        let stream = try commands.map(TranslationHelperLines.encode).reduce(Data(), +)
        for length in [1, 7, stream.count] {
            var lines = TranslationHelperLines()
            var received: [TranslationHelperCommand] = []
            for start in stride(from: 0, to: stream.count, by: length) {
                received += lines.append(stream.subdata(in: start..<min(start + length, stream.count)), as: TranslationHelperCommand.self)
            }
            #expect(received == commands)
        }
    }

    @Test func anUnreadableLineIsSkipped() throws {
        var lines = TranslationHelperLines()
        #expect(try lines.append(Data("oops\n".utf8) + TranslationHelperLines.encode(TranslationHelperReply.ready), as: TranslationHelperReply.self) == [.ready])
    }
}
