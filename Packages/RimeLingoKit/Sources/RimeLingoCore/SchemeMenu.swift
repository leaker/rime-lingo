/// The lines of the input menu that switch between the enabled schemes, as the scheme
/// selector does for those who know its shortcut.
public struct SchemeMenuEntry: Sendable, Equatable {
    public let id: String
    public let title: String
    /// The scheme being typed with.
    public let checked: Bool

    public init(id: String, title: String, checked: Bool) {
        self.id = id
        self.title = title
        self.checked = checked
    }

    /// Every enabled scheme in the list's order; nothing when there is nothing to switch to.
    public static func entries(enabled: [(id: String, name: String)], current: String?) -> [SchemeMenuEntry] {
        guard enabled.count > 1 else { return [] }
        return enabled.map { .init(id: $0.id, title: $0.name.isEmpty ? $0.id : $0.name, checked: $0.id == current) }
    }
}
