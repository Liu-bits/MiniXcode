import Combine
import Foundation

// MARK: - 代码片段库（纯逻辑 + 持久化，UI 在 SnippetLibraryView）
//
// 对应 Xcode 的 Library（⇧⌘L）里的 Code Snippets：内置片段
// 按分类浏览/搜索、点按插入编辑器光标处；用户可新建/编辑/
// 删除自己的片段，也可把选中代码存成片段。片段带补全触发词
// （completion prefix），会进编辑器补全候选（见 SymbolIndex
// 的 CompletionEngine），与在库里插入是同一份数据。
//
// 与 Xcode 互通：导入/导出真 .codesnippet（plist，
// IDECodeSnippet* 键），在 Mac 上放进
// ~/Library/Developer/Xcode/UserData/CodeSnippets/ 即可用；
// 反过来 Xcode 导出的 Swift 片段也能导进来。
//
// 诚实边界：
// - 作用域（scope：顶层/类型内/代码块）是登记与展示、导出
//   时写回 .codesnippet；补全不按作用域过滤（本地没有语义
//   分析，硬猜上下文只会把想要的片段藏掉），库里插入也不拦。
// - 只认 Swift 片段：.codesnippet 的语言不是 Swift 时导入
//   如实报错，不把 Objective-C 片段塞进 Swift 编辑器。
// - 占位符是 Xcode 的 <#name#> 形态，插入后选中第一个，
//   「下一个占位符」命令逐个跳（打字即覆盖）。

// MARK: - 分类与��用域

public enum MXSnippetCategory: String, Codable, CaseIterable, Equatable {
    case controlFlow
    case declarations
    case swiftUI
    case concurrency
    case foundation
    case testing
    /// 用户自建/导入片段的默认分类（也可改到上面任一类）。
    case custom

    public func title(chinese: Bool) -> String {
        switch self {
        case .controlFlow: return chinese ? "控制流" : "Control Flow"
        case .declarations: return chinese ? "声明与类型" : "Declarations & Types"
        case .swiftUI: return chinese ? "SwiftUI 界面" : "SwiftUI"
        case .concurrency: return chinese ? "并发" : "Concurrency"
        case .foundation: return chinese ? "Foundation 与数据" : "Foundation & Data"
        case .testing: return chinese ? "测试" : "Testing"
        case .custom: return chinese ? "我的片段" : "My Snippets"
        }
    }

    public var systemImage: String {
        switch self {
        case .controlFlow: return "arrow.triangle.branch"
        case .declarations: return "cube"
        case .swiftUI: return "rectangle.3.group"
        case .concurrency: return "bolt"
        case .foundation: return "tray.full"
        case .testing: return "checkmark.seal"
        case .custom: return "person.crop.circle"
        }
    }

    /// 库里分组顺序：我的片段置顶，其余按声明顺序。
    public var groupOrder: Int {
        switch self {
        case .custom: return 0
        case .controlFlow: return 1
        case .declarations: return 2
        case .swiftUI: return 3
        case .concurrency: return 4
        case .foundation: return 5
        case .testing: return 6
        }
    }
}

/// 片段适用位置，对应 .codesnippet 的
/// IDECodeSnippetCompletionScopes 取值。
public enum MXSnippetScope: String, Codable, CaseIterable, Equatable {
    case all
    case topLevel
    case typeMember
    case codeBlock

    public func title(chinese: Bool) -> String {
        switch self {
        case .all: return chinese ? "任意位置" : "Anywhere"
        case .topLevel: return chinese ? "文件顶层" : "Top Level"
        case .typeMember: return chinese ? "类型内部" : "Inside a Type"
        case .codeBlock: return chinese ? "代码块内" : "Code Block"
        }
    }

    /// .codesnippet 里写的作用域字符串。
    public var codeSnippetValue: String {
        switch self {
        case .all: return "All"
        case .topLevel: return "TopLevel"
        case .typeMember: return "ClassImplementation"
        case .codeBlock: return "CodeBlock"
        }
    }

    public init?(codeSnippetValue: String) {
        switch codeSnippetValue {
        case "All": self = .all
        case "TopLevel": self = .topLevel
        case "ClassImplementation": self = .typeMember
        case "CodeBlock", "CodeExpression": self = .codeBlock
        default: return nil
        }
    }
}

// MARK: - 片段模型

public struct MXCodeSnippet: Codable, Equatable, Identifiable {
    /// 内置片段是稳定 slug（如 "builtin.func"），用户片段是 UUID 串。
    public var id: String
    public var titleZH: String
    public var titleEN: String
    public var summaryZH: String
    public var summaryEN: String
    public var category: MXSnippetCategory
    public var scope: MXSnippetScope
    /// 补全触发词（如 "func"）；空串表示只在库里插入、不进补全。
    public var trigger: String
    /// 片段正文，占位符用 <#name#>。按零缩进基准书写，
    /// 插入时后续行按光标行缩进整体平移。
    public var body: String
    public var keywords: [String]
    public var isUserDefined: Bool

    public init(
        id: String,
        titleZH: String, titleEN: String,
        summaryZH: String = "", summaryEN: String = "",
        category: MXSnippetCategory,
        scope: MXSnippetScope = .all,
        trigger: String = "",
        body: String,
        keywords: [String] = [],
        isUserDefined: Bool = false
    ) {
        self.id = id
        self.titleZH = titleZH
        self.titleEN = titleEN
        self.summaryZH = summaryZH
        self.summaryEN = summaryEN
        self.category = category
        self.scope = scope
        self.trigger = trigger
        self.body = body
        self.keywords = keywords
        self.isUserDefined = isUserDefined
    }

    public func title(chinese: Bool) -> String {
        chinese ? titleZH : titleEN
    }

    public func summary(chinese: Bool) -> String {
        chinese ? summaryZH : summaryEN
    }

    /// 正文行数（列表副标题用）。
    public var lineCount: Int {
        body.isEmpty ? 0 : body.components(separatedBy: "\n").count
    }

    /// 正文里的占位符名（去重、保序）。
    public var placeholderNames: [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for range in MXSnippetInserter.placeholderRanges(in: body) {
            let raw = (body as NSString).substring(with: range)
            let name = String(raw.dropFirst(2).dropLast(2))
                .trimmingCharacters(in: .whitespaces)
            if seen.insert(name).inserted {
                names.append(name)
            }
        }
        return names
    }
}

