@testable import RimeLingoCore
import Testing

struct ShiftTapSlipTests {
    let h = ShiftTapSlip.Letter(character: "h", keyCode: 4)

    /// Shift down at 0, one letter `key` seconds later, Shift up `up` seconds after that.
    private func hold(key: Double, up: Double, retypable: Bool = true) -> ShiftTapSlip.Release? {
        var slip = ShiftTapSlip()
        slip.shiftPressed(at: 100)
        slip.keyPressed(at: 100 + key)
        if retypable { slip.retypable(h) }
        return slip.shiftReleased(at: 100 + key + up)
    }

    /// The two slipped taps in the measurements: the letter 64 and 96 ms into the hold,
    /// Shift up 16 and 9 ms behind it.
    @Test func aReleaseRightBehindTheLetterIsASlippedTap() {
        #expect(hold(key: 0.064, up: 0.016)?.retype == h)
        #expect(hold(key: 0.096, up: 0.009)?.retype == h)
        #expect(hold(key: 0.060, up: 0.039)?.retype == h)
        #expect(hold(key: 0.060, up: 0.041)?.retype == nil)
    }

    /// Capitals typed on purpose in Chinese mode: Shift stayed down 46 ms and more.
    @Test func aLaterReleaseIsACapitalTypedOnPurpose() {
        #expect(hold(key: 0.087, up: 0.046)?.retype == nil)
        #expect(hold(key: 0.093, up: 0.081)?.retype == nil)
        #expect(hold(key: 0.037, up: 0.153)?.retype == nil)
    }

    /// Shift held while thinking, then the letter and a quick release: no tap lasts this long.
    @Test func aLongHoldIsNotATap() {
        #expect(hold(key: 0.223, up: 0.010)?.retype == nil)
        #expect(hold(key: 0.374, up: 0.006)?.retype == nil)
    }

    @Test func aKeyTheCallerCannotTakeBackIsLeftAlone() {
        let release = hold(key: 0.064, up: 0.016, retypable: false)
        #expect(release?.retype == nil)
        #expect(release?.keys == 1)
    }

    @Test func twoKeysUnderShiftAreAChord() {
        var slip = ShiftTapSlip()
        slip.shiftPressed(at: 1)
        slip.keyPressed(at: 1.05)
        slip.retypable(h)
        slip.keyPressed(at: 1.07)
        let release = slip.shiftReleased(at: 1.08)
        #expect(release?.keys == 2)
        #expect(release?.retype == nil)
    }

    /// A letter marked before the count says it is alone, or after a second key, does not count.
    @Test func onlyTheSingleKeyOfTheHoldCanBeMarked() {
        var slip = ShiftTapSlip()
        slip.retypable(h)                        // no Shift press being followed
        slip.keyPressed(at: 1)
        #expect(slip.shiftReleased(at: 1.01) == nil)
        slip.shiftPressed(at: 2)
        slip.keyPressed(at: 2.05)
        slip.keyPressed(at: 2.06)
        slip.retypable(h)
        #expect(slip.shiftReleased(at: 2.07)?.retype == nil)
    }

    @Test func aCleanTapReportsNoKeys() {
        var slip = ShiftTapSlip()
        slip.shiftPressed(at: 1)
        let release = slip.shiftReleased(at: 1.08)
        #expect(release?.keys == 0)
        #expect(release?.sinceKey == nil)
        #expect(release?.retype == nil)
    }

    @Test func cancellingForgetsThePress() {
        var slip = ShiftTapSlip()
        slip.shiftPressed(at: 1)
        slip.keyPressed(at: 1.06)
        slip.retypable(h)
        slip.cancel()
        #expect(slip.shiftReleased(at: 1.07) == nil)
    }

    /// Each release ends the hold: the next one starts from nothing.
    @Test func aReleaseDoesNotCarryOver() {
        var slip = ShiftTapSlip()
        slip.shiftPressed(at: 1)
        slip.keyPressed(at: 1.06)
        slip.retypable(h)
        #expect(slip.shiftReleased(at: 1.07)?.retype == h)
        #expect(slip.shiftReleased(at: 1.08) == nil)
    }

    /// Times that run backwards (an event stamped oddly) never read as a slip.
    @Test func timesOutOfOrderAreNotASlip() {
        #expect(hold(key: 0.064, up: -0.010)?.retype == nil)
        #expect(hold(key: -0.300, up: 0.010)?.retype == nil)
    }
}
