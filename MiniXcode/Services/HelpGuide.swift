import Foundation

// MARK: - 内置帮助文档 / 首次引导（纯逻辑，UI 在 HelpView / OnboardingView）
//
// 帮助内容全部打进 App 本体：离线可看、不依赖网络、不跳外部网页。
// 每篇文章双语（中/英）同源登记，搜索同时匹配两种语言与关键词，
// 界面语言切到英文时搜中文词也能命中，反之亦然。
//
// 内容口径与 README 一致：写清当前支持的功能，以及需要 Mac 或真机
// 配合的步骤会发生什么，不写成「即将推出」。
// 新增功能时在这里补一篇文章或改对应条目，测试会守卫
// id 唯一、双语非空、引导引用的文章存在。

/// 帮助分类（声明顺序即帮助页分组顺序）。
public enum MXHelpCategory: String, CaseIterable, Equatable {
    case gettingStarted
    case editing
    case building
    case managing
    case troubleshooting

    public func title(chinese: Bool) -> String {
        switch self {
        case .gettingStarted: return chinese ? "快速上手" : "Getting Started"
        case .editing: return chinese ? "编辑与导航" : "Editing & Navigation"
        case .building: return chinese ? "构建与工具链" : "Build & Toolchain"
        case .managing: return chinese ? "项目管理" : "Project Management"
        case .troubleshooting: return chinese ? "常见问题" : "Troubleshooting"
        }
    }

    public var systemImage: String {
        switch self {
        case .gettingStarted: return "flag"
        case .editing: return "pencil.and.outline"
        case .building: return "hammer"
        case .managing: return "folder"
        case .troubleshooting: return "wrench.and.screwdriver"
        }
    }
}

/// 文章正文块。结构化登记而不是一整段 Markdown：
/// 渲染不用解析器，标题/列表/代码/提醒样式全 App 一致，
/// 双语也逐块对齐，漏译一块测试就能发现。
public enum MXHelpBlock: Equatable {
    case heading(zh: String, en: String)
    case paragraph(zh: String, en: String)
    case bullet(zh: String, en: String)
    /// 代码/路径/命令原文，双语共用不翻译。
    case code(String)
    /// 诚实边界 / 注意事项提醒框。
    case note(zh: String, en: String)

    public func text(chinese: Bool) -> String {
        switch self {
        case .heading(let zh, let en),
             .paragraph(let zh, let en),
             .bullet(let zh, let en),
             .note(let zh, let en):
            return chinese ? zh : en
        case .code(let text):
            return text
        }
    }

    /// 双语是否都非空（code 块只查原文）。
    public var isComplete: Bool {
        switch self {
        case .heading(let zh, let en),
             .paragraph(let zh, let en),
             .bullet(let zh, let en),
             .note(let zh, let en):
            return !zh.isEmpty && !en.isEmpty
        case .code(let text):
            return !text.isEmpty
        }
    }
}

/// 一篇帮助文章。id 是稳定标识（引导/深链引用它），改名会断引用，不要复用。
public struct MXHelpTopic: Identifiable, Equatable {
    public let id: String
    public let category: MXHelpCategory
    public let systemImage: String
    public let titleZH: String
    public let titleEN: String
    public let summaryZH: String
    public let summaryEN: String
    /// 搜索别名：英文词、拼音、口语说法（双语标题正文之外再补）。
    public let keywords: [String]
    public let blocks: [MXHelpBlock]

    public func title(chinese: Bool) -> String { chinese ? titleZH : titleEN }
    public func summary(chinese: Bool) -> String { chinese ? summaryZH : summaryEN }

    /// 搜索语料：双语标题/摘要/正文 + 关键词，全部小写后匹配。
    var searchCorpus: (title: String, summary: String, keywords: String, body: String) {
        (
            title: (titleZH + " " + titleEN).lowercased(),
            summary: (summaryZH + " " + summaryEN).lowercased(),
            keywords: keywords.joined(separator: " ").lowercased(),
            body: blocks.map { $0.text(chinese: true) + " " + $0.text(chinese: false) }
                .joined(separator: " ").lowercased()
        )
    }
}

/// 帮助页的一个分组（分类 + 其下文章，保持登记顺序）。
public struct MXHelpGroup: Identifiable, Equatable {
    public let category: MXHelpCategory
    public let topics: [MXHelpTopic]
    public var id: MXHelpCategory { category }
}

// MARK: - 帮助登记表

public enum MXHelpGuide {

    private static func h(_ zh: String, _ en: String) -> MXHelpBlock {
        .heading(zh: zh, en: en)
    }
    private static func p(_ zh: String, _ en: String) -> MXHelpBlock {
        .paragraph(zh: zh, en: en)
    }
    private static func b(_ zh: String, _ en: String) -> MXHelpBlock {
        .bullet(zh: zh, en: en)
    }
    private static func note(_ zh: String, _ en: String) -> MXHelpBlock {
        .note(zh: zh, en: en)
    }

