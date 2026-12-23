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
