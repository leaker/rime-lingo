import Foundation
import Testing
@testable import RimeLingoCore

@Suite struct GuideProgressTests {
    @Test func whatWasPickedSurvivesAndTheRestFollowsTheSettings() {
        let initial = SetupChoices()
        var saved = initial
        saved.schema = "double_pinyin_flypy"
        var current = SetupChoices()
        current.pageSize = 9 // changed in Settings meanwhile
        let resumed = SetupChoices.resumed(saved: saved, savedInitial: initial, current: current)
        #expect(resumed.schema == "double_pinyin_flypy")
        #expect(resumed.pageSize == 9)
    }

    @Test func anImportedSchemeStaysUnlessTheUserPickedOne() {
        let initial = SetupChoices()
        var choices = initial
        choices.importSquirrel = true
        #expect(choices.schemaToWrite(initial: initial) == nil)
        // Clicking the card that was already current counts as picking it.
        choices.pickedSchema = true
        #expect(choices.schemaToWrite(initial: initial) == initial.schema)
        choices.importSquirrel = false
        #expect(choices.schemaToWrite(initial: initial) == nil)
    }

    private static let shipped = ["rime_ice", "t9", "double_pinyin", "double_pinyin_flypy"]

    @Test func aNewInstallKeepsOnlyTheSchemeOfTheGuide() {
        let initial = SetupChoices()
        var choices = initial
        // The card that was already selected, left alone, is the choice.
        #expect(choices.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true) == ["rime_ice"])
        choices.schema = "double_pinyin_flypy"
        choices.pickedSchema = true
        #expect(choices.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true) == ["double_pinyin_flypy"])
        // The first deploy has not built the list yet.
        #expect(choices.schemesToWrite(initial: initial, enabled: [], shippedList: true) == ["double_pinyin_flypy"])
        // Nothing to write when that is the list already.
        #expect(initial.schemesToWrite(initial: initial, enabled: ["rime_ice"], shippedList: true) == nil)
        // Going back in the guide and choosing again replaces the first choice.
        #expect(choices.schemesToWrite(initial: initial, enabled: ["rime_ice"], shippedList: true) == ["double_pinyin_flypy"])
        choices.replacedShippedList = true
        #expect(SetupChoices.resumed(saved: choices, savedInitial: initial, current: SetupChoices()).replacedShippedList)
    }

    @Test func aSchemeSwitchedToByHandStaysEnabled() {
        let initial = SetupChoices()
        func schemes(inUse: String?) -> [String]? {
            initial.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true, inUse: inUse)
        }
        #expect(schemes(inUse: "double_pinyin_flypy") == ["rime_ice", "double_pinyin_flypy"])
        // The first of the list is what every install starts with: nobody switched to it.
        #expect(schemes(inUse: "rime_ice") == ["rime_ice"])
        #expect(schemes(inUse: "gone") == ["rime_ice"])
        var picked = initial
        picked.schema = "double_pinyin_flypy"
        #expect(picked.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true, inUse: "rime_ice") == ["double_pinyin_flypy"])
        #expect(picked.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true, inUse: "t9") == ["double_pinyin_flypy", "t9"])
    }

    @Test func aListSomeoneSetStaysWhole() {
        let initial = SetupChoices()
        let own = ["rime_ice", "wubi86", "double_pinyin_flypy"]
        #expect(initial.schemesToWrite(initial: initial, enabled: own, shippedList: false) == nil)
        var choices = initial
        choices.schema = "double_pinyin_flypy"
        #expect(choices.schemesToWrite(initial: initial, enabled: own, shippedList: false) == ["double_pinyin_flypy", "rime_ice", "wubi86"])
    }

    @Test func aRestoredBackupKeepsItsSchemes() {
        let initial = SetupChoices()
        var choices = initial
        choices.restoredBackup = true
        #expect(choices.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true) == nil)
        choices.schema = "double_pinyin"
        #expect(choices.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true)
            == ["double_pinyin", "rime_ice", "t9", "double_pinyin_flypy"])
        // Closing the window and coming back does not forget the restore.
        #expect(SetupChoices.resumed(saved: choices, savedInitial: initial, current: SetupChoices()).restoredBackup)
    }

    @Test func anImportThatDidNotComeThroughLeavesTheListForTheNextTry() {
        let initial = SetupChoices()
        var choices = initial
        choices.importSquirrel = true
        #expect(choices.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true, importPending: true) == nil)
        // It came through and named no schemes.
        #expect(choices.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true) == ["rime_ice"])
        // A scheme picked in the guide is written either way.
        choices.pickedSchema = true
        #expect(choices.schemesToWrite(initial: initial, enabled: Self.shipped, shippedList: true, importPending: true) == ["rime_ice"])
    }

    @Test func candidatesPickedInTheGuideWinOverAnImport() {
        let initial = SetupChoices()
        var choices = initial
        choices.importSquirrel = true
        #expect(choices.pageSizeToWrite(initial: initial) == nil && choices.layoutToWrite(initial: initial) == nil)
        // Picked, and the same as before the import: the import must not replace it.
        choices.pickedPageSize = true
        choices.pickedLayout = true
        #expect(choices.pageSizeToWrite(initial: initial) == initial.pageSize)
        #expect(choices.layoutToWrite(initial: initial) == initial.layout)
        choices.importSquirrel = false
        #expect(choices.pageSizeToWrite(initial: initial) == nil && choices.layoutToWrite(initial: initial) == nil)
    }

    @Test func leavingSaysWhatStays() {
        var undo = GuideUndo(schemas: [], pageSize: nil, layout: nil, traditional: false, aiActions: false, stats: false)
        #expect(undo.kept == nil)
        undo.importedSquirrel = true
        #expect(undo.explanation.contains("从鼠须管导入的内容不会撤销"))
        undo.restoredBackup = true
        #expect(undo.explanation.contains("从备份恢复的内容不会撤销"))
    }

    @Test func aCodeTheUserHasIsPractisedWithTheirPhrase() {
        let table = CustomPhrases(phrases: [.init(text: "论文", code: "ly")])
        let taken = PracticePhrase(code: "ly", sample: "灵译输入法", in: table)
        #expect(!taken.isSample)
        #expect(taken.isDone(by: "论文"))
        let free = PracticePhrase(code: "wz", sample: "https://example.com", in: table)
        #expect(free.isSample && free.texts == ["https://example.com"])
    }

    @Test func progressComesBackUntilItIsCleared() throws {
        let name = "rimelingo-guide-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let progress = GuideProgress(step: 3, choices: SetupChoices(), initial: SetupChoices(), undo: GuideUndo(
            schemas: ["rime_ice"], pageSize: nil, layout: "stacked", traditional: false, aiActions: true, stats: false))
        progress.save(defaults)
        #expect(GuideProgress.load(defaults) == progress)
        GuideProgress.clear(defaults)
        #expect(GuideProgress.load(defaults) == nil)
    }
}