    public static let topics: [MXHelpTopic] = [
        // MARK: 快速上手
        MXHelpTopic(
            id: "getting-started",
            category: .gettingStarted,
            systemImage: "flag",
            titleZH: "快速上手：三步开始写代码",
            titleEN: "Getting Started in Three Steps",
            summaryZH: "新建或导入项目、打开文件编辑、需要时再配工具链。",
            summaryEN: "Create or import a project, open a file, set up the toolchain when you need it.",
            keywords: ["新手", "入门", "开始", "kuaisu shangshou", "onboarding", "welcome"],
            blocks: [
                p("MiniXcode 是缩小版 Xcode：iPad 为核心、兼容 iPhone，最低 iOS 16。打开就是工作区——文件树、编辑器、检查器，布局随方向与窗口宽度自动切换，不需要先做任何配置就能写代码。",
                  "MiniXcode is a pocket Xcode: iPad-first, iPhone-ready, iOS 16+. It opens straight into the workspace — file tree, editor, inspector — with layout adapting to orientation and window width. No setup is needed before you can write code."),
                h("第一步：拿到一个项目", "Step 1: Get a project"),
                b("新建：文件树顶部的项目入口里新建，SwiftUI 模板自带 AppIcon、AccentColor、Info.plist 与本地化文案表。",
                  "Create: use the projects entry at the top of the file tree. The SwiftUI template includes AppIcon, AccentColor, Info.plist and a localization table."),
                b("导入：从 GitHub 拉公开仓库、从 ZIP 导入，或打开最近项目。详见「项目：新建、导入与导出」。",
                  "Import: pull a public GitHub repo, import a ZIP, or reopen a recent project. See \"Projects: Create, Import & Export\"."),
                h("第二步：编辑", "Step 2: Edit"),
                p("点文件树里的文件就在编辑器打开，标签栏可多开。补全、查找替换、跳转定义、SwiftUI 预览都在编辑器右上角与底部候选条里；没有外接键盘也能全程触摸操作。",
                  "Tap a file in the tree to open it; tabs keep several files open. Completion, find & replace, jump to definition and SwiftUI preview live in the editor toolbar and the candidate bar. Everything works by touch — no external keyboard required."),
                h("第三步：构建前再配工具链", "Step 3: Toolchain, only when building"),
                p("想构建 IPA 时，再去工具链页导入 Xcode 安装包（.xip/.aea）提取 SDK，并导入证书和描述文件。只写代码、看预览、管项目都不需要这一步。",
                  "When you want to build an IPA, import an Xcode archive (.xip/.aea) on the Toolchain page to extract the SDK, and import a certificate and provisioning profile. Writing code, previewing and managing projects need none of that."),
                note("说明：当前版本还不能在本机编译 Swift 源码，构建会在编译阶段说明原因，不会生成 IPA。编辑、预览、搜索、Git 等功能不受影响。",
                     "Note: this version cannot compile Swift sources on-device yet, so builds stop at the compile stage with the reason shown and do not produce an IPA. Editing, preview, search and Git are unaffected."),
            ]
        ),
        MXHelpTopic(
            id: "workspace-layout",
            category: .gettingStarted,
            systemImage: "rectangle.split.3x1",
            titleZH: "工作区布局：三栏、两栏与单栏",
            titleEN: "Workspace Layout: Three, Two and One Column",
            summaryZH: "iPad 横屏三栏、窄窗两栏、竖屏单文件；分屏与多窗口叠加使用。",
            summaryEN: "Three columns on iPad landscape, two in narrow windows, one file in portrait; split editor and multiple windows stack on top.",
            keywords: ["布局", "三栏", "分屏", "多窗口", "buju", "split", "window"],
            blocks: [
                b("iPad 横屏（够宽）：文件树 / 编辑器（+底部控制台）/ 检查器三栏。",
                  "iPad landscape (wide enough): file tree / editor (+ console) / inspector."),
                b("iPhone 横屏、iPad 竖屏或分屏窄窗：文件树 / 编辑器两栏，检查器改走弹层（工具栏右侧图标）。",
                  "iPhone landscape, iPad portrait or narrow split windows: file tree / editor, with the inspector as a sheet (toolbar icon)."),
                b("竖屏手机：单文件——先选文件、点开进编辑器、可退回列表。",
                  "Portrait phone: one file at a time — pick from the list, tap to edit, swipe back."),
                h("分屏编辑", "Split editor"),
                p("标签栏尾部的分屏菜单或 ⌥⌘↩：左右或上下两个窗格，分隔条可拖（20%–80%）。每窗格独立文件、标签与光标，同一文件可对照两处；点窗格设为活动窗格，文件树点选打开到活动窗格，长按文件可「在分屏中打开」。iPhone 上分屏走上下堆叠。",
                  "Split menu at the end of the tab bar, or ⌥⌘↩: two panes side by side or stacked, draggable divider (20%–80%). Each pane has its own file, tabs and cursor; the same file can show two places at once. Tap a pane to make it active — tree taps open there; long-press a file for \"Open in Split\". On iPhone the split stacks vertically."),
                h("多窗口（iPad）", "Multiple windows (iPad)"),
                p("工具栏多窗口菜单可开多个工作区窗口；文件树长按「在新窗口打开」开单文件窗口。编辑缓冲全局共享同一份（一边改另一边立刻看到），每窗口独立的是分屏、副窗格与弹层。iPhone 不支持多场景，入口自动隐藏。",
                  "The toolbar window menu opens more workspace windows; long-press a file for a single-file window. The edit buffer is shared (type in one, see it in the other); split panes and sheets are per-window. iPhone has no multiple scenes, so those entries hide themselves."),
            ]
        ),
        MXHelpTopic(
            id: "command-palette",
            category: .gettingStarted,
            systemImage: "command",
            titleZH: "命令面板与键盘快捷键",
            titleEN: "Command Palette & Keyboard Shortcuts",
            summaryZH: "工具栏 ⌘ 图标或 ⇧⌘P 搜索执行任意命令；快捷键只是加速，触摸全可达。",
            summaryEN: "Toolbar ⌘ button or ⇧⌘P to search and run any command; shortcuts only accelerate — everything is reachable by touch.",
            keywords: ["命令面板", "快捷键", "键盘", "mingling mianban", "kuaijiejian", "palette", "shortcut"],
            blocks: [
                p("命令面板是找功能的统一入口：点工具栏 ⌘ 图标（或 ⇧⌘P），中文、英文、拼音别名、快捷键文本（如 ⌘S）都可搜，点按即执行。空查询时置顶最近使用。当前状态下不可用的命令会置灰并明说原因（如没打开项目、文件没有未保存改动），不会藏起来、也不会点了没反应。",
                  "The palette is the one place to find features: tap the toolbar ⌘ button (or ⇧⌘P), search in Chinese, English, pinyin or by shortcut text (e.g. ⌘S), tap to run. Empty search pins recent commands. Commands unavailable right now are greyed out with the reason stated — never hidden, never a dead tap."),
                b("命令页：全部命令搜索执行。", "Commands tab: search and run everything."),
                b("文件页：按文件名/路径模糊匹配快速打开到活动窗格；⇧⌘O 是带最近文件与跨项目记录的快速打开页。",
                  "Files tab: fuzzy-match by name/path into the active pane; ⇧⌘O opens Quick Open with recents and cross-project files."),
                b("快捷键页：按分类列全部命令与快捷键，点按可直接执行；无快捷键的明说靠触摸入口。设置页也有这两个入口。",
                  "Shortcuts tab: every command by category with its keys, tap to run; keyless commands say so. Settings has both entries too."),
                p("常用键：⌘S 保存、⌥⌘S 保存全部、⌘R 运行、⌘. 停止、⌘W 关闭标签、⌘, 设置、⌘F 查找、⌘⇧F 全项目搜索、⌘/ 切换行注释、⌃⌘J 跳转定义、⌃⌘? 快速帮助、⇧⌘/ 打开本帮助。",
                  "Common keys: ⌘S save, ⌥⌘S save all, ⌘R run, ⌘. stop, ⌘W close tab, ⌘, settings, ⌘F find, ⌘⇧F find in project, ⌘/ toggle line comment, ⌃⌘J jump to definition, ⌃⌘? quick help, ⇧⌘/ this help."),
                note("没有外接键盘完全没问题：每条命令都有触摸入口，快捷键总览里写的键与真实绑定同源，不会出现总览里有、按了没反应的键。",
                     "No external keyboard? No problem: every command has a touch entry, and the shortcut overview is generated from the same registry as the real bindings."),
            ]
        ),

        // MARK: 编辑与导航
        MXHelpTopic(
            id: "editor-basics",
            category: .editing,
            systemImage: "pencil.and.outline",
            titleZH: "编辑器：补全、折叠与自动缩进",
            titleEN: "Editor: Completion, Folding & Auto-Indent",
            summaryZH: "打字出候选条、行号槽折叠、括号匹配、按文件风格推断缩进。",
            summaryEN: "Candidate bar while typing, gutter folding, bracket matching, indent inferred from the file.",
            keywords: ["编辑器", "补全", "折叠", "缩进", "bianjiqi", "buquan", "completion", "folding"],
            blocks: [
                h("代码补全", "Completion"),
                p("打字时编辑器底部出候选条，⌃Space 强制唤出、Esc 关闭。候选来自 Swift 关键字、代码片段、SwiftUI/标准库常用类型与项目符号索引；输入「.」后给项目成员符号与常用修饰符。片段占位 <#name#> 插入后自动选中，打字即覆盖。",
                  "A candidate bar appears as you type; ⌃Space forces it, Esc dismisses. Candidates come from Swift keywords, snippets, common SwiftUI/standard-library types and the project symbol index; after \".\" you get project members and common modifiers. Snippet placeholders <#name#> are selected on insert — just type over them."),
                note("补全没有类型推断：候选详情里标注来源（关键字/片段/静态表/项目符号），选之前能分清是真符号还是常用词表。",
                     "Completion has no type inference: each candidate labels its source (keyword/snippet/static table/project symbol) so you can tell real symbols from word lists."),
                h("折叠、括号与缩进", "Folding, brackets & indent"),
                b("行号槽箭头折叠 { } 块（头行与收尾行始终可见）；右上角折叠菜单与 ⌥⌘←/→、⌥⇧⌘←/→ 同样可用。查找、跳转、调试暂停落进折叠区会自动展开。",
                  "Gutter arrows fold { } blocks (first and last lines stay visible); the fold menu and ⌥⌘←/→, ⌥⇧⌘←/→ do the same. Find, jumps and debug pauses auto-expand folded regions they land in."),
                b("光标挨着 ( ) [ ] { } 时成对括号高亮，落单括号标红；注释与字符串里的括号不算。",
                  "Brackets next to the cursor highlight as a pair; unmatched ones turn red. Brackets in comments and strings don't count."),
                b("回车继承缩进、开括号后加一级、成对括号间回车展开三行、敲闭括号自动对齐；缩进单位按文件现有风格推断（Tab/2/4 空格），推断不出默认 4 空格。",
                  "Return keeps indent, adds a level after opening brackets, expands bracket pairs to three lines, and aligns closing brackets as you type. Indent unit is inferred from the file (Tab/2/4 spaces), defaulting to 4."),
                b("C/C++ 文件（.c/.cpp/.cc/.h/.hpp/.hh/.hxx 等）：按 C/C++ 关键字、非嵌套块注释、字符串/字符与预处理指令着色；支持括号匹配、折叠、自动缩进、格式化与查找替换。⌘/ 或编辑菜单「切换行注释」给选中行加上或去掉 //。当前版本只支持编辑，不支持在本机编译 C/C++。",
                  "C/C++ files (.c/.cpp/.cc/.h/.hpp/.hh/.hxx etc.): highlighted with C/C++ keywords, non-nesting block comments, strings/chars and preprocessor directives; bracket matching, folding, auto-indent, formatting, find and replace work too. ⌘/ or Toggle Line Comment in the editor menu adds or removes // on the selected lines. This version supports editing only — on-device C/C++ compilation is not available."),
            ]
        ),
        MXHelpTopic(
            id: "code-formatting",
            category: .editing,
            systemImage: "text.alignleft",
            titleZH: "代码格式化：重新缩进与 JSON 美化",
            titleEN: "Code Formatting: Re-Indent & JSON Pretty-Print",
            summaryZH: "⇧⌥F 格式化全文、⌃I 格式化选区；只动空白，不改字符串/注释内容。",
            summaryEN: "⇧⌥F formats the document, ⌃I the selection; whitespace only, string/comment contents untouched.",
            keywords: ["格式化", "缩进", "对齐", "美化", "geshihua", "format", "reindent", "json"],
            blocks: [
                p("编辑器右上角对齐菜单、⇧⌥F（全文）/ ⌃I（选区，无选区格式化光标行）或命令面板「格式化文档 / 格式化选区」执行。缩进风格（跟随文件推断 / 2 空格 / 4 空格 / Tab）、去行尾空白、连续空行只留一行、文末补换行都在设置「代码格式化」里调。",
                  "Run it from the align menu in the editor, ⇧⌥F (document) / ⌃I (selection, or the cursor line when nothing is selected), or the command palette. Indent style (infer from file / 2 spaces / 4 spaces / Tab), trailing-whitespace trimming, blank-line collapsing and the final newline live in Settings > Code Formatting."),
                b("Swift 与同类花括号语言（C/C++/Java/Kotlin/JS/TS/CSS/Go/Rust/C#/PHP 等）按括号栈重新缩进：switch 的 case 与 switch 齐平、case 体多一级，SwiftUI 修饰符链与视图齐平，表达式链与运算符续行多一级，参数/数组元素按括号深度。",
                  "Swift and similar brace languages (C/C++/Java/Kotlin/JS/TS/CSS/Go/Rust/C#/PHP…) re-indent by bracket stack: switch cases align with the switch and case bodies sit one level in, SwiftUI modifier chains align with their view, expression chains and operator continuations sit one level in, arguments and array elements follow bracket depth."),
                b("JSON（含 .xcstrings）真解析后美化：键顺序、字符串转义与数字字面量原样保留，空对象/数组保持 {} / []；选区可以只格式化一个 JSON 片段。解析失败如实报错并指出行列，一个字都不改。",
                  "JSON (including .xcstrings) is really parsed and pretty-printed: key order, string escapes and number literals are preserved verbatim, empty objects/arrays stay {} / []; a selection can format just a JSON fragment. Invalid JSON errors with line/column and changes nothing."),
                b("XML/HTML/plist 只重缩进标签行，纯文本行原样保留；Markdown 只去行尾空白（双空格硬换行保留、围栏代码块不动）并补文末换行。",
                  "XML/HTML/plist re-indents tag lines only and keeps text lines verbatim; Markdown only trims trailing whitespace (double-space hard breaks kept, fenced code untouched) and ensures a final newline."),
                note("说明：这不是 SwiftFormat——不重排声明、不折行/展开长行、不改运算符间距（foo(a,b) 不会变成 foo(a, b)）。字符串与注释内容永不改写：多行字符串与块注释的内部行原样保留。括号不配平时按现有结构缩进并弹窗明说；已经格式化好的文件会提示没有需要改动的行。",
                     "Note: this is not SwiftFormat — no reordering declarations, no wrapping/unwrapping long lines, no operator-spacing changes (foo(a,b) stays foo(a,b)). String and comment contents are never rewritten: multiline-string and block-comment interiors stay verbatim. Unbalanced brackets still format by the existing structure with a warning; an already-formatted file says so instead of doing nothing silently."),
            ]
        ),
        MXHelpTopic(
            id: "code-lint",
            category: .editing,
            systemImage: "checkmark.shield",
            titleZH: "Lint 检查：规则、修复与抑制注释",
            titleEN: "Lint: Rules, Fixes & Suppression Comments",
            summaryZH: "⌥⌘L 查当前文件、命令面板查全项目；26 条规则，可修复项一键修复。",
            summaryEN: "⌥⌘L lints the current file, the palette lints the project; 26 rules with one-tap fixes.",
            keywords: ["lint", "swiftlint", "检查", "静态检查", "规范", "jiancha", "force unwrap"],
            blocks: [
                p("编辑器右上角盾牌按钮、⌥⌘L 或命令面板「Lint 检查当前文件」查当前文件；命令面板「Lint 检查全项目」扫全部 Swift 文件并按文件分组。结果页按错误/警告/提示/可修复筛选，点条目跳到源码并选中问题处，扳手按钮修复单条，右上角魔杖修复全部（修复后自动重新检查）。",
                  "The shield button in the editor, ⌥⌘L, or Lint Current File in the palette checks the current file; Lint Project scans every Swift file grouped by file. Filter by error/warning/info/fixable, tap a row to jump to the source with the spot selected, use the wrench for one fix or the wand for fix-all (re-checks automatically after fixing)."),
                b("安全类：force_unwrap / force_cast（as!）/ force_try（try!）/ 空 catch / fallthrough / 调试 print / TODO·FIXME 标记。注释与字符串里的不算，print 在测试文件里不报。",
                  "Safety: force_unwrap / force_cast (as!) / force_try (try!) / empty catch / fallthrough / debug print / TODO·FIXME markers. Mentions in comments and strings don't count; print is not flagged in test files."),
                b("规模类：行长（默认 120 字符警告）、文件长、函数体长、类型体长、嵌套深度、圈复杂度。阈值可在设置「Lint 检查」调行长，其余走默认值或 .swiftlint.yml。",
                  "Size: line length (120 chars by default), file length, function/type body length, nesting depth, cyclomatic complexity. The line-length limit is in Settings > Lint; the rest use defaults or .swiftlint.yml."),
                b("风格类（多可一键修复）：行尾空白、连续空行、文末换行、缩进混用、冒号/逗号间距、开括号位置、行尾分号、多余 -> Void、枚举字符串值重复、修饰符顺序、fileprivate、标识符命名大小写。多行字符串内部的空白是内容，不报不修。",
                  "Style (mostly fixable): trailing whitespace, blank-line runs, final newline, mixed indentation, colon/comma spacing, opening-brace placement, trailing semicolons, redundant -> Void, duplicate enum string values, modifier order, fileprivate, identifier casing. Whitespace inside multiline strings is content and is never flagged or touched."),
                b("配置：设置「Lint 检查」逐条开关规则并调行长；项目根目录有 .swiftlint.yml 时叠加其 disabled_rules 与长度/嵌套阈值子集（其余键忽略，结果页会标明已叠加）。",
                  "Configuration: Settings > Lint toggles each rule and sets the line-length limit; a .swiftlint.yml at the project root adds its disabled_rules and size/nesting thresholds subset (other keys ignored, and the results page says when it was applied)."),
                b("抑制：与 SwiftLint 同写法——// swiftlint:disable:next force_unwrap 只抑制下一行，// swiftlint:disable 规则名 … // swiftlint:enable 抑制一段，不写规则名抑制全部。被抑制的问题数会在结果页如实报出。",
                  "Suppression matches SwiftLint: // swiftlint:disable:next force_unwrap for one line, // swiftlint:disable <rule> … // swiftlint:enable for a range, no rule name means all. Suppressed counts are reported honestly."),
                note("说明：本地静态检查没有类型推断，不做 unused_import 这类需要编译器信息的规则；命名/复杂度/函数长度是括号栈近似。结果是建议、不阻止构建。当前文件修复只改编辑缓冲不自动保存；全项目修复写回并保存，点修复全部前会确认。修复逐处核对原文，检查后被改过的位置跳过并计数。",
                     "Note: on-device checks have no type inference, so compiler-grade rules like unused_import are not included; naming/complexity/body-length are bracket-stack approximations. Findings are advice and never block builds. Current-file fixes change only the edit buffer; project fix-all writes and saves after confirmation. Every fix verifies the original text first — spots changed since the check are skipped and counted."),
            ]
        ),
        MXHelpTopic(
            id: "code-snippets",
            category: .editing,
            systemImage: "curlybraces",
            titleZH: "代码片段库：插入、自建与 Xcode 互通",
            titleEN: "Code Snippets: Insert, Create & Xcode Interop",
            summaryZH: "⇧⌘L 打开片段库，44 个内置片段按分类搜索插入，也可自建、收藏、导入导出 .codesnippet。",
            summaryEN: "⇧⌘L opens the snippet library: 44 built-in snippets by category, plus your own, favorites, and .codesnippet import/export.",
            keywords: ["片段", "片段库", "模板", "pianduan", "snippet", "library", "codesnippet"],
            blocks: [
                p("编辑器右上角花括号菜单、⇧⌘L 或命令面板「代码片段库」打开。内置片段分控制流、声明与类型、SwiftUI、并发、Foundation、测试六类，标题、触发词、关键词、正文都能搜；点行尾 + 直接插入光标处（替换选区），后续行自动按光标行缩进平移，第一个 <#占位符#> 会被选中打字即覆盖，Tab 或菜单「下一个占位符」逐个跳。",
                  "Open it from the curly-braces menu in the editor, ⇧⌘L, or the command palette. Built-ins cover control flow, declarations, SwiftUI, concurrency, Foundation and testing; search matches title, trigger, keywords and body. Tap + to insert at the cursor (replacing the selection); later lines shift to the cursor line's indent, the first <#placeholder#> is selected ready to type over, and Tab or \"Next Placeholder\" jumps through the rest."),
                b("触发词进补全：打触发词（如 func、guardlet、navstack）时补全候选里就有对应片段，自建片段的触发词同样生效。触发词不能与已有片段重复，留空则只在库里插入。",
                  "Triggers join completion: type a trigger (func, guardlet, navstack…) and the snippet is a candidate; custom triggers work the same. Triggers must be unique across snippets; leave one empty for library-only insertion."),
                b("自建：库里 + 新建，或在编辑器选中代码用花括号菜单「将选区存为片段」（没选区存当前行，共同缩进自动去掉）。正文按零缩进写、占位符写 <#name#>。内置片段不能直接改，复制为我的片段后随便改。",
                  "Create your own with + in the library, or select code in the editor and use \"Create Snippet from Selection\" (current line when nothing is selected; common indent is stripped). Write bodies at zero indent with <#name#> placeholders. Built-ins can't be edited directly — duplicate one as yours first."),
                b("收藏与最近：行尾星星收藏，插入过的进「最近使用」，都持久化、重启不丢。",
                  "Favorites and recents: star a row to favorite it; inserted snippets land in Recent. Both persist across launches."),
                b("与 Xcode 互通：任意片段可导出 .codesnippet，放进 Mac 的 ~/Library/Developer/Xcode/UserData/CodeSnippets/ 就能在 Xcode 里用；Xcode 的 Swift .codesnippet 也能导入（多选），触发词冲突会自动清空并明说。",
                  "Xcode interop: export any snippet as .codesnippet and drop it into ~/Library/Developer/Xcode/UserData/CodeSnippets/ on a Mac to use it in Xcode; Xcode Swift .codesnippet files import back (multi-select), with conflicting triggers cleared and reported."),
                note("说明：作用域（顶层/类型内/代码块）只作登记、展示与导出，补全不按作用域过滤——本地没有语义分析，硬猜上下文只会把想要的片段藏掉。非 Swift 的 .codesnippet 导入会如实报错。",
                     "Note: scope (top level / inside a type / code block) is recorded, shown and exported, but completion is not scope-filtered — without semantic analysis, guessing context would hide snippets you want. Non-Swift .codesnippet files are rejected with the reason stated."),
            ]
        ),
        MXHelpTopic(
            id: "file-templates",
            category: .editing,
            systemImage: "doc.badge.gearshape",
            titleZH: "文件模板：按模板新建与自定义",
            titleEN: "File Templates: Create & Customize",
            summaryZH: "文件树 + 菜单或 ⌘N 打开模板库，16 个内置模板填文件名生成文件，也可自建、收藏、导入导出。",
            summaryEN: "Open the template library from the tree + menu or ⌘N: 14 built-ins create files by name, plus your own, favorites, and import/export.",
            keywords: ["文件模板", "模板", "新建文件", "wenjian muban", "file template", "new file", "mxfiletemplate"],
            blocks: [
                p("文件树导航头 + 菜单「新建文件（模板）…」、⌘N 或命令面板「新建文件（模板）」打开。内置模板分 SwiftUI、声明与类型、服务与并发、测试、资源与文档五类，标题、扩展名、关键词、正文都能搜；点行尾 + 填文件名（可带文件夹，如 Views/HomeView.swift，没写扩展名自动补）就生成并打开，初始名与已有文件撞名时自动加数字避开。",
                  "Open it from the tree header + menu (New File from Template…), ⌘N, or the command palette. Built-ins cover SwiftUI, declarations, services, testing, and documents; search matches title, extension, keywords and body. Tap + , name the file (folders allowed, e.g. Views/HomeView.swift; the extension is appended when omitted), and it is created and opened — the suggested name steps aside with a number when taken."),
                b("变量沿用 Xcode 写法，生成时替换：___FILEBASENAME___ 文件名、___FILEBASENAMEASIDENTIFIER___ 清洗后的类型名（改文件名类型名跟着变）、___FILENAME___、___PROJECTNAME___ 项目名、___FULLUSERNAME___ 作者、___ORGANIZATIONNAME___ 组织、___DATE___ 日期、___COPYRIGHT___ 版权行。作者/组织在生成表单填并记住上次填写，作者留空写 MiniXcode。",
                  "Variables use Xcode syntax and fill in on create: ___FILEBASENAME___ file name, ___FILEBASENAMEASIDENTIFIER___ sanitized type name (renaming the file renames the type), ___FILENAME___, ___PROJECTNAME___, ___FULLUSERNAME___ author, ___ORGANIZATIONNAME___, ___DATE___, ___COPYRIGHT___. Author/organization are entered in the create form and remembered; a blank author becomes MiniXcode."),
                b("自定义变量：正文里写 ___VARIABLE_名字___（如扩展模板的 ___VARIABLE_typeName___），生成表单会出填写框；没填或认不出的 ___XXX___ 原样写进文件并在预览里明说，不悄悄吞掉。",
                  "Custom variables: write ___VARIABLE_name___ in the body (like the extension template's ___VARIABLE_typeName___) and the create form prompts for it. Unfilled or unknown ___XXX___ tokens stay as-is in the file and are called out in the preview."),
                b("自建：库里 + 新建（标题、分类、扩展名、默认文件名、正文，变量可一键插入），或长按项目文件「存为文件模板」——文件名与同名类型自动换成变量，其余原文保留，项目专属名字要自己检查。内置模板不能直接改，复制为我的模板后随便改。正文可为空（空白文件模板）。",
                  "Create your own with + in the library (title, category, extension, default name, body, one-tap variable insertion), or long-press a project file and save it as a template — the file name and same-named type become variables, the rest stays verbatim, so check for project-specific names. Built-ins can't be edited directly; duplicate one as yours first. An empty body makes a blank-file template."),
                b("收藏与最近：行尾星星收藏，按模板生成过文件的进「最近使用」，都持久化、重启不丢。",
                  "Favorites and recents: star a row to favorite it; templates you've created files from land in Recent. Both persist across launches."),
                note("说明：导入/导出是 MiniXcode 的 .mxfiletemplate（JSON），不是 Xcode 的 .xctemplate 文件夹包，.xctemplate 不能直接导入——但变量写法与 Xcode 一致，正文粘到 Mac 的 .xctemplate 里可直接用。模板只生成一个文件。",
                     "Note: import/export uses MiniXcode's .mxfiletemplate (JSON), not Xcode .xctemplate bundles, which can't be imported directly — but the variable syntax matches Xcode, so bodies paste straight into a .xctemplate on a Mac. Each template creates one file."),
            ]
        ),
        MXHelpTopic(
            id: "search-navigation",
            category: .editing,
            systemImage: "magnifyingglass",
            titleZH: "搜索与导航：查找、跳转与大纲",
            titleEN: "Search & Navigation: Find, Jump, Outline",
            summaryZH: "文件内查找替换、全项目搜索、TODO 标记、跳转定义与文件大纲。",
            summaryEN: "In-file find & replace, project-wide search, TODO markers, jump to definition and file outline.",
            keywords: ["搜索", "查找", "替换", "跳转", "大纲", "sousuo", "chazhao", "search", "outline", "todo"],
            blocks: [
                b("文件内：⌘F 查找、⌘G 下一个、⌘L 跳转行；大小写/全词、匹配计数、替换当前/全部。",
                  "In file: ⌘F find, ⌘G next, ⌘L go to line; case/whole-word options, match counts, replace one/all."),
                b("全项目：文件树导航头放大镜或 ⌘⇧F，跨全部文件（含未保存编辑）查找，支持正则（替换可用 $1 捕获组）与包含过滤（如 *.swift, *.md）。全部替换先报真实处数与文件数确认，写回逐文件保存，无撤销——确认框会明说。",
                  "Project-wide: magnifier in the tree header or ⌘⇧F, across all files including unsaved edits, with regex ($1 capture groups in replace) and include filters (e.g. *.swift, *.md). Replace-all reports exact counts first and saves per file; there is no undo — the confirmation says so."),
                b("TODO 标记：文件树清单按钮扫注释里的 TODO/FIXME/MARK/NOTE/XXX/HACK（字符串里的不算），按文件分组、种类筛选，点条目跳转，上/下按钮跨文件循环跳。",
                  "TODO markers: the checklist button scans comments for TODO/FIXME/MARK/NOTE/XXX/HACK (not strings), grouped by file with kind filters; tap to jump, prev/next cycles across files."),
                b("跳转定义：光标放符号上点箭头按钮或 ⌃⌘J，跳到项目内定义；多候选弹列表选。系统框架符号不在本地索引内，查不到如实提示。",
                  "Jump to definition: arrow button or ⌃⌘J with the cursor on a symbol; multiple candidates show a picker. System framework symbols aren't in the local index — it says so instead of guessing."),
                b("文件大纲：每窗格面包屑条右侧按钮或 ⌃⌘O，类型/成员/MARK 分组树可搜索筛选；面包屑显示路径 › 当前符号链，点一段跳到该声明。",
                  "Outline: breadcrumb-bar button or ⌃⌘O — type/member/MARK tree with search and filters. The breadcrumb shows path › current symbol chain; tap a segment to jump."),
            ]
        ),
        MXHelpTopic(
            id: "swiftui-preview",
            category: .editing,
            systemImage: "eye",
            titleZH: "SwiftUI 预览：本地解释渲染",
            titleEN: "SwiftUI Preview: Local Interpreted Rendering",
            summaryZH: "编辑器右上角眼睛菜单切换仅编辑/分屏/仅预览，打字防抖刷新。",
            summaryEN: "Eye menu in the editor toggles editor/split/preview; refreshes debounced as you type.",
            keywords: ["预览", "swiftui", "yulan", "preview", "canvas"],
            blocks: [
                p("编辑器右上角眼睛菜单：仅编辑 / 分屏 / 仅预览。支持常用容器、控件与修饰符，字面量 @State/let 默认值插值求值，项目内自定义 View 跨文件展开，#Preview / PreviewProvider 入口与多根切换。打字后约 250ms 防抖刷新。",
                  "Eye menu in the editor: editor only / split / preview only. Common containers, controls and modifiers render; literal @State/let defaults interpolate; in-project custom views expand across files; #Preview / PreviewProvider entries and multiple roots switch. Refresh is debounced ~250ms after typing."),
                note("预览只渲染常用 SwiftUI 视图，不等同于编译运行：暂不支持的视图显示空白框，部分修饰符、条件分支与交互闭包不执行，会逐条列在画布顶部的「未模拟」诊断里。预览效果仅供参考，以真机运行为准。",
                     "Preview renders common SwiftUI views and is not compiled execution: views that are not supported yet show an empty box; some modifiers, branches and interaction closures do not run and are listed in the \"not simulated\" diagnostics atop the canvas. Treat the preview as a guide, not proof that the app runs on a device."),
            ]
        ),
        MXHelpTopic(
            id: "refactoring-quickhelp",
            category: .editing,
            systemImage: "wand.and.stars",
            titleZH: "重构、文档注释与快速帮助",
            titleEN: "Refactoring, Doc Comments & Quick Help",
            summaryZH: "重命名跨文件预览、提取方法分析、/// 模板生成、符号签名与文档弹层。",
            summaryEN: "Rename with cross-file preview, extract-method analysis, /// templates, signature & docs popover.",
            keywords: ["重构", "重命名", "提取方法", "文档注释", "快速帮助", "chonggou", "refactor", "rename", "doc comment"],
            blocks: [
                b("重命名符号（扳手菜单 / ⌃⌘E）：先出跨文件预览，逐条列出将改的声明/引用/成员访问并可取消勾选；参数标签、注释/字符串、同名重载、作用域外同名跳过并计数，新名冲突直接拦下。光标在参数、for/if let、闭包参数上也能改，只改其作用域内。",
                  "Rename (wrench menu / ⌃⌘E): cross-file preview first, every declaration/reference/member access listed and uncheckable; argument labels, comments/strings, same-name overloads and out-of-scope names are skipped and counted; name conflicts block. Parameters, for/if-let and closure parameters rename within their scope."),
                b("提取方法（⌥⌘M）：选中代码分析自由变量变参数、后面还用的变量变返回值、类型尽量推断（推不出给 <#Type#> 占位）；return/break/defer 跨界、多返回值等直接拦下并说明。长函数可用「提取提示」扫描建议。",
                  "Extract method (⌥⌘M): free variables become parameters, later-used variables become the return value, types inferred where possible (<#Type#> placeholder otherwise); return/break/defer crossing the boundary and multiple returns block with reasons. \"Extract hints\" scans long functions for candidates."),
                b("文档注释（书本菜单 / ⌥⌘/）：光标放声明行生成 Xcode 式 /// 模板（摘要占位、参数、Throws、Returns），已有注释只补缺失条目、原文保留。",
                  "Doc comment (book menu / ⌥⌘/): Xcode-style /// template for the declaration at the cursor (summary placeholder, parameters, Throws, Returns); existing comments only gain missing entries."),
                b("快速帮助（书本菜单 / ⌃⌘?）：光标符号的完整签名、可用性、文档注释分区与跳转定义；系统符号只认补全静态表并明说无文档。",
                  "Quick Help (book menu / ⌃⌘?): full signature, availability, doc-comment sections and jump to definition for the symbol at the cursor; system symbols come from the static table and say they have no docs."),
                note("以上都基于本地正则+括号栈索引，非 SourceKit、无类型推断：同名成员在不同类型里靠重命名预览逐条核对，字符串里的类型名不自动改。应用前会核对文件未被改过，改动逐文件保存，可在本地 Git 看差异或丢弃。",
                     "All of this uses a local regex + bracket-stack index — not SourceKit, no type inference: same-name members in different types need the rename preview checked line by line, and type names inside strings aren't rewritten. Files are verified unchanged before applying; changes save per file and can be reviewed or discarded in Local Git."),
            ]
        ),

        // MARK: 构建与工具链
        MXHelpTopic(
            id: "toolchain-slots",
            category: .building,
            systemImage: "shippingbox",
            titleZH: "工具链：导入 Xcode 安装包与 SDK",
            titleEN: "Toolchain: Import Xcode Archive & SDK",
            summaryZH: "导入 .xip/.aea 真解析并自动提取 iPhoneOS.sdk，重启不丢。",
            summaryEN: "Import .xip/.aea with real parsing and auto-extract iPhoneOS.sdk; it survives relaunch.",
            keywords: ["工具链", "sdk", "xip", "aea", "caowei", "toolchain", "xcode 下载"],
            blocks: [
                p("工具链页集中导入 Xcode 安装包和签名材料：SDK 是否就绪、版本与提取进度一眼可见。入口在「更多」页的「工具链与签名」或命令面板。",
                  "The Toolchain page imports the Xcode archive and signing material in one place: SDK readiness, version and extraction progress are visible at a glance. Open it from \"Toolchain & Signing\" in More or from the command palette."),
                b("导入 .aea/.xip 先真解析文件头与目录，成功后自动提取 iPhoneOS.sdk 并写入记录，随时可取消，重启不丢。",
                  "Importing .aea/.xip parses the header and table of contents, then auto-extracts iPhoneOS.sdk and writes a record; cancel anytime, and it survives relaunch."),
                b("Xcode 安装包从 Apple Developer 下载页登录后下载（.aea 体积更小、.xip 为传统格式，两种都认）；解析不写死某个版本，新版官方包也能导入。",
                  "Get the Xcode archive from the Apple Developer downloads page after signing in (.aea is smaller, .xip is the legacy format — both work). Parsing isn't pinned to one version, so newer official archives import too."),
                note("导入大文件需要足够可用空间；提取只取需要的 SDK 部分，不把整个 Xcode 塞进沙盒。空间不足时如实报错，不留下半成品。",
                     "Large archives need enough free space; extraction takes only the SDK parts needed, not all of Xcode. If space runs out it errors honestly instead of leaving a half-extracted result."),
            ]
        ),
        MXHelpTopic(
            id: "signing",
            category: .building,
            systemImage: "signature",
            titleZH: "签名材料：证书与描述文件",
            titleEN: "Signing Material: Certificates & Profiles",
            summaryZH: "主流程用 Apple ID 登录自动申请证书与描述文件；也可导入已有 .cer/.mobileprovision（.p12 不收密码）。",
            summaryEN: "Sign in with Apple ID to provision a certificate and profile automatically; you can also import .cer/.mobileprovision (.p12 metadata only, no password collected).",
            keywords: ["签名", "证书", "描述文件", "apple id", "qianming", "zhengshu", "signing", "certificate", "provisioning", "双重认证"],
            blocks: [
                p("工具链页签名区主流程：填 Apple ID 邮箱和密码登录，双重认证时输入 6 位验证码，成功后自动申请开发证书与描述文件、登记进两个槽位并建立本机签名会话。已有证书/描述文件可在「高级：导入已有证书」手动导入（文件复制进沙盒 Signing/ 并持久化登记）：",
                  "Main flow in the Toolchain page's signing section: sign in with Apple ID email and password, enter the 6-digit code for two-factor authentication, then a development certificate and profile are requested automatically and registered into both slots to create a local signing session. Existing files can be imported under \"Advanced: import existing certificate\" (files copy into the sandbox Signing/ folder and registrations persist):"),
                b("手动导入 .cer/.crt：真解析 DER/PEM，显示 CN、OU（Team ID）与有效期。",
                  "Manual import of .cer/.crt: real DER/PEM parsing — CN, OU (Team ID) and validity shown."),
                b("手动导入 .mobileprovision：真解析内嵌 plist，显示名称、Team、Bundle ID 与到期时间。",
                  "Manual import of .mobileprovision: embedded plist parsed — name, Team, Bundle ID and expiry shown."),
                b("手动导入 .p12：只登记元数据，不收集、不保存密码。",
                  "Manual import of .p12: metadata only — no password is collected or stored."),
                note("主流程用 Apple ID 邮箱和密码登录：密码只用于本次登录请求，不写入日志；默认只在内存里，成功、失败、取消都会清空。只有你主动勾选「记住登录」才会把邮箱和密码存入本机 Keychain；退出登录不删，点「忘记已保存的密码」才删。Anisette 服务只接收获取设备请求头的 GET，不带邮箱或密码。免费 Apple ID 已有旧开发证书且达到数量上限时，会先吊销旧证书再申请新证书（登录前有提示）；iOS 读不到本机 UDID，需要填 UDID 或先用 Xcode 登录登记设备。免费 Apple ID 的限制（应用数量、有效期等）由 Apple 决定，MiniXcode 不绕过。",
                     "The main flow signs in with Apple ID email and password: the password is used only for that login request and is never logged; by default it stays in memory only and is cleared on success, failure, or cancel. Only when you turn on \"Remember login\" are the email and password stored in this device's Keychain; signing out keeps them, and \"Forget saved password\" deletes them. The Anisette service only receives a GET for device headers, with no email or password. If a free Apple ID already has an old development certificate and hits the certificate limit, the old certificate is revoked before a new one is requested (the login screen warns first). iOS cannot read this device's UDID, so you must enter a UDID or register a device by signing in with Xcode first. Free Apple ID limits (app count, validity) are Apple's rules; MiniXcode doesn't bypass them."),
            ]
        ),
        MXHelpTopic(
            id: "build-ipa",
            category: .building,
            systemImage: "hammer",
            titleZH: "构建与 IPA：流水线、日志与产物",
            titleEN: "Build & IPA: Pipeline, Log & Artifacts",
            summaryZH: "校验工具链→编译→链接→组装 .app→签名→打包 IPA，日志与产物持久化。",
            summaryEN: "Validate toolchain → compile → link → assemble .app → sign → package IPA; log and artifacts persist.",
            keywords: ["构建", "ipa", "打包", "日志", "goujian", "build", "archive"],
            blocks: [
                p("构建页（工具栏锤子图标 / 检查器构建页签）真跑流水线：校验工具链 → 编译 → 链接 → 组装 .app → 签名 → 打包 IPA。项目文件落盘为源文件参与构建；Info.plist 真覆盖 .app 默认值，本地化文案表真编译成各语言 .strings 进包，解析失败构建直接报错。",
                  "The Build page (toolbar hammer / inspector tab) runs the real pipeline: validate toolchain → compile → link → assemble .app → sign → package IPA. Project files are written out as sources; your Info.plist overrides .app defaults; the localization table compiles to per-language .strings in the bundle; parse failures fail the build."),
                b("诊断按错误/警告筛选，点诊断跳文件行；构建日志按阶段记录并持久化，重启可看、可复制。",
                  "Diagnostics filter by error/warning and tap through to file lines; the staged build log persists across relaunch and can be copied."),
                b("IPA 产物扫描真实文件，可分享或导出到「文件」。优化等级与「允许未签名 IPA」可调（优化等级与 Scheme 同一数据源）。",
                  "IPA artifacts scan real files and share/export to Files. Optimization level and \"allow unsigned IPA\" are adjustable (optimization shares one source with the Scheme)."),
                b("资源目录暂不打包进 .app，构建日志会说明；SPM 包当前只登记校验，日志会说明有几个包未参与编译。",
                  "Asset catalogs are not packaged into the .app yet, and the build log says so. SPM packages are only recorded and validated for now; the log states how many packages did not take part."),
                note("当前版本还不能在本机编译源码，构建会在编译阶段说明原因，不会生成 IPA。项目含 C/C++ 文件时，构建入口会直接提示不支持本机编译 C/C++，并建议在 Mac 上用 Xcode 构建；C/C++ 文件仍可在设备上编辑。工具链与签名可以先配好，供之后的构建使用。",
                     "This version cannot compile sources on-device yet: builds stop at the compile stage with the reason shown and do not produce an IPA. If a project contains C/C++ files, build actions say on-device C/C++ compilation is not supported and suggest building with Xcode on a Mac; C/C++ files can still be edited on device. Toolchain and signing can be set up now for later builds."),
            ]
        ),
        MXHelpTopic(
            id: "diagnostics",
            category: .building,
            systemImage: "stethoscope",
            titleZH: "诊断页：测试、性能、崩溃、内存图、线程、网络、能耗与启动",
            titleEN: "Diagnostics: Tests, Performance, Crashes, Memory, Threads, Network, Energy & Launch",
            summaryZH: "真扫描发现用例、真日志解析结果、真采样性能、真解析 .ips、静态引用图查引用循环、静态线程检查查并发形态、静态网络检查查请求形态、静态能耗检查查耗电形态、静态启动路径检查查拖慢首帧形态。",
            summaryEN: "Real test discovery, log parsing, performance sampling, .ips parsing, a static reference graph for retain cycles, a static thread check for concurrency shapes, a static network check for request shapes, a static energy check for drain shapes, and a static launch-path check for first-frame drag.",
            keywords: ["诊断", "测试", "性能", "崩溃", "内存图", "引用循环", "泄漏", "线程", "线程检查器", "并发", "死锁", "数据竞争", "zhenduan", "ceshi", "xiancheng", "test", "crash", "performance", "memory", "retain cycle", "leak", "thread", "thread inspector", "concurrency", "deadlock", "data race", "mainactor", "actor", "sendable", "网络", "网络检查器", "wangluo", "network", "network inspector", "urlsession", "http", "https", "ats", "api", "端点", "endpoint", "抓包", "能耗", "能耗检查器", "nenghao", "energy", "energy inspector", "耗电", "battery", "电池", "省电", "定时器", "定位", "启动", "启动性能", "qidong", "launch", "launch performance", "冷启动", "首帧", "cold launch", "first frame", "signpost", "metrickit"],
            blocks: [
                b("单元测试：从源码真扫描发现用例（XCTestCase 含间接继承与 extension、Swift Testing 的 @Test；注释/字符串里的假代码不算），按套件分组勾选搜索，点用例跳源码行。结果来自真日志解析——粘贴 Xcode / xcodebuild / GitHub Actions 输出即可看通过/失败/跳过与断言位置。",
                  "Unit tests: discovered by scanning sources (XCTestCase incl. indirect inheritance and extensions, Swift Testing @Test; fake code in comments/strings excluded), grouped by suite with search; tap to jump to source. Results come from parsing real logs — paste Xcode / xcodebuild / GitHub Actions output for pass/fail/skip and assertion locations."),
                b("性能日志：真采样 MiniXcode 自身进程（内存、CPU%、热状态、低电量、可用空间），每秒记录会话画折线图，历史最多 20 段持久化，可复制文本报告。",
                  "Performance: real sampling of the MiniXcode process (memory, CPU%, thermal state, low power, free space), per-second sessions with charts, up to 20 persisted, copyable text report."),
                b("崩溃日志：导入 .ips / .crash 真解析（进程、版本、系统、设备、异常、崩溃线程帧，App 帧高亮），可看原文、复制摘要、分享原文件。从「设置 → 隐私与安全性 → 分析与改进 → 分析数据」导出 .ips 后导入。",
                  "Crash logs: import .ips / .crash with real parsing (process, version, OS, device, exception, crashing-thread frames, app frames highlighted); view raw, copy summary, share original. Export .ips from Settings → Privacy & Security → Analytics & Improvements → Analytics Data."),
                b("内存图：静态扫描项目类型与存储属性画引用图（强/weak/unowned/Observed/static 边分开标），提示强引用环、强 delegate、存储闭包强捕获 self、重复 Timer、通知闭包观察者与 Combine sink/assign(to:on:) 滞留，点提示跳源码行，也可复制文本报告。命令面板搜「内存图」直达。",
                  "Memory graph: statically scans types and stored properties into a reference graph (strong/weak/unowned/observed/static edges), flagging strong cycles, strong delegates, stored closures capturing self, repeating timers, notification observers, and Combine sink/assign(to:on:) retention. Tap a finding to jump to source; copy a text report. Search \"memory graph\" in the command palette."),
                b("线程：静态扫描并发形态清单（@MainActor/actor/Task/队列/锁/信号量/@Published/@State，每处标推断上下文），提示主队列 sync 死锁、后台改 UI 或 @Published/@State、阻塞主线程/协作线程池、持锁跨 await、全局/静态可变状态、@unchecked Sendable 无锁、Task.detached 与裸 Thread，点提示跳源码行，可按严重程度筛选、复制文本报告。命令面板搜「线程检查器」直达。",
                  "Threads: a static concurrency-site list (@MainActor/actor/Task/queues/locks/semaphores/@Published/@State, each with inferred context) plus hints for main-queue sync deadlock, off-main UI or @Published/@State mutation, blocking the main thread or cooperative pool, locks held across await, global/static mutable state, unguarded @unchecked Sendable, Task.detached and raw Thread. Tap to jump, filter by severity, copy a text report. Search \"thread inspector\" in the command palette."),
                b("网络：静态扫描网络形态清单（URLSession/URLRequest/任务/端点/请求头/可达性/认证 delegate，端点只显示 scheme://host、凭据脱敏），提示明文 http/ws 端点、ATS 放行、硬编码凭据、证书信任绕过、URL 强解包与未编码、查询串拼接、同步网络读、任务未 resume、丢弃或未查 HTTP 状态码、丢弃错误、带 body 未设 Content-Type、超时过大、session delegate 未失效、后台 session 空标识，点提示跳源码行，可按严重程度筛选、复制文本报告。命令面板搜「网络检查器」直达。",
                  "Network: a static networking-site list (URLSession/URLRequest/tasks/endpoints/headers/reachability/auth delegates; endpoints show scheme://host only, credentials redacted) plus hints for cleartext http/ws endpoints, ATS allowances, hardcoded credentials, trust bypass, force-unwrapped or unencoded URLs, query concatenation, synchronous network reads, unresumed tasks, discarded or unchecked HTTP status, discarded errors, body without Content-Type, excessive timeouts, never-invalidated session delegates and empty background identifiers. Tap to jump, filter by severity, copy a text report. Search \"network inspector\" in the command palette."),
                b("能耗：静态扫描能耗形态清单（定时器/显示刷新/定位/运动传感器/后台/音视频采集/蓝牙/动画），提示高频重复定时器与从不失效、空转忙等与短间隔轮询、DisplayLink 从不暂停与 90/120Hz 高帧率、屏幕常亮与亮度拉满、定位最高精度/无距离过滤/后台持续/从不停止、运动传感器高频采样与从不停止、采集从不停止、蓝牙重复扫描与从不停止、无限循环动画、后台持有从不释放、Info.plist 常驻型后台模式（location/audio/voip 等，fetch/processing 等系统调度型不报）、无低电量/热状态适配，点提示跳源码行，可按严重程度筛选、复制文本报告。命令面板搜「能耗检查器」直达。",
                  "Energy: a static energy-site list (timers/display/location/motion/background/capture/bluetooth/animation) plus hints for frequent repeating timers that never invalidate, busy-wait and short-interval polling, display links never paused and 90/120Hz rates, kept-awake screen and max brightness, best-accuracy/no-filter/background/never-stopped location, high-frequency never-stopped motion, capture never stopped, duplicate/never-stopped Bluetooth scans, endless animations, background holds never ended, persistent UIBackgroundModes (location/audio/voip; system-scheduled fetch/processing exempt) and missing low-power/thermal adaptation. Tap to jump, filter by severity, copy a text report. Search \"energy inspector\" in the command palette."),
                b("启动：静态认定启动路径（@main App 的 init/body/存储属性、App/SceneDelegate 启动回调、根视图 init/body/onAppear、启动期直接调用的一层辅助函数与直接构造类型的 init），只在启动路径里提示同步文件 IO、阻塞等待与主队列 sync 死锁、启动期网络请求、同步开数据库、同步解码/正则编译、一次初始化多个 SDK、首帧前弹授权框、UserDefaults.synchronize、过长启动函数、急切构造多个状态对象、启动期摸多个单例、TabView 多页签一次构造、Info.plist 缺启动屏、无 signpost/MetricKit 度量；Task/后台队列/.task 里延后执行的只登记「已延后」不出提示，主队列 async 里的重活降为「有可能」，点提示跳源码行，可按严重程度筛选、复制文本报告。命令面板搜「启动性能」直达。",
                  "Launch: statically identifies the launch path (@main app init/body/stored properties, app/scene-delegate launch callbacks, root view init/body/onAppear, one level of directly called helpers and directly constructed types' inits) and flags only there: synchronous file IO, blocking waits and main-queue sync deadlock, launch-time network requests, synchronous database opens, synchronous decode/regex compilation, many SDKs initialized at launch, authorization prompts before the first frame, UserDefaults.synchronize, oversized launch functions, many eagerly created state objects, many singletons touched at launch, TabView building many tabs, missing launch screen in Info.plist, and no signpost/MetricKit metrics. Work deferred via Task/background queues/.task is listed as deferred without findings; heavy work in main-queue async is downgraded to \"possible\". Tap to jump, filter by severity, copy a text report. Search \"launch performance\" in the command palette."),
                note("内存图、线程、网络、能耗与启动检查都是静态分析，不是 Xcode 运行时 Memory Graph / Thread Inspector / Network / Energy Impact / App Launch 报告：没有堆对象、引用计数、真实线程列表与调用栈，也没有请求瀑布、字节数、耗时、真实耗电/唤醒次数与冷启动/首帧耗时；上下文、端点、间隔与启动路径靠源码形态推断、认不出的标未知/有可能（启动只展开一层辅助函数，dyld/pre-main 与二进制体积看不到），运行时是否真泄漏/真竞争/真发错请求/真耗电/真拖慢启动须在 Mac 或真机上用 Memory Graph / Instruments / Thread Sanitizer / Network 报告、抓包、Energy Impact 或 App Launch/MetricKit 复核；系统类型不在内存图里。当前版本还不能在本机编译运行测试：点「运行选中」会按顺序说明缺少的条件（项目、用例、勾选状态、工具链、本机编译）。性能采样的是 MiniXcode 自身，不是目标 App——对目标 App 的性能采样需要真机调试支持。",
                     "Memory graph, thread, network, energy and launch checks are static analysis, not Xcode's runtime Memory Graph / Thread Inspector / Network / Energy Impact / App Launch reports: no heap objects, retain counts, real thread list or stacks, and no request waterfall, byte counts, timings, real drain/wakeup counts or cold-launch/first-frame times; contexts, endpoints, intervals and the launch path are inferred from source shapes, unknown stays unknown (launch expands one helper level; dyld/pre-main and binary size are invisible). Verify real leaks/races/requests/drain/launch drag on a Mac or device with Memory Graph / Instruments / Thread Sanitizer / the Network report, a proxy, Energy Impact or App Launch/MetricKit; system types are not in the memory graph. This version cannot compile or run tests on-device yet: \"Run selected\" reports each missing requirement in order. Performance sampling measures MiniXcode itself, not your app — sampling your app needs device debugging support."),
            ]
        ),

        // MARK: 项目管理
        MXHelpTopic(
            id: "projects-import-export",
            category: .managing,
            systemImage: "folder",
            titleZH: "项目：新建、导入与导出",
            titleEN: "Projects: Create, Import & Export",
            summaryZH: "模板新建、GitHub 公开仓库拉取、ZIP 往返、最近项目恢复。",
            summaryEN: "Template creation, public GitHub pull, ZIP round-trip, recent-project restore.",
            keywords: ["项目", "导入", "导出", "zip", "github", "模板", "visionos", "vision pro", "catalyst", "watchos", "tvos", "swiftdata", "coredata", "core data", "数据库", "持久化", "xiangmu", "daoru", "import", "export", "template"],
            blocks: [
                b("新建：SwiftUI 模板自带 AppIcon + AccentColor 资源目录、Info.plist、en + zh-Hans 本地化文案表，老项目也能从文件树 + 菜单补这三样。",
                  "Create: the SwiftUI template includes AppIcon + AccentColor catalog, Info.plist and an en + zh-Hans localization table; older projects can add all three from the tree's + menu."),
                b("平台模板：新建可选 Widget/Live Activity/分享/通知/App Clip/watchOS/tvOS 等独立 target 模板，或 macOS Catalyst / visionOS 同 target 适配模板（平台判断源码 + Xcode 开启说明，visionOS 另带沉浸空间场景）；老项目从文件树 + 菜单添加。说明：MiniXcode 本机只有 iPhoneOS.sdk，构建的 IPA 只有 iOS 版——扩展/App Clip/watchOS/tvOS 暂不编进或嵌进 IPA，Mac/visionOS 版须在 Mac 上用 Xcode 添加对应目的地构建；Designed for iPad 兼容模式不算已适配 Mac/visionOS。模板说明与构建日志都会明说。",
                  "Platform templates: new projects can pick independent-target templates (Widget/Live Activity/Share/Notification/App Clip/watchOS/tvOS) or same-target macOS Catalyst / visionOS adaptation templates (platform-check source + Xcode setup guide; visionOS adds an immersive-space scene); older projects add them from the tree's + menu. Note: MiniXcode's toolchain includes only iPhoneOS.sdk, so its IPA is iOS-only — extensions, App Clip, watchOS and tvOS targets are not included yet, and Mac/visionOS builds need Xcode on a Mac with the matching destination added; Designed for iPad compatibility doesn't count as Mac/visionOS adaptation. Template guides and the build log say so."),
                b("数据模板：新建可选 SwiftData（iOS 17+，最低系统随模板抬到 17.0，@Model 模型 + 共享 ModelContainer + @Query 列表增删）或 Core Data（iOS 16+，NSManagedObject 子类 + Persistence 控制器 + .xcdatamodeld 模型 + @FetchRequest 列表增删）；老项目从文件树 + 菜单添加，不自动改 @main 入口、存储注入那一行手动加（SwiftData 还须把最低系统抬到 17.0）。说明：两套二选一、都生成 Item.swift 不要叠加；都不开 CloudKit 同步；SwiftData 的 @Model 是宏、编译须工具链带宏插件；当前版本暂不把 .xcdatamodeld 编译成 .momd 进 IPA，Core Data 靠 Persistence 程序化模型保存数据，改模型时 contents 与程序化模型两处都要改。构建日志会说明。",
                  "Data templates: new projects can pick SwiftData (iOS 17+, minimum OS raised to 17.0 with the template, @Model entity + shared ModelContainer + @Query list with add/delete) or Core Data (iOS 16+, NSManagedObject subclass + Persistence controller + .xcdatamodeld model + @FetchRequest list with add/delete); older projects add them from the tree's + menu — the @main entry isn't edited for you, add the store-injection line manually (SwiftData also needs the minimum OS raised to 17.0). Note: pick one, both generate Item.swift, don't stack them; neither enables CloudKit sync; SwiftData's @Model is a macro and needs the toolchain's macro plugin to compile; this version does not compile .xcdatamodeld into .momd in the IPA — Core Data uses a programmatic Persistence model that stores data, and model edits must change both the contents and the programmatic model. The build log says so."),
                b("GitHub 导入：填 owner/repo 免登录拉公开仓库默认分支文件树，文本文件存为本地项目（二进制/超大跳过并计数）；私有仓库不支持，如实报错。仓库带 Package.swift 时顺手登记 SPM 依赖。登录/Actions/IPA 下载归 PocketCommit，这里管拉下来编辑，两边沙盒隔离、登录态不共享。",
                  "GitHub import: enter owner/repo to pull a public repo's default branch without sign-in; text files become a local project (binaries/oversized skipped and counted); private repos error honestly. A Package.swift registers SPM dependencies automatically. Sign-in/Actions/IPA downloads belong to PocketCommit; here is for editing what you pulled — sandboxes and sessions aren't shared."),
                b("ZIP 导出：全部文件打包标准 ZIP（顶层项目名文件夹，未保存编辑先保存），另带 .minixcode/project.json 元数据（Bundle ID/模板/最低系统/SPM 依赖/Scheme 含启动参数与环境变量，分享前检查）。解压到电脑就是普通源码文件夹。",
                  "ZIP export: standard ZIP with a top-level project folder (unsaved edits saved first) plus .minixcode/project.json metadata (Bundle ID/template/minimum OS/SPM dependencies/Schemes incl. launch arguments & environment — check before sharing). Unzipped on a computer it's a plain source folder."),
                b("ZIP 导入：认 GitHub 源码包、Finder 压缩包与 MiniXcode 自己的导出；有元数据完整还原依赖与 Scheme，没有则从文件夹名、Info.plist、文件名推导。只导入文本文件，二进制、超限、垃圾目录、路径穿越等跳过并按原因计数；CRC 对不上整体报错不产生半个项目。",
                  "ZIP import: recognizes GitHub source archives, Finder zips and MiniXcode's own exports; metadata restores dependencies and Schemes fully, otherwise names derive from folder, Info.plist or file name. Text files only — binaries, oversized entries, junk folders and path traversal are skipped and counted by reason; a CRC mismatch fails the whole import, no half project."),
                b("最近项目/文件：打开记录持久化（项目 12 个、文件 50 个），重开项目恢复最近打开的文件；失效条目打开时如实报错并移除。只记本机，不同步。",
                  "Recents: open history persists (12 projects, 50 files); reopening a project restores its last file; stale entries error and remove themselves. Local only, no sync."),
            ]
        ),
        MXHelpTopic(
            id: "git-packages-schemes",
            category: .managing,
            systemImage: "arrow.triangle.branch",
            titleZH: "本地 Git、SPM 包依赖与 Scheme",
            titleEN: "Local Git, SPM Packages & Schemes",
            summaryZH: "提交/差异/分支三方合并；包登记校验；Scheme 配置与 .xcscheme 导出。",
            summaryEN: "Commit/diff/branch three-way merge; package registration; Scheme config with .xcscheme export.",
            keywords: ["git", "提交", "分支", "spm", "包依赖", "scheme", "tijiao", "commit"],
            blocks: [
                h("本地 Git（工具栏分支图标）", "Local Git (toolbar branch icon)"),
                p("每项目一个本地仓库：勾选文件提交、逐文件行级差异（可复制统一格式）、丢弃单文件改动；历史看提交并从任意提交建分支；分支新建/切换/重命名/删除、合并进当前分支（快进挪指针，分叉文件级三方合并，冲突整体中止不改任何文件）。脏工作区切分支会被拦下。",
                  "One local repo per project: check files to commit, per-file line diffs (copyable unified format), discard single-file changes; history with branch-from-any-commit; branch create/switch/rename/delete and merge into current (fast-forward moves the pointer; diverged branches merge file-level three-way, conflicts abort everything untouched). Dirty workspaces block branch switches."),
                note("iOS 无 git 二进制，这是 MiniXcode 自己的本地格式，不是 .git、不能直接 push；与 GitHub 同步走 PocketCommit 或 ZIP 导出。重命名文件暂按删除+新增显示。",
                     "iOS has no git binary; this is MiniXcode's own local format — not .git, no direct push. Sync with GitHub via PocketCommit or ZIP export. Renames show as delete + add for now."),
                h("SPM 包依赖", "SPM packages"),
                p("工具栏 Scheme 菜单「包依赖」：添加远程包（地址校验、换写法重复拦截）、版本规则（Up to Next Major/Minor、Exact、Range、Branch、Revision）、要链接的 product；项目有 Package.swift 时一键真解析导入。当前版本只登记校验，暂不下载源码、不链接进 IPA，构建日志会说明。",
                  "Scheme menu → Package Dependencies: add remote packages (URL validation, duplicate-spelling guard), version rules (Up to Next Major/Minor, Exact, Range, Branch, Revision) and products to link; one-tap real import from an existing Package.swift. This version records and validates dependencies only — no downloads and no linking — and the build log says so."),
                h("Scheme 配置", "Schemes"),
                p("每项目多个 Scheme：Run/Archive 配置、优化等级、目标设备、启动参数与环境变量（草稿编辑保存才落盘）。Run 配置与优化会进入构建流水线与日志；启动参数/环境变量会先保存并写入日志，当前版本还不能在真机上启动 App 时传入。可复制导出 .xcscheme XML 到真 Xcode 工程。",
                  "Multiple Schemes per project: Run/Archive configuration, optimization, destination device, launch arguments & environment (draft-edited, saved on confirm). Configuration and optimization feed the pipeline and log; launch arguments and environment are saved and logged, but this version cannot pass them to an app launched on a device yet. Export .xcscheme XML for real Xcode projects."),
            ]
        ),
        MXHelpTopic(
            id: "assets-info-localization",
            category: .managing,
            systemImage: "photo.on.rectangle.angled",
            titleZH: "资源目录、Info.plist、本地化与 Entitlements",
            titleEN: "Asset Catalog, Info.plist, Localization & Entitlements",
            summaryZH: "选中对应文件即表单编辑；颜色真写回、权限文案真进包、文案表真编译、能力签名时嵌入。",
            summaryEN: "Select the file for form editing; colors write back, permission strings ship, tables compile, capabilities embed at signing.",
            keywords: ["资源", "图标", "info.plist", "本地化", "翻译", "entitlements", "能力", "推送", "icloud", "ziyuan", "bendihua", "nengli", "assets", "localization", "capabilities"],
            blocks: [
                b("Assets.xcassets：集合列表（图标/图片/颜色）、新建/重命名/删除、颜色浅色/深色取色器 + 十六进制真写回 Contents.json；图标显示完整图片位表。当前版本只保存图片位信息，暂不支持导入图片文件；未设置时显示「未设置图片」。",
                  "Assets.xcassets: collection list (icon/image/color), create/rename/delete, light/dark color pickers + hex written back to Contents.json; the icon shows every image entry. This version saves image entries only and does not import image files yet; empty entries show \"no image set\"."),
                b("Info.plist：显示名/Bundle ID/版本/方向/设备/权限用途说明表单编辑带校验，表单不管的键原样保留可删，源码 XML 可直接改；保存同步 Bundle ID/最低系统回项目记录，构建时真覆盖 .app 默认值。",
                  "Info.plist: form editing with validation for display name/Bundle ID/version/orientations/devices/permission strings; unmanaged keys are preserved and deletable; raw XML editable. Saving syncs Bundle ID/minimum OS back to the project; builds really apply it over .app defaults."),
                b("Localizable.xcstrings：键 × 语言编辑、添加/删除键与语言、翻译进度，从 Swift 源码扫描 Text/NSLocalizedString/String(localized:) 缺失键一键补入；构建时真编译成各语言 .strings 进包，空译文回退源语言。",
                  "Localizable.xcstrings: key × language editing, add/remove keys and languages, translation progress, one-tap fill of keys scanned from Text/NSLocalizedString/String(localized:). Builds compile it to per-language .strings in the bundle; empty translations fall back to the source language."),
                b("Entitlements（*.entitlements，文件树 + 菜单新建/打开）：按能力目录表单编辑——推送环境、iCloud/CloudKit 与容器、App Groups、钥匙串共享、关联域名、Apple 登录、Apple Pay、HealthKit 等开关/列表/枚举，带格式校验，表单不管的键原样保留可删、可加自定义键，源码 XML 可直接改。构建时真解析校验并传给签名后端嵌入代码签名，不当资源进 .app；多份取层级最浅的一份。说明：能力还须描述文件在开发者后台开通，未签名 IPA 里不嵌入不生效，application-identifier 等签名生成键手写会被覆盖。",
                  "Entitlements (*.entitlements, create/open from the tree + menu): form editing by capability catalog — push environment, iCloud/CloudKit and containers, App Groups, keychain sharing, associated domains, Sign in with Apple, Apple Pay, HealthKit and more as toggles/lists/choices with format validation; unmanaged keys preserved and deletable, custom keys addable, raw XML editable. Builds parse and validate it and embed it in the code signature; it never ships as a bundle resource, and with several files the shallowest wins. Note: capabilities must also be enabled in the provisioning profile, unsigned IPAs don't embed it, and signing-generated keys like application-identifier get overwritten."),
            ]
        ),
        MXHelpTopic(
            id: "settings",
            category: .managing,
            systemImage: "gearshape",
            titleZH: "设置：主题、语言与编辑器字号",
            titleEN: "Settings: Theme, Language & Editor Font",
            summaryZH: "全部真实生效并持久化；帮助与首次引导也从这里重开。",
            summaryEN: "All settings really apply and persist; help and onboarding reopen from here too.",
            keywords: ["设置", "主题", "语言", "字号", "深色", "shezhi", "zhuti", "settings", "theme", "dark mode"],
            blocks: [
                b("主题：外观跟随系统/浅色/深色，编辑器配色在「编辑器主题」里浅、深各选一套（见《编辑器主题》一篇），液态玻璃（iOS 26+ 真玻璃，旧系统 material 兼容）随外观切换。",
                  "Theme: appearance is system/light/dark, editor colors are picked per appearance in Editor Themes (see that article), and Liquid Glass (real glass on iOS 26+, material fallback below) follows the appearance."),
                b("界面语言：跟随系统/简体中文/English。构建、设置、帮助等新页面与日期数字格式即时切换，系统语言包重启后按此选择；部分旧页面文案仍为中文，完整英文界面仍在逐步补充。",
                  "Language: system/Simplified Chinese/English. New screens (Build, Settings, Help) and date/number formats switch immediately; the system language pack follows after relaunch. Some older screens are still Chinese-only while full localization continues."),
                b("编辑器字号 11–20pt，行高随字号等比缩放，行号与断点标记保持对齐；实际字号还会叠加系统动态字体（封顶约 2.2 倍）。",
                  "Editor font 11–20pt with line height scaling in proportion so line numbers and the breakpoint gutter stay aligned; system Dynamic Type stacks on top (capped ~2.2×)."),
                p("恢复默认只重置主题、语言与字号，不动项目与构建产物，也不会让首次引导重新弹出——想重看引导在设置「帮助与引导」里点「重看首次引导」。",
                  "Resetting defaults only resets theme, language and font size — projects and artifacts are untouched, and onboarding won't reappear on its own. To see it again, use \"Replay onboarding\" under Help & Onboarding in Settings."),
            ]
        ),

        MXHelpTopic(
            id: "editor-themes",
            category: .editing,
            systemImage: "paintpalette",
            titleZH: "编辑器主题：预置、自定义改色与 Xcode 互通",
            titleEN: "Editor Themes: Presets, Custom Colors & Xcode Interop",
            summaryZH: "浅/深各选一套配色，复制预置逐角色改色，可导入导出 .xccolortheme。",
            summaryEN: "One palette per appearance; duplicate a preset and recolor every role; import/export .xccolortheme.",
            keywords: ["主题", "配色", "颜色", "深色", "zhuti", "peise", "theme", "color", "xccolortheme"],
            blocks: [
                b("入口：设置「主题」里的「编辑器主题」，或命令面板搜「编辑器主题」。浅色、深色各选一套（与 Xcode 一致）：外观跟随系统时按系统明暗自动在两套之间切换，点列表里的主题即选中到它所属的外观，另一外观不受影响。预览走编辑器同一套语法高亮，所见即所得。",
                  "Open it from Settings > Theme > Editor Themes, or search \"Editor Themes\" in the command palette. Light and dark each get their own palette (like Xcode): with system appearance the editor switches between the two automatically. Tapping a theme selects it for its appearance only. The preview uses the editor's own syntax highlighter, so what you see is what you get."),
                b("内置六套预置：Xcode Default Light/Dark（与此前写死的配色逐色一致）、Paper、Ocean Light、Midnight、Forest。预置不能直接改——长按或左滑「复制为我的主题」，副本可逐角色改色：编辑器背景、普通文本、关键字、字符串、注释、数字、类型、属性/宏、当前行高亮，取色器与十六进制（#FD5C9E，可带透明度）都能改，行号槽底色由背景自动派生。",
                  "Six built-in presets: Xcode Default Light/Dark (identical to the previously hard-coded colors), Paper, Ocean Light, Midnight and Forest. Presets are read-only — long-press or swipe to duplicate one as yours, then recolor each role: editor background, plain text, keywords, strings, comments, numbers, types, attributes/macros and current line, via the color picker or hex values (#FD5C9E, alpha allowed). The gutter tint derives from the background automatically."),
                b("对比度提醒：正文与背景低于 4.5、语法色低于 3.0 时逐条列出实际比值，只是提醒不拦保存。自定义主题可改名、翻明暗（保存后选中到新外观）、删除（正用它的外观退回默认主题）；恢复默认设置只取消选中，不删你的主题。",
                  "Contrast warnings: plain text below 4.5 or syntax colors below 3.0 against the background are listed with their actual ratios — warnings only, saving is never blocked. Custom themes can be renamed, flipped between light/dark (saving selects them for the new appearance) and deleted (that appearance falls back to the default). Resetting settings only unselects your themes; it never deletes them."),
                b("与 Xcode 互通：任意主题可导出真 .xccolortheme，放进 Mac 的 ~/Library/Developer/Xcode/UserData/FontAndColorThemes/ 就能在 Xcode 里选；Xcode 的 .xccolortheme 也能导入（明暗按背景亮度判定、名字取文件名、导入即选中）。另有 JSON 导出供 MiniXcode 之间无损往返。",
                  "Xcode interop: export any theme as a real .xccolortheme and drop it into ~/Library/Developer/Xcode/UserData/FontAndColorThemes/ on a Mac to use it in Xcode; Xcode themes import back (light/dark judged by background luminance, name from the file name, selected immediately). JSON export round-trips losslessly between MiniXcode installs."),
                note("说明：MiniXcode 只认九个颜色角色，Xcode 主题里的字体、控制台、标记等键导入时忽略、导出时不生成；导入缺失的颜色用同明暗默认主题补齐并明说。主题只影响编辑器与行号槽，不改 App 其余界面的系统配色。",
                     "Note: MiniXcode understands nine color roles; font, console and marker keys in Xcode themes are ignored on import and not generated on export. Missing colors are filled from the same-appearance default and reported. Themes affect the editor and gutter only, not the rest of the app's system colors."),
            ]
        ),

        // MARK: 常见问题
        MXHelpTopic(
            id: "faq-limits",
            category: .troubleshooting,
            systemImage: "questionmark.circle",
            titleZH: "常见问题与功能说明",
            titleEN: "FAQ & Feature Notes",
            summaryZH: "构建为什么失败、模拟器在哪、Git 为什么不能 push——先看这里。",
            summaryEN: "Why builds fail, where the simulator is, why Git can't push — start here.",
            keywords: ["常见问题", "为什么", "失败", "模拟器", "changjian wenti", "faq", "simulator", "debug", "调试"],
            blocks: [
                h("点构建/运行为什么失败？", "Why does Build/Run fail?"),
                p("当前版本还不能在本机编译 Swift 源码：流水线会校验工具链、写入源文件，走到编译阶段后在日志里说明原因。工具链未就绪时会先提示工具链问题。不会生成空的 IPA。",
                  "This version cannot compile Swift sources on-device yet: the pipeline validates the toolchain and writes sources, then stops at the compile stage with the reason in the log. Missing toolchain items are reported first. It never produces an empty IPA."),
                h("模拟器在哪？断点调试能用吗？", "Where's the simulator? Do breakpoints work?"),
                p("当前版本还不支持模拟器，预览也不是模拟器。断点、变量与单步界面可先用，但还不能暂停真机上的代码行；控制台会说明当前状态。",
                  "This version does not support the simulator; preview is not a simulator. The breakpoint, variable and step UI can be used, but execution cannot pause on device lines yet; the console states the current status."),
                h("本地 Git 能 push 到 GitHub 吗？", "Can Local Git push to GitHub?"),
                p("不能。它是 MiniXcode 自己的本地格式（不是 .git）。与 GitHub 同步走 PocketCommit，或导出 ZIP 到电脑再提交。反过来，GitHub 公开仓库可以免登录拉进 MiniXcode 编辑。",
                  "No. It's MiniXcode's own local format, not .git. Sync via PocketCommit, or export a ZIP and commit from a computer. The other direction works: public GitHub repos pull into MiniXcode without sign-in."),
                h("预览和真机效果不一样？", "Preview differs from the real app?"),
                p("预览只渲染常用 SwiftUI 视图：暂不支持的视图显示空白框，部分修饰符与交互不执行，会列在画布顶部的「未模拟」诊断里。布局与文案可参考，行为以真机运行为准。",
                  "Preview renders common SwiftUI views: unsupported views show an empty box, and some modifiers and interactions do not run — all listed in the \"not simulated\" diagnostics. Use it as a guide for layout and copy; check behavior on a device."),
                h("数据存在哪？会上传吗？", "Where is my data? Is it uploaded?"),
                p("项目、工具链、签名材料、日志与设置都存在本机 App 沙盒，重启不丢。帮助文档内置离线可看。只有你主动做的事才联网：GitHub 仓库导入拉公开文件树。其余功能离线可用。",
                  "Projects, toolchain, signing material, logs and settings live in the app sandbox on-device and survive relaunch. Help is built in and offline. The only networking is what you start: pulling a public GitHub repo's file tree. Everything else works offline."),
            ]
        ),
    ]