// MARK: - 内置目录

public enum MXCodeSnippetCatalog {

    private static func b(
        _ slug: String,
        _ titleZH: String, _ titleEN: String,
        _ summaryZH: String, _ summaryEN: String,
        category: MXSnippetCategory,
        scope: MXSnippetScope = .all,
        trigger: String,
        keywords: [String] = [],
        body: String
    ) -> MXCodeSnippet {
        MXCodeSnippet(
            id: "builtin.\(slug)",
            titleZH: titleZH, titleEN: titleEN,
            summaryZH: summaryZH, summaryEN: summaryEN,
            category: category, scope: scope,
            trigger: trigger, body: body, keywords: keywords
        )
    }

    /// 内置片段。触发词与此前补全里写死的 11 个保持一致
    /// （func/struct/if/guard/for/switch/VStack/HStack/
    /// Button/Text/#Preview），老习惯不断。
    public static let builtIns: [MXCodeSnippet] = [
        // MARK: 控制流
        b("if", "if 条件", "If Statement",
          "条件为真时执行代码块", "Run a block when the condition holds",
          category: .controlFlow, scope: .codeBlock, trigger: "if",
          keywords: ["条件", "tiaojian"],
          body: "if <#condition#> {\n    <#body#>\n}"),
        b("ifelse", "if / else", "If / Else",
          "二选一分支", "Two-way branch",
          category: .controlFlow, scope: .codeBlock, trigger: "ifelse",
          keywords: ["条件", "分支"],
          body: "if <#condition#> {\n    <#body#>\n} else {\n    <#elseBody#>\n}"),
        b("guard", "guard 提前退出", "Guard Statement",
          "条件不满足就 return", "Bail out early when a condition fails",
          category: .controlFlow, scope: .codeBlock, trigger: "guard",
          keywords: ["提前退出", "tiqian"],
          body: "guard <#condition#> else {\n    return\n}"),
        b("guardlet", "guard let 解包", "Guard Let",
          "解包可选值，失败提前退出", "Unwrap an optional or bail out",
          category: .controlFlow, scope: .codeBlock, trigger: "guardlet",
          keywords: ["解包", "optional", "jiebai"],
          body: "guard let <#value#> else {\n    return\n}"),
        b("for", "for-in 循环", "For-In Loop",
          "遍历集合", "Iterate over a collection",
          category: .controlFlow, scope: .codeBlock, trigger: "for",
          keywords: ["循环", "遍历", "xunhuan"],
          body: "for <#item#> in <#collection#> {\n    <#body#>\n}"),
        b("while", "while 循环", "While Loop",
          "条件为真时重复执行", "Repeat while the condition holds",
          category: .controlFlow, scope: .codeBlock, trigger: "while",
          keywords: ["循环", "xunhuan"],
          body: "while <#condition#> {\n    <#body#>\n}"),
        b("switch", "switch 分支", "Switch Statement",
          "按值匹配分支（穷尽）", "Match a value against cases (exhaustive)",
          category: .controlFlow, scope: .codeBlock, trigger: "switch",
          keywords: ["分支", "匹配"],
          body: "switch <#value#> {\ncase <#pattern#>:\n    <#body#>\ndefault:\n    break\n}"),
        b("docatch", "do / catch", "Do-Catch",
          "调用 throwing 函数并处理错误", "Call throwing code and handle errors",
          category: .controlFlow, scope: .codeBlock, trigger: "docatch",
          keywords: ["错误", "异常", "throws", "cuowu"],
          body: "do {\n    try <#call#>\n} catch {\n    <#handle#>\n}"),
        b("defer", "defer 收尾", "Defer Block",
          "离开作用域时执行收尾", "Run cleanup when leaving the scope",
          category: .controlFlow, scope: .codeBlock, trigger: "defer",
          keywords: ["收尾", "清理"],
          body: "defer {\n    <#cleanup#>\n}"),

        // MARK: 声明与类型
        b("func", "函数", "Function",
          "带参数的函数声明", "Function declaration with parameters",
          category: .declarations, scope: .typeMember, trigger: "func",
          keywords: ["函数", "方法", "hanshu"],
          body: "func <#name#>(<#params#>) {\n    <#body#>\n}"),
        b("init", "初始化器", "Initializer",
          "init 声明", "Initializer declaration",
          category: .declarations, scope: .typeMember, trigger: "init",
          keywords: ["构造", "初始化"],
          body: "init(<#params#>) {\n    <#body#>\n}"),
        b("structview", "SwiftUI View 结构体", "SwiftUI View Struct",
          "struct + body 的 View 骨架", "Struct conforming to View with a body",
          category: .declarations, scope: .topLevel, trigger: "struct",
          keywords: ["视图", "结构体", "view"],
          body: "struct <#Name#>: View {\n    var body: some View {\n        <#body#>\n    }\n}"),
        b("struct", "结构体", "Struct",
          "普通值类型声明", "Plain value type declaration",
          category: .declarations, scope: .topLevel, trigger: "structtype",
          keywords: ["结构体", "值类型"],
          body: "struct <#Name#> {\n    <#properties#>\n}"),
        b("class", "类", "Class",
          "引用类型声明", "Reference type declaration",
          category: .declarations, scope: .topLevel, trigger: "class",
          keywords: ["类", "引用类型"],
          body: "final class <#Name#> {\n    <#properties#>\n}"),
        b("enum", "枚举", "Enum",
          "带关联值的枚举骨架", "Enum with cases",
          category: .declarations, scope: .topLevel, trigger: "enum",
          keywords: ["枚举", "meiju"],
          body: "enum <#Name#> {\n    case <#caseName#>\n}"),
        b("protocol", "协议", "Protocol",
          "协议声明", "Protocol declaration",
          category: .declarations, scope: .topLevel, trigger: "protocol",
          keywords: ["协议", "接口", "xieyi"],
          body: "protocol <#Name#> {\n    <#requirements#>\n}"),
        b("extension", "扩展", "Extension",
          "给已有类型加成员", "Add members to an existing type",
          category: .declarations, scope: .topLevel, trigger: "extension",
          keywords: ["扩展", "kuozhan"],
          body: "extension <#Type#> {\n    <#members#>\n}"),
        b("computed", "计算属性", "Computed Property",
          "get 计算属性", "Computed property with a getter",
          category: .declarations, scope: .typeMember, trigger: "computed",
          keywords: ["计算属性", "属性"],
          body: "var <#name#>: <#Type#> {\n    <#value#>\n}"),
        b("lazyvar", "lazy 懒加载属性", "Lazy Property",
          "首次访问时才初始化", "Initialized on first access",
          category: .declarations, scope: .typeMember, trigger: "lazyvar",
          keywords: ["懒加载", "lazy"],
          body: "lazy var <#name#>: <#Type#> = {\n    <#value#>\n}()"),
        b("mark", "MARK 分组注释", "MARK Comment",
          "// MARK: - 分组（进大纲）", "// MARK: - section (shows in outline)",
          category: .declarations, scope: .all, trigger: "mark",
          keywords: ["分组", "注释", "mark"],
          body: "// MARK: - <#Section#>"),

        // MARK: SwiftUI
        b("vstack", "VStack 纵向堆叠", "VStack",
          "纵向排列子视图", "Stack views vertically",
          category: .swiftUI, scope: .codeBlock, trigger: "VStack",
          keywords: ["布局", "纵向"],
          body: "VStack {\n    <#content#>\n}"),
        b("hstack", "HStack 横向堆叠", "HStack",
          "横向排列子视图", "Stack views horizontally",
          category: .swiftUI, scope: .codeBlock, trigger: "HStack",
          keywords: ["布局", "横向"],
          body: "HStack {\n    <#content#>\n}"),
        b("zstack", "ZStack 层叠", "ZStack",
          "子视图前后层叠", "Layer views front to back",
          category: .swiftUI, scope: .codeBlock, trigger: "ZStack",
          keywords: ["布局", "层叠"],
          body: "ZStack {\n    <#content#>\n}"),
        b("button", "Button 按钮", "Button",
          "带标题与动作的按钮", "Button with a title and action",
          category: .swiftUI, scope: .codeBlock, trigger: "Button",
          keywords: ["按钮", "anniu"],
          body: "Button(\"<#title#>\") {\n    <#action#>\n}"),
        b("text", "Text 文本", "Text",
          "文本视图", "Text view",
          category: .swiftUI, scope: .codeBlock, trigger: "Text",
          keywords: ["文本", "文字"],
          body: "Text(\"<#text#>\")"),
        b("list", "List 列表", "List",
          "ForEach 驱动的列表", "List driven by ForEach",
          category: .swiftUI, scope: .codeBlock, trigger: "List",
          keywords: ["列表", "liebiao"],
          body: "List(<#items#>) { <#item#> in\n    Text(<#item.name#>)\n}"),
        b("foreach", "ForEach 遍历视图", "ForEach",
          "按集合生成子视图", "Generate views from a collection",
          category: .swiftUI, scope: .codeBlock, trigger: "ForEach",
          keywords: ["遍历", "列表"],
          body: "ForEach(<#items#>) { <#item#> in\n    <#row#>\n}"),
        b("navstack", "NavigationStack 导航", "NavigationStack",
          "导航容器 + 标题", "Navigation container with a title",
          category: .swiftUI, scope: .codeBlock, trigger: "navstack",
          keywords: ["导航", "daohang"],
          body: "NavigationStack {\n    <#content#>\n        .navigationTitle(\"<#Title#>\")\n}"),
        b("state", "@State 状态", "@State Property",
          "视图本地状态", "View-local state",
          category: .swiftUI, scope: .typeMember, trigger: "state",
          keywords: ["状态", "zhuangtai"],
          body: "@State private var <#name#> = <#value#>"),
        b("binding", "@Binding 绑定", "@Binding Property",
          "父视图传入的双向绑定", "Two-way binding from a parent view",
          category: .swiftUI, scope: .typeMember, trigger: "binding",
          keywords: ["绑定", "bangding"],
          body: "@Binding var <#name#>: <#Type#>"),
        b("sheet", ".sheet 弹层修饰符", "Sheet Modifier",
          "布尔驱动的弹层", "Boolean-driven sheet",
          category: .swiftUI, scope: .codeBlock, trigger: "sheet",
          keywords: ["弹层", "弹窗", "tanceng"],
          body: ".sheet(isPresented: $<#isPresented#>) {\n    <#content#>\n}"),
        b("preview", "#Preview 预览", "#Preview",
          "SwiftUI 预览入口", "SwiftUI preview entry point",
          category: .swiftUI, scope: .topLevel, trigger: "#Preview",
          keywords: ["预览", "yulan"],
          body: "#Preview {\n    <#ContentView()#>\n}"),

        // MARK: 并发
        b("task", "Task 异步任务", "Task Block",
          "启动一个异步任务", "Start an asynchronous task",
          category: .concurrency, scope: .codeBlock, trigger: "Task",
          keywords: ["异步", "任务", "yibu"],
          body: "Task {\n    <#work#>\n}"),
        b("asyncfunc", "async 函数", "Async Function",
          "异步抛错函数声明", "Async throwing function declaration",
          category: .concurrency, scope: .typeMember, trigger: "asyncfunc",
          keywords: ["异步", "async"],
          body: "func <#name#>() async throws -> <#Type#> {\n    <#body#>\n}"),
        b("actor", "actor 隔离类型", "Actor",
          "并发安全的隔离类型", "Concurrency-safe isolated type",
          category: .concurrency, scope: .topLevel, trigger: "actor",
          keywords: ["并发", "隔离"],
          body: "actor <#Name#> {\n    <#state#>\n}"),
        b("weakself", "guard let self 弱引用", "Weak Self Guard",
          "闭包里解包弱 self", "Unwrap weak self inside a closure",
          category: .concurrency, scope: .codeBlock, trigger: "weakself",
          keywords: ["弱引用", "闭包", "循环引用"],
          body: "guard let self else { return }"),
        b("taskmodifier", ".task 修饰符", "Task Modifier",
          "视图出现时跑异步任务", "Run async work when the view appears",
          category: .concurrency, scope: .codeBlock, trigger: "taskmod",
          keywords: ["异步", "视图任务"],
          body: ".task {\n    <#work#>\n}"),

        // MARK: Foundation 与数据
        b("codable", "Codable 模型", "Codable Model",
          "可编解码的数据模型", "Encodable/decodable data model",
          category: .foundation, scope: .topLevel, trigger: "codable",
          keywords: ["模型", "json", "编解码"],
          body: "struct <#Name#>: Codable {\n    var <#field#>: <#Type#>\n}"),
        b("fetch", "URLSession 拉数据", "URLSession Fetch",
          "async 拉取并解码 JSON", "Fetch and decode JSON with async/await",
          category: .foundation, scope: .codeBlock, trigger: "fetch",
          keywords: ["网络", "请求", "wangluo"],
          body: "let (data, _) = try await URLSession.shared.data(from: <#url#>)\nlet <#value#> = try JSONDecoder().decode(<#Type#>.self, from: data)"),
        b("defaults", "UserDefaults 读写", "UserDefaults Access",
          "存取一个简单值", "Store and read a simple value",
          category: .foundation, scope: .codeBlock, trigger: "defaults",
          keywords: ["偏好", "存储", "设置"],
          body: "UserDefaults.standard.set(<#value#>, forKey: \"<#key#>\")"),
        b("print", "print 调试输出", "Print Debug",
          "控制台打印一个值", "Print a value to the console",
          category: .foundation, scope: .codeBlock, trigger: "print",
          keywords: ["调试", "打印", "日志"],
          body: "print(<#value#>)"),

        // MARK: 测试
        b("xctest", "XCTestCase 测试类", "XCTestCase Class",
          "XCTest 测试套件骨架", "XCTest suite skeleton",
          category: .testing, scope: .topLevel, trigger: "xctest",
          keywords: ["测试", "单元测试", "ceshi"],
          body: "final class <#Name#>Tests: XCTestCase {\n    func test<#Case#>() throws {\n        <#assertions#>\n    }\n}"),
        b("testfunc", "XCTest 测试方法", "XCTest Method",
          "单个测试用例", "A single test case",
          category: .testing, scope: .typeMember, trigger: "testfunc",
          keywords: ["测试", "用例"],
          body: "func test<#Case#>() throws {\n    <#assertions#>\n}"),
        b("testing", "Swift Testing @Test", "Swift Testing @Test",
          "Swift Testing 用例（Xcode 16+）", "Swift Testing case (Xcode 16+)",
          category: .testing, scope: .topLevel, trigger: "testing",
          keywords: ["测试", "swift testing"],
          body: "@Test func <#caseName#>() {\n    #expect(<#condition#>)\n}"),
    ]

