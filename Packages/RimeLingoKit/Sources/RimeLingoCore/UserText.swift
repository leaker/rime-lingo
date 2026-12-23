import Foundation

/// What an error is called on screen. The command-line tool prints the English descriptions
/// of the package errors; Foundation's own are localized by the system.
public func userText(_ error: any Error) -> String {
    switch error {
    case let error as PackageError: error.userText
    case let error as PackageUpstream.UpstreamError: error.userText
    case SettingsStore.WriteError.unknownTarget: "这项设置不适用于当前的输入方案"
    case SettingsStore.WriteError.outOfRange: "超出了允许的范围，没有保存"
    case let error as any LocalizedError: error.errorDescription ?? error.localizedDescription
    // Before CustomStringConvertible: every NSError is one, with its domain and code.
    case is any CustomNSError, is URLError, is CocoaError, is POSIXError: error.localizedDescription
    default:
        if type(of: error) is NSError.Type { error.localizedDescription }
        else { (error as? any CustomStringConvertible)?.description ?? error.localizedDescription }
    }
}

extension PackageError {
    fileprivate var userText: String {
        switch self {
        case .unknownPackage: "这个组件已不再提供"
        case .noDownloadURL: "这个组件没有下载地址"
        case .checksumMismatch: "下载的文件校验不一致，没有安装。请稍后再试"
        case .downloadFailed: "下载失败，请检查网络后再试"
        case .extractionFailed: "下载的文件无法解压，没有安装。请稍后再试"
        case .notInstalled: "没有安装这个组件"
        case let .missingSchemas(ids): "下载的文件里没有需要的输入方案（\(ids.joined(separator: "、"))），没有安装"
        case .latestUnavailable: "暂时查不到新版本，现在的版本保持不变，请稍后再试"
        case let .latestLacksSchemas(version, schemas):
            "最新版 \(version) 里没有方案 \(schemas.joined(separator: "、"))，现在的版本保持不变"
        }
    }
}

extension PackageUpstream.UpstreamError {
    fileprivate var userText: String {
        switch self {
        case .http(403), .http(429): "GitHub 暂时限制了查询次数，请一小时后再试"
        case let .http(status): "GitHub 返回错误（HTTP \(status)），请稍后再试"
        case .unsupported, .noAsset, .noDigest, .malformed: "没有查到可以安装的版本，请稍后再试"
        }
    }
}
