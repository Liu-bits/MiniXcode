import SwiftUI
import UIKit

/// SDK 槽位版本对比页（独立页面，待统一接线）。
///
/// 左右（上下）各一份输入：SDKSettings.json/plist 文本（可选，
/// 给版本与部署目标）+ SDK 清单文本（每行 路径/大小/哈希，
/// 或 JSON 清单）。比较逻辑全在 MXSDKVersionComparer。
///
/// 诚实边界在界面明说：只比较粘贴的清单，不下载 SDK、不读槽位
/// 磁盘；没有 .swiftinterface 解析时不是完整 API diff。
struct SDKVersionComparePane: View {
    @EnvironmentObject private var settings: AppSettings

    @State private var oldSettingsText = ""
    @State private var oldManifestText = ""
    @State private var newSettingsText = ""
    @State private var newManifestText = ""
    @State private var report: MXSDKCompareReport?
    @State private var copied = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                introCard
                sideEditor(
                    title: s.t("旧 SDK", "Old SDK"),
                    settingsText: $oldSettingsText,
                    manifestText: $oldManifestText
                )
                sideEditor(
                    title: s.t("新 SDK", "New SDK"),
                    settingsText: $newSettingsText,
                    manifestText: $newManifestText
                )
                actionBar
                if let report {
                    reportSection(report)
                }
            }
            .padding(14)
        }
        .navigationTitle(s.t("SDK 版本对比", "SDK Comparison"))
    }

    // MARK: 输入区

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                s.t("比较两份 SDK 清单", "Compare two SDK manifests"),
                systemImage: "arrow.left.arrow.right"
            )
            .font(.headline)
            Text(s.t(
                "每份可粘贴 SDKSettings.json/plist 文本（版本与部署"
                    + "目标）和清单文本（每行：路径，可带大小与 "
                    + "SHA-256；也支持 JSON 清单）。只比较粘贴内容，"
                    + "不下载 SDK；没有 .swiftinterface 解析时不是"
                    + "完整的 API diff，同名文件内部变化看不出来。",
                "Paste SDKSettings.json/plist text (version and "
                    + "deployment targets) and a manifest (one path "
                    + "per line, optional size and SHA-256; JSON "
                    + "manifests work too) for each side. Only the "
                    + "pasted text is compared; no SDK is downloaded. "
                    + "Without .swiftinterface parsing this is not a "
                    + "complete API diff."
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .mxGlassCard()
    }

    private func sideEditor(
        title: String,
        settingsText: Binding<String>,
        manifestText: Binding<String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            fieldLabel(s.t(
                "SDKSettings 文本（可选）",
                "SDKSettings text (optional)"
            ))
            editor(settingsText, height: 84)
            fieldLabel(s.t(
                "清单：每行 路径 [大小] [SHA-256]",
                "Manifest: path [size] [SHA-256] per line"
            ))
            editor(manifestText, height: 132)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .mxGlassCard()
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func editor(
        _ text: Binding<String>, height: CGFloat
    ) -> some View {
        TextEditor(text: text)
            .font(.system(.caption, design: .monospaced))
            .frame(height: height)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(MXTheme.separator, lineWidth: 0.5)
            )
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                compare()
            } label: {
                Label(
                    s.t("开始对比", "Compare"),
                    systemImage: "arrow.left.arrow.right"
                )
            }
            .buttonStyle(.borderedProminent)
            Button(s.t("填入示例", "Load sample")) {
                loadSample()
            }
            .buttonStyle(.bordered)
            Spacer()
            if report != nil {
                copyButton
                shareButton
            }
        }
    }

    private var copyButton: some View {
        Button {
            guard let report else { return }
            UIPasteboard.general.string = report.markdown(
                chinese: chinese
            )
            copied = true
        } label: {
            Label(
                copied
                    ? s.t("已复制", "Copied")
                    : s.t("复制报告", "Copy report"),
                systemImage: copied ? "checkmark" : "doc.on.doc"
            )
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder
    private var shareButton: some View {
        if let report {
            ShareLink(item: report.markdown(chinese: chinese)) {
                Label(
                    s.t("分享", "Share"),
                    systemImage: "square.and.arrow.up"
                )
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: 动作

    private func manifest(
        label: String, settingsText: String, manifestText: String
    ) -> MXSDKManifest {
        var manifest = MXSDKManifest.parse(
            label: label, text: manifestText
        )
        // 清单框里直接粘了 SDKSettings 时也认。
        if manifest.entries.isEmpty {
            let auto = MXSDKManifest.parseAuto(
                label: label, text: manifestText
            )
            if auto.settings != nil { manifest = auto }
        }
        if let parsed = MXSDKSettingsInfo.parse(text: settingsText) {
            manifest.settings = parsed
        }
        return manifest
    }

    private func compare() {
        report = MXSDKVersionComparer.compare(
            old: manifest(
                label: s.t("旧 SDK", "Old SDK"),
                settingsText: oldSettingsText,
                manifestText: oldManifestText
            ),
            new: manifest(
                label: s.t("新 SDK", "New SDK"),
                settingsText: newSettingsText,
                manifestText: newManifestText
            )
        )
        copied = false
    }

    /// 示例数据明确标注是示例，不冒充真实 SDK 内容。
    private func loadSample() {
        oldSettingsText = """
        {"CanonicalName":"iphoneos17.5","DisplayName":"iOS 17.5",\
        "Version":"17.5","DefaultDeploymentTarget":"17.5",\
        "MinimumDeploymentTarget":"12.0",\
        "DefaultProperties":{"PLATFORM_NAME":"iphoneos",\
        "DEPLOYMENT_TARGET_SETTING_NAME":"IPHONEOS_DEPLOYMENT_TARGET"},\
        "SupportedTargets":{"iphoneos":{"Archs":["arm64"]}}}
        """
        newSettingsText = """
        {"CanonicalName":"iphoneos18.0","DisplayName":"iOS 18.0",\
        "Version":"18.0","DefaultDeploymentTarget":"18.0",\
        "MinimumDeploymentTarget":"12.0",\
        "DefaultProperties":{"PLATFORM_NAME":"iphoneos",\
        "DEPLOYMENT_TARGET_SETTING_NAME":"IPHONEOS_DEPLOYMENT_TARGET"},\
        "SupportedTargets":{"iphoneos":{"Archs":["arm64","arm64e"]}}}
        """
        oldManifestText = """
        System/Library/Frameworks/UIKit.framework/Headers/UIView.h\t4096
        System/Library/Frameworks/UIKit.framework/UIKit.tbd\t2048
        System/Library/Frameworks/OldKit.framework/Headers/OldKit.h\t1024
        usr/include/stdio.h\t8192
        """
        newManifestText = """
        System/Library/Frameworks/UIKit.framework/Headers/UIView.h\t4608
        System/Library/Frameworks/UIKit.framework/Headers/UIGlass.h\t512
        System/Library/Frameworks/UIKit.framework/UIKit.tbd\t2048
        System/Library/Frameworks/NewKit.framework/Headers/NewKit.h\t1024
        System/Library/Frameworks/NewKit.framework/Modules/NewKit.swiftmodule/arm64.swiftinterface\t3072
        usr/include/stdio.h\t8192
        """
        compare()
    }

    // MARK: 报告区

    @ViewBuilder
    private func reportSection(
        _ report: MXSDKCompareReport
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            summaryCard(report)
            nameList(
                title: s.t("新增框架", "Added frameworks"),
                items: report.addedFrameworks, systemImage: "plus.circle"
            )
            nameList(
                title: s.t("移除框架", "Removed frameworks"),
                items: report.removedFrameworks,
                systemImage: "minus.circle"
            )
            nameList(
                title: s.t("新增头文件", "Added headers"),
                items: report.addedHeaders, systemImage: "doc.badge.plus"
            )
            nameList(
                title: s.t("移除头文件", "Removed headers"),
                items: report.removedHeaders,
                systemImage: "doc.badge.minus"
            )
            nameList(
                title: s.t("新增模块", "Added modules"),
                items: report.addedModules, systemImage: "cube.box"
            )
            nameList(
                title: s.t("移除模块", "Removed modules"),
                items: report.removedModules, systemImage: "cube.box"
            )
            changedList(report)
            warningsCard(report)
        }
    }

    private func summaryCard(
        _ report: MXSDKCompareReport
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                report.direction.title(chinese: chinese),
                systemImage: "arrow.up.arrow.down"
            )
            .font(.headline)
            Text(report.summary(chinese: chinese))
                .font(.footnote)
            Text(sizeLine(report))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .mxGlassCard()
    }

    private func sizeLine(_ report: MXSDKCompareReport) -> String {
        let delta = ByteCountFormatter.string(
            fromByteCount: report.knownSizeDelta, countStyle: .file
        )
        let signed = report.knownSizeDelta > 0 ? "+\(delta)" : delta
        if report.sizesComplete {
            return s.t(
                "总大小变化 \(signed)。",
                "Total size change \(signed)."
            )
        }
        return s.t(
            "已知大小变化 \(signed)（大小不完整，仅已知部分）。",
            "Known size change \(signed) (incomplete sizes)."
        )
    }

    @ViewBuilder
    private func nameList(
        title: String, items: [String], systemImage: String
    ) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(
                    "\(title)（\(items.count)）",
                    systemImage: systemImage
                )
                .font(.subheadline.bold())
                ForEach(items.prefix(50), id: \.self) { item in
                    Text(item)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
                if items.count > 50 {
                    Text(s.t(
                        "…另有 \(items.count - 50) 项，见完整报告。",
                        "…and \(items.count - 50) more in the full report."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .mxGlassCard()
        }
    }

    @ViewBuilder
    private func changedList(
        _ report: MXSDKCompareReport
    ) -> some View {
        if !report.changedEntries.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(
                    s.t(
                        "同路径变化（\(report.changedEntries.count)）",
                        "Changed in place (\(report.changedEntries.count))"
                    ),
                    systemImage: "pencil.and.list.clipboard"
                )
                .font(.subheadline.bold())
                ForEach(
                    report.changedEntries.prefix(50), id: \.path
                ) { entry in
                    Text(changedLine(entry))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .mxGlassCard()
        }
    }

    private func changedLine(_ entry: MXSDKChangedEntry) -> String {
        var parts = [entry.path]
        if let delta = entry.sizeDelta {
            parts.append(delta > 0 ? "+\(delta) B" : "\(delta) B")
        }
        if entry.hashChanged == true {
            parts.append(s.t("哈希已变", "hash changed"))
        }
        return parts.joined(separator: "  ")
    }

    @ViewBuilder
    private func warningsCard(
        _ report: MXSDKCompareReport
    ) -> some View {
        if !report.warnings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(
                    s.t("注意事项", "Caveats"),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.subheadline.bold())
                ForEach(report.warnings, id: \.rawValue) { warning in
                    Text("• " + warning.message(chinese: chinese))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .mxGlassCard()
        }
    }
}