    public static func builtIn(id: String) -> MXCodeSnippet? {
        builtIns.first { $0.id == id }
    }
}

// MARK: - 校验

public enum MXSnippetValidationError: Error, Equatable {
    case emptyTitle
    case titleTooLong(limit: Int)
    case invalidTrigger(String)
    case duplicateTrigger(String)
    case emptyBody
    case bodyTooLong(limit: Int)
    case malformedPlaceholder(String)

    public func message(chinese: Bool) -> String {
        switch self {
        case .emptyTitle:
            return chinese ? "片段标题不能为空。" : "Snippet title must not be empty."
        case .titleTooLong(let limit):
            return chinese
                ? "片段标题太长（上限 \(limit) 字）。"
                : "Snippet title is too long (limit \(limit) characters)."
        case .invalidTrigger(let trigger):
            return chinese
                ? "触发词「\(trigger)」不合法：只能用字母、数字、下划线，首字不能是数字（#Preview 式 # 开头也可以），留空则不进补全。"
                : "Trigger \"\(trigger)\" is invalid: letters, digits and underscores only, not starting with a digit (a leading # like #Preview is allowed); leave it empty to skip completion."
        case .duplicateTrigger(let trigger):
            return chinese
                ? "触发词「\(trigger)」已被另一个片段占用，换一个或留空。"
                : "Trigger \"\(trigger)\" is already used by another snippet; pick another or leave it empty."
        case .emptyBody:
            return chinese ? "片段正文不能为空。" : "Snippet body must not be empty."
        case .bodyTooLong(let limit):
            return chinese
                ? "片段正文太长（上限 \(limit) 字）。"
                : "Snippet body is too long (limit \(limit) characters)."
        case .malformedPlaceholder(let detail):
            return chinese
                ? "占位符写法有误：\(detail)。占位符形如 <#name#>，不能跨行、不能嵌套。"
                : "Malformed placeholder: \(detail). Placeholders look like <#name#> and must not span lines or nest."
        }
    }
}

