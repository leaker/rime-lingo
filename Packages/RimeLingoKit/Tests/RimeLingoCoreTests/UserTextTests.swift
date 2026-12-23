import Foundation
@testable import RimeLingoCore
import Testing

struct UserTextTests {
    @Test func packageErrorsAreSaidInChinese() {
        let errors: [any Error] = [
            PackageError.unknownPackage("x"), PackageError.checksumMismatch(expected: "a", actual: "b"),
            PackageError.downloadFailed("HTTP 500"), PackageUpstream.UpstreamError.http(429),
            PackageUpstream.UpstreamError.malformed("x"), SettingsStore.WriteError.outOfRange("x")
        ]
        for error in errors {
            #expect(userText(error).contains { ("\u{4E00}"..."\u{9FFF}").contains($0) }, "\(error)")
        }
    }

    @Test func ownDescriptionsAreKept() {
        #expect(userText(SubscriptionError.http(404)) == "下载失败（HTTP 404）")
        #expect(userText(YAMLError.invalid("line 3")) == "line 3")
        #expect(userText(UpdateFailure.busy) == UpdateFailure.busy.errorDescription)
    }

    @Test func systemErrorsShowNoDomainAndCode() {
        let errors: [any Error] = [
            URLError(.notConnectedToInternet), CocoaError(.fileWriteOutOfSpace), POSIXError(.EACCES),
            NSError(domain: NSCocoaErrorDomain, code: 4)
        ]
        for error in errors {
            #expect(userText(error) == error.localizedDescription && !userText(error).contains("Domain="))
        }
    }
}
