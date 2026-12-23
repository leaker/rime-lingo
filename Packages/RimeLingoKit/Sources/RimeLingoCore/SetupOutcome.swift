/// What the last page of the first-run guide may say about the settings it wrote.
public enum SetupOutcome: Equatable, Sendable {
    case applying
    case applied
    /// Why not, in the user's words.
    case failed(String)

    /// - `importMissing`: the guide was asked to import Squirrel's setup and there is no sign it did.
    ///   A later successful apply does not make up for that.
    public static func resolve(failure: String?, importMissing: Bool, deploying: Bool, pending: Bool) -> SetupOutcome {
        if deploying { return .applying }
        if importMissing { return .failed("鼠须管的配置没有导入") }
        if let failure { return .failed(failure) }
        return pending ? .applying : .applied
    }
}
