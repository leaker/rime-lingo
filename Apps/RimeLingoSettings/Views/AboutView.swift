import AppKit
import SwiftUI

struct AboutView: View {
    @Environment(SettingsModel.self) private var model
    @State private var showsFeedback = false

    // The build phase stamps UTC into the signed bundle; opening this page never changes it.
    private let buildDate: Date? = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "RimeLingoBuildDate") as? String else { return nil }
        return ISO8601DateFormatter().date(from: value)
    }()

    // The notices ship inside the bundle only; a build without them shows no link.
    private let thirdPartyNotices = Locations.thirdPartyNotices

    var body: some View {
        PaneColumn {
            VStack(alignment: .leading, spacing: 28) {
                brand
                version
                help
                projectLinks
                licenses
                Text("RimeLingo 基于 AIME 开发，输入引擎为 RIME。AIME © 2026 ZOOL LLC（MIT）。感谢 AIME、RIME 与开源社区。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("关于灵译输入法")
    }

    private var brand: some View {
        VStack(spacing: 12) {
            Image("BrandLockup")
                .resizable()
                .scaledToFit()
                .frame(width: 240, height: 89)
                .accessibilityLabel("RimeLingo 灵译输入法")
            Text("中文常新，自在表达。")
                .font(.title3)
                .foregroundStyle(Theme.text)
            Text("基于 RIME 的开源 macOS 中文输入法。")
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    private var version: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("版本 \(model.currentVersion.string)")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    if isDevelopmentBuild {
                        Text("开发版")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    if let build = model.currentVersion.build {
                        GridRow {
                            Text("构建号")
                            Text(build, format: .number.grouping(.never))
                                .monospacedDigit()
                                .textSelection(.enabled)
                                .foregroundStyle(Theme.text)
                        }
                    }
                    GridRow {
                        Text("构建时间")
                        if let buildDate {
                            Text(formattedBuildDate(buildDate))
                                .monospacedDigit()
                                .textSelection(.enabled)
                                .foregroundStyle(Theme.text)
                                .help("按本机时区显示当前版本的构建时间")
                        } else {
                            Text("未记录")
                                .help("此版本未包含构建时间")
                        }
                    }
                }
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
            }
            .padding(20)
        }
    }

    private func formattedBuildDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private var isDevelopmentBuild: Bool {
        #if DEBUG
        true
        #else
        !model.isDistributionBuild
        #endif
    }

    private var help: some View {
        Card {
            projectLink("使用说明与常见问题", address: "rimelingo.top", destination: "https://rimelingo.top/#faq") {
                Image(systemName: "questionmark.circle").font(.title2)
            }
            Rectangle().fill(Theme.divider).frame(height: 1).padding(.horizontal, 20)
            HStack(spacing: 12) {
                Image(systemName: "sparkles.rectangle.stack").font(.title2)
                    .frame(width: 24, height: 24)
                    .foregroundStyle(Theme.text)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("新手引导").font(.body.weight(.medium)).foregroundStyle(Theme.text)
                    Text("再走一遍第一次打开时的设置和练习，已有的设置会保留。")
                        .font(.callout).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                RerunOnboardingButton()
            }
            .padding(20)
            Rectangle().fill(Theme.divider).frame(height: 1).padding(.horizontal, 20)
            HStack(spacing: 12) {
                Image(systemName: "envelope").font(.title2)
                    .frame(width: 24, height: 24)
                    .foregroundStyle(Theme.text)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("反馈问题").font(.body.weight(.medium)).foregroundStyle(Theme.text)
                    Text("写下遇到的情况，连同最近 7 天的诊断日志发给开发者。日志里没有你打的字。")
                        .font(.callout).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("反馈…") { showsFeedback = true }
            }
            .padding(20)
        }
        .sheet(isPresented: $showsFeedback) { SendDiagnosticsSheet() }
    }

    private var projectLinks: some View {
        Card {
            projectLink("开源仓库", address: "github.com/leaker/rime-lingo", destination: "https://github.com/leaker/rime-lingo") {
                Image("GitHubMark").resizable().scaledToFit()
            }
            Rectangle().fill(Theme.divider).frame(height: 1).padding(.horizontal, 20)
            projectLink("原项目 AIME", address: "github.com/zoolapp/aime", destination: "https://github.com/zoolapp/aime") {
                Image(systemName: "arrow.triangle.branch").font(.title2)
            }
        }
    }

    private func projectLink<Icon: View>(_ title: LocalizedStringKey, address: String, destination: String, @ViewBuilder icon: () -> Icon) -> some View {
        Link(destination: URL(string: destination)!) {
            HStack(spacing: 12) {
                icon()
                    .frame(width: 24, height: 24)
                    .foregroundStyle(Theme.text)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(Theme.text)
                    Text(address).font(.callout).foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.accentText)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var licenses: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("开源与许可")
                .font(.headline)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text("RimeLingo 基于 AIME 修改，AIME 的源码由 ZOOL LLC 以 MIT 协议发布，修改部分沿用 MIT 协议。安装包包含 GPL-3.0 组件，整体按 GPL-3.0 分发；各依赖与词库遵循各自许可。")
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
                Link("MIT 协议", destination: URL(string: "https://github.com/leaker/rime-lingo/blob/main/LICENSE")!)
                if let thirdPartyNotices {
                    Button("第三方声明") { NSWorkspace.shared.open(thirdPartyNotices) }
                        .buttonStyle(.plain)
                }
            }
            .font(.callout)
            .foregroundStyle(Theme.accentText)
        }
    }
}