    public static func topic(id: String) -> MXHelpTopic? {
        topics.first { $0.id == id }
    }

    /// 按分类分组（空查询时帮助页的展示形态），组内保持登记顺序。
    public static func grouped(
        _ list: [MXHelpTopic] = topics
    ) -> [MXHelpGroup] {
        MXHelpCategory.allCases.compactMap { category in
            let members = list.filter { $0.category == category }
            return members.isEmpty
                ? nil
                : MXHelpGroup(category: category, topics: members)
        }
    }

    /// 搜索：多词 AND（空格分词），双语语料都匹配；
    /// 排序 标题命中 > 关键词 > 摘要 > 正文，同分保持登记顺序。
    /// 空查询返回全部（登记顺序）。
    public static func search(_ query: String) -> [MXHelpTopic] {
        let tokens = query.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return topics }
        var scored: [(index: Int, score: Int, topic: MXHelpTopic)] = []
        for (index, topic) in topics.enumerated() {
            let corpus = topic.searchCorpus
            var score = 0
            var matchedAll = true
            for token in tokens {
                if corpus.title.contains(token) {
                    score += 8
                } else if corpus.keywords.contains(token) {
                    score += 4
                } else if corpus.summary.contains(token) {
                    score += 2
                } else if corpus.body.contains(token) {
                    score += 1
                } else {
                    matchedAll = false
                    break
                }
            }
            if matchedAll {
                scored.append((index, score, topic))
            }
        }
        return scored
            .sorted { $0.score != $1.score
                ? $0.score > $1.score
                : $0.index < $1.index }
            .map(\.topic)
    }
}

