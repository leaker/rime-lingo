import Foundation
@testable import RimeLingoCore
import Testing

struct LiveResumeTests {
    private let defaults: UserDefaults
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        let name = "LiveResumeTests-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
    }

    @Test func survivesOneRestart() {
        LiveResume.save(.japanese, in: defaults, now: now)
        #expect(LiveResume.take(from: defaults, now: now.addingTimeInterval(5)) == .japanese)
        #expect(LiveResume.take(from: defaults, now: now.addingTimeInterval(6)) == nil)
    }

    @Test func anOldNoteIsDropped() {
        LiveResume.save(.english, in: defaults, now: now)
        #expect(LiveResume.take(from: defaults, now: now.addingTimeInterval(LiveResume.validity + 1)) == nil)
        LiveResume.save(.english, in: defaults, now: now)
        #expect(LiveResume.take(from: defaults, now: now.addingTimeInterval(-60)) == nil)
    }

    @Test func turnedOffTakesTheNoteBack() {
        LiveResume.save(.english, in: defaults, now: now)
        LiveResume.save(nil, in: defaults, now: now)
        #expect(LiveResume.take(from: defaults, now: now) == nil)
    }
}
