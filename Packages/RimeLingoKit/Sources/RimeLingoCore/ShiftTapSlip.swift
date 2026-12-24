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
/// more in capitals typed on purpose while in Chinese mode. In English mode capitals at
/// the start of a word overlap that range entirely (6 ms and up), which is why the caller
/// only asks while in Chinese mode and only for a letter that is still its own composition.
/// The letter of a slipped tap also arrives a tap's length after Shift went down (64 and
/// 96 ms): Shift and a letter pressed together are a capital, however short the hold.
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

    private var pressedAt: TimeInterval?
    private var keys = 0
    private var lastKeyAt: TimeInterval?
    private var letter: Letter?

    public init() {}

    /// Shift went down with no other modifier.
    public mutating func shiftPressed(at time: TimeInterval) {
        self = ShiftTapSlip()
        pressedAt = time
    }

    /// Any key went down. More than one, or one that `retypable` is not called for, makes
    /// the hold a chord.
    public mutating func keyPressed(at time: TimeInterval) {
        guard pressedAt != nil else { return }
        keys += 1
        lastKeyAt = time
        letter = nil
    }

    /// The key just reported was a plain letter that the caller can still take back: it is
    /// the whole composition and nothing has reached the application.
    public mutating func retypable(_ letter: Letter) {
        guard pressedAt != nil, keys == 1 else { return }
        self.letter = letter
    }

    /// Shift came up. Nil when no lone Shift press was being followed.
    public mutating func shiftReleased(at time: TimeInterval) -> Release? {
        defer { self = ShiftTapSlip() }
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