public enum MXSnippetValidator {
    public static let maxTitleLength = 80
    public static let maxBodyLength = 20_000

    /// 触发词是否合法：空串合法（不进补全）；否则
    /// [#]?[A-Za-z_][A-Za-z0-9_]*。
    public static func isValidTrigger(_ trigger: String) -> Bool {
        if trigger.isEmpty { return true }
        var scalars = Array(trigger.unicodeScalars)
        if scalars.first == "#" {
            scalars.removeFirst()
        }
        guard let first = scalars.first,
              isLetter(first) || first == "_" else { return false }
        return scalars.allSatisfy {
            isLetter($0) || isDigit($0) || $0 == "_"
        }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        (scalar >= "a" && scalar <= "z")
            || (scalar >= "A" && scalar <= "Z")
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar >= "0" && scalar <= "9"
    }

    /// 校验一个待保存的用户片段。existing 是全部现存片段
    /// （内置 + 用户），触发词冲突按不区分大小写判，
    /// 自己原有的触发词不算冲突（编辑时传同一 id）。
    public static func validate(
        _ snippet: MXCodeSnippet,
        existing: [MXCodeSnippet]
    ) throws {
        let title = snippet.titleZH
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty {
            throw MXSnippetValidationError.emptyTitle
        }
        if title.count > maxTitleLength {
            throw MXSnippetValidationError.titleTooLong(
                limit: maxTitleLength
            )
        }
        let trigger = snippet.trigger
            .trimmingCharacters(in: .whitespaces)
        if !isValidTrigger(trigger) {
            throw MXSnippetValidationError.invalidTrigger(trigger)
        }
        if !trigger.isEmpty,
           existing.contains(where: {
               $0.id != snippet.id
                   && $0.trigger.lowercased() == trigger.lowercased()
           }) {
            throw MXSnippetValidationError.duplicateTrigger(trigger)
        }
        let body = snippet.body
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty {
            throw MXSnippetValidationError.emptyBody
        }
        if snippet.body.count > maxBodyLength {
            throw MXSnippetValidationError.bodyTooLong(
                limit: maxBodyLength
            )
        }
        if let problem = placeholderProblem(in: snippet.body) {
            throw MXSnippetValidationError.malformedPlaceholder(problem)
        }
    }

