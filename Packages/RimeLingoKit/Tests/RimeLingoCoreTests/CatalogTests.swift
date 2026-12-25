import Foundation
@testable import RimeLingoCore
import Testing

struct CatalogTests {
    let catalog = SettingCatalog.bundled

    @Test func bundledCatalogIsWellFormed() {
        #expect(catalog.settings.count >= 40)
        let ids = catalog.settings.map(\.id)
        #expect(Set(ids).count == ids.count, "duplicate ids")
        let groups = Set(catalog.groups.map(\.id))
        for setting in catalog.settings {
            #expect(groups.contains(setting.group), "\(setting.id) has unknown group")
            #expect(["default", "schema", "frontend"].contains(setting.file), "\(setting.id) file")
            #expect(!setting.keypath.isEmpty && !setting.keypath.hasPrefix("/"), "\(setting.id) keypath")
            if setting.type == .enum { #expect(setting.options?.isEmpty == false, "\(setting.id) needs options") }
            if setting.id.hasPrefix("spelling.") { #expect(setting.isListToggle, "\(setting.id) needs algebra") }
            if setting.keypath == "key_binder/bindings" { #expect(setting.items?.isEmpty == false, "\(setting.id) needs items") }
        }
    }

    /// Settings are read by people who have never opened a Rime file.
    @Test func settingsAreNamedWithoutRimeTerms() {
        let terms = ["上屏输入码", "西文", "预编辑", "内联", "格式串", "@", "正则", "patch", "PostScript", "preset_"]
        for setting in catalog.settings where setting.group != "advanced" {
            let text = ([setting.title, setting.description ?? ""] + (setting.options ?? []).map(\.title)).joined(separator: " ")
            #expect(terms.allSatisfy { !text.contains($0) }, "\(setting.id): \(text)")
        }
    }

    @Test func resolvesNamedSelectors() throws {
        let paths = RimeLingoPaths(userDataDir: FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-cat-\(UUID().uuidString)"))
        try FileManager.default.createDirectory(at: paths.stagingDir, withIntermediateDirectories: true)
        try "schema_list:\n  - schema: demo\n".write(to: paths.builtConfig("default"), atomically: true, encoding: .utf8)
        try """
        switches:
          - name: ascii_mode
            reset: 0
          - name: emoji
            reset: 1
        """.write(to: paths.builtConfig("demo.schema"), atomically: true, encoding: .utf8)
        let store = SettingsStore(paths: paths, catalog: catalog)
        #expect(store.resolve("switches/@name=emoji/reset", target: .schema("demo")) == "switches/@1/reset")
        #expect(store.resolve("switches/@name=missing/reset", target: .schema("demo")) == nil)
        let emoji = try #require(catalog.setting("switches.emoji"))
        #expect(store.value(for: emoji) == 1)
    }
}

extension CatalogTests {
    /// The ` switch shows RimeLingo's shipped default (rimelingo/defaults/default.yaml) until changed.
    @Test func graveKeyDefaultIsTheShippedOne() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shipped = try ConfigLayers.patchEntries(at: repo.appendingPathComponent("SharedSupport/rimelingo/defaults/default.yaml"))
        let grave = try #require(catalog.setting("punctuator.grave"))
        #expect(shipped.first { $0.key == grave.keypath }?.value == grave.default)
        #expect(grave.options?.map(\.value) == ["`", "·"])
    }

    /// Secure Event Input pauses Chinese input only for those who turn that on: in
    /// Settings and in the shipped rimelingo.yaml alike.
    @Test func secureInputPauseIsOffUntilTurnedOn() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shipped = try ConfigValue.load(contentsOf: repo.appendingPathComponent("SharedSupport/rimelingo.yaml"))
        let pause = try #require(catalog.setting("secure_input.pause_chinese"))
        #expect(pause.type == .bool && pause.file == "frontend")
        #expect(pause.default == false)
        #expect(shipped.value(at: pause.keypath) == false)
    }

    @Test func rightShiftDefaultIsTheShippedOne() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shipped = try ConfigLayers.patchEntries(at: repo.appendingPathComponent("SharedSupport/rimelingo/defaults/default.yaml"))
        let shift = try #require(catalog.setting("ascii_composer.shift_r"))
        #expect(shift.keypath == ConfigLayers.rightShift)
        #expect(shipped.first { $0.key == shift.keypath }?.value == shift.default)
        #expect(catalog.setting("ascii_composer.shift_l")?.keypath == ConfigLayers.leftShift)
    }

    /// The scheme menu key shown in Settings is the shipped one, and no translation shortcut
    /// or fixed key of RimeLingo uses it.
    @Test func schemeMenuDefaultIsTheShippedOneAndFree() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shipped = try ConfigLayers.patchEntries(at: repo.appendingPathComponent("SharedSupport/rimelingo/defaults/default.yaml"))
        let hotkeys = try #require(catalog.setting("switcher.hotkeys"))
        #expect(shipped.first { $0.key == hotkeys.keypath }?.value == hotkeys.default)
        for key in try #require(hotkeys.default?.listValue).compactMap(\.stringValue) {
            #expect(ShortcutBindings(features: RimeLingoFeatures()).action(holding: key) == nil)
        }
    }

    /// Frontend options the RimeLingo candidate panel does not implement must not be offered
    /// (behavior must match the label).
    @Test func catalogOffersOnlyImplementedFrontendOptions() {
        let unsupported = ["style/text_orientation", "style/shadow_size", "style/show_paging", "style/memorize_size",
                           "style/mutual_exclusive", "keyboard_layout", "show_notifications_when"]
        let frontendKeys = catalog.settings.filter { $0.file == "frontend" }.map(\.keypath)
        #expect(frontendKeys.allSatisfy { !unsupported.contains($0) })
    }
}

@Suite struct MainSchemeNoteTests {
    @Test func namesThePrimarySchemeOnlyWhenAChangeCouldMissAnother() {
        let catalog = SettingCatalog.bundled
        let spelling = catalog.settings(in: "spelling"), general = catalog.settings(in: "general")
        #expect(MainSchemeNote.text(for: spelling, primary: "雾凇拼音", enabledCount: 2) == "只对主方案「雾凇拼音」起作用。")
        #expect(MainSchemeNote.text(for: general, primary: "雾凇拼音", enabledCount: 2)?.hasPrefix("标着「主方案」") == true)
        #expect(MainSchemeNote.text(for: spelling, primary: "雾凇拼音", enabledCount: 1) == nil)
        #expect(MainSchemeNote.text(for: catalog.settings(in: "switching"), primary: "雾凇拼音", enabledCount: 2) == nil)
        #expect(MainSchemeNote.text(for: spelling, primary: nil, enabledCount: 0) == nil)
    }
}
