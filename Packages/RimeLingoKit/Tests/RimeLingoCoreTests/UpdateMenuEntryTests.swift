import Foundation
@testable import RimeLingoCore
import Testing

struct UpdateMenuEntryTests {
    private func state(_ phase: UpdateState.Phase, release: String? = nil, progress: Double? = nil, installed: String? = nil) -> UpdateState {
        var state = UpdateState()
        state.phase = phase
        state.release = release.map { AppRelease(version: $0, build: 31, files: [:]) }
        state.progress = progress
        state.installed = installed.map { .init(version: $0, build: 31, at: Date(timeIntervalSince1970: 0), notified: false) }
        return state
    }

    private func entry(_ state: UpdateState, checking: Bool = false, working: Bool = false) -> UpdateMenuEntry {
        UpdateMenuEntry(state: state, checking: checking, working: working)
    }

    @Test func checksWhenThereIsNothingToInstall() {
        #expect(entry(state(.idle)) == .init(title: "检查更新", action: .check))
        // Choosing it again retries a failed update.
        #expect(entry(state(.failed)) == .init(title: "检查更新", action: .check))
    }

    @Test func showsTheCheckWhileItHasNoAnswer() {
        #expect(entry(state(.idle), checking: true) == .init(title: "正在检查更新…", action: nil))
        #expect(entry(state(.ready, release: "0.3.0"), checking: true).action == nil)
    }

    @Test func installsWhatIsThere() {
        #expect(entry(state(.ready, release: "0.3.0")) == .init(title: "立即更新到 0.3.0", action: .install))
        #expect(entry(state(.restartPending, installed: "0.3.0")) == .init(title: "立即更新到 0.3.0", action: .install))
    }

    @Test func showsADownloadInProgressAndResumesAStoppedOne() {
        #expect(entry(state(.downloading, release: "0.3.0"), working: true) == .init(title: "正在下载更新 0.3.0…", action: nil))
        #expect(entry(state(.downloading, release: "0.3.0", progress: 0.456), working: true).title == "正在下载更新 0.3.0…（45%）")
        // Nothing downloads it now: choosing the entry picks the download up again.
        #expect(entry(state(.downloading, release: "0.3.0", progress: 0.4)) == .init(title: "立即更新到 0.3.0", action: .check))
    }

    @Test func aFailedRollbackLeadsToTheDownload() {
        var broken = state(.failed)
        let failure = UpdateFailure.rollbackFailed("x")
        broken.failure = .init(code: failure.code, detail: failure.detail, version: nil, at: Date(timeIntervalSince1970: 0))
        #expect(broken.needsManualDownload)
        #expect(entry(broken) == .manualDownload)
        #expect(!state(.failed).needsManualDownload)
    }

    @Test func anInstallNobodyRunsIsALeftover() {
        #expect(entry(state(.installing, release: "0.3.0"), working: true) == .init(title: "正在安装更新 0.3.0…", action: nil))
        #expect(entry(state(.installing, release: "0.3.0")) == .init(title: "检查更新", action: .check))
    }
}

@Suite struct UpdateFailureLineTests {
    @Test func aTooNewReleaseIsStatedNotReportedAsAFault() {
        let failure = UpdateFailure.unsupportedSystem("99.0")
        #expect(failure.statusLine == "新版本需要 macOS 99.0 或更高版本")
        #expect(failure.noticeTitle == "新版本不支持这台 Mac 的系统")
        #expect(UpdateFailure.busy.statusLine == "更新失败：另一项更新正在进行")
    }
}