// MARK: - 首次引导

/// 引导页上的可选直达动作（宿主窗口执行；完成引导后触发）。
public enum MXOnboardingAction: String, Equatable {
    case openProjects
    case newFileFromTemplate
    case openSlots
    case openHelp
    case openCommandPalette
}

/// 引导一步。helpTopicID 指向相关帮助文章（可空），
/// 测试守卫引用存在，引导与文档不会各说各话。
public struct MXOnboardingStep: Identifiable, Equatable {
    public let id: String
    public let systemImage: String
    public let titleZH: String
    public let titleEN: String
    public let bodyZH: String
    public let bodyEN: String
    public let action: MXOnboardingAction?
    public let actionTitleZH: String?
    public let actionTitleEN: String?
    public let helpTopicID: String?

    public func title(chinese: Bool) -> String { chinese ? titleZH : titleEN }
    public func body(chinese: Bool) -> String { chinese ? bodyZH : bodyEN }
    public func actionTitle(chinese: Bool) -> String? {
        chinese ? actionTitleZH : actionTitleEN
    }
}

public enum MXOnboarding {
    /// 引导内容版本：大改引导时 +1，已看过旧版的用户会再看一次新版；
    /// 小修文案不要动它，避免反复打扰。
    public static let currentVersion = 1

    /// 是否该弹引导：从未完成（0）或完成的是旧版本才弹。
    public static func shouldShow(completedVersion: Int) -> Bool {
        completedVersion < currentVersion
    }

