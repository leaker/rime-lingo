import Foundation
@testable import RimeLingoCore
import Testing

struct SettingsStoreTests {
    let paths: RimeLingoPaths
    let catalog: SettingCatalog

    init() throws {
        paths = RimeLingoPaths(userDataDir: FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-store-\(UUID().uuidString)"))
        try FileManager.default.createDirectory(at: paths.stagingDir, withIntermediateDirectories: true)
        try """
        schema_list:
          - schema: rime_ice
        menu:
          page_size: 9
        """.write(to: paths.builtConfig("default"), atomically: true, encoding: .utf8)
        try """
        speller:
          algebra:
            - erase/^xx$/
            - abbrev/^([a-z]).+$/$1/
        """.write(to: paths.builtConfig("rime_ice.schema"), atomically: true, encoding: .utf8)
        let json = """
        {"version":1,"groups":[{"id":"general","title":"输入习惯"}],"settings":[
          {"id":"menu.page_size","group":"general","title":"候选词个数","file":"default","keypath":"menu/page_size","type":"int","min":1,"max":10,"default":5},
          {"id":"spelling.fuzzy.l_n","group":"spelling","title":"l ⇄ n","file":"schema","keypath":"speller/algebra","type":"bool","algebra":["derive/^l/n/","derive/^n/l/"]},
          {"id":"spelling.fuzzy.zh_z","group":"spelling","title":"zh → z","file":"schema","keypath":"speller/algebra","type":"bool","algebra":["derive/^([zcs])h/$1/"]},
          {"id":"spelling.jianpin","group":"spelling","title":"超级简拼","file":"schema","keypath":"speller/algebra","type":"bool","algebra":["erase/^m$/","abbrev/^([a-z]).+$/$1/"]}
        ]}
        """
        catalog = try JSONDecoder().decode(SettingCatalog.self, from: Data(json.utf8))
    }

    /// Bindings written by hand, `send: 2` and the keys in another order, are the same ones.
    @Test func handWrittenBindingsCountAsTheSwitch() throws {
        let catalog = SettingCatalog.bundled
        let store = SettingsStore(paths: paths, catalog: catalog)
        let setting = try #require(catalog.setting("keys.select_second_third"))
        #expect(store.value(for: setting) == false)
        try """
        key_binder:
          bindings:
            - {accept: semicolon, send: 2, when: has_menu}
            - {when: has_menu, accept: apostrophe, send: 3}
            - {when: composing, accept: Tab, send: Right}
        """.write(to: paths.builtConfig("default"), atomically: true, encoding: .utf8)
        #expect(store.value(for: setting) == true)
        try store.set(false, for: setting)
        #expect(store.list(target: .default, keypath: "key_binder/bindings").count == 1)
    }

    /// 以词定字 and [ ] paging both want the brackets; the one changed last wins (#13).
    @Test func bracketPagingAndSelectCharacterKeysYieldToEachOther() throws {
        let catalog = SettingCatalog.bundled
        let store = SettingsStore(paths: paths, catalog: catalog)
        let first = catalog.setting("key_binder.select_first_character")!
        let last = catalog.setting("key_binder.select_last_character")!
        let paging = catalog.setting("keys.paging_brackets")!
        #expect(store.value(for: first) == "bracketleft")
        #expect(store.value(for: paging) == false)

        // Keys can be cleared outright, and the empty key reaches the built YAML.
        try store.set("", for: last)
        #expect(store.value(for: last) == "")
        try store.reset(last)
        #expect(store.value(for: last) == "bracketright")

        try store.set(true, for: paging)
        #expect(store.value(for: paging) == true)
        #expect(store.value(for: first) == "")
        #expect(store.value(for: last) == "")

        // A non-bracket key coexists with bracket paging.
        try store.set("grave", for: last)
        #expect(store.value(for: paging) == true)

        // Recording a bracket again turns bracket paging off; so does a reset to [.
        try store.set("bracketleft", for: first)
        #expect(store.value(for: paging) == false)
        try store.set(true, for: paging)
        #expect(store.value(for: first) == "")
        // After a deploy build/ holds the cleared key; a reset must still restore [.
        try """
        key_binder:
          select_first_character: ""
          select_last_character: grave
        """.write(to: paths.builtConfig("default"), atomically: true, encoding: .utf8)
        try store.reset(first)
        #expect(!store.isCustomized(first))
        #expect(store.value(for: paging) == false)
        #expect(store.value(for: last) == "grave")
    }

    @Test func readsDeployedValuesAndSchemas() throws {
        let store = SettingsStore(paths: paths, catalog: catalog)
        #expect(store.enabledSchemas() == ["rime_ice"])
        #expect(store.value(for: catalog.setting("menu.page_size")!) == 9)
        #expect(store.value(for: catalog.setting("spelling.fuzzy.l_n")!) == false)
    }

    @Test func writesScalarIntoGeneratedLayer() throws {
        let store = SettingsStore(paths: paths, catalog: catalog)
        let setting = catalog.setting("menu.page_size")!
        try store.set(5, for: setting)
        #expect(store.value(for: setting) == 5)
        #expect(store.isCustomized(setting))
        #expect(throws: SettingsStore.WriteError.self) { try store.set(42, for: setting) }
        try store.reset(setting)
        #expect(store.value(for: setting) == 9)
    }

    @Test func togglesAlgebraRulesBeforeAbbreviations() throws {
        let store = SettingsStore(paths: paths, catalog: catalog)
        let fuzzy = catalog.setting("spelling.fuzzy.l_n")!
        try store.set(true, for: fuzzy)
        #expect(store.algebra(target: .schema("rime_ice")) == ["erase/^xx$/", "derive/^l/n/", "derive/^n/l/", "abbrev/^([a-z]).+$/$1/"])
        #expect(store.value(for: fuzzy) == true)
        try store.set(false, for: fuzzy)
        #expect(store.algebra(target: .schema("rime_ice")) == ["erase/^xx$/", "abbrev/^([a-z]).+$/$1/"])
    }

    @Test func togglesAlgebraRulesBeforeDoublePinyinTransforms() throws {
        // Double-pinyin schemas have no abbrev rule; variants must still precede the xform/xlit
        // that turn full pinyin into keys, or they never match (#9).
        try """
        speller:
          algebra:
            - erase/^xx$/
            - derive/^([jqxy])u$/$1v/
            - xform/^zh/Ⓥ/
            - xlit/Ⓥ/v/
        """.write(to: paths.builtConfig("double_pinyin_flypy.schema"), atomically: true, encoding: .utf8)
        let store = SettingsStore(paths: paths, catalog: catalog)
        try store.set(true, for: catalog.setting("spelling.fuzzy.l_n")!, schemaID: "double_pinyin_flypy")
        #expect(store.algebra(target: .schema("double_pinyin_flypy")) == [
            "erase/^xx$/", "derive/^([jqxy])u$/$1v/", "derive/^l/n/", "derive/^n/l/", "xform/^zh/Ⓥ/", "xlit/Ⓥ/v/"
        ])
        // Abbreviations still apply to the keys, as before: moving them ahead of the xform
        // would let "z" match both z- and zh- syllables.
        try store.set(true, for: catalog.setting("spelling.jianpin")!, schemaID: "double_pinyin_flypy")
        #expect(store.algebra(target: .schema("double_pinyin_flypy")).suffix(2) == ["erase/^m$/", "abbrev/^([a-z]).+$/$1/"])
    }

    @Test func deployMovesOldVariantsInFrontOfTransforms() throws {
        let store = SettingsStore(paths: paths, catalog: catalog)
        try store.layers.setGenerated(.schema("double_pinyin_flypy"), keypath: "speller/algebra", value: .list([
            "erase/^xx$/", "xform/^zh/Ⓥ/", "xlit/Ⓥ/v/", "derive/^n/l/", "abbrev/^([a-z]).+$/$1/"
        ]))
        store.layers.migrateSpellingVariants(catalog: catalog)
        let patch = try store.layers.generatedPatch(.schema("double_pinyin_flypy"))
        #expect(patch.first { $0.key == "speller/algebra" }?.value == .list([
            "erase/^xx$/", "derive/^n/l/", "xform/^zh/Ⓥ/", "xlit/Ⓥ/v/", "abbrev/^([a-z]).+$/$1/"
        ]))
    }

    @Test func repairsVariantsWrittenAfterDoublePinyinTransforms() throws {
        try """
        speller:
          algebra:
            - erase/^xx$/
            - xform/^zh/Ⓥ/
            - xlit/Ⓥ/v/
        """.write(to: paths.builtConfig("double_pinyin_flypy.schema"), atomically: true, encoding: .utf8)
        let store = SettingsStore(paths: paths, catalog: catalog)
        // What 0.1.6 wrote: the variants appended after the transforms.
        try store.layers.setGenerated(.schema("double_pinyin_flypy"), keypath: "speller/algebra", value: .list([
            "erase/^xx$/", "xform/^zh/Ⓥ/", "xlit/Ⓥ/v/", "derive/^l/n/", "derive/^n/l/"
        ]))
        try store.set(true, for: catalog.setting("spelling.fuzzy.zh_z")!, schemaID: "double_pinyin_flypy")
        #expect(store.algebra(target: .schema("double_pinyin_flypy")) == [
            "erase/^xx$/", "derive/^([zcs])h/$1/", "derive/^l/n/", "derive/^n/l/", "xform/^zh/Ⓥ/", "xlit/Ⓥ/v/"
        ])
    }

    /// The ` switch writes default.yaml; a schema with its own mapping (Wanxiang) is out of its reach.
    @Test func tellsWhenASchemaSetsADefaultSettingItself() throws {
        let store = SettingsStore(paths: paths, catalog: .bundled)
        let grave = try #require(store.catalog.setting("punctuator.grave"))
        let backtick = "punctuator:\n  half_shape:\n    \"`\": \"`\"\n"
        try ("schema_list:\n  - schema: rime_ice\n" + backtick).write(to: paths.builtConfig("default"), atomically: true, encoding: .utf8)
        try backtick.write(to: paths.builtConfig("rime_ice.schema"), atomically: true, encoding: .utf8)
        try "punctuator:\n  half_shape:\n    \"`\": [\"`\", \"```\"]\n".write(to: paths.builtConfig("wanxiang.schema"), atomically: true, encoding: .utf8)
        try "speller: {}\n".write(to: paths.builtConfig("radical_pinyin.schema"), atomically: true, encoding: .utf8)
        #expect(store.value(for: grave) == "`")
        #expect(store.schemaSetsItself(grave) == false)
        #expect(store.schemaSetsItself(grave, schemaID: "wanxiang"))
        // No punctuation at all is not a mapping of its own.
        #expect(store.schemaSetsItself(grave, schemaID: "radical_pinyin") == false)
        #expect(store.schemaSetsItself(try #require(store.catalog.setting("spelling.jianpin")), schemaID: "wanxiang") == false)
    }

    @Test func roundTripsYAMLWithQuoting() throws {
        let value: ConfigValue = .map([
            .init("patch", .map([
                .init("menu/page_size", 5),
                .init("style/font_face", "PingFang SC"),
                .init("punctuator/half_shape/,", "，"),
                .init("key", "true"),
                .init("list", ["derive/^([zcs])h/$1/", "0x1234"])
            ]))
        ])
        let yaml = try value.yamlString()
        #expect(try ConfigValue.parse(yaml: yaml) == value)
    }

    @Test func theShippedSchemeListIsKnownUntilSomeoneSetsIt() throws {
        let store = SettingsStore(paths: paths, catalog: catalog)
        let layers = ConfigLayers(paths: paths)
        #expect(store.usesShippedSchemaList())
        // Other settings leave the list alone.
        try layers.setGenerated(.default, keypath: "menu/page_size", value: .int(7))
        #expect(store.usesShippedSchemaList())
        try store.setEnabledSchemas(["rime_ice"])
        #expect(!store.usesShippedSchemaList())
        try layers.setGenerated(.default, keypath: "schema_list", value: nil)
        #expect(store.usesShippedSchemaList())

        // An import that only adds one scheme has edited it as well.
        let imported = layers.importedURL(.default)
        try FileManager.default.createDirectory(at: imported.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "patch:\n  schema_list/+:\n    - schema: wubi86\n".write(to: imported, atomically: true, encoding: .utf8)
        #expect(!store.usesShippedSchemaList())
        // A layer that cannot be read may hold a list.
        try "patch: [".write(to: imported, atomically: true, encoding: .utf8)
        #expect(!store.usesShippedSchemaList())
        try FileManager.default.removeItem(at: imported)
        #expect(store.usesShippedSchemaList())

        // A patch written by hand that no deploy has taken in yet.
        try "patch:\n  schema_list:\n    - schema: wubi86\n".write(to: layers.shimURL(.default), atomically: true, encoding: .utf8)
        #expect(!store.usesShippedSchemaList())
        try FileManager.default.removeItem(at: layers.shimURL(.default))

        // The user's own default.yaml goes before the shipped one.
        let own = paths.userDataDir.appendingPathComponent("default.yaml")
        try "schema_list:\n  - schema: wubi86\n".write(to: own, atomically: true, encoding: .utf8)
        #expect(!store.usesShippedSchemaList())
    }

    @Test func theSchemeInUseIsReadFromWhatLibrimeRemembers() throws {
        let store = SettingsStore(paths: paths, catalog: catalog)
        #expect(store.schemaInUse() == nil)
        try "var:\n  previously_selected_schema: double_pinyin_flypy\n"
            .write(to: paths.userDataDir.appendingPathComponent("user.yaml"), atomically: true, encoding: .utf8)
        #expect(store.schemaInUse() == "double_pinyin_flypy")
    }
}

@Suite struct MissingSchemeNoteTests {
    @Test func onlySuggestsRemovingWhenAnotherSchemeStays() {
        #expect(SchemaInfo.missingFileNote(enabledCount: 2).contains("从列表移除"))
        #expect(SchemaInfo.missingFileNote(enabledCount: 1).contains("先启用下面的另一个方案"))
    }
}