    /// 占位符写法检查：<# 必须同行以 #> 收尾、名字非空、
    /// 不嵌套；孤立的 #> 也算写错。没问题返回 nil。
    public static func placeholderProblem(in body: String) -> String? {
        let ns = body as NSString
        var index = 0
        while index < ns.length {
            let rest = NSRange(location: index, length: ns.length - index)
            let open = ns.range(of: "<#", range: rest)
            let stray = ns.range(of: "#>", range: rest)
            if stray.location != NSNotFound,
               open.location == NSNotFound
                || stray.location < open.location {
                return "多出一个 #>"
            }
            guard open.location != NSNotFound else { return nil }
            let afterOpen = open.location + open.length
            let close = ns.range(
                of: "#>",
                range: NSRange(
                    location: afterOpen,
                    length: ns.length - afterOpen
                )
            )
            if close.location == NSNotFound {
                return "<# 没有对应的 #>"
            }
            let nameRange = NSRange(
                location: afterOpen,
                length: close.location - afterOpen
            )
            let name = ns.substring(with: nameRange)
            if name.contains("\n") {
                return "<#\(name)#> 跨了行"
            }
            if name.contains("<#") {
                return "占位符里嵌了另一个 <#"
            }
            if name.trimmingCharacters(in: .whitespaces).isEmpty {
                return "占位符名字是空的"
            }
            index = close.location + close.length
        }
        return nil
    }
}

// MARK: - 插入（重缩进 + 占位符定位）

public struct MXSnippetInsertion: Equatable {
    public var text: String
    /// 插入后选中区间：第一个占位符，没有占位符则落在插入末尾。
    public var selection: NSRange
    /// 全部占位符在新文本中的区间（保序）。
    public var placeholderRanges: [NSRange]
}

public enum MXSnippetInserter {

    /// 正文里全部 <#name#> 的区间（UTF-16 偏移）。
    /// 写错的占位符（无收尾）不算，不硬凑。
    public static func placeholderRanges(in text: String) -> [NSRange] {
        let ns = text as NSString
        var ranges: [NSRange] = []
        var index = 0
        while index < ns.length {
            let open = ns.range(
                of: "<#",
                range: NSRange(location: index, length: ns.length - index)
            )
            guard open.location != NSNotFound else { break }
            let afterOpen = open.location + open.length
            let close = ns.range(
                of: "#>",
                range: NSRange(
                    location: afterOpen,
                    length: ns.length - afterOpen
                )
            )
            guard close.location != NSNotFound else { break }
            let name = ns.substring(with: NSRange(
                location: afterOpen,
                length: close.location - afterOpen
            ))
            // 跨行/嵌套的不是真占位符，跳过这段继续找。
            if !name.contains("\n"), !name.contains("<#"),
               !name.trimmingCharacters(in: .whitespaces).isEmpty {
                ranges.append(NSRange(
                    location: open.location,
                    length: close.location + close.length - open.location
                ))
            }
            index = close.location + close.length
        }
        return ranges
    }

    /// 把片段插入文本、替换 selection（钳制到文本范围）。
    /// 正文按零缩进基准书写：第二行起的非空行整体加上
    /// 光标所在行的缩进，与 Xcode 插入片段的行为一致。
    public static func insert(
        body: String,
        into text: String,
        replacing selection: NSRange
    ) -> MXSnippetInsertion {
        let ns = text as NSString
        let location = min(max(0, selection.location), ns.length)
        let length = min(max(0, selection.length), ns.length - location)
        let safeSelection = NSRange(location: location, length: length)

        let indent = lineIndent(in: text, atOffset: location)
        let trimmedBody = body.hasSuffix("\n")
            ? String(body.dropLast()) : body
        let lines = trimmedBody.components(separatedBy: "\n")
        let reindented = lines.enumerated().map { index, line in
            if index == 0 || line.isEmpty {
                return line
            }
            return indent + line
        }.joined(separator: "\n")

        let result = NSMutableString(string: text)
        result.replaceCharacters(in: safeSelection, with: reindented)
        let placeholders = placeholderRanges(in: reindented).map {
            NSRange(
                location: location + $0.location,
                length: $0.length
            )
        }
        let newSelection = placeholders.first ?? NSRange(
            location: location + (reindented as NSString).length,
            length: 0
        )
        return MXSnippetInsertion(
            text: result as String,
            selection: newSelection,
            placeholderRanges: placeholders
        )
    }

    /// 光标所在行的前导空白（空格/Tab 原样保留）。
    public static func lineIndent(
        in text: String, atOffset offset: Int
    ) -> String {
        let ns = text as NSString
        let clamped = min(max(0, offset), ns.length)
        var lineStart = clamped
        while lineStart > 0,
              ns.character(at: lineStart - 1) != 0x0A {
            lineStart -= 1
        }
        var indentEnd = lineStart
        while indentEnd < ns.length {
            let unit = ns.character(at: indentEnd)
            if unit == 0x20 || unit == 0x09 {
                indentEnd += 1
            } else {
                break
            }
        }
        return ns.substring(with: NSRange(
            location: lineStart, length: indentEnd - lineStart
        ))
    }

    /// 把选中代码整理成片段正文：去掉各行共同的前导缩进
    /// （存片段时正文按零缩进基准，插入时再按光标行平移，
    /// 不去共同缩进会越存越深）。空行不参与共同缩进计算，
    /// 首尾空行去掉。
    public static func dedented(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while let first = lines.first,
              first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        while let last = lines.last,
              last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        let indents = lines
            .filter {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            }
            .map { line -> String in
                var indent = ""
                for character in line {
                    if character == " " || character == "\t" {
                        indent.append(character)
                    } else {
                        break
                    }
                }
                return indent
            }
        guard let first = indents.first else { return "" }
        var common = first
        for indent in indents.dropFirst() {
            while !indent.hasPrefix(common), !common.isEmpty {
                common.removeLast()
            }
            if common.isEmpty { break }
        }
        if common.isEmpty {
            return lines.joined(separator: "\n")
        }
        return lines.map { line in
            line.hasPrefix(common)
                ? String(line.dropFirst(common.count))
                : line
        }.joined(separator: "\n")
    }

