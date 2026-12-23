import Foundation
@testable import RimeLingoCore
import Testing

struct BackupResultLineTests {
    private func manifest(frequencies: Bool) -> BackupManager.Manifest {
        var files = ["rime/rimelingo/features.json": "0"]
        if frequencies { files["rime/sync/this-mac/luna.userdb.txt"] = "0" }
        return .init(format: "test", version: 2, created: Date(timeIntervalSince1970: 0), appVersion: nil,
                     includesStats: false, files: files, directories: nil)
    }

    @Test func currentFrequenciesAreAPlainResult() {
        let line = BackupResultLine(fileName: "a.rimelingobackup", manifest: manifest(frequencies: true), refreshed: true, lastSync: nil)
        #expect(!line.isWarning)
        #expect(line.text.hasSuffix("含最新词频"))
    }

    @Test func staleOrMissingFrequenciesAreWarnings() {
        let stale = BackupResultLine(fileName: "a", manifest: manifest(frequencies: true), refreshed: false, lastSync: "昨天")
        #expect(stale.isWarning)
        #expect(stale.text.contains("词频是上次同步时的（昨天）"))
        let none = BackupResultLine(fileName: "a", manifest: manifest(frequencies: false), refreshed: false, lastSync: nil)
        #expect(none.isWarning)
        #expect(none.text.contains("没有词频"))
    }
}
