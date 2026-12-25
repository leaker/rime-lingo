import AppKit
import Carbon
import InputMethodKit
import os
import RimeKit
import RimeLingoAI
import RimeLingoCore
import RimeLingoPanel

/// Process-wide state of the input method: librime lifecycle, the candidate panel,
/// the resolved theme and per-app options.
@MainActor
final class InputEngine {
    static let shared = InputEngine()

    static let reloadNotification = Notification.Name("com.leelib.rimelingo.reload")
    static let resultNotification = Notification.Name("com.leelib.rimelingo.deploy.result")
    static let progressNotification = Notification.Name("com.leelib.rimelingo.deploy.progress")

    let panel = CandidatePanel()
    /// Translation preview: a second panel that never takes focus. Shared by live
    /// translation input and selected-text translation; an open selection preview owns it
    /// (see InputEngine+SelectionTranslation.swift).
    let previewPanel = TranslationPreviewPanel()
    /// Selected-text translation. One capture at a time for the whole input method; the
    /// field it was captured in ends it when it loses the keyboard.
    let selection = SelectionTranslationCoordinator(translate: { request in
        let features = await MainActor.run { InputEngine.shared.features }
        return await LiveTranslator.translate(request, features: features)
    })
    /// Where the selection preview is anchored: the captured range, in screen coordinates.
    var selectionAnchor = NSRect.zero
    /// Opt-in local word statistics (高频词); off unless enabled in Settings.
    let usage = UsageRecorder()
    /// rimelingo/features.json, reloaded when Settings posts `RimeLingoFeatures.changedNotification`.
    private(set) var features = RimeLingoFeatures()
    /// The translation shortcuts in effect, resolved once per features reload instead of
    /// on every key press.
    private(set) var shortcutBindings = ShortcutBindings(features: RimeLingoFeatures())
    /// Live translation is on with this target. Process-wide and memory only: every
    /// field that gets the keyboard starts its own session for it, and a restart of the
    /// input method turns it off, except the one that finishes an update (`LiveResume`).
    var liveTarget: TranslationTarget? {
        didSet { if liveTarget == nil, oldValue != nil { translationEnded() } }
    }
    private var translationModelUpdate: Task<Void, Never>?
    /// What the local translation model is doing.
    private(set) var translationModelStatus = LocalTranslationStatus.stopped
    /// The notice of a mode change on screen now (see "Translation hint").
    private(set) var translationHint: TranslationHint?
    private var translationHintTask: Task<Void, Never>?
    /// Chinese/English punctuation shared by all apps, following ⌃⇧3 wherever it is
    /// pressed. Nil until the first session: it then starts from librime's remembered
    /// state when `switcher/save_options` lists ascii_punct, else from the setting.
    var asciiPunct: Bool?
    let logger = Logger(subsystem: "com.leelib.rimelingo", category: "engine")
    private(set) var paths: RimeLingoPaths
    private(set) var frontend: ConfigValue = .map([])
    /// librime's hotkeys for the scheme menu, as deployed (`switcher/hotkeys`).
    private(set) var schemeMenuHotkeys: [String] = []
    private(set) var isDark = false
    /// Incremented on every (re)initialization so controllers can drop stale sessions.
    private(set) var generation = 0
    weak var activeController: RimeLingoInputController? {
        didSet { if activeController !== oldValue { WithheldKeyWatch.shared.refresh() } }
    }
    /// The active controller unless its context is secure: work the engine starts on its
    /// own (settings reload, theme, schema) must not reach a secure client's session.
    private var eligibleController: RimeLingoInputController? {
        guard let controller = activeController, !controller.blockedBySecureContext() else { return nil }
        return controller
    }
    /// When the user last pressed a key. Option-change bubbles are shown only for
    /// changes the user just caused, never for ones RimeLingo makes itself (app options).
    var lastUserKeyAt = Date.distantPast
    /// The session key (submit shortcut or Esc) a translation session consumed last, so
    /// that its auto-repeats do not reach the app once the session has let go of the key.
    var sessionKeyRepeat = ConsumedKeyRepeat()
    /// When a key last passed through in a secure context. A time and nothing else; it
    /// only keeps a background redeploy from running while a password is being typed.
    private(set) var lastSecureKeyAt = Date.distantPast
    /// A pause is in progress and its start has been logged.
    private var securePaused = false
    /// Chinese/English state sharing (global / per app / per window), for the life of
    /// the process. The scope comes from `ascii_state/scope` in rimelingo.yaml.
    var asciiState = AsciiStatePolicy()
    /// Leaving a field mid-composition puts the typed keys there (`ascii_state/commit_on_leave:
    /// input_code`, like the system input methods) instead of the highlighted candidate.
    var commitCodeOnLeave = true
    /// `ascii_state/reset_on_return`: coming back from another input source starts in Chinese.
    var resetOnReturn = false
    /// `ascii_state/retype_after_tap`: a Shift tap that slipped past the first letter typed
    /// after it still switches, and the letter is typed in the new mode (`ShiftTapSlip`).
    var retypeAfterShiftTap = true
    /// `style/rimelingo/arrow_keys_follow_layout`: horizontal lists move with ← → and page with ↑ ↓.
    var arrowKeysFollowLayout = true
    /// Set when the system switched to an input source other than RimeLingo; the next
    /// activation consumes it.
    private var leftForOtherSource = false
    private var observingInputSources = false

