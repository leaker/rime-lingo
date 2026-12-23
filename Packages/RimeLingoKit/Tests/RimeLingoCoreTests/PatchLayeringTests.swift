import Foundation
import RimeKit
@testable import RimeLingoCore
import Testing

/// Proves the shim → imported → generated layering against a real librime deploy.
@MainActor
@Suite(.serialized)
struct PatchLayeringTests {
    let shared: URL
    let paths: RimeLingoPaths
    let layers: ConfigLayers

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-layers-\(UUID().uuidString)")
        shared = root.appendingPathComponent("shared")
        paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("user"), sharedDataDir: root.appendingPathComponent("shared"))
        layers = ConfigLayers(paths: paths)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: paths.userDataDir, withIntermediateDirectories: true)
        try """
        config_version: "test"
        schema_list: []
        menu:
          page_size: 5
          alternative_select_keys: "123456789"
        switcher:
          caption: 〔方案选单〕
          hotkeys: [F4]
        engine:
          processors: [ascii_composer, speller]
          translators: [script_translator]
        """.write(to: shared.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
    }

    private func deploy() throws -> ConfigValue {
        let engine = RimeEngine.shared
        engine.initialize(RimeTraits(sharedDataDir: shared, userDataDir: paths.userDataDir, minLogLevel: 2))
        try layers.prepareForDeploy()
        engine.deployAndWait()
        return try ConfigValue.load(contentsOf: paths.builtConfig("default"))
    }

    static let handWritten = """
    # 我的配置（注释必须被保留）
    patch:
      menu/page_size: 9
      switcher/caption: 「方案选单」
    """

    @Test func importedLayerApplies() throws {
        try FileManager.default.createDirectory(at: paths.userDataDir, withIntermediateDirectories: true)
        try Self.handWritten.write(to: layers.shimURL(.default), atomically: true, encoding: .utf8)
        try layers.installShim(.default)

        // The hand-written file moved verbatim into the imported layer.
        #expect(try String(contentsOf: layers.importedURL(.default), encoding: .utf8) == Self.handWritten)
        #expect(layers.hasForeignCustomFile(.default) == false)

        let built = try deploy()
        #expect(built.value(at: "menu/page_size")?.intValue == 9)
        #expect(built.value(at: "switcher/caption")?.stringValue == "「方案选单」")
    }

    @Test func generatedLayerOverridesImported() throws {
        try Self.handWritten.write(to: layers.shimURL(.default), atomically: true, encoding: .utf8)
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 5)
        #expect(layers.generatedValue(.default, keypath: "menu/page_size") == 5)

        var built = try deploy()
        #expect(built.value(at: "menu/page_size")?.intValue == 5)
        // Untouched imported values survive.
        #expect(built.value(at: "switcher/caption")?.stringValue == "「方案选单」")

        try layers.setGenerated(.default, keypath: "menu/page_size", value: nil)
        built = try deploy()
        #expect(built.value(at: "menu/page_size")?.intValue == 9)
    }

    @Test func defaultsLayerAppendsWithoutClobbering() throws {
        let sharedDefaults = shared.appendingPathComponent("rimelingo/defaults")
        try FileManager.default.createDirectory(at: sharedDefaults, withIntermediateDirectories: true)
        try "patch:\n  engine/translators/+:\n    - table_translator@extra\n".write(
            to: sharedDefaults.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
        try Self.handWritten.write(to: layers.shimURL(.default), atomically: true, encoding: .utf8)
        try layers.installShim(.default)
        let built = try deploy()
        #expect(built.value(at: "engine/processors")?.listValue == ["ascii_composer", "speller"])
        #expect(built.value(at: "engine/translators")?.listValue == ["script_translator", "table_translator@extra"])
        #expect(built.value(at: "menu/page_size")?.intValue == 9)
        #expect(built.value(at: "menu/alternative_select_keys")?.stringValue == "123456789")
    }

    /// A schema that includes part of default.yaml is rebuilt when default changes, even when the
    /// change lands in the same second as the previous deploy (librime compares whole seconds).
    @Test func schemasIncludingAnEditedFileAreRebuiltWithinTheSameSecond() throws {
        try """
        config_version: "test"
        schema_list:
          - schema: include_test
        menu:
          page_size: 5
        """.write(to: shared.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
        try """
        schema:
          schema_id: include_test
          name: Include test
        engine:
          processors: [express_editor]
          segmentors: [fallback_segmentor]
          translators: [echo_translator]
        menu:
          __include: default:/menu
        """.write(to: shared.appendingPathComponent("include_test.schema.yaml"), atomically: true, encoding: .utf8)
        func pageSize() throws -> Int? {
            try ConfigValue.load(contentsOf: paths.builtConfig("include_test.schema")).value(at: "menu/page_size")?.intValue
        }
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 7)
        _ = try deploy()
        #expect(try pageSize() == 7)
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 8)
        _ = try deploy()
        #expect(try pageSize() == 8)
    }

    @Test func everyShimRewriteMovesToALaterSecond() throws {
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 7)
        let shim = layers.shimURL(.default)
        let ahead = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) + 5)
        try FileManager.default.setAttributes([.modificationDate: ahead], ofItemAtPath: shim.path)
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 8)
        let rewritten = try #require(FileManager.default.attributesOfItem(atPath: shim.path)[.modificationDate] as? Date)
        #expect(rewritten.timeIntervalSince1970.rounded(.down) == ahead.timeIntervalSince1970 + 1)
        // An unchanged shim is not rewritten, so its time stays put.
        try layers.installShim(.default)
        #expect(try FileManager.default.attributesOfItem(atPath: shim.path)[.modificationDate] as? Date == rewritten)
    }

    /// ⌃⌥⌘S opens the scheme menu and Rime's usual keys no longer do; a user's own list,
    /// hand-written or recorded in Settings, wins over the shipped one.
    @Test func shippedDefaultsOpenTheSchemeMenuWithAFreeKey() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sharedDefaults = shared.appendingPathComponent("rimelingo/defaults")
        try FileManager.default.createDirectory(at: sharedDefaults, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repo.appendingPathComponent("SharedSupport/rimelingo/defaults/default.yaml"),
                                         to: sharedDefaults.appendingPathComponent("default.yaml"))
        try """
        config_version: "test"
        schema_list:
          - schema: menu_test
        switcher:
          caption: 〔方案选单〕
          hotkeys: [Control+grave, Control+Shift+grave, F4]
        """.write(to: shared.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
        try """
        schema:
          schema_id: menu_test
          name: Menu test
        engine:
          processors: [express_editor]
          segmentors: [fallback_segmentor]
          translators: [echo_translator]
        """.write(to: shared.appendingPathComponent("menu_test.schema.yaml"), atomically: true, encoding: .utf8)
        try layers.installShim(.default)

        // Key events as macOS delivers them: ⌃⌥⌘S, ⌃` and F4.
        let control: UInt = 1 << 18, option: UInt = 1 << 19, command: UInt = 1 << 20
        func opensMenu(_ keyCode: UInt16, _ characters: String, _ flags: UInt) throws -> Bool {
            let session = try RimeEngine.shared.createSession()
            #expect(session.selectSchema("menu_test"))
            let (keysym, mask) = try #require(RimeKey.translate(
                keyCode: keyCode, charactersIgnoringModifiers: characters, characters: characters, flags: flags))
            return session.processKey(keysym, modifiers: mask) && !session.context().candidates.isEmpty
        }

        #expect(try deploy().value(at: "switcher/hotkeys")?.listValue == ["Control+Alt+Super+s"])
        #expect(try opensMenu(1, "s", control | option | command))
        #expect(try !opensMenu(50, "`", control))
        #expect(try !opensMenu(1, "s", control | option))

        try "patch:\n  switcher/hotkeys: [F4]\n".write(to: layers.importedURL(.default), atomically: true, encoding: .utf8)
        #expect(try deploy().value(at: "switcher/hotkeys")?.listValue == ["F4"])
        let store = SettingsStore(paths: paths)
        try store.set(.list(["Control+grave"]), for: #require(store.catalog.setting("switcher.hotkeys")))
        #expect(try deploy().value(at: "switcher/hotkeys")?.listValue == ["Control+grave"])
        #expect(try opensMenu(50, "`", control))
        #expect(try !opensMenu(1, "s", control | option | command))
    }

    /// rime-ice types · for ` (its default.yaml); the shipped defaults bring the backtick back
    /// in every schema that takes its punctuation from default.yaml, and a switch in Settings
    /// restores the interpunct.
    @Test func shippedDefaultsTypeABacktick() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sharedDefaults = shared.appendingPathComponent("rimelingo/defaults")
        try FileManager.default.createDirectory(at: sharedDefaults, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repo.appendingPathComponent("SharedSupport/rimelingo/defaults/default.yaml"),
                                         to: sharedDefaults.appendingPathComponent("default.yaml"))
        // rime-ice's punctuation, included the way rime_ice and its double-pinyin schemas do.
        try """
        config_version: "test"
        schema_list:
          - schema: punct_test
        punctuator:
          full_shape:
            "`": "｀"
          half_shape:
            ",": "，"
            "`": "·"
        """.write(to: shared.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
        try """
        schema:
          schema_id: punct_test
          name: Punctuation test
        engine:
          processors: [punctuator, express_editor]
          segmentors: [punct_segmentor, fallback_segmentor]
          translators: [punct_translator]
        punctuator:
          full_shape:
            __include: default:/punctuator/full_shape
          half_shape:
            __include: default:/punctuator/half_shape
        """.write(to: shared.appendingPathComponent("punct_test.schema.yaml"), atomically: true, encoding: .utf8)
        try layers.installShim(.default)
        _ = try deploy()

        let schema = try ConfigValue.load(contentsOf: paths.builtConfig("punct_test.schema"))
        #expect(schema.value(at: "punctuator/half_shape/`")?.stringValue == "`")
        #expect(schema.value(at: "punctuator/half_shape/,")?.stringValue == "，")
        #expect(schema.value(at: "punctuator/full_shape/`")?.stringValue == "｀")
        let session = try RimeEngine.shared.createSession()
        #expect(session.selectSchema("punct_test"))
        session.processKey(RimeKey.keysym(forCharacter: "`"))
        #expect(session.consumeCommit() == "`")

        // The switch in Settings brings the interpunct back; resetting it returns to the backtick.
        func built() throws -> String? {
            try ConfigValue.load(contentsOf: paths.builtConfig("punct_test.schema")).value(at: "punctuator/half_shape/`")?.stringValue
        }
        let store = SettingsStore(paths: paths)
        let grave = try #require(store.catalog.setting("punctuator.grave"))
        try store.set("·", for: grave)
        _ = try deploy()
        #expect(try built() == "·")
        #expect(store.value(for: grave) == "·")
        try store.reset(grave)
        _ = try deploy()
        #expect(try built() == "`")
        #expect(store.value(for: grave) == "`")
    }

    /// rime-ice gives only the left Shift a job; the shipped defaults let the right one switch
    /// too. It follows a changed left Shift until it is set itself, in Settings or by hand.
    @Test func rightShiftSwitchesLikeTheLeftOneUntilSet() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sharedDefaults = shared.appendingPathComponent("rimelingo/defaults")
        try FileManager.default.createDirectory(at: sharedDefaults, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repo.appendingPathComponent("SharedSupport/rimelingo/defaults/default.yaml"),
                                         to: sharedDefaults.appendingPathComponent("default.yaml"))
        try """
        config_version: "test"
        schema_list:
          - schema: shift_test
        ascii_composer:
          good_old_caps_lock: true
          switch_key: {Caps_Lock: clear, Shift_L: commit_code, Shift_R: noop}
        """.write(to: shared.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
        try """
        schema:
          schema_id: shift_test
          name: Shift test
        switches:
          - name: ascii_mode
            reset: 0
        engine:
          processors: [ascii_composer, express_editor]
          segmentors: [fallback_segmentor]
          translators: [echo_translator]
        """.write(to: shared.appendingPathComponent("shift_test.schema.yaml"), atomically: true, encoding: .utf8)
        try layers.installShim(.default)

        func rightShift() throws -> String? {
            try deploy().value(at: "ascii_composer/switch_key/Shift_R")?.stringValue
        }
        /// Taps the right Shift alone, as macOS delivers it, and tells whether the mode changed.
        func switches() throws -> Bool {
            let session = try RimeEngine.shared.createSession()
            #expect(session.selectSchema("shift_test"))
            let before = session.option("ascii_mode")
            session.processKey(RimeKey.shiftR)
            session.processKey(RimeKey.shiftR, modifiers: RimeKey.shiftMask | RimeKey.releaseMask)
            return session.option("ascii_mode") != before
        }

        #expect(try rightShift() == "commit_code")
        #expect(try switches())

        let store = SettingsStore(paths: paths)
        let left = try #require(store.catalog.setting("ascii_composer.shift_l"))
        let right = try #require(store.catalog.setting("ascii_composer.shift_r"))
        try store.set("noop", for: left)
        #expect(try rightShift() == "noop")
        #expect(try !switches())
        #expect(!store.isCustomized(right))
        try store.set("commit_text", for: right)
        #expect(try rightShift() == "commit_text")
        try store.reset(left)
        try store.set("noop", for: right)
        #expect(try rightShift() == "noop")
        #expect(try !switches())
        try store.reset(right)
        #expect(try rightShift() == "commit_code")

        // By hand: the left one alone is followed, a map without the right one leaves it out.
        try layers.writeImported(.default, yaml: "patch:\n  ascii_composer/switch_key/Shift_L: inline_ascii\n")
        #expect(try rightShift() == "inline_ascii")
        try layers.writeImported(.default, yaml: "patch:\n  ascii_composer/switch_key: {Shift_L: commit_code}\n")
        #expect(try rightShift() == nil)
    }

    @Test func composeRespectsLayerPrecedence() {
        let composed = ConfigLayers.compose([
            [.init("style/font_point", 14), .init("engine/translators/+", ["a"])],
            [.init("style", .map([.init("font_point", 16)])), .init("engine/translators/+", ["b"])],
            [.init("style/color_scheme", "ink")]
        ])
        #expect(composed.map(\.key) == ["engine/translators/+", "style", "style/color_scheme"])
        #expect(composed.first?.value == ["a", "b"])
    }

    @Test func collectionMapsMergeInsteadOfReplacing() {
        let composed = ConfigLayers.compose([
            [.init("preset_color_schemes/rimelingo_light", .map([.init("name", "RimeLingo")]))],
            [.init("preset_color_schemes", .map([.init("mac_light", .map([.init("name", "Mac")]))])),
             .init("style", .map([.init("color_scheme", "mac_light")]))]
        ])
        #expect(composed.map(\.key) == ["preset_color_schemes/rimelingo_light", "preset_color_schemes/mac_light", "style"])
    }

    @Test func collectionDirectivesMergeInsteadOfBecomingItems() {
        let composed = ConfigLayers.compose([[
            .init("preset_color_schemes", .map([
                .init("__include", "squirrel.yaml:/preset_color_schemes"),
                .init("mac_light", .map([.init("name", "Mac")]))
            ]))
        ]])
        #expect(composed.map(\.key) == ["preset_color_schemes/+", "preset_color_schemes/mac_light"])
        #expect(composed.first?.value == .map([.init("__include", "squirrel.yaml:/preset_color_schemes")]))
    }

    /// #22: one unresolvable include used to drop the whole optional patch, Settings included.
    @Test func missingIncludeDoesNotDropThePatch() throws {
        try "switcher:\n  hotkeys: [F9]\n".write(to: paths.userDataDir.appendingPathComponent("extra.yaml"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: paths.importedDir, withIntermediateDirectories: true)
        try """
        patch:
          menu:
            __include: squirrel.yaml:/menu
            page_size: 9
          switcher:
            __include: extra:/switcher
        """.write(to: layers.importedURL(.default), atomically: true, encoding: .utf8)
        try layers.setGenerated(.default, keypath: "switcher/caption", value: "「方案」")

        let shim = try ConfigValue.load(contentsOf: layers.shimURL(.default))
        #expect(shim["patch"]?["menu"]?["__include"]?.stringValue == "squirrel.yaml:/menu?")
        #expect(shim["patch"]?["switcher"]?["__include"]?.stringValue == "extra:/switcher")
        let built = try deploy()
        #expect(built.value(at: "menu/page_size")?.intValue == 9)
        #expect(built.value(at: "switcher/hotkeys")?.listValue == ["F9"])
        #expect(built.value(at: "switcher/caption")?.stringValue == "「方案」")
    }

    @Test(arguments: ["", "\"\""])
    func emptyImportedCollectionKeepsSelectedSkin(empty: String) throws {
        try FileManager.default.createDirectory(at: paths.importedDir, withIntermediateDirectories: true)
        try """
        patch:
          app_options: \(empty)
          style:
            color_scheme: flat_light
            color_scheme_dark: flat_dark
          preset_color_schemes/wechat_light:
            name: 微信浅色
            back_color: 0xFFFFFF
          app_options/com.apple.Terminal:
            ascii_mode: true
          style/color_scheme: wechat_light
        """.write(to: layers.importedURL(.default), atomically: true, encoding: .utf8)
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 9)
        let built = try deploy()
        #expect(built.value(at: "style/color_scheme")?.stringValue == "wechat_light")
        #expect(built.value(at: "preset_color_schemes/wechat_light/name")?.stringValue == "微信浅色")
        #expect(built.value(at: "app_options/com.apple.Terminal/ascii_mode")?.boolValue == true)
        #expect(built.value(at: "menu/page_size")?.intValue == 9)
        // Empty strings remain strings outside collection keys.
        #expect(try ConfigValue.parse(yaml: "label: \"\"\n")["label"] == .string(""))
    }

    @Test func sameLayerParentAndChildBothSurvive() {
        let composed = ConfigLayers.compose([[
            .init("style/font_point", 22), .init("style", .map([.init("color_scheme", "dark")]))
        ]])
        #expect(Set(composed.map(\.key)) == ["style/font_point", "style"])
    }

    @Test func appendFoldsIntoEarlierReplacement() {
        let composed = ConfigLayers.compose([
            [.init("items/=", ["A"])],
            [.init("items/+", ["B"])]
        ])
        #expect(composed.map(\.key) == ["items/="])
        #expect(composed.first?.value == ["A", "B"])
    }

    @Test func corruptLayerIsAnErrorNotAnEmptyPatch() throws {
        try FileManager.default.createDirectory(at: paths.importedDir, withIntermediateDirectories: true)
        try "patch:\n  menu/page_size: 9\n".write(to: layers.importedURL(.default), atomically: true, encoding: .utf8)
        try layers.installShim(.default)
        let good = try String(contentsOf: layers.shimURL(.default), encoding: .utf8)
        try "patch: [unclosed\n".write(to: layers.importedURL(.default), atomically: true, encoding: .utf8)
        #expect(throws: (any Error).self) { try layers.installShim(.default) }
        #expect(throws: (any Error).self) { try layers.setGenerated(.default, keypath: "menu/page_size", value: 5) }
        // The last good shim is kept.
        #expect(try String(contentsOf: layers.shimURL(.default), encoding: .utf8) == good)
    }

    @Test func dirtyTargetsSurvivePreparationAndRetryUntilMarkedDeployed() throws {
        let fm = FileManager.default
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 7)
        try layers.setGenerated(.frontend, keypath: "style/color_scheme", value: "rimelingo_light")
        try fm.createDirectory(at: paths.stagingDir, withIntermediateDirectories: true)
        let untouched = paths.builtConfig("untouched.schema")
        try "schema: {}\n".write(to: untouched, atomically: true, encoding: .utf8)
        // prepareForDeploy returns the dirty config IDs sorted.
        let expected = ["default", "rimelingo"]

        // A failed deploy may leave partial output. Each retry must invalidate it,
        // even when the composed shims have not changed since the previous attempt.
        for _ in 0..<2 {
            for configID in expected {
                try "partial: true\n".write(to: paths.builtConfig(configID), atomically: true, encoding: .utf8)
            }
            #expect(try layers.prepareForDeploy() == expected)
            #expect(fm.fileExists(atPath: layers.deployingListURL.path))
            #expect(layers.dirtyTargets() == Set(expected))
            for configID in expected {
                #expect(!fm.fileExists(atPath: paths.builtConfig(configID).path))
            }
            #expect(fm.fileExists(atPath: untouched.path))
        }

        layers.markDeployed()
        #expect(!fm.fileExists(atPath: layers.deployingListURL.path))
        #expect(layers.dirtyTargets().isEmpty)
        #expect(try layers.prepareForDeploy().isEmpty)
        layers.markDeployed() // Acknowledging an already clean workspace is harmless.
        #expect(layers.dirtyTargets().isEmpty)
    }

    @Test func editDuringDeployOutlivesItsAcknowledgement() throws {
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 7)
        #expect(try layers.prepareForDeploy() == ["default"])
        // The user changes the same target again while librime is still building.
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 9)
        layers.markDeployed()
        #expect(layers.dirtyTargets() == ["default"])
        #expect(try layers.prepareForDeploy() == ["default"])
    }

    @Test func failedPreparationPreservesDirtyTargetsAndBuiltOutput() throws {
        let fm = FileManager.default
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 7)
        try fm.createDirectory(at: paths.stagingDir, withIntermediateDirectories: true)
        let built = paths.builtConfig("default")
        let previous = "menu: {page_size: 5}\n"
        try previous.write(to: built, atomically: true, encoding: .utf8)
        try "patch: [unclosed\n".write(to: layers.importedURL(.default), atomically: true, encoding: .utf8)

        #expect(throws: (any Error).self) { try layers.prepareForDeploy() }
        #expect(fm.fileExists(atPath: layers.dirtyListURL.path))
        #expect(layers.dirtyTargets() == ["default"])
        #expect(try String(contentsOf: built, encoding: .utf8) == previous)
    }

    @Test func foreignCustomFileIsBackedUpNotDeleted() throws {
        try FileManager.default.createDirectory(at: paths.importedDir, withIntermediateDirectories: true)
        try "patch: {a: 1}\n".write(to: layers.importedURL(.default), atomically: true, encoding: .utf8)
        try "patch: {b: 2}\n".write(to: layers.shimURL(.default), atomically: true, encoding: .utf8)
        try layers.installShim(.default)
        let backups = FileManager.default.enumerator(atPath: paths.rimelingoDir.appendingPathComponent("backup").path)?.allObjects as? [String] ?? []
        #expect(backups.contains { $0.hasSuffix("default.custom.yaml") })
        #expect(try String(contentsOf: layers.importedURL(.default), encoding: .utf8).contains("b: 2"))
    }

    @Test func worksWithoutImportedLayer() throws {
        try layers.setGenerated(.default, keypath: "menu/page_size", value: 7)
        try layers.setGenerated(.default, keypath: "ascii_composer/switch_key", value: .map([.init("Shift_L", "commit_code")]))
        let built = try deploy()
        #expect(built.value(at: "menu/page_size")?.intValue == 7)
        // Sibling keys of patched keypaths must survive.
        #expect(built.value(at: "menu/alternative_select_keys")?.stringValue == "123456789")
        #expect(built.value(at: "switcher/hotkeys")?.listValue?.count == 1)
        #expect(built.value(at: "ascii_composer/switch_key/Shift_L")?.stringValue == "commit_code")
        #expect(layers.managedTargets() == [.default])
    }
}