    public static let steps: [MXOnboardingStep] = [
        MXOnboardingStep(
            id: "welcome",
            systemImage: "hammer",
            titleZH: "欢迎来到 MiniXcode",
            titleEN: "Welcome to MiniXcode",
            bodyZH: "缩小版 Xcode，iPad 为核心、兼容 iPhone。文件树、编辑器、检查器打开就能用，不用先配环境；没有外接键盘也能全程触摸操作。",
            bodyEN: "A pocket Xcode: iPad-first, iPhone-ready. File tree, editor and inspector work the moment you open it — no environment setup, and no external keyboard needed.",
            action: nil, actionTitleZH: nil, actionTitleEN: nil,
            helpTopicID: "getting-started"
        ),
        MXOnboardingStep(
            id: "project",
            systemImage: "folder",
            titleZH: "先拿到一个项目",
            titleEN: "Start with a project",
            bodyZH: "新建 SwiftUI 模板，或从 GitHub 拉公开仓库、从 ZIP 导入。最近项目与文件会被记住，重开自动恢复上次打开的文件。",
            bodyEN: "Create from the SwiftUI template, pull a public GitHub repo, or import a ZIP. Recent projects and files are remembered; reopening restores your last file.",
            action: .openProjects,
            actionTitleZH: "去新建 / 导入项目",
            actionTitleEN: "Create / import a project",
            helpTopicID: "projects-import-export"
        ),
        MXOnboardingStep(
            id: "editor",
            systemImage: "pencil.and.outline",
            titleZH: "编辑、预览与导航",
            titleEN: "Edit, preview, navigate",
            bodyZH: "打字有补全候选条，眼睛菜单开 SwiftUI 预览，⌘⇧F 全项目搜索，⌃⌘J 跳转定义。找不到功能就点工具栏 ⌘ 图标打开命令面板，中文英文都能搜。",
            bodyEN: "Completion as you type, SwiftUI preview from the eye menu, ⌘⇧F project search, ⌃⌘J jump to definition. Can't find a feature? The toolbar ⌘ button opens the command palette — search in Chinese or English.",
            action: .openCommandPalette,
            actionTitleZH: "打开命令面板看看",
            actionTitleEN: "Open the command palette",
            helpTopicID: "command-palette"
        ),
        MXOnboardingStep(
            id: "toolchain",
            systemImage: "shippingbox",
            titleZH: "构建前再配工具链",
            titleEN: "Toolchain when you build",
            bodyZH: "想构建 IPA 时，去工具链页导入 Xcode 安装包（.xip/.aea）提取 SDK，并导入证书和描述文件。先说清：当前版本还不能在本机编译，构建会在编译阶段说明原因，暂不生成 IPA。",
            bodyEN: "To build an IPA, import an Xcode archive (.xip/.aea) on the Toolchain page to extract the SDK, and import a certificate and provisioning profile. Up front: this version cannot compile on-device yet, so builds stop at the compile stage with the reason shown and do not produce an IPA.",
            action: .openSlots,
            actionTitleZH: "去看看工具链",
            actionTitleEN: "Open Toolchain",
            helpTopicID: "toolchain-slots"
        ),
        MXOnboardingStep(
            id: "help",
            systemImage: "questionmark.circle",
            titleZH: "帮助就在 App 里",
            titleEN: "Help lives in the app",
            bodyZH: "内置帮助文档离线可看、可搜索：快速上手、编辑、构建、项目管理与常见问题都在里面，功能说明也写明。工具栏问号图标、命令面板「帮助文档」或设置页随时打开；本引导也能在设置里重看。",
            bodyEN: "Built-in help works offline and is searchable: getting started, editing, building, project management and FAQ, feature notes included. Open it from the toolbar ? button, \"Help\" in the palette, or Settings; replay this onboarding from Settings too.",
            action: .openHelp,
            actionTitleZH: "打开帮助文档",
            actionTitleEN: "Open help",
            helpTopicID: "faq-limits"
        ),
    ]
}
