import AppKit
import os
import RimeLingoCore

/// Where the installed pieces live.
enum Locations {
    /// The input method bundle: the one we are embedded in, else the installed copy.
    static var inputMethodApp: URL? {
        let embedding = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if embedding.pathExtension == "app",
           FileManager.default.fileExists(atPath: embedding.appendingPathComponent("Contents/Helpers/rimelingo").path) {
            return embedding
        }
        // With a per-user and a system-wide copy installed, use the newer one (#32).
        return RimeLingoInstallations().preferred?.url
    }

    static var cli: URL? { inputMethodApp?.appendingPathComponent("Contents/Helpers/rimelingo") }

    static var sharedSupport: URL? {
        if let app = inputMethodApp { return app.appendingPathComponent("Contents/SharedSupport") }
        // Development: repository build output.
        let env = ProcessInfo.processInfo.environment["RIMELINGO_SHARED_DIR"]
        return env.map { URL(fileURLWithPath: $0) }
    }

    /// The notices embedded in the input method bundle at build time; nil when the build
    /// had none to embed, since they are not kept in the public repository.
    static var thirdPartyNotices: URL? {
        guard let url = inputMethodApp?.appendingPathComponent("Contents/Resources/LicenseMaterials/THIRD_PARTY_NOTICES.md"),
              FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url
    }

    static let inputMethodBundleID = "com.leelib.inputmethod.rimelingo"
}

/// Deploys through the running input method (so its sessions reload immediately), or
/// through the bundled CLI when the input method is not running.
@MainActor
final class DeployService {
    enum Outcome: Equatable {
        case success
        case failure(String)
    }

    struct CommandResult {
        var ok: Bool
        var output: String
    }

    let paths: RimeLingoPaths

    init(paths: RimeLingoPaths) { self.paths = paths }

    var inputMethodIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Locations.inputMethodBundleID).isEmpty
    }

    /// A sandboxed workspace (RIMELINGO_USER_DIR, used by UI automation) is never handed to
    /// the running input method, which serves the real one.
    var usesInputMethod: Bool {
        inputMethodIsRunning && ProcessInfo.processInfo.environment["RIMELINGO_USER_DIR"] == nil
    }

    func deploy(automatic: Bool = false, progress: @escaping @MainActor (String, Int) -> Void = { _, _ in }) async -> Outcome {
        if usesInputMethod {
            return await requestViaInputMethod(mode: automatic ? "auto" : "full", progress: progress)
        }
        let result = await run(["deploy"])
        return result.ok ? .success : .failure(Self.summarize(result.output))
    }

    /// Merges user dictionaries with the sync directory. The running input method holds
    /// the userdbs open, so it must do the export itself; the CLI only works without it.
    func sync(progress: @escaping @MainActor (String, Int) -> Void = { _, _ in }) async -> Outcome {
        if usesInputMethod {
            return await requestViaInputMethod(mode: "sync", progress: progress)
        }
        let result = await run(["sync"])
        return result.ok ? .success : .failure(Self.summarize(result.output))
    }

    /// After `import-squirrel --no-deploy`: the running input method deploys and merges the
    /// imported snapshots itself (a second process cannot open its user dictionaries).
    func deployImportedViaInputMethod(progress: @escaping @MainActor (String, Int) -> Void) async -> Outcome {
        await requestViaInputMethod(mode: "import", progress: progress)
    }

    /// Validates pending changes in a throwaway copy of the workspace.
    func dryRun() async -> CommandResult { await run(["deploy", "--dry-run"]) }

    /// The `progress` stage reported once the answer takes longer than usual.
    static let slowStage = "slow"

    /// Asks the running input method and waits for its answer. Once it has said that it has
    /// the request, the wait lasts however long the work takes: only its process ending
    /// means there will be no answer. Without a word from it in the usual time the request
    /// may never have arrived, and asking again is safe: it does one thing at a time, so a
    /// second writer is never started.
    private func requestViaInputMethod(mode: String, progress: @escaping @MainActor (String, Int) -> Void) async -> Outcome {
        let center = DistributedNotificationCenter.default()
        let request = UUID().uuidString
        let acknowledged = OSAllocatedUnfairLock(initialState: false)
        nonisolated(unsafe) let progressToken = center.addObserver(
            forName: Notification.Name("com.leelib.rimelingo.deploy.progress"), object: nil, queue: .main
        ) { note in
            guard note.userInfo?["request"] as? String == request else { return }
            acknowledged.withLock { $0 = true }
            let stage = note.userInfo?["stage"] as? String ?? ""
            let total = note.userInfo?["total"] as? Int ?? 0
            MainActor.assumeIsolated { progress(stage, total) }
        }
        defer { center.removeObserver(progressToken) }
        let logDir = paths.logDir.path
        let stream = AsyncStream<Outcome> { continuation in
            nonisolated(unsafe) let token = center.addObserver(forName: Notification.Name("com.leelib.rimelingo.deploy.result"), object: nil, queue: .main) { note in
                // Only the answer to this request counts.
                guard note.userInfo?["request"] as? String == request else { return }
                let ok = note.userInfo?["ok"] as? Bool ?? false
                let message = note.userInfo?["message"] as? String ?? "应用设置失败"
                continuation.yield(ok ? .success : .failure("\(message)（日志：\(logDir)）"))
                continuation.finish()
            }
            continuation.onTermination = { _ in center.removeObserver(token) }
        }
        center.postNotificationName(Notification.Name("com.leelib.rimelingo.reload"), object: nil,
                                    userInfo: ["request": request, "mode": mode], deliverImmediately: true)
        let asked = Self.inputMethodProcess
        return await withTaskGroup(of: Outcome?.self) { group in
            group.addTask { for await outcome in stream { return outcome }; return nil }
            group.addTask {
                try? await Task.sleep(for: .seconds(180))
                if Task.isCancelled { return nil }
                if UnansweredRequest(acknowledged: acknowledged.withLock { $0 }) == .giveUp {
                    return .failure("输入法 3 分钟内没有回应，这一步可能没有开始；请点「重试」（日志：\(logDir)）")
                }
                await progress(Self.slowStage, 0)
                while !Task.isCancelled {
                    if await Self.inputMethodProcess != asked { return nil }
                    try? await Task.sleep(for: .seconds(2))
                }
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? .failure("输入法中途退出了，这一步没有做完；请点「重试」（日志：\(logDir)）")
        }
    }

    private static var inputMethodProcess: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Locations.inputMethodBundleID).first?.processIdentifier
    }

    /// Runs the bundled `rimelingo` CLI off the main thread.
    func run(_ arguments: [String]) async -> CommandResult {
        guard let cli = Locations.cli else {
            return CommandResult(ok: false, output: "没有找到灵译输入法，请到 rimelingo.top 下载安装包并安装。")
        }
        let userDir = paths.userDataDir.path
        return await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = cli
            process.arguments = arguments + ["--user-dir", userDir]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return CommandResult(ok: process.terminationStatus == 0, output: String(decoding: data, as: UTF8.self))
            } catch {
                return CommandResult(ok: false, output: String(describing: error))
            }
        }.value
    }

    static func summarize(_ output: String) -> String {
        let lines = output.split(separator: "\n").filter { !$0.hasPrefix("I20") && !$0.hasPrefix("W20") && !$0.contains("Logging before") }
        return lines.suffix(4).joined(separator: "\n")
    }
}
