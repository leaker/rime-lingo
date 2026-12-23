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
    /// What the input method does with the selected model. Stopped as well while no input
    /// method runs: the model's process does not outlive it.
    private(set) var service = LocalTranslationStatus.stopped
    /// Why the input method says nothing about it; nil while it answers.
    private(set) var silence: Silence?
    enum Silence { case notRunning, busy }
    @ObservationIgnored private var unanswered: Task<Void, Never>?
    /// The models to use once they are there, in the order they were asked for.
    @ObservationIgnored private var awaited: [String] = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var samples: [String: [(time: ContinuousClock.Instant, bytes: Int64)]] = [:]

    private init() {
        DistributedNotificationCenter.default().addObserver(
            forName: LocalTranslationStatus.changedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let status = LocalTranslationStatus(userInfo: note.userInfo) else { return }
            MainActor.assumeIsolated {
                self?.unanswered?.cancel()
                self?.silence = nil
                self?.service = status
            }
        }
        refresh()
    }

    // MARK: - The model in memory

    func loadService() { ask(.load) }
    func stopService() { ask(.stop) }

    private func ask(_ request: LocalTranslationStatus.Request) {
        unanswered?.cancel()
        unanswered = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            service = .stopped
            silence = SystemProcessControl().isRunning(bundleID: Locations.inputMethodBundleID) ? .busy : .notRunning
        }
        DistributedNotificationCenter.default().postNotificationName(
            LocalTranslationStatus.requestNotification, object: nil, userInfo: request.userInfo, deliverImmediately: true)
    }

    // MARK: - Files

    var isDownloading: Bool { !tasks.isEmpty }

    func state(of model: LocalTranslationModel) -> LocalTranslationModelStore.State { states[model.id] ?? .absent }

    /// The files may have been changed in Finder.
    func refresh() {
        for model in LocalTranslationModel.all { states[model.id] = store.state(of: model) }
        ask(.report)
    }

    /// The user picked something else: no download takes its place any more.
    func choiceWasMade() { awaited = [] }

    /// `ready` runs when the model is complete and verified, unless the user has picked another
    /// one or a model asked for later is there already.
    func download(_ model: LocalTranslationModel, ready: @escaping @MainActor () -> Void) {
        guard tasks[model.id] == nil else { return }
        failures[model.id] = nil
        samples[model.id] = []
        awaited.append(model.id)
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
            if let position = awaited.firstIndex(of: model.id) {
                if state(of: model) == .ready {
                    awaited.removeSubrange(...position)
                    ready()
                } else {
                    awaited.remove(at: position)
                }
            }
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
            failures[model.id] = (error as? LocalTranslationModelStore.DownloadError)?.message ?? "无法删除模型文件"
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
