import AppKit
import Observation
import RimeLingoCore

/// The local translation models as Settings shows them: which are on this Mac, and the
/// downloads going on. Outlives the window: a download of several gigabytes continues
/// while the window is closed, and the app quits after it.
@MainActor
@Observable
final class TranslationModelLibrary {
    struct Download: Equatable {
        var progress: LocalTranslationModelStore.Progress
        /// Bytes per second over the last few seconds; nil until there is something to go by.
        var rate: Double?

        var fraction: Double { Double(progress.completed) / Double(max(progress.total, 1)) }
        var secondsLeft: Double? {
            rate.flatMap { $0 > 0 ? Double(progress.total - progress.completed) / $0 : nil }
        }
    }

    static let shared = TranslationModelLibrary()

    @ObservationIgnored let store = LocalTranslationModelStore()
    private(set) var states: [String: LocalTranslationModelStore.State] = [:]
    private(set) var downloads: [String: Download] = [:]
    private(set) var failures: [String: String] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var samples: [String: [(time: ContinuousClock.Instant, bytes: Int64)]] = [:]

    private init() { refresh() }

    var isDownloading: Bool { !tasks.isEmpty }

    func state(of model: LocalTranslationModel) -> LocalTranslationModelStore.State { states[model.id] ?? .absent }

    /// The files may have been changed in Finder.
    func refresh() {
        for model in LocalTranslationModel.all { states[model.id] = store.state(of: model) }
    }

    /// `ready` runs when the file is complete and verified.
    func download(_ model: LocalTranslationModel, ready: @escaping @MainActor () -> Void) {
        guard tasks[model.id] == nil else { return }
        failures[model.id] = nil
        samples[model.id] = []
        let received = if case let .partial(bytes) = state(of: model) { bytes } else { Int64(0) }
        downloads[model.id] = Download(progress: .init(phase: received > 0 ? .checking : .receiving, completed: 0, total: model.byteCount))
        tasks[model.id] = Task {
            // The Mac stays awake, and the system does not end an app without a window.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .suddenTerminationDisabled, .automaticTerminationDisabled], reason: "Downloading a translation model")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var failure: String?
            do {
                let (updates, update) = AsyncStream.makeStream(of: LocalTranslationModelStore.Progress.self, bufferingPolicy: .bufferingNewest(1))
                let watcher = Task { for await progress in updates { report(progress, for: model) } }
                defer { update.finish(); watcher.cancel() }
                try await store.download(model) { update.yield($0) }
            } catch let error as LocalTranslationModelStore.DownloadError {
                failure = error.message
            } catch {
                // Stopped by the user: what is there stays for the next time.
            }
            tasks[model.id] = nil
            downloads[model.id] = nil
            failures[model.id] = failure
            refresh()
            if state(of: model) == .ready { ready() }
            quitIfWindowIsClosed()
        }
    }

    func stop(_ model: LocalTranslationModel) { tasks[model.id]?.cancel() }

    /// False when the file is still there.
    @discardableResult
    func delete(_ model: LocalTranslationModel) -> Bool {
        failures[model.id] = nil
        defer { refresh() }
        do { try store.delete(model) } catch {
            failures[model.id] = "无法删除模型文件"
            return false
        }
        return true
    }

    private func report(_ progress: LocalTranslationModelStore.Progress, for model: LocalTranslationModel) {
        guard downloads[model.id] != nil else { return }
        var rate: Double?
        if progress.phase == .receiving {
            let now = ContinuousClock.now
            var recent = (samples[model.id] ?? []).filter { now - $0.time < .seconds(8) && $0.bytes <= progress.completed }
            recent.append((now, progress.completed))
            samples[model.id] = recent
            let elapsed = (now - recent[0].time) / .seconds(1)
            if elapsed >= 2 { rate = Double(progress.completed - recent[0].bytes) / elapsed }
        }
        downloads[model.id] = Download(progress: progress, rate: rate)
    }

    private func quitIfWindowIsClosed() {
        guard !isDownloading, !NSApplication.shared.windows.contains(where: { $0.isVisible || $0.isMiniaturized }) else { return }
        NSApplication.shared.terminate(nil)
    }
}