    private var statusHideTask: Task<Void, Never>?
    /// See `showNotice`.
    private var pendingNotice: String?
    /// Held from the start of a deploy until librime reports its outcome.
    private var deployLock: WorkspaceLock?
    /// Requests answered when the running deploy finishes.
    private var pendingRequests: [String?] = []
    /// Set while a deploy prepared by `runDeploy` is running (see `finishDeploy`).
    private var awaitingDeployAck = false
    /// Set while a user dictionary sync (not a deploy) holds the workspace.
    private var syncInProgress = false
    /// Requests that arrived while a deploy was running; run together afterwards.
    private var queuedRequests: [QueuedDeploy] = []
    /// An import travels with its own deploy: its snapshots are merged, and its request
    /// answered, only after that deploy (never after an unrelated one queued before it).
    private struct QueuedDeploy {
        var request: String?
        var incremental: Bool
        var importedSnapshots: [String]?
    }
    private struct ImportJob {
        var requests: [String?] = []
        var snapshots: [String] = []
    }
    /// The import riding on the running deploy, if any.
    private var runningImport: ImportJob?
    private var lockRetryTask: Task<Void, Never>?
    private var frontendDeployed = true

    private init() {
        var paths = RimeLingoPaths.standard
        paths.sharedDataDir = Bundle.main.sharedSupportURL
        self.paths = paths
    }

    var traits: RimeTraits {
        let shared = paths.sharedDataDir ?? Bundle.main.bundleURL
        return RimeTraits(
            sharedDataDir: shared,
            userDataDir: paths.userDataDir,
            logDir: paths.logDir,
            prebuiltDataDir: shared.appendingPathComponent("build"),
            distributionVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        )
    }

    // MARK: - Lifecycle

    func start() {
        setUpSelectionTranslation()
        observeTranslationModel()
        let fm = FileManager.default
        try? fm.createDirectory(at: paths.userDataDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: paths.logDir, withIntermediateDirectories: true)

        let engine = RimeEngine.shared
        engine.notificationHandler = { [weak self] in self?.handle($0) }
        observeInputSourceChanges()
        // Never block startup on the lock: if a CLI deploy is running, just load what
        // is already built and skip our own maintenance pass.
        deployLock = WorkspaceLock.acquire(paths)
        if deployLock != nil { importExistingRimeConfigOnFirstRun() }
        // nil when nothing was prepared (lock held elsewhere, or a broken layer).
        var dirty: [String]?
        if deployLock != nil {
            do {
                dirty = try ConfigLayers(paths: paths).prepareForDeploy(extraTargets: shippedTargets())
            } catch {
                logger.error("config layers invalid, keeping previous build: \(String(describing: error), privacy: .public)")
            }
        }
        engine.initialize(traits)
        generation += 1
        // The frontend config is not part of librime's workspace update; build it here.
        guard deployLock != nil else {
            followPrimarySchema()
            reloadSchemeMenuHotkeys()
            reloadFrontend()
            observeReloadRequests()
            ScreenLock.observe()
            startUsageStats()
            return scheduleVocabularyUpdates()
        }
        frontendDeployed = engine.deployConfigFile("rimelingo.yaml")
        reloadFrontend()
        // Deploys only what changed since the last run (first run builds everything).
        // Pending targets had their build output removed, so check fully: librime's
        // timestamp check alone would skip a target whose sources did not change.
        awaitingDeployAck = dirty != nil
        if !engine.startMaintenance(fullCheck: dirty?.isEmpty == false) {
            if dirty?.isEmpty == true { ConfigLayers(paths: paths).markDeployed() }
            awaitingDeployAck = false
            deployLock = nil
            finishImport(deployed: true)
        }
        observeReloadRequests()
        ScreenLock.observe()
        scheduleVocabularyUpdates()
        startUsageStats()
    }

    // MARK: - Usage statistics

    private var usageTimer: Timer?

    private func startUsageStats() {
        guard usageTimer == nil else { return }
        reloadFeatures(isStartup: true)
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: RimeLingoFeatures.changedNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { InputEngine.shared.reloadFeatures() }
        }
        center.addObserver(forName: UsageStatsStore.clearedNotification, object: nil, queue: .main) { _ in
            // `clear()` returns its write task; discard it so the closure stays Void
            // (Xcode 26 rejects the inferred Task return type).
            MainActor.assumeIsolated { _ = InputEngine.shared.usage.clear() }
        }
        // Buffered counts are written every 5 minutes and when the user leaves a text field.
        let timer = Timer(timeInterval: 300, repeats: true) { _ in
            MainActor.assumeIsolated {
                _ = InputEngine.shared.usage.flush()
                InputEngine.shared.removeExpiredFiles()
            }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        usageTimer = timer
        removeExpiredFiles()
    }

    private func removeExpiredFiles() {
        let logDir = paths.logDir
        usage.pruneIfNewDay { EngineLogFiles(directory: logDir).prune() }
    }

