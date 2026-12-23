/// What the text that replaces a piece of the app's text keeps of it: the white space and
/// line breaks around it. Translators and AI actions work on the trimmed text, and a
/// paragraph selected with its line break must not pull the next one up.
public enum SurroundingWhitespace {
    /// `result` with the leading and trailing white space of `original` in place of its own.
    public static func keeping(of original: String, around result: String) -> String {
        let leading = original.prefix(while: \.isWhitespace)
        let trailing = original.dropFirst(leading.count).reversed().prefix(while: \.isWhitespace).reversed()
        let body = result.drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed()
        return String(leading) + String(body) + String(trailing)
    }
}