    /// 下一个占位符：从当前选区往后找、到文末绕回开头。
    /// 当前选区正好是一个占位符时跳到它后面那个；
    /// 光标落在占位符内部（未整选）时先选中它本身。
    /// 全文没有占位符返回 nil。
    public static func nextPlaceholder(
        in text: String, selection: NSRange
    ) -> NSRange? {
        let placeholders = placeholderRanges(in: text)
        guard !placeholders.isEmpty else { return nil }
        // 光标/选区起点落进某个占位符、且选区不是它本身：
        // 先整选这个占位符。
        for placeholder in placeholders
        where selection.location >= placeholder.location
            && selection.location
                < placeholder.location + placeholder.length
            && selection != placeholder {
            return placeholder
        }
        let after = selection.location + max(selection.length, 0)
        if let next = placeholders.first(where: {
            $0.location >= after
        }) {
            return next
        }
        return placeholders.first
    }
}

// MARK: - 搜索与筛选

public enum MXSnippetLibraryFilter: String, CaseIterable, Equatable {
    case all
    case favorites
    case recent
    case mine
    case builtIn

    public func title(chinese: Bool) -> String {
        switch self {
        case .all: return chinese ? "全部" : "All"
        case .favorites: return chinese ? "收藏" : "Favorites"
        case .recent: return chinese ? "最近使用" : "Recent"
        case .mine: return chinese ? "我的" : "Mine"
        case .builtIn: return chinese ? "内置" : "Built-In"
        }
    }
}

public struct MXSnippetGroup: Identifiable, Equatable {
    public var category: MXSnippetCategory
    public var snippets: [MXCodeSnippet]
    public var id: MXSnippetCategory { category }
}

public enum MXSnippetSearch {

    /// 库内搜索：query 按空白拆词、每词都要命中
    /// （触发词/双语标题/关键词/摘要/分类/正文，不区分大小写）。
    /// 排序：触发词精确 > 触发词前缀 > 标题 > 关键词 >
    /// 摘要/分类 > 正文；同分保持传入顺序。
    /// 空查询：recent 筛选按最近使用顺序，其余保持传入顺序。
    public static func search(
        snippets: [MXCodeSnippet],
        query: String,
        filter: MXSnippetLibraryFilter = .all,
        category: MXSnippetCategory? = nil,
        favoriteIDs: Set<String> = [],
        recentIDs: [String] = []
    ) -> [MXCodeSnippet] {
        var pool = snippets.filter { snippet in
            switch filter {
            case .all: return true
            case .favorites: return favoriteIDs.contains(snippet.id)
            case .recent: return recentIDs.contains(snippet.id)
            case .mine: return snippet.isUserDefined
            case .builtIn: return !snippet.isUserDefined
            }
        }
        if let category {
            pool = pool.filter { $0.category == category }
        }
        let tokens = query
            .split(whereSeparator: { $0.isWhitespace })
            .map { $0.lowercased() }
        if tokens.isEmpty {
            if filter == .recent {
                let rank = Dictionary(
                    recentIDs.enumerated().map {
                        ($0.element, $0.offset)
                    },
                    uniquingKeysWith: { first, _ in first }
                )
                pool.sort {
                    (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max)
                }
            }
            return pool
        }
        let scored: [(score: Int, order: Int, snippet: MXCodeSnippet)] =
            pool.enumerated().compactMap { pair in
                var total = 0
                for token in tokens {
                    guard let score = tokenScore(
                        token, snippet: pair.element
                    ) else { return nil }
                    total += score
                }
                return (total, pair.offset, pair.element)
            }
        return scored
            .sorted {
                $0.score != $1.score
                    ? $0.score < $1.score
                    : $0.order < $1.order
            }
            .map(\.snippet)
    }

    private static func tokenScore(
        _ token: String, snippet: MXCodeSnippet
    ) -> Int? {
        let trigger = snippet.trigger.lowercased()
        if !trigger.isEmpty {
            if trigger == token { return 0 }
            if trigger.hasPrefix(token) { return 1 }
        }
        let titles = (snippet.titleZH + " " + snippet.titleEN)
            .lowercased()
        if titles.contains(token) { return 2 }
        if snippet.keywords.contains(where: {
            $0.lowercased().contains(token)
        }) {
            return 3
        }
        let summary = (
            snippet.summaryZH + " " + snippet.summaryEN + " "
                + snippet.category.title(chinese: true) + " "
                + snippet.category.title(chinese: false)
        ).lowercased()
        if summary.contains(token) { return 4 }
        if snippet.body.lowercased().contains(token) { return 5 }
        return nil
    }

    /// 按分类分组（我的片段置顶、空组不出现、组内保序）。
    public static func grouped(
        _ snippets: [MXCodeSnippet]
    ) -> [MXSnippetGroup] {
        MXSnippetCategory.allCases
            .sorted { $0.groupOrder < $1.groupOrder }
            .compactMap { category in
                let members = snippets.filter {
                    $0.category == category
                }
                return members.isEmpty
                    ? nil
                    : MXSnippetGroup(
                        category: category, snippets: members
                    )
            }
    }
}

// MARK: - .codesnippet 导入 / 导出（与 Xcode 互通）

public enum MXCodeSnippetFileError: Error, Equatable {
    case notAPropertyList
    case missingContents
    case unsupportedLanguage(String)

    public func message(chinese: Bool) -> String {
        switch self {
        case .notAPropertyList:
            return chinese
                ? "这不是 .codesnippet 文件（plist 解析失败）。"
                : "Not a .codesnippet file (plist parsing failed)."
        case .missingContents:
            return chinese
                ? ".codesnippet 里没有片段正文（IDECodeSnippetContents）。"
                : "The .codesnippet has no snippet body (IDECodeSnippetContents)."
        case .unsupportedLanguage(let language):
            return chinese
                ? "这是 \(language) 的片段，MiniXcode 只导入 Swift 片段。"
                : "This is a \(language) snippet; MiniXcode only imports Swift snippets."
        }
    }
}

public enum MXCodeSnippetFile {
    public static let swiftLanguage = "Xcode.SourceCodeLanguage.Swift"