    private func reloadFeatures(isStartup: Bool = false) {
        let wasTraditional = features.traditional, wasAsciiPunct = features.asciiPunct
        let previous = features
        features = RimeLingoFeatures.load(paths)
        DebugLog.isEnabled = features.debugLog
        if isStartup { CredentialStore(account: "openai-compatible").bind(toAddress: features.aiBaseURL) }
        shortcutBindings = ShortcutBindings(features: features)
        // Checked right below like the mode of a running process: the language may be gone.
        if isStartup { liveTarget = LiveResume.take() }
        WithheldKeyWatch.shared.refresh()
        if features.traditional != wasTraditional { eligibleController?.applyScriptOption() }
        if features.asciiPunct != wasAsciiPunct, asciiPunct != nil {
            asciiPunct = features.asciiPunct
            eligibleController?.applyPunctOption()
        }
        usage.isEnabled = features.usageStats
        if !features.aiPolish { activeController?.cancelPolish() }
        if !features.liveTranslation { selection.end() }
        // Switched off, or the mode's language left the list or lost its shortcut (with
        // an empty draft no key could turn the mode off then): the source goes into the
        // app, the session ends and the mode is off. No hint: the user is in Settings.
        let sustained = liveTarget.map { features.liveTranslation && shortcutBindings.sustainsLive($0) } ?? false
        if !sustained {
            activeController?.exitLive(client: nil, announce: false)
            liveTarget = nil
        }
        switch TranslationModelUpkeep.decide(
            previous: isStartup ? nil : previous, current: features,
            isRunning: translationModelStatus.phase != .stopped, isTranslating: isTranslating) {
        case .load: prepareTranslationModel()
        case .stop: stopTranslationModel()
        // A model that was given up leaves the memory all the same.
        case .leave: prepareTranslationModel(loads: false)
        }
    }

    // MARK: - Translation model

    /// Ends the process of a model that is not selected any more, loads the selected one and
    /// has it make a first translation into the language it is about to be used for. One after
    /// the other: a late call for the previous model would end the new one.
    func prepareTranslationModel(loads: Bool = true) {
        let target = loads ? liveTarget ?? shortcutBindings.languages.first ?? .english : nil
        translationModelUpdate = Task { [features, previous = translationModelUpdate] in
            await previous?.value
            await LiveTranslator.prepare(features: features, target: target)
        }
    }

    /// The live mode is on, or a translation is on screen or on its way.
    private var isTranslating: Bool {
        liveTarget != nil || selection.isActive || activeController?.polish?.usesTranslationModel == true
    }

    /// The live mode was turned off, or a preview or an action with a translation closed. The
    /// model is ended unless the user wants it kept. Decided after the current event: one
    /// translation may have made way for the next.
    func translationEnded() {
        Task {
            guard !isTranslating, TranslationModelUpkeep.stopsAfterTranslating(features) else { return }
            stopTranslationModel()
        }
    }

    private func stopTranslationModel() {
        translationModelUpdate = Task { [previous = translationModelUpdate] in
            await previous?.value
            await LocalTranslationHelper.shared.stop()
        }
    }

    /// Settings shows what the model is doing and can ask for it to be loaded or stopped.
    private func observeTranslationModel() {
        Task {
            for await status in LocalTranslationHelper.shared.statusChanges {
                DebugLog.write("translation model \(status.phase.rawValue)")
                translationModelStatus = status
                postTranslationModelStatus()
                // Loaded: the hint names the keys now, for its full time.
                if let translationHint, liveTarget != nil { showTranslationHint(translationHint) }
                if let snapshot = selection.session?.snapshot { renderSelectionPreview(snapshot) }
                activeController?.translationModelStatusChanged()
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: LocalTranslationStatus.requestNotification, object: nil, queue: .main
        ) { note in
            let request = LocalTranslationStatus.Request(userInfo: note.userInfo)
            MainActor.assumeIsolated {
                let engine = InputEngine.shared
                switch request {
                case .load: engine.prepareTranslationModel()
                case .stop: engine.stopTranslationModel()
                case .report, nil: break
                }
                engine.postTranslationModelStatus()
            }
        }
        // A Settings window that was open while the input method restarted.
        postTranslationModelStatus()
    }

    private func postTranslationModelStatus() {
        DistributedNotificationCenter.default().postNotificationName(
            LocalTranslationStatus.changedNotification, object: nil, userInfo: translationModelStatus.userInfo, deliverImmediately: true)
    }

    /// What a preview says while it waits: loading takes several seconds, so it is named.
    func waitingMessage(_ message: String, for snapshot: LiveTranslationSnapshot) -> String {
        waitsForTranslationModel(snapshot) ? TranslationModelNotice.loading : message
    }

    /// What a preview says below that: how to be spared the wait. Nil when it does not wait
    /// for the model, or nothing can be changed about it.
    func loadingTip(for snapshot: LiveTranslationSnapshot) -> String? {
        waitsForTranslationModel(snapshot) ? TranslationModelNotice.tip(for: features) : nil
    }

    private func waitsForTranslationModel(_ snapshot: LiveTranslationSnapshot) -> Bool {
        snapshot.status == .updating && translationModelStatus.phase == .loading
    }

    /// The mode was turned on, and nothing can be translated before the model is loaded.
    private var isHintForLoading: Bool { liveTarget != nil && translationModelStatus.phase == .loading }

    /// The hint as it is shown right now.
    var visibleTranslationHint: TranslationHint? {
        isHintForLoading ? translationHint?.whileLoading(tip: TranslationModelNotice.tip(for: features)) : translationHint
    }

    // MARK: - Subscribed vocabularies

    private var vocabularyTimer: Timer?
    private var vocabularyChecking = false
    /// Set when new vocabulary is ready but the user has not been idle yet.
    private var vocabularyRedeployPending = false
    private var vocabularyWaiting = false

    /// Hourly check (plus one shortly after launch); each feed is fetched at most every
    /// 12 h, the app's release manifest at most daily. Only those public URLs go over
    /// the network — never anything typed.
    private func scheduleVocabularyUpdates() {
        guard vocabularyTimer == nil else { return }
        UpdateService.shared.start()
        let timer = Timer(timeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated {
                InputEngine.shared.checkVocabularies()
                InputEngine.shared.checkForAppUpdate()
            }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        vocabularyTimer = timer
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(90))
            InputEngine.shared.checkVocabularies()
            InputEngine.shared.checkForAppUpdate()
        }
    }

