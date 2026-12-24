public import Foundation

/// Tells a Shift tap that slipped past the next letter from Shift+letter typed on purpose.
///
/// Tapping Shift switches Chinese/English when it is released with no key in between.
/// Typing on at speed, the first letter of the English word can go down a few
/// milliseconds before Shift comes up: librime then sees Shift+letter, cancels the tap
/// and starts a composition with a capital. Key-ups never reach an input method, so the
/// only evidence is timing: the letter is the one key of a short hold, and Shift comes up
/// right behind it.
///
/// In a few days of typing logs (times as handled, so slightly short of the keyboard's),
/// the release followed the letter by 9 and 16 ms in the slipped taps and by 46 ms or
/// more in capitals typed on purpose while in Chinese mode. The letter of a slipped tap
/// also arrives a tap's length after Shift went down (64 and 96 ms): Shift and a letter
/// pressed together are a capital, however short the hold.
///
/// In Chinese mode the capital is still the input method's own composition when Shift comes
/// up, so the question is asked then (`shiftReleased`). In English mode the capital belongs
/// to the application the moment the key is handed back, so it is asked while the key is
/// still in hand (`watch`, `look`): the caller reads the keyboard for a few milliseconds to
/// see whether Shift is already up. Capitals typed on purpose are closer there: 17 ms and
/// up right after the tap that switched to English (the first word of the English text),
/// 24 ms and up later on, against 4 and 9 ms in the slipped taps. Hence a shorter window,
/// and no question at all for the first key after switching to English.
///
/// Pure state, fed with the times the events happened at the keyboard. A caller that
/// cannot tell when an event happened cancels instead of guessing.
public struct ShiftTapSlip: Sendable, Equatable {
    /// Longest gap from the letter going down to Shift coming up that reads as a slip.
    public static let slip: TimeInterval = 0.030
    /// The letter of a slipped tap comes at least this long after Shift went down.
    public static let earliestLetter: TimeInterval = 0.030
    /// A Shift held longer than this was not a tap.
    public static let longestTap: TimeInterval = 0.200
    /// English mode: the gap from the letter going down to Shift being seen up.
    public static let englishSlip: TimeInterval = 0.016
    /// A look this much past the deadline still counts: a wait rarely ends on the dot.
    public static let lateLook: TimeInterval = 0.002

    /// The letter typed under Shift, as it would have been typed after the tap.
    public struct Letter: Sendable, Equatable {
        public var character: Character
        public var keyCode: UInt16

        public init(character: Character, keyCode: UInt16) {
            self.character = character
            self.keyCode = keyCode
        }
    }

    /// One Shift hold that had keys in it, for the debug log and the decision.
    public struct Release: Sendable, Equatable {
        /// Shift down to Shift up.
        public var held: TimeInterval
        /// Keys pressed while Shift was down.
        public var keys: Int
        /// The last of those keys to Shift up.
        public var sinceKey: TimeInterval?
        /// The letter to type again in lower case after switching, when this was a slip.
        public var retype: Letter?
    }

    /// The letter of a Shift+letter press that can still be taken back: typed in Chinese
    /// mode with nothing being composed, and accepted by the engine as a composition of
    /// that one capital. Nil for anything else: a repeat, another modifier or Caps Lock,
    /// a symbol, or a scheme whose speller leaves capitals to the application.
    public static func letter(keysym: Int32, shiftOnly: Bool, isRepeat: Bool, handled: Bool,
                              wasChinese: Bool, wasComposing: Bool, input: String, keyCode: UInt16) -> Letter? {
        guard shiftOnly, !isRepeat, handled, wasChinese, !wasComposing,
              (0x41...0x5a).contains(keysym), let scalar = UnicodeScalar(UInt32(keysym)),
              input == String(Character(scalar)) else { return nil }
        return Letter(character: Character(String(scalar).lowercased()), keyCode: keyCode)
    }

    /// A Shift+letter press in English mode that is a slipped tap if Shift is up by `deadline`.
    public struct Watch: Sendable, Equatable {
        public var letter: Letter
        /// When the letter went down.
        public var keyAt: TimeInterval
        /// Keyboard time by which Shift has to be up.
        public var deadline: TimeInterval
    }

    /// What `look` found.
    public enum Look: String, Sendable, Equatable {
        /// Shift was up in time: a slipped tap.
        case up
        /// Shift was still down at the deadline: a capital.
        case down
        /// The first look came after the deadline, when Shift being up says nothing about
        /// when it came up, or the key's time is ahead of the clock: left as a capital.
        case late
    }

