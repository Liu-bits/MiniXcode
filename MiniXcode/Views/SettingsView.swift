import SwiftUI

/// 设置页：外观主题 / 界面语言 / 编辑器字体 / 代码格式化 / Lint 检查 /
/// 键盘与命令 /
/// 帮助与引导入口。全部真实生效并持久化（AppSettings）：
/// 主题走 preferredColorScheme，编辑器配色走主题编辑器
/// （浅/深两槽，MXEditorThemeStore），语言走 MXStrings +
/// Locale + AppleLanguages，字号走编辑器行高联动。
struct SettingsView: View {
    @ObservedObject var store: WorkspaceStore
    /// 打开命令面板/快捷键总览（宿主先关设置弹层再开面板）；
    /// 不传则不显示这一节。
    var onOpenCommandPalette: ((MXCommandPaletteMode) -> Void)? = nil
    /// 打开内置帮助文档（宿主先关设置弹层再开帮助）；
    /// 不传则不显示这一行。
    var onOpenHelp: (() -> Void)? = nil
    /// 重看首次引导（宿主先关设置弹层再开引导盖）；
    /// 不传则不显示这一行。
    var onReplayOnboarding: (() -> Void)? = nil
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var themeStore = MXEditorThemeStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    /// 预览字号与编辑器实际字号一致（含动态字体缩放）。
    private var previewFontSize: Double {
        MXTheme.scaledEditorFontSize(
            base: settings.editorFontSize,
            dynamicTypeSize: dynamicTypeSize
        )
    }
    @Environment(\.dismiss) private var dismiss
    @State private var showResetConfirm = false

    private var s: MXStrings { settings.strings }

    var body: some View {
        NavigationStack {
            Form {
                appearanceSection
                languageSection
                fontSection
                formattingSection
                lintSection
                if onOpenCommandPalette != nil {
                    keyboardSection
                }
                if onOpenHelp != nil || onReplayOnboarding != nil {
                    helpSection
                }
                aboutSection
                Section {
                    Button(role: .destructive) {
                        showResetConfirm = true
                    } label: {
                        Label(s.t("恢复默认设置", "Reset to defaults"),
                              systemImage: "arrow.counterclockwise")
                    }
                }
            }
            .navigationTitle(s.t("设置", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("完成", "Done")) { dismiss() }
                }
            }
            .confirmationDialog(
                s.t("恢复默认设置？", "Reset to defaults?"),
                isPresented: $showResetConfirm,
                titleVisibility: .visible
            ) {
                Button(s.t("恢复默认", "Reset"), role: .destructive) {
                    settings.resetToDefaults()
                    themeStore.resetSelection()
                }
                Button(s.t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(s.t("主题、语言与编辑器字号将恢复默认（自定义主题保留，只是不再选中），项目与构建产物不受影响。",
                         "Theme, language and editor font size return to defaults (custom themes are kept, just unselected). Projects and build artifacts are untouched."))
            }
        }
    }

    // MARK: - 主题

