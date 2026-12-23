/// How long a passing notice stays on screen: a word flashes by, a sentence with something
/// to do in it can be read to the end.
public enum ReadingTime {
    public static func of(_ text: String) -> Duration {
        .milliseconds(min(max(900, 300 + text.count * 130), 4500))
    }
}