    private var pressedAt: TimeInterval?
    private var keys = 0
    private var lastKeyAt: TimeInterval?
    private var letter: Letter?
    /// A tap has just switched to English and nothing has been typed since. Outlives the hold.
    private var enteredEnglish = false
    /// The one key of this hold is the first key typed since that tap.
    private var firstKeyInEnglish = false

    public init() {}

    private mutating func endHold() {
        pressedAt = nil
        keys = 0
        lastKeyAt = nil
        letter = nil
        firstKeyInEnglish = false
    }

    /// Shift went down with no other modifier.
    public mutating func shiftPressed(at time: TimeInterval) {
        endHold()
        pressedAt = time
    }

    /// Any key went down. More than one, or one that `retypable` is not called for, makes
    /// the hold a chord.
    public mutating func keyPressed(at time: TimeInterval) {
        let first = enteredEnglish
        enteredEnglish = false
        guard pressedAt != nil else { return }
        keys += 1
        lastKeyAt = time
        letter = nil
        firstKeyInEnglish = first && keys == 1
    }

    /// A lone Shift tap has just switched to English. The next key, if it is a capital,
    /// opens the English text and is never read as a tap back to Chinese.
    public mutating func switchedToEnglish() {
        enteredEnglish = true
    }

    /// English mode, asked about the key just reported while it can still be kept from the
    /// application. Nil for a capital whatever happens next: another modifier or Caps Lock,
    /// a repeat, a symbol, a composition under way, Shift and the letter pressed together,
    /// a Shift already held longer than a tap, or the first key since the switch to English.
    public func watch(keysym: Int32, shiftOnly: Bool, isRepeat: Bool, isEnglish: Bool,
                      isComposing: Bool, keyCode: UInt16) -> Watch? {
        guard shiftOnly, !isRepeat, isEnglish, !isComposing, !firstKeyInEnglish,
              (0x41...0x5a).contains(keysym), let scalar = UnicodeScalar(UInt32(keysym)),
              let pressedAt, let keyAt = lastKeyAt, keys == 1,
              keyAt - pressedAt >= Self.earliestLetter else { return nil }
        let deadline = min(keyAt + Self.englishSlip, pressedAt + Self.longestTap)
        guard deadline > keyAt else { return nil }
        return Watch(letter: Letter(character: Character(String(scalar).lowercased()), keyCode: keyCode),
                     keyAt: keyAt, deadline: deadline)
    }

    /// Reads the keyboard until Shift is up or the deadline passes. The clock, the keyboard
    /// and the wait are the caller's, so this stays pure.
    public static func look(until deadline: TimeInterval, now: () -> TimeInterval,
                            shiftIsDown: () -> Bool, wait: (TimeInterval) -> Void) -> Look {
        var looked = false
        // A deadline further off than the whole window: the key's time and this clock do
        // not agree, and waiting for it could take any length of time.
        guard deadline - now() <= Self.englishSlip else { return .late }
        while true {
            let time = now()
            if time > deadline + Self.lateLook { return looked ? .down : .late }
            looked = true
            if !shiftIsDown() { return .up }
            if time >= deadline { return .down }
            wait(min(deadline - time, 0.001))
        }
    }

    /// The key just reported was a plain letter that the caller can still take back: it is
    /// the whole composition and nothing has reached the application.
    public mutating func retypable(_ letter: Letter) {
        guard pressedAt != nil, keys == 1 else { return }
        self.letter = letter
    }

    /// Shift came up. Nil when no lone Shift press was being followed.
    public mutating func shiftReleased(at time: TimeInterval) -> Release? {
        defer { endHold() }
        guard let pressedAt else { return nil }
        let held = time - pressedAt
        let sinceKey = lastKeyAt.map { time - $0 }
        var release = Release(held: held, keys: keys, sinceKey: sinceKey, retype: nil)
        if let letter, let sinceKey, keys == 1, held <= Self.longestTap,
           sinceKey >= 0, sinceKey <= Self.slip, held - sinceKey >= Self.earliestLetter {
            release.retype = letter
        }
        return release
    }

    /// Another modifier joined, the field changed or the context turned secure.
    public mutating func cancel() {
        self = ShiftTapSlip()
    }
}