    private var appearanceSection: some View {
        Section {
            Picker(s.t("外观", "Appearance"), selection: appearanceBinding) {
                Label(s.t("跟随系统", "System"), systemImage: "circle.lefthalf.filled")
                    .tag(MXAppearance.system)
                Label(s.t("浅色", "Light"), systemImage: "sun.max")
                    .tag(MXAppearance.light)
                Label(s.t("深色", "Dark"), systemImage: "moon")
                    .tag(MXAppearance.dark)
            }
            .pickerStyle(.segmented)

            // 主题预览：当前外观实际生效的编辑器主题，真高亮渲染
            MXThemePreview(
                theme: themeStore.resolvedTheme(
                    isDark: colorScheme == .dark
                ),
                fontSize: previewFontSize
            )

            NavigationLink {
                ThemeEditorView(store: themeStore)
            } label: {
                HStack {
                    Label(s.t("编辑器主题", "Editor Themes"),
                          systemImage: "paintpalette")
                    Spacer()
                    Text("\(themeStore.resolvedTheme(isDark: false).name)"
                        + " / "
                        + "\(themeStore.resolvedTheme(isDark: true).name)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } header: {
            Text(s.t("主题", "Theme"))
        } footer: {
            Text(s.t("外观决定浅/深，编辑器配色在「编辑器主题」里浅、深各选一套（预置或自定义改色），液态玻璃随外观切换。",
                     "Appearance picks light/dark; editor colors are chosen per appearance in Editor Themes (presets or your own), and Liquid Glass follows the appearance."))
        }
    }

    private var appearanceBinding: Binding<MXAppearance> {
        Binding(
            get: { settings.appearance },
            set: { settings.appearance = $0 }
        )
    }

    // MARK: - 语言

    private var languageSection: some View {
        Section {
            Picker(s.t("界面语言", "Language"), selection: languageBinding) {
                Text(s.t("跟随系统", "System")).tag(MXLanguage.system)
                Text("简体中文").tag(MXLanguage.simplifiedChinese)
                Text("English").tag(MXLanguage.english)
            }
            LabeledContent(
                s.t("当前生效", "Active"),
                value: settings.language.resolvedIdentifier
            )
        } header: {
            Text(s.t("语言", "Language"))
        } footer: {
            Text(s.t(
                "构建/设置等新页面与日期数字格式即时切换；系统语言包在重启 App 后按此选择。部分旧页面文案仍为中文，完整本地化进行中。",
                "New screens (Build/Settings) and date/number formats switch immediately; the system language pack follows after relaunch. Some older screens are still Chinese-only while full localization is in progress."
            ))
        }
    }

    private var languageBinding: Binding<MXLanguage> {
        Binding(
            get: { settings.language },
            set: { settings.language = $0 }
        )
    }

    // MARK: - 字体

    private var fontSection: some View {
        Section {
            HStack {
                Text(s.t("编辑器字号", "Editor font size"))
                Spacer()
                Text("\(Int(settings.editorFontSize)) pt")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(
                value: fontSizeBinding,
                in: AppSettings.editorFontSizeRange,
                step: 1
            ) {
                Text(s.t("编辑器字号", "Editor font size"))
            } minimumValueLabel: {
                Text("A").font(.caption).accessibilityHidden(true)
            } maximumValueLabel: {
                Text("A").font(.title3).accessibilityHidden(true)
            }
            .accessibilityValue("\(Int(settings.editorFontSize)) pt")
            LabeledContent(
                s.t("行高", "Line height"),
                value: "\(Int(settings.editorLineHeight)) pt"
            )
            Text("let answer = 42 // \(s.t("预览", "Preview"))")
                .font(.system(size: previewFontSize, design: .monospaced))
                .lineLimit(1)
        } header: {
            Text(s.t("字体", "Font"))
        } footer: {
            Text(s.t("等宽字体，行高随字号等比缩放，行号与断点槽保持对齐。实际字号还会叠加系统动态字体（封顶约 2.2 倍）。",
                     "Monospaced font; line height scales with size so line numbers and the breakpoint gutter stay aligned. The effective size also follows system Dynamic Type (capped at about 2.2x)."))
        }
    }

    private var fontSizeBinding: Binding<Double> {
        Binding(
            get: { settings.editorFontSize },
            set: { settings.editorFontSize = $0 }
        )
    }

    // MARK: - 代码格式化

    private var formattingSection: some View {
        Section {
            Picker(
                s.t("缩进风格", "Indent style"),
                selection: formatIndentBinding
            ) {
                ForEach(MXFormatIndentStyle.allCases, id: \.self) {
                    style in
                    Text(style.title(chinese: settings.language.isChinese))
                        .tag(style)
                }
            }
            Toggle(
                s.t("去掉行尾空白", "Trim trailing whitespace"),
                isOn: $settings.formatTrimTrailingWhitespace
            )
            Toggle(
                s.t("连续空行只留一行", "Collapse blank lines"),
                isOn: $settings.formatCollapseBlankLines
            )
            Toggle(
                s.t("文末补换行", "Final newline"),
                isOn: $settings.formatEnsureFinalNewline
            )
        } header: {
            Text(s.t("代码格式化", "Code Formatting"))
        } footer: {
            Text(s.t(
                "编辑器右上角对齐菜单、⇧⌥F（全文）/ ⌃I（选区）或命令面板执行。只重缩进与整理空白、JSON 美化，不改字符串/注释内容，不重排代码。",
                "Run it from the align menu in the editor, ⇧⌥F (document) / ⌃I (selection), or the command palette. It re-indents, tidies whitespace and pretty-prints JSON; string/comment contents and code order are never changed."
            ))
        }
    }

    private var formatIndentBinding: Binding<MXFormatIndentStyle> {
        Binding(
            get: { settings.formatIndentStyle },
            set: { settings.formatIndentStyle = $0 }
        )
    }

    // MARK: - Lint 检查

    private var lintSection: some View {
        Section {
            Picker(
                s.t("行长警告阈值", "Line length warning"),
                selection: lintLineLengthBinding
            ) {
                ForEach([80, 100, 120, 160], id: \.self) { value in
                    Text(s.t("\(value) 字符", "\(value) chars"))
                        .tag(value)
                }
            }
            ForEach(MXLintRule.allCases, id: \.self) { rule in
                Toggle(isOn: lintRuleBinding(rule)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rule.title(
                            chinese: settings.language.isChinese
                        ))
                        Text(rule.rawValue
                            + (rule.isFixable
                                ? s.t(" · 可一键修复", " · fixable")
                                : ""))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text(s.t("Lint 检查", "Lint"))
        } footer: {
            Text(s.t(
                "编辑器右上角检查菜单（⌥⌘L 查当前文件）或命令面板「Lint 检查当前文件 / 全项目」执行。本地静态检查、无类型推断，结果是建议不阻止构建。项目根目录有 .swiftlint.yml 时叠加其 disabled_rules 与阈值子集；代码里可用 // swiftlint:disable:next 规则名 抑制单行。",
                "Run it from the editor check menu (⌥⌘L for the current file) or the command palette (Lint Current File / Lint Project). On-device static checks without type inference; findings are advice and never block builds. A .swiftlint.yml at the project root adds its disabled_rules and thresholds subset; suppress one line with // swiftlint:disable:next <rule>."
            ))
        }
    }

    private var lintLineLengthBinding: Binding<Int> {
        Binding(
            get: { settings.lintLineLength },
            set: { settings.lintLineLength = $0 }
        )
    }

    private func lintRuleBinding(
        _ rule: MXLintRule
    ) -> Binding<Bool> {
        Binding(
            get: { !settings.lintDisabledRules.contains(rule) },
            set: { enabled in
                if enabled {
                    settings.lintDisabledRules.remove(rule)
                } else {
                    settings.lintDisabledRules.insert(rule)
                }
            }
        )
    }

    // MARK: - 键盘与命令

    private var keyboardSection: some View {
        Section {
            Button {
                onOpenCommandPalette?(.commands)
            } label: {
                HStack {
                    Label(s.t("命令面板", "Command Palette"),
                          systemImage: "command")
                    Spacer()
                    if let shortcut = MXCommandRegistry
                        .command(for: .commandPalette)?.shortcut {
                        MXShortcutCaps(shortcut: shortcut)
                    }
                }
            }
            Button {
                onOpenCommandPalette?(.shortcuts)
            } label: {
                HStack {
                    Label(s.t("键盘快捷键总览", "Keyboard Shortcuts"),
                          systemImage: "keyboard")
                    Spacer()
                    if let shortcut = MXCommandRegistry
                        .command(for: .shortcutOverview)?.shortcut {
                        MXShortcutCaps(shortcut: shortcut)
                    }
                }
            }
        } header: {
            Text(s.t("键盘与命令", "Keyboard & Commands"))
        } footer: {
            Text(s.t(
                "没有外接键盘也能用：工作区工具栏的 ⌘ 图标打开命令面板，"
                    + "每条命令点按即可执行，快捷键只是加速。",
                "Works without an external keyboard: open the palette "
                    + "from the toolbar ⌘ button and tap any command; "
                    + "shortcuts are only an accelerator."
            ))
        }
    }

    // MARK: - 帮助与引导

    private var helpSection: some View {
        Section {
            if onOpenHelp != nil {
                Button {
                    onOpenHelp?()
                } label: {
                    HStack {
                        Label(s.t("帮助文档", "Help"),
                              systemImage: "questionmark.circle")
                        Spacer()
                        if let shortcut = MXCommandRegistry
                            .command(for: .openHelp)?.shortcut {
                            MXShortcutCaps(shortcut: shortcut)
                        }
                    }
                }
            }
            if onReplayOnboarding != nil {
                Button {
                    onReplayOnboarding?()
                } label: {
                    Label(s.t("重看首次引导", "Replay onboarding"),
                          systemImage: "flag")
                }
            }
        } header: {
            Text(s.t("帮助与引导", "Help & Onboarding"))
        } footer: {
            Text(s.t(
                "帮助文档内置于 App，离线可看、可搜索；首次引导只在第一次打开时自动出现，之后从这里重看。",
                "Help is built in, offline and searchable. Onboarding appears automatically only on first launch; replay it from here anytime."
            ))
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section(s.t("关于", "About")) {
            HStack(spacing: 12) {
                MXBrandMark(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("MiniXcode")
                        .font(.headline)
                    Text(s.t("缩小版 Xcode：iPad 核心，兼容 iPhone。",
                             "A pocket Xcode: iPad-first, iPhone-ready."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            LabeledContent(s.t("版本", "Version"), value: appVersion)
            LabeledContent(
                s.t("液态玻璃", "Liquid Glass"),
                value: MXTheme.isLiquidGlassAvailable
                    ? s.t("已启用（iOS 26+）", "On (iOS 26+)")
                    : s.t("兼容材质（iOS 16–25）", "Material fallback (iOS 16–25)")
            )
            LabeledContent(
                s.t("工具链槽位", "Toolchain slots"),
                value: "\(store.readySlotCount)/\(store.archiveSlots.count)"
            )
            VStack(alignment: .leading, spacing: 2) {
                Text("\(s.t("编译后端", "Compiler backend"))：\(store.build.backendName)")
                Text(store.build.capabilities.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "0.0.1"
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? "1"
        return "\(version) (\(build))"
    }
}
