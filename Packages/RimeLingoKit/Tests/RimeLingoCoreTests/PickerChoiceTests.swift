import RimeLingoCore
import Testing

@Suite struct PickerChoiceTests {
    @Test func theSavedDraftDelayIsAlwaysOneOfTheChoices() {
        var features = RimeLingoFeatures()
        #expect(features.draftAutoCommitChoices == [2, 3, 5, 10])
        features.draftAutoCommit = 7
        #expect(features.draftAutoCommitChoices == [2, 3, 5, 7, 10])
        features.draftAutoCommit = -1
        #expect(features.draftAutoCommitChoices == [2, 3, 5, 10])
    }

    @Test func aHandWrittenValueIsListedAndSelected() throws {
        let setting = try #require(SettingCatalog.bundled.settings.first { setting in
            setting.type == .enum && setting.options?.contains { $0.value.stringValue != nil } == true
        })
        let first = try #require(setting.options?.first)
        #expect(setting.picker(current: first.value).options == setting.options)
        #expect(setting.picker(current: first.value).selection == first.value)
        let other = setting.picker(current: .string("made_up"))
        #expect(other.selection == .string("made_up"))
        #expect(other.options.last?.title == "当前值 made_up")
    }
}
