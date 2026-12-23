import Foundation
@testable import RimeLingoCore
import Testing

struct UpdateCheckResultTests {
    private let asked = Date(timeIntervalSince1970: 1_000_000.7)
    /// As stored: whole seconds, so it reads as earlier than `asked`.
    private let answered = Date(timeIntervalSince1970: 1_000_000)
    private let before = Date(timeIntervalSince1970: 999_000)

    private func state(_ phase: UpdateState.Phase, checked: Date?, version: String? = nil) -> UpdateState {
        var state = UpdateState()
        state.phase = phase
        state.lastCheck = checked
        state.release = version.map { AppRelease(version: $0, build: 28, files: [:]) }
        return state
    }

    @Test func tellsWhetherThereIsAnUpdate() {
        #expect(UpdateCheckResult(state(.idle, checked: answered), asked: asked) == .upToDate)
        #expect(UpdateCheckResult(state(.downloading, checked: answered, version: "0.3.0"), asked: asked) == .available(version: "0.3.0"))
        #expect(UpdateCheckResult(state(.ready, checked: answered, version: "0.3.0"), asked: asked) == .available(version: "0.3.0"))
    }

    @Test func waitsForTheAnswer() {
        #expect(UpdateCheckResult(state(.idle, checked: nil), asked: asked) == nil)
        #expect(UpdateCheckResult(state(.idle, checked: before), asked: asked) == nil)
        // A newer release may have replaced the one that is ready.
        #expect(UpdateCheckResult(state(.ready, checked: before, version: "0.3.0"), asked: asked) == nil)
        // Already downloading: no second check runs.
        #expect(UpdateCheckResult(state(.downloading, checked: before, version: "0.3.0"), asked: asked) == .available(version: "0.3.0"))
    }

    @Test func reportsOnlyAFailureOfThisCheck() {
        var offline = state(.idle, checked: before)
        offline.failure = .init(code: "network", detail: nil, version: nil, at: before)
        #expect(UpdateCheckResult(offline, asked: asked) == nil)
        offline.failure?.at = answered
        #expect(UpdateCheckResult(offline, asked: asked) == .failed(.network("")))
        var unsupported = state(.idle, checked: answered)
        unsupported.failure = .init(code: "unsupportedSystem", detail: "28.0", version: "0.3.0", at: answered)
        #expect(UpdateCheckResult(unsupported, asked: asked) == .failed(.unsupportedSystem("28.0")))
    }

    @Test func titlesAreTheSameWhereverTheAnswerIsShown() {
        let current = AppVersion("0.2.10", build: 30)
        #expect(UpdateCheckResult.upToDate.title(current: current, developmentBuild: false) == "灵译输入法 0.2.10 已是最新版本")
        #expect(UpdateCheckResult.available(version: "0.3.0").title(current: current, developmentBuild: false) == "发现新版本 0.3.0")
        #expect(UpdateCheckResult.available(version: "0.3.0").title(current: current, developmentBuild: true) == "可以换成正式版 0.3.0")
        #expect(UpdateCheckResult.restartPending(version: "0.3.0").title(current: current, developmentBuild: false) == "0.3.0 已安装")
        #expect(UpdateCheckResult.restartPending(version: "").title(current: current, developmentBuild: false) == "新版本已安装")
        #expect(UpdateCheckResult.failed(.unsupportedSystem("28.0")).title(current: current, developmentBuild: false) == "新版本不支持这台 Mac 的系统")
        #expect(UpdateCheckResult.failed(.network("")).title(current: current, developmentBuild: false) == "更新没有成功")
    }

    @Test func knowsAnInstalledVersionThatWaitsForTheRestart() {
        var installed = state(.restartPending, checked: before)
        installed.installed = .init(version: "0.3.0", build: 28, at: before, notified: false)
        #expect(UpdateCheckResult(installed, asked: asked) == .restartPending(version: "0.3.0"))
        // Still installing: `installed` is the version before.
        installed.phase = .installing
        installed.release = AppRelease(version: "0.4.0", build: 29, files: [:])
        #expect(UpdateCheckResult(installed, asked: asked) == .restartPending(version: "0.4.0"))
    }
}

struct UpdateStatusTextTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func state(_ phase: UpdateState.Phase, checked age: TimeInterval? = 3600, progress: Double? = nil, automatic: Bool = true) -> UpdateState {
        var state = UpdateState()
        state.phase = phase
        state.lastCheck = age.map { now.addingTimeInterval(-$0) }
        state.progress = progress
        state.automaticUpdates = automatic
        return state
    }

    /// An automatic check without a network is not recorded; only the age of the last one tells.
    @Test func anOldAnswerIsNotTakenForToday() {
        #expect(state(.idle).statusText(developmentBuild: false, now: now) == "已是最新版本")
        let old = state(.idle, checked: 10 * 86400)
        #expect(old.statusText(developmentBuild: false, now: now)?.contains("没有连上") == true)
        let off = state(.idle, checked: 10 * 86400, automatic: false)
        #expect(off.statusText(developmentBuild: false, now: now)?.contains("自动更新已关闭") == true)
        #expect(state(.idle, checked: nil).statusText(developmentBuild: false, now: now) == nil)
    }

    @Test func onlyARunningDownloadIsCalledOne() {
        #expect(state(.downloading, progress: 0.456).statusText(developmentBuild: false, now: now) == "正在下载 新版本（45%）")
        #expect(state(.downloading).statusText(developmentBuild: false, now: now)?.contains("还没有下载完") == true)
        #expect(state(.downloading, automatic: false).statusText(developmentBuild: false, now: now)?.contains("点「检查更新」") == true)
        #expect(state(.ready, automatic: false).statusText(developmentBuild: false, now: now) == "新版本 已就绪，点「立即安装」")
    }
}
