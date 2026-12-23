/// The name of an AI action together with the beginning of the text it works on, so the
/// panel says which text that is (it may be the word that was just put in for the action).
public enum ActionTitle {
    static let excerptLength = 10

    public static func text(action: String, source: String) -> String {
        let line = source.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !line.isEmpty else { return action }
        let excerpt = line.count > excerptLength ? String(line.prefix(excerptLength)) + "…" : line
        return "\(action)「\(excerpt)」"
    }
}