    /// What an update install would interrupt right now (see `UpdateIdleSnapshot`).
    func updateIdleSnapshot() -> UpdateIdleSnapshot {
        let controller = activeController
        // A secure field, the lock screen or an authentication dialog (`bubbleAllowed`):
        // nothing is installed. Secure Event Input that another application merely left
        // on does not hold an install back for days.
        let secure = SecureInput.appliesToFrontmostApplication || controller?.secureContext().isSecure == true
            || !bubbleAllowed
        return UpdateIdleSnapshot(
            secondsSinceLastKey: Date().timeIntervalSince(max(lastUserKeyAt, lastSecureKeyAt)),
            isComposing: controller?.isComposing ?? false,
            hasPendingInput: controller?.hasPendingInput ?? false,
            hasDraft: controller.map { !$0.draft.isEmpty } ?? false,
            // Live translation left on with nothing typed has nothing to interrupt.
            liveSessionActive: controller?.live?.session?.snapshot.showsPanel == true,
            selectionPreviewActive: selection.isActive,
            aiActionActive: controller?.polish != nil,
            quickMenuOpen: controller?.quickMenu != nil || controller?.menuHold.isArmed == true,
            secureContext: secure,
            deployInProgress: deployLock != nil || syncInProgress || vocabularyChecking)
    }

    func checkVocabularies() {
        if vocabularyRedeployPending { redeployWhenIdle() }
        let manager = SubscriptionManager(paths: paths)
        guard !vocabularyChecking, !manager.subscriptions().isEmpty else { return }
        vocabularyChecking = true
        Task.detached(priority: .utility) {
            let changed = await manager.updateDue()
            // Build the tables here, off the main thread; the deploy then finds them current.
            if changed { _ = try? manager.ensureTables() }
            await MainActor.run {
                let engine = InputEngine.shared
                engine.vocabularyChecking = false
                if changed {
                    engine.vocabularyRedeployPending = true
                    engine.redeployWhenIdle()
                }
            }
        }
    }