    /// 解析 .codesnippet（XML 或二进制 plist 都认）。
    /// 标题缺失时退到摘要、再退到正文首行；作用域认不出
    /// 按任意位置；语言字段存在且不是 Swift 直接报错。
    public static func parse(data: Data) throws -> MXCodeSnippet {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
            )
        } catch {
            throw MXCodeSnippetFileError.notAPropertyList
        }
        guard let dict = object as? [String: Any] else {
            throw MXCodeSnippetFileError.notAPropertyList
        }
        if let language = dict["IDECodeSnippetLanguage"] as? String,
           language != swiftLanguage {
            throw MXCodeSnippetFileError.unsupportedLanguage(language)
        }
        guard let contents = dict["IDECodeSnippetContents"] as? String,
              !contents.trimmingCharacters(
                  in: .whitespacesAndNewlines
              ).isEmpty else {
            throw MXCodeSnippetFileError.missingContents
        }
        let summary = (dict["IDECodeSnippetSummary"] as? String) ?? ""
        var title = (dict["IDECodeSnippetTitle"] as? String) ?? ""
        if title.trimmingCharacters(in: .whitespaces).isEmpty {
            title = summary
        }
        if title.trimmingCharacters(in: .whitespaces).isEmpty {
            title = contents
                .components(separatedBy: "\n")
                .first(where: {
                    !$0.trimmingCharacters(in: .whitespaces).isEmpty
                })?
                .trimmingCharacters(in: .whitespaces) ?? "Imported Snippet"
        }
        let scopes = dict["IDECodeSnippetCompletionScopes"] as? [String]
            ?? []
        let scope = scopes
            .compactMap(MXSnippetScope.init(codeSnippetValue:))
            .first ?? .all
        let identifier = dict["IDECodeSnippetIdentifier"] as? String
        let id = identifier.flatMap {
            UUID(uuidString: $0) != nil ? $0 : nil
        } ?? UUID().uuidString
        return MXCodeSnippet(
            id: id,
            titleZH: title, titleEN: title,
            summaryZH: summary, summaryEN: summary,
            category: .custom,
            scope: scope,
            trigger: (dict["IDECodeSnippetCompletionPrefix"]
                as? String) ?? "",
            body: contents,
            isUserDefined: true
        )
    }

    /// 生成 .codesnippet 数据（XML plist，Xcode 可直接读）。
    public static func data(for snippet: MXCodeSnippet) throws -> Data {
        let identifier = UUID(uuidString: snippet.id) != nil
            ? snippet.id
            : UUID().uuidString
        var dict: [String: Any] = [
            "IDECodeSnippetCompletionScopes": [
                snippet.scope.codeSnippetValue
            ],
            "IDECodeSnippetContents": snippet.body,
            "IDECodeSnippetIdentifier": identifier,
            "IDECodeSnippetLanguage": swiftLanguage,
            "IDECodeSnippetSummary": snippet.summaryZH,
            "IDECodeSnippetTitle": snippet.titleZH,
            "IDECodeSnippetUserSnippet": true,
            "IDECodeSnippetVersion": 2,
        ]
        if !snippet.trigger.isEmpty {
            dict["IDECodeSnippetCompletionPrefix"] = snippet.trigger
        }
        return try PropertyListSerialization.data(
            fromPropertyList: dict, format: .xml, options: 0
        )
    }

    /// 导出文件名：标题清洗掉路径非法字符 + .codesnippet。
    public static func fileName(for snippet: MXCodeSnippet) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = snippet.titleZH
            .components(separatedBy: illegal)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "Snippet" : cleaned
        return "\(base).codesnippet"
    }
}

// MARK: - 用户片段存储

public struct MXSnippetImportOutcome: Equatable {
    public var snippet: MXCodeSnippet
    /// 导入片段的触发词与现存片段冲突，已清空触发词
    /// （片段本身照常入库，可在编辑里改触发词）。
    public var triggerCleared: Bool
}

/// 用户片段 + 收藏 + 最近使用，JSON 落盘（与 recent-items.json
/// 同目录），重启不丢。内置片段不进存储，只存引用它的
/// 收藏/最近 id。落盘失败不挡使用：内存照常更新、
/// lastPersistenceError 留痕，下次成功整份写回。
public final class MXSnippetStore: ObservableObject {
    public static let shared = MXSnippetStore()
    public static let maxRecent = 20

    @Published public private(set) var userSnippets: [MXCodeSnippet] = []
    @Published public private(set) var favoriteIDs: Set<String> = []
    @Published public private(set) var recentIDs: [String] = []
    @Published public private(set) var lastPersistenceError: String?

    public let storageURL: URL

    private struct Persisted: Codable {
        var version: Int
        var userSnippets: [MXCodeSnippet]
        var favoriteIDs: [String]
        var recentIDs: [String]
    }

    public init(
        storageURL: URL = MXSnippetStore.defaultStorageURL(),
        loadImmediately: Bool = true
    ) {
        self.storageURL = storageURL
        if loadImmediately {
            load()
        }
    }

