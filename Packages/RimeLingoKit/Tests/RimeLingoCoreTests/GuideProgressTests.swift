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