    /// Redeploys once the user has stopped typing for a while, so a background update
    /// never interrupts a composition.
    private func redeployWhenIdle(attempt: Int = 0) {
        guard vocabularyRedeployPending else { return }
        let idle = Date().timeIntervalSince(lastUserKeyAt) > 30
            && Date().timeIntervalSince(lastSecureKeyAt) > 30
            && activeController?.isComposing != true && activeController?.polish == nil
        if idle, deployLock == nil {
            logger.info("vocabulary changed, redeploying")
            vocabularyRedeployPending = false
            vocabularyWaiting = false
            return redeploy(incremental: true)
        }
        // One waiting chain at a time; after an hour the hourly check picks it up again.
        guard attempt == 0 ? !vocabularyWaiting : true, attempt < 120 else { vocabularyWaiting = false; return }
        vocabularyWaiting = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            InputEngine.shared.redeployWhenIdle(attempt: attempt + 1)
        }
    }

    var firstRunMarker: URL { paths.rimelingoDir.appendingPathComponent(".initialized") }

    /// First launch on a Mac that already uses RIME (Squirrel): import its configuration
    /// read-only so RimeLingo types like the user's existing setup out of the box. Learned
    /// word frequencies are merged by a sync right after the first deploy.
    private func importExistingRimeConfigOnFirstRun() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: firstRunMarker.path) else { return }
        defer {
            try? fm.createDirectory(at: paths.rimelingoDir, withIntermediateDirectories: true)
            fm.createFile(atPath: firstRunMarker.path, contents: Data(ISO8601DateFormatter().string(from: Date()).utf8))
        }
        let source = RimeLingoPaths.squirrelUserDir
        // Only when the RimeLingo workspace is still empty and a RIME setup exists.
        let existing = (try? fm.contentsOfDirectory(atPath: paths.userDataDir.path)) ?? []
        guard fm.fileExists(atPath: source.appendingPathComponent("default.yaml").path)
                || fm.fileExists(atPath: source.appendingPathComponent("default.custom.yaml").path),
              existing.allSatisfy({ ["rimelingo", "build", "installation.yaml", "user.yaml", ".DS_Store"].contains($0) })
        else { return }
        do {
            let importer = SquirrelImporter(paths: paths, source: source)
            let report = try importer.execute(importer.plan())
            // Rides the startup deploy that follows (see `start`).
            if !report.snapshots.isEmpty { runningImport = ImportJob(snapshots: report.snapshots) }
            logger.info("imported existing RIME config: \(report.copied.count, privacy: .public) entries")
        } catch {
            logger.error("first-run import failed: \(String(describing: error), privacy: .public)")
            SquirrelImporter.Report.recordFailure(userText(error), paths: paths)
        }
    }

    /// Watches the selected input source (registered once for the life of the process)
    /// so an activation can tell "switched back from another input method" apart from
    /// "switched apps" — IMK reports both as activateServer.
    private func observeInputSourceChanges() {
        guard !observingInputSources else { return }
        observingInputSources = true
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
                let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
                    .map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String }
                if let id, !InputSourceReturn.isRimeLingo(id) { InputEngine.shared.leftForOtherSource = true }
            }
        }
    }

    /// True once after the user came back from another input source with the reset
    /// setting on. Always clears the mark.
    func consumeReturnReset() -> Bool {
        defer { leftForOtherSource = false }
        return resetOnReturn && leftForOtherSource
    }

    private func observeReloadRequests() {
        DistributedNotificationCenter.default().addObserver(
            forName: Self.reloadNotification, object: nil, queue: .main
        ) { note in
            let request = note.userInfo?["request"] as? String
            let mode = note.userInfo?["mode"] as? String
            MainActor.assumeIsolated {
                // Settings waits as long as the work takes once it knows the request arrived.
                if request != nil { InputEngine.shared.postProgress(request: request, stage: "received", total: 0) }
                // Sync runs here because this process holds the user dictionaries open;
                // a second process cannot export them (LevelDB lock).
                if mode == "sync" { return InputEngine.shared.syncUserData(request: request) }
                if mode == "import" { return InputEngine.shared.deployImported(request: request) }
                InputEngine.shared.redeploy(request: request, incremental: mode == "auto")
            }
        }
    }

    /// Settings imported a RIME directory with the CLI (`--no-deploy`). The snapshots are
    /// merged here after the deploy, because this process holds the user dictionaries open.
    func deployImported(request: String?) {
        let snapshots = SquirrelImporter.Report.load(paths)?.snapshots ?? []
        queuedRequests.append(QueuedDeploy(request: request, incremental: false, importedSnapshots: snapshots))
        drainDeployQueue()
    }

    /// Equivalent of Squirrel's 重新部署: rebuild everything and restart sessions.
    /// Text being composed is committed first so nothing the user typed is lost.
    ///
    /// `incremental` (automatic deploys after a settings change): appearance-only changes
    /// just reload the frontend config without touching sessions.
    func redeploy(request: String? = nil, incremental: Bool = false) {
        logger.info("redeploy requested")
        // Never reject: rapid settings changes queue up and run as one deploy after
        // the current one (each request still gets its own answer).
        queuedRequests.append(QueuedDeploy(request: request, incremental: incremental))
        drainDeployQueue()
    }

    private func drainDeployQueue(attempt: Int = 0) {
        guard deployLock == nil, !queuedRequests.isEmpty else { return }
        guard let lock = WorkspaceLock.acquire(paths) else {
            // Held by another process (CLI dry run / sync): retry for up to ~15 s.
            guard attempt < 50 else {
                let batch = queuedRequests
                queuedRequests.removeAll()
                for item in batch where item.importedSnapshots == nil { postResult(ok: false, request: item.request, message: "工作区被其他进程占用") }
                if let job = Self.importJob(batch) { failImport(job, message: "工作区被其他进程占用，词频快照未合并") }
                return
            }
            lockRetryTask?.cancel()
            lockRetryTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                InputEngine.shared.drainDeployQueue(attempt: attempt + 1)
            }
            return
        }
        let batch = queuedRequests
        queuedRequests.removeAll()
        let job = Self.importJob(batch)
        runningImport = job
        runDeploy(requests: batch.filter { $0.importedSnapshots == nil }.map(\.request),
                  incremental: job == nil && batch.allSatisfy(\.incremental), lock: lock)
    }

    private static func importJob(_ batch: [QueuedDeploy]) -> ImportJob? {
        let imports = batch.filter { $0.importedSnapshots != nil }
        guard !imports.isEmpty else { return nil }
        // Repeated imports copy into the same sync folders: merge each snapshot once.
        var snapshots: [String] = []
        for name in imports.flatMap({ $0.importedSnapshots ?? [] }) where !snapshots.contains(name) { snapshots.append(name) }
        return ImportJob(requests: imports.map(\.request), snapshots: snapshots)
    }

    private func failImport(_ job: ImportJob, message: String) {
        if !job.snapshots.isEmpty {
            SquirrelImporter.Report.appendWarning(SquirrelImporter.Report.mergeFailed(job.snapshots.count), paths: paths)
        }
        for request in job.requests { postResult(ok: false, request: request, message: message) }
    }

    /// Called once the running deploy has released the workspace, before anything queued
    /// starts: the merge must follow this deploy, not lose the lock to the next one.
    private func finishImport(deployed: Bool) {
        guard let job = runningImport else { return }
        runningImport = nil
        guard deployed else { return failImport(job, message: "应用设置失败，词频快照未合并，详见日志") }
        guard !job.snapshots.isEmpty else {
            for request in job.requests { postResult(ok: true, request: request, message: nil) }
            return
        }
        // Learned frequencies do not depend on the appearance config: merge either way.
        let frontendFailed = !frontendDeployed
        syncUserData(requests: frontendFailed ? [] : job.requests, importedSnapshots: job.snapshots)
        if frontendFailed {
            for request in job.requests { postResult(ok: false, request: request, message: "配置已导入，但外观配置编译失败，详见日志") }
        }
    }

    private func runDeploy(requests: [String?], incremental: Bool, lock: WorkspaceLock) {
        func answer(ok: Bool, message: String?) {
            for request in requests { postResult(ok: ok, request: request, message: message) }
        }
        func progress(_ stage: String, _ total: Int) {
            for request in requests { postProgress(request: request, stage: stage, total: total) }
        }
        let layers = ConfigLayers(paths: paths)
        let dirty: [String]
        do {
            dirty = try layers.prepareForDeploy(extraTargets: shippedTargets())
        } catch {
            // Broken layer: keep the running engine and previous build untouched.
            answer(ok: false, message: String(describing: error))
            if let job = runningImport {
                runningImport = nil
                failImport(job, message: String(describing: error))
            }
            return drainDeployQueue()
        }
        if incremental, dirty.allSatisfy({ $0 == "rimelingo" }) {
            // Appearance / app options only: no librime maintenance, sessions untouched.
            progress("frontend", 0)
            let ok = dirty.isEmpty || RimeEngine.shared.deployConfigFile("rimelingo.yaml")
            if ok { frontendDeployed = true; layers.markDeployed() }
            reloadFrontend()
            withExtendedLifetime(lock) {}
            answer(ok: ok, message: ok ? nil : "外观配置编译失败，详见日志")
            return drainDeployQueue()
        }
        progress("schemas", dirty.filter { $0 != "rimelingo" }.count)
        deployLock = lock
        awaitingDeployAck = true
        pendingRequests = requests
        activeController?.cancelPolish()
        activeController?.closeMenu() // or it stays open, invisible, and takes the next keys
        activeController?.flushBeforeEngineRestart()
        panel.hide()
        selection.end()
        cancelTranslationHint()
        previewPanel.hide()
        let engine = RimeEngine.shared
        engine.cleanupAllSessions()
        engine.initialize(traits)
        generation += 1
        frontendDeployed = engine.deployConfigFile("rimelingo.yaml")
        reloadFrontend()
        // Always a full check: a non-full pass misses targets whose build output was
        // removed by prepareForDeploy (and takes about as long, ~0.3 s).
        if !engine.startMaintenance(fullCheck: true) {
            // Nothing to rebuild; report the frontend result once this call stack (which
            // still holds `lock`) has unwound, so an import's merge can take the workspace.
            Task { @MainActor in InputEngine.shared.finishDeploy(ok: InputEngine.shared.frontendDeployed, schemasDeployed: true) }
        }
    }

    /// `request` (from Settings) gets its own answer through `finishDeploy`, which
    /// librime's deploy success/failure notification triggers when the sync ends.
    func syncUserData(request: String? = nil) {
        if let missing = SettingsStore(paths: paths).missingSyncDir {
            showStatus("找不到同步文件夹，词频没有同步")
            postResult(ok: false, request: request, message: SettingsStore.missingSyncDirMessage(missing))
            return
        }
        syncUserData(requests: request.map { [$0] } ?? [], importedSnapshots: [])
    }

    private func syncUserData(requests: [String?], importedSnapshots: [String]) {
        guard deployLock == nil, let lock = WorkspaceLock.acquire(paths) else {
            showStatus("上一步还没完成，请稍后再试")
            if !importedSnapshots.isEmpty {
                SquirrelImporter.Report.appendWarning(SquirrelImporter.Report.mergeFailed(importedSnapshots.count), paths: paths)
            }
            let message = importedSnapshots.isEmpty ? "上一步还没完成，请稍后再同步" : "上一步还没完成，词频快照未合并，可稍后重新导入"
            for request in requests { postResult(ok: false, request: request, message: message) }
            return
        }
        deployLock = lock
        syncInProgress = true
        pendingRequests.append(contentsOf: requests)
        activeController?.flushBeforeEngineRestart()
        RimeEngine.shared.cleanupAllSessions()
        generation += 1
        if !importedSnapshots.isEmpty {
            // The deploy that preceded this may still be winding down its maintenance thread.
            RimeEngine.shared.joinMaintenance()
            let restorable = importedSnapshots.prefix(256)
            let failed = restorable.filter {
                !RimeEngine.shared.restoreUserDictionary(from: paths.userDataDir.appendingPathComponent("sync/\($0)"))
            }.count + importedSnapshots.count - restorable.count
            if failed > 0 { SquirrelImporter.Report.appendWarning(SquirrelImporter.Report.mergeFailed(failed), paths: paths) }
        }
        if !RimeEngine.shared.syncUserData() {
            if !importedSnapshots.isEmpty {
                SquirrelImporter.Report.appendWarning(SquirrelImporter.Report.mergeFailed(importedSnapshots.count), paths: paths)
            }
            deployLock = nil
            syncInProgress = false
            for request in pendingRequests { postResult(ok: false, request: request, message: "同步未能开始，详见日志") }
            pendingRequests = []
        }
    }

    /// The primary schema is the first of the schema list (输入方案 › 已启用). librime
    /// starts new sessions with the schema used last instead, so when the user changes
    /// the primary in Settings, switch to it and make it the remembered one. Later
    /// switches in the scheme menu are the user's and stay remembered as usual.
    func followPrimarySchema() {
        guard let primary = RimeEngine.shared.schemaList().first?.id else { return }
        let key = "appliedPrimarySchema"
        guard UserDefaults.standard.string(forKey: key) != primary else { return }
        UserDefaults.standard.set(primary, forKey: key)
        RimeEngine.shared.rememberSelectedSchema(primary)
        if let session = eligibleController?.session, session.currentSchema != primary { _ = session.selectSchema(primary) }
        logger.info("primary schema is now \(primary, privacy: .public)")
    }

    /// `schemasDeployed`: librime built the schemas, even if the frontend config failed
    /// (`ok` is false then); an import still merges its snapshots in that case.
    private func finishDeploy(ok: Bool, schemasDeployed: Bool? = nil) {
        // Only a deploy that went through prepareForDeploy is acknowledged; a user
        // dictionary sync also ends here and must not clear pending targets.
        if ok, awaitingDeployAck { ConfigLayers(paths: paths).markDeployed() }
        awaitingDeployAck = false
        if ok { followPrimarySchema() }
        reloadSchemeMenuHotkeys()
        let failure = syncInProgress ? "同步失败，详见日志" : "应用设置失败，详见日志"
        syncInProgress = false
        deployLock = nil
        for request in pendingRequests { postResult(ok: ok, request: request, message: ok ? nil : failure) }
        pendingRequests = []
        finishImport(deployed: schemasDeployed ?? ok)
        drainDeployQueue()
    }

    private func reloadSchemeMenuHotkeys() {
        guard let config = try? RimeEngine.shared.openConfig("default") else { return }
        schemeMenuHotkeys = config.stringList("switcher/hotkeys")
        WithheldKeyWatch.shared.refresh()
    }

    private func shippedTargets() -> [ConfigTarget] {
        var targets: [ConfigTarget] = [.default, .frontend]
        if let defaults = paths.sharedDataDir?.appendingPathComponent("rimelingo/defaults"),
           let names = try? FileManager.default.contentsOfDirectory(atPath: defaults.path) {
            for name in names where name.hasSuffix(".yaml") {
                let base = String(name.dropLast(5))
                if base != "default", base != "rimelingo" { targets.append(.schema(base)) }
            }
        }
        return targets
    }

    // MARK: - Notifications from librime

    private func handle(_ notification: RimeNotification) {
        switch notification {
        case .deployStarted:
            showStatus(syncInProgress ? "同步中…" : "正在应用设置…")
        case .deploySucceeded:
            reloadFrontend()
            if syncInProgress {
                // A sync does not rebuild the frontend; its own result is what counts.
                showStatus("同步完成")
                finishDeploy(ok: true)
            } else {
                showStatus(frontendDeployed ? "设置已生效" : Self.applyFailedStatus)
                finishDeploy(ok: frontendDeployed, schemasDeployed: true)
            }
        case .deployFailed:
            showStatus(syncInProgress ? "同步失败" : Self.applyFailedStatus)
            finishDeploy(ok: false)
        case let .optionChanged(name, enabled):
            guard Date().timeIntervalSince(lastUserKeyAt) < 0.6,
                  ["ascii_mode", "full_shape", "traditionalization", "ascii_punct", "emoji"].contains(name),
                  let controller = eligibleController, let session = controller.session else { return }
            let label = session.stateLabel(option: name, state: enabled, abbreviated: false)
            if !label.isEmpty, !controller.isComposing { showStatus(label) }
        case let .schemaChanged(_, name):
            if !name.isEmpty { showStatus(name) }
        default:
            break
        }
    }

    /// Result notifications echo the request id so the settings app can match them.
    /// Distributed notifications cannot authenticate the sender; they only trigger work
    /// the user could trigger anyway (a redeploy) and carry no data back into RimeLingo.
    private func postProgress(request: String?, stage: String, total: Int) {
        var info: [String: Any] = ["stage": stage, "total": total]
        if let request { info["request"] = request }
        DistributedNotificationCenter.default().postNotificationName(
            Self.progressNotification, object: nil, userInfo: info, deliverImmediately: true
        )
    }

    private func postResult(ok: Bool, request: String?, message: String?) {
        var info: [String: Any] = ["ok": ok, "log": paths.logDir.path]
        if let request { info["request"] = request }
        if let message { info["message"] = message }
        DistributedNotificationCenter.default().postNotificationName(
            Self.resultNotification, object: nil, userInfo: info, deliverImmediately: true
        )
    }

    // MARK: - Theme & app options

    func reloadFrontend() {
        guard let loaded = try? ConfigValue.load(contentsOf: paths.builtConfig("rimelingo")) else {
            logger.error("frontend config unavailable or invalid; keeping previous configuration")
            return
        }
        frontend = loaded
        asciiState.scope = frontend.value(at: "ascii_state/scope")?.stringValue.flatMap(AsciiStateScope.init(rawValue:)) ?? .global
        commitCodeOnLeave = frontend.value(at: "ascii_state/commit_on_leave")?.stringValue != "candidate"
        resetOnReturn = frontend.value(at: "ascii_state/reset_on_return")?.boolValue ?? false
        retypeAfterShiftTap = frontend.value(at: "ascii_state/retype_after_tap")?.boolValue ?? true
        SecureInput.pausesChinese = frontend.value(at: "secure_input/pause_chinese")?.boolValue ?? false
        arrowKeysFollowLayout = frontend.value(at: "style/rimelingo/arrow_keys_follow_layout")?.boolValue ?? true
        refreshTheme(force: true)
    }

    func refreshTheme(force: Bool = false) {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        guard force || dark != isDark else { return }
        isDark = dark
        panel.theme = PanelTheme(frontend: frontend, dark: dark)
        previewPanel.theme = panel.theme
        eligibleController?.applyArrowKeyLayout()
    }

    struct AppOptions {
        /// Configured initial state: true = English, false = Chinese, nil = shared state.
        var asciiMode: Bool?
        /// Punctuation pinned for this app: true = English, nil = the shared state.
        var asciiPunct: Bool?
        var inline: Bool?
        var vimMode = false
    }

    func appOptions(for bundleID: String?) -> AppOptions {
        guard let bundleID, let options = frontend["app_options"]?[bundleID] else { return AppOptions() }
        var result = AppOptions()
        result.asciiMode = options["ascii_mode"]?.boolValue
        result.asciiPunct = options["ascii_punct"]?.boolValue
        if options["no_inline"]?.boolValue == true { result.inline = false }
        if options["inline"]?.boolValue == true { result.inline = true }
        result.vimMode = options["vim_mode"]?.boolValue ?? false
        return result
    }

    // MARK: - Status bubble

    /// Without a duration the bubble stays long enough to be read.
    func showStatus(_ text: String, for duration: Duration? = nil, at anchor: NSRect? = nil) {
        let duration = duration ?? ReadingTime.of(text)
        // No bubble in a secure context, and no cursor lookup in its client. With no
        // active field the frontmost application is what Secure Event Input is judged by.
        // Whatever the panel still shows there (a busy action, an earlier status) goes.
        let secure = activeController?.blockedBySecureContext() ?? SecureInput.appliesToFrontmostApplication
        guard !secure, bubbleAllowed else {
            statusHideTask?.cancel()
            panel.hide()
            return
        }
        statusHideTask?.cancel()
        panel.show(PanelState(status: text), at: anchor ?? activeController?.cursorRect() ?? .zero)
        statusHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            if let controller = self.activeController { controller.restorePanelAfterStatus() } else { self.panel.hide() }
        }
    }

    func cancelStatus() { statusHideTask?.cancel() }

    /// A notice about an update that the system would not put on screen as a notification
    /// (notifications are off, or still delivered quietly): the panel says it for a few
    /// seconds, at once in the field being typed in, otherwise at the next activation.
    /// Only the latest one waits.
    func showNotice(_ text: String) {
        pendingNotice = text
        showPendingNotice()
    }

    var hasPendingNotice: Bool { pendingNotice != nil }

    /// Also called after an activation, once the client can be asked where its caret is.
    func showPendingNotice() {
        guard let text = pendingNotice, let controller = activeController,
              !controller.blockedBySecureContext(), bubbleAllowed else { return }
        pendingNotice = nil
        let caret = controller.cursorRect()
        // A field that cannot place its caret: next to the pointer, not a corner of the screen.
        let anchor = caret != .zero ? caret : NSRect(origin: NSEvent.mouseLocation, size: NSSize(width: 1, height: 1))
        showStatus(text, for: .seconds(4), at: anchor)
    }

    // MARK: - Translation hint

    /// Shows a notice of the live translation mode once, in the preview panel: alone, or
    /// as the footnote of a translation already on screen. It goes after its duration or
    /// at the next key press that is not a repeat (`dismissTranslationHint`).
    func showTranslationHint(_ hint: TranslationHint) {
        guard let controller = activeController, bubbleAllowed, !selection.isActive,
              !controller.blockedBySecureContext() else { return }
        cancelTranslationHint()
        translationHint = hint
        translationHintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: hint.duration)
            // Loading takes longer: the hint is shown again when it is over.
            guard !Task.isCancelled, let self, !isHintForLoading else { return }
            dismissTranslationHint()
        }
        controller.refreshLivePreview()
    }

    /// Takes the hint off the screen; the panel then shows what is left (a translation, or nothing).
    func dismissTranslationHint() {
        guard translationHint != nil else { return }
        cancelTranslationHint()
        if let controller = activeController {
            controller.refreshLivePreview()
        } else if !selection.isActive {
            previewPanel.hide()
        }
    }

    /// Forgets the hint without touching the panel, for callers that hide or redraw it themselves.
    func cancelTranslationHint() {
        translationHintTask?.cancel()
        translationHintTask = nil
        translationHint = nil
    }

    /// A second look that asks no client: no bubble while the screen is locked, an
    /// authentication surface is the frontmost application, or the session is known to
    /// be off the console with no frontmost application to judge by. Covers a lock screen or authorization dialog whose client does not
    /// identify itself. Unverified on a live lock screen: "CGSSessionScreenIsLocked" is
    /// an undocumented key (absent while unlocked), and whether loginwindow or
    /// SecurityAgent is reported as frontmost there has not been observed.
    var bubbleAllowed: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return SecureContextPolicy.allowsBubble(
            frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            screenLocked: session?["CGSSessionScreenIsLocked"] as? Bool ?? false,
            onConsole: session?[kCGSessionOnConsoleKey as String] as? Bool ?? true)
    }

    /// A key passed through in a secure context. The debug log gets the start of each
    /// pause that shows the "paused" hint (why, the client, the app the window server
    /// names) and its end, so that a report of "Chinese stopped" can be matched to its
    /// cause. Never a key, a count of keys or a duration: in a password field they would
    /// give its length away; the lines' own times place the pause. The lock screen and
    /// the authorization dialogs are not logged at all.
    func notePausedKey(_ decision: SecureContextPolicy.Decision, client: String?) {
        lastSecureKeyAt = Date()
        guard decision.showsPausedHint, !securePaused else { return }
        securePaused = true
        DebugLog.write("secure pause start reason=\(decision) client=\(client ?? "?") owner=\(SecureInput.ownerDescription)")
    }

    /// A key arrived in an eligible context: the pause in progress, if any, is over.
    func noteEligibleKey() {
        guard securePaused else { return }
        securePaused = false
        DebugLog.write("secure pause end")
    }

    /// Says why Chinese input is paused while keys pass through untouched. Placed where
    /// the panel last was if that is on the pointer's screen, else at the pointer: the
    /// client is not asked for the cursor. The panel never takes focus.
    func showSecureInputHint(for decision: SecureContextPolicy.Decision) {
        guard bubbleAllowed else { return }
        statusHideTask?.cancel()
        let pointer = NSEvent.mouseLocation
        let anchor = panel.wasLastShown(onScreenContaining: pointer)
            ? NSRect.zero : NSRect(origin: pointer, size: NSSize(width: 1, height: 1))
        // Secure Event Input is a fact; an unidentified app is only treated like it.
        let text = decision == .unknownClient ? "无法识别当前应用，中文已暂停" : "安全输入中，中文已暂停"
        panel.show(PanelState(status: text), at: anchor)
        statusHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self else { return }
            self.panel.hide()
        }
    }

    private var deployNoticeGeneration = -1

    private static let applyFailedStatus = "应用设置失败，请打开设置 › 概览查看原因并重试"

    /// Shows "正在应用设置" at most once per engine generation when keys arrive mid-deploy.
    func noteKeyDuringDeploy() {
        guard deployNoticeGeneration != generation else { return }
        deployNoticeGeneration = generation
        showStatus("正在应用设置，稍候即可输入中文…")
    }
}