    public static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("user-snippets.json")
    }

    /// 全部片段：用户片段在前（补全触发词冲突时用户优先），
    /// 内置在后保持目录顺序。
    public var allSnippets: [MXCodeSnippet] {
        userSnippets + MXCodeSnippetCatalog.builtIns
    }

    public func snippet(id: String) -> MXCodeSnippet? {
        allSnippets.first { $0.id == id }
    }

    // MARK: 增删改

    /// 新建用户片段（id 自动生成、标题/触发词去空白）。
    @discardableResult
    public func add(
        title: String,
        summary: String = "",
        category: MXSnippetCategory = .custom,
        scope: MXSnippetScope = .all,
        trigger: String = "",
        body: String
    ) throws -> MXCodeSnippet {
        let snippet = MXCodeSnippet(
            id: UUID().uuidString,
            titleZH: title.trimmingCharacters(in: .whitespaces),
            titleEN: title.trimmingCharacters(in: .whitespaces),
            summaryZH: summary, summaryEN: summary,
            category: category, scope: scope,
            trigger: trigger.trimmingCharacters(in: .whitespaces),
            body: body,
            isUserDefined: true
        )
        try MXSnippetValidator.validate(
            snippet, existing: allSnippets
        )
        commit(
            userSnippets: userSnippets + [snippet],
            favoriteIDs: favoriteIDs,
            recentIDs: recentIDs
        )
        return snippet
    }

    /// 编辑用户片段（内置片段不可改，要改先复制一份）。
    /// 找不到或不是用户片段返回 false，不假装改了。
    @discardableResult
    public func update(_ snippet: MXCodeSnippet) throws -> Bool {
        guard snippet.isUserDefined,
              let index = userSnippets.firstIndex(where: {
                  $0.id == snippet.id
              }) else { return false }
        var edited = snippet
        edited.titleZH = edited.titleZH
            .trimmingCharacters(in: .whitespaces)
        edited.titleEN = edited.titleZH
        edited.summaryEN = edited.summaryZH
        edited.trigger = edited.trigger
            .trimmingCharacters(in: .whitespaces)
        try MXSnippetValidator.validate(
            edited, existing: allSnippets
        )
        var updated = userSnippets
        updated[index] = edited
        commit(
            userSnippets: updated,
            favoriteIDs: favoriteIDs,
            recentIDs: recentIDs
        )
        return true
    }

    /// 删除用户片段，连带清掉它的收藏/最近记录。
    /// 内置片段删不掉，返回 false。
    @discardableResult
    public func delete(id: String) -> Bool {
        guard userSnippets.contains(where: { $0.id == id })
        else { return false }
        commit(
            userSnippets: userSnippets.filter { $0.id != id },
            favoriteIDs: favoriteIDs.subtracting([id]),
            recentIDs: recentIDs.filter { $0 != id }
        )
        return true
    }

    /// 复制任意片段为用户片段（内置改版走这条）。
    /// 触发词冲突时自动加数字后缀找空位，找不到就清空。
    @discardableResult
    public func duplicate(
        _ snippet: MXCodeSnippet, chinese: Bool = true
    ) throws -> MXCodeSnippet {
        let suffix = chinese ? " 副本" : " Copy"
        let copy = MXCodeSnippet(
            id: UUID().uuidString,
            titleZH: snippet.titleZH + suffix,
            titleEN: snippet.titleEN + " Copy",
            summaryZH: snippet.summaryZH,
            summaryEN: snippet.summaryEN,
            category: snippet.isUserDefined
                ? snippet.category : .custom,
            scope: snippet.scope,
            trigger: uniqueTrigger(base: snippet.trigger),
            body: snippet.body,
            keywords: snippet.keywords,
            isUserDefined: true
        )
        try MXSnippetValidator.validate(
            copy, existing: allSnippets
        )
        commit(
            userSnippets: userSnippets + [copy],
            favoriteIDs: favoriteIDs,
            recentIDs: recentIDs
        )
        return copy
    }

    private func uniqueTrigger(base: String) -> String {
        if base.isEmpty { return "" }
        let taken = Set(
            allSnippets.map { $0.trigger.lowercased() }
        )
        if !taken.contains(base.lowercased()) { return base }
        for number in 2...99 {
            let candidate = "\(base)\(number)"
            if !taken.contains(candidate.lowercased()) {
                return candidate
            }
        }
        return ""
    }

    // MARK: 收藏 / 最近使用

    public func isFavorite(id: String) -> Bool {
        favoriteIDs.contains(id)
    }

    /// 切换收藏；片段不存在返回 false。
    @discardableResult
    public func toggleFavorite(id: String) -> Bool {
        guard snippet(id: id) != nil else { return false }
        var updated = favoriteIDs
        if updated.contains(id) {
            updated.remove(id)
        } else {
            updated.insert(id)
        }
        commit(
            userSnippets: userSnippets,
            favoriteIDs: updated,
            recentIDs: recentIDs
        )
        return true
    }

    /// 记录一次使用（插入后调用）：MRU 置顶、去重、封顶。
    public func recordUse(id: String) {
        guard snippet(id: id) != nil else { return }
        var updated = recentIDs.filter { $0 != id }
        updated.insert(id, at: 0)
        commit(
            userSnippets: userSnippets,
            favoriteIDs: favoriteIDs,
            recentIDs: Array(updated.prefix(Self.maxRecent))
        )
    }

    // MARK: 导入

    /// 导入 .codesnippet 数据为用户片段。id 与现存撞了
    /// 换新 id；触发词冲突清空触发词并在结果里明说；
    /// 正文/标题校验不过直接抛错、不入库。
    public func importCodeSnippet(
        data: Data
    ) throws -> MXSnippetImportOutcome {
        var snippet = try MXCodeSnippetFile.parse(data: data)
        if self.snippet(id: snippet.id) != nil {
            snippet.id = UUID().uuidString
        }
        var triggerCleared = false
        if !snippet.trigger.isEmpty,
           allSnippets.contains(where: {
               $0.trigger.lowercased()
                   == snippet.trigger.lowercased()
           }) || !MXSnippetValidator.isValidTrigger(snippet.trigger) {
            snippet.trigger = ""
            triggerCleared = true
        }
        try MXSnippetValidator.validate(
            snippet, existing: allSnippets
        )
        commit(
            userSnippets: userSnippets + [snippet],
            favoriteIDs: favoriteIDs,
            recentIDs: recentIDs
        )
        return MXSnippetImportOutcome(
            snippet: snippet, triggerCleared: triggerCleared
        )
    }

    // MARK: 持久化

    public func load() {
        guard FileManager.default.fileExists(
            atPath: storageURL.path
        ) else {
            userSnippets = []
            favoriteIDs = []
            recentIDs = []
            return
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let persisted = try JSONDecoder().decode(
                Persisted.self, from: data
            )
            // 只认用户片段；收藏/最近里指向已不存在片段的
            // id（内置改名、文件被手改）清掉，不留假条目。
            userSnippets = persisted.userSnippets.filter(
                \.isUserDefined
            )
            let validIDs = Set(allSnippets.map(\.id))
            favoriteIDs = Set(persisted.favoriteIDs)
                .intersection(validIDs)
            var seen: Set<String> = []
            recentIDs = persisted.recentIDs.filter {
                validIDs.contains($0) && seen.insert($0).inserted
            }
            lastPersistenceError = nil
        } catch {
            userSnippets = []
            favoriteIDs = []
            recentIDs = []
            lastPersistenceError = error.localizedDescription
        }
    }

    @discardableResult
    private func commit(
        userSnippets newSnippets: [MXCodeSnippet],
        favoriteIDs newFavorites: Set<String>,
        recentIDs newRecents: [String]
    ) -> Bool {
        userSnippets = newSnippets
        favoriteIDs = newFavorites
        recentIDs = newRecents
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(Persisted(
                version: 1,
                userSnippets: newSnippets,
                favoriteIDs: newFavorites.sorted(),
                recentIDs: newRecents
            ))
            try data.write(to: storageURL, options: [.atomic])
            lastPersistenceError = nil
            return true
        } catch {
            lastPersistenceError = error.localizedDescription
            return false
        }
    }
}
