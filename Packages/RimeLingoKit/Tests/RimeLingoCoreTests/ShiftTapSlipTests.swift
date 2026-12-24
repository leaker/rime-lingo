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

    // MARK: English mode: asked while the key is still in hand

    /// Shift down at 100, one letter `key` seconds later, in English mode.
    private func watch(key: Double, keysym: Int32 = 0x4e, shiftOnly: Bool = true, isRepeat: Bool = false,
                       isEnglish: Bool = true, isComposing: Bool = false,
                       before: (inout ShiftTapSlip) -> Void = { _ in }) -> ShiftTapSlip.Watch? {
        var slip = ShiftTapSlip()
        before(&slip)
        slip.shiftPressed(at: 100)
        slip.keyPressed(at: 100 + key)
        return slip.watch(keysym: keysym, shiftOnly: shiftOnly, isRepeat: isRepeat, isEnglish: isEnglish,
                          isComposing: isComposing, keyCode: 45)
    }

    /// The two slipped taps measured in English mode: the letter 96 ms into the hold.
    @Test func aLetterATapsLengthIntoTheHoldIsWatched() throws {
        let found = try #require(watch(key: 0.096))
        #expect(found.letter == ShiftTapSlip.Letter(character: "n", keyCode: 45))
        #expect(found.keyAt == 100.096)
        #expect(abs(found.deadline - (100.096 + ShiftTapSlip.englishSlip)) < 1e-9)
    }

    @Test func aCapitalWhateverHappensNextIsNotWatched() {
        #expect(watch(key: 0.096, shiftOnly: false) == nil) // Caps Lock or another modifier
        #expect(watch(key: 0.096, isRepeat: true) == nil)
        #expect(watch(key: 0.096, isEnglish: false) == nil) // Chinese mode asks at the release
        #expect(watch(key: 0.096, isComposing: true) == nil)
        #expect(watch(key: 0.096, keysym: 0x3f) == nil) // ?
        #expect(watch(key: 0.096, keysym: 0x6e) == nil) // lower case
        #expect(watch(key: 0.016) == nil) // pressed together with Shift
        #expect(watch(key: 0.029) == nil)
        #expect(watch(key: 0.031) != nil)
        #expect(watch(key: 0.250) == nil) // Shift held: not a tap any more
    }

    /// The window never reaches past the longest tap.
    @Test func theDeadlineStopsAtTheLongestTap() throws {
        let found = try #require(watch(key: 0.195))
        #expect(abs(found.deadline - (100 + ShiftTapSlip.longestTap)) < 1e-9)
    }

    @Test func onlyTheFirstKeyOfTheHoldIsWatched() {
        var slip = ShiftTapSlip()
        slip.shiftPressed(at: 100)
        slip.keyPressed(at: 100.06)
        slip.keyPressed(at: 100.09)
        #expect(slip.watch(keysym: 0x4e, shiftOnly: true, isRepeat: false, isEnglish: true,
                           isComposing: false, keyCode: 45) == nil)
        var none = ShiftTapSlip()
        none.keyPressed(at: 100.06) // no lone Shift press being followed
        #expect(none.watch(keysym: 0x4e, shiftOnly: true, isRepeat: false, isEnglish: true,
                           isComposing: false, keyCode: 45) == nil)
    }

    /// 20 of the 28 capitals typed on purpose came right after the tap that switched to
    /// English (the first word of the English text), the closest 17 ms ahead of the release.
    @Test func theFirstKeyAfterSwitchingToEnglishIsACapital() {
        #expect(watch(key: 0.077, before: { $0.switchedToEnglish() }) == nil)
        // Something typed since: the next Shift+letter is watched again.
        #expect(watch(key: 0.077, before: { $0.switchedToEnglish(); $0.keyPressed(at: 99) }) != nil)
        // The tap that switched ends its own hold without forgetting it has switched.
        #expect(watch(key: 0.077, before: {
            $0.shiftPressed(at: 98)
            _ = $0.shiftReleased(at: 98.08)
            $0.switchedToEnglish()
        }) == nil)
    }

    /// A clock that starts at `start` and moves on by what is waited, with Shift coming up
    /// at `up`.
    private func look(start: Double, deadline: Double, up: Double?) -> (ShiftTapSlip.Look, waited: Double) {
        var time = start
        let found = ShiftTapSlip.look(until: deadline, now: { time },
                                      shiftIsDown: { up.map { time < $0 } ?? true }, wait: { time += $0 })
        return (found, time - start)
    }

    @Test func shiftAlreadyUpIsASlippedTapAtOnce() {
        let (found, waited) = look(start: 100.005, deadline: 100.016, up: 100.004)
        #expect(found == .up)
        #expect(waited == 0)
    }

    @Test func shiftComingUpBeforeTheDeadlineIsASlippedTap() {
        let (found, waited) = look(start: 100.003, deadline: 100.016, up: 100.0095)
        #expect(found == .up)
        #expect(waited < 0.0081)
    }

    /// The capitals typed on purpose: Shift up 17 ms and more behind the letter.
    @Test func shiftStillDownAtTheDeadlineIsACapital() {
        let (found, waited) = look(start: 100.003, deadline: 100.016, up: 100.0185)
        #expect(found == .down)
        #expect(waited < 0.0135)
        #expect(look(start: 100.003, deadline: 100.016, up: nil).0 == .down)
    }

    /// Handled late: Shift being up no longer says when it came up.
    @Test func aFirstLookPastTheDeadlineDoesNotGuess() {
        #expect(look(start: 100.030, deadline: 100.016, up: 100.004) == (.late, waited: 0))
        // Just past it still counts, up or down.
        #expect(look(start: 100.017, deadline: 100.016, up: 100.004).0 == .up)
        #expect(look(start: 100.017, deadline: 100.016, up: nil) == (.down, waited: 0))
    }

    /// A key stamped ahead of the clock is not waited for.
    @Test func aDeadlineFarOffIsNotWaitedFor() {
        #expect(look(start: 50, deadline: 100.016, up: nil) == (.late, waited: 0))
    }

    /// A wait that overruns ends the look without one more reading.
    @Test func anOverrunWaitEndsAsACapital() {
        var time = 100.003
        let found = ShiftTapSlip.look(until: 100.016, now: { time }, shiftIsDown: { true }, wait: { _ in time += 0.5 })
        #expect(found == .down)
    }
}
