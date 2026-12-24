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
        #expect(hold(key: 0.060, up: 0.029)?.retype == h)
        #expect(hold(key: 0.060, up: 0.031)?.retype == nil)
    }

    /// Shift and the letter go down together (a chord, a one-shot Shift, a key macro):
    /// a capital, however quickly Shift comes up.
    @Test func aLetterPressedWithShiftIsACapital() {
        #expect(hold(key: 0.001, up: 0.001)?.retype == nil)
        #expect(hold(key: 0.005, up: 0.020)?.retype == nil)
        #expect(hold(key: 0.016, up: 0.025)?.retype == nil)
        #expect(hold(key: 0.029, up: 0.010)?.retype == nil)
        #expect(hold(key: 0.031, up: 0.010)?.retype == h)
    }

    /// What the caller may take back: Shift+letter in Chinese mode that became a
    /// composition of that one capital.
    @Test func onlyACapitalThatIsTheWholeCompositionCanBeTakenBack() {
        func letter(keysym: Int32 = 0x48, shiftOnly: Bool = true, isRepeat: Bool = false, handled: Bool = true,
                    wasChinese: Bool = true, wasComposing: Bool = false, input: String = "H") -> ShiftTapSlip.Letter? {
            ShiftTapSlip.letter(keysym: keysym, shiftOnly: shiftOnly, isRepeat: isRepeat, handled: handled,
                                wasChinese: wasChinese, wasComposing: wasComposing, input: input, keyCode: 4)
        }
        #expect(letter() == h)
        #expect(letter(shiftOnly: false) == nil)            // Caps Lock on, or ⌃⇧H
        #expect(letter(isRepeat: true) == nil)
        #expect(letter(handled: false) == nil)              // the speller leaves capitals to the app
        #expect(letter(wasChinese: false) == nil)           // a capital typed in English mode
        #expect(letter(wasComposing: true) == nil)
        #expect(letter(input: "nihaoH") == nil)
        #expect(letter(input: "") == nil)                   // committed at once
        #expect(letter(keysym: 0x68) == nil)                // lower case: Shift was not part of it
        #expect(letter(keysym: 0x3f, input: "?") == nil)    // Shift+/ is punctuation typed on purpose
        #expect(letter(keysym: 0x5a, input: "Z")?.character == "z")
    }

    /// Capitals typed on purpose in Chinese mode: Shift stayed down 46 ms and more.
    @Test func aLaterReleaseIsACapitalTypedOnPurpose() {
        #expect(hold(key: 0.087, up: 0.046)?.retype == nil)
        #expect(hold(key: 0.072, up: 0.040)?.retype == nil)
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
