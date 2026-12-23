@testable import RimeLingoCore
import Testing

/// A proposed change is read by somebody who knows the settings by their Chinese names.
@Suite struct SettingTextTests {
    @Test func valuesAreNamedAsInSettings() throws {
        let catalog = SettingCatalog.bundled
        #expect(try #require(catalog.setting("ascii_composer.good_old_caps_lock")).text(for: .bool(true)) == "开")
        #expect(try #require(catalog.setting("ascii_composer.caps_lock")).text(for: .string("noop")) == "不处理（交还系统）")
        #expect(try #require(catalog.setting("menu.page_size")).text(for: .int(7)) == "7")
        #expect(try #require(catalog.setting("menu.page_size")).text(for: nil) == "—")
    }
}
