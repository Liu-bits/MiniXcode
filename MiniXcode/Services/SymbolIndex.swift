import Foundation

// MARK: - 项目符号索引 / 代码补全 / 跳转定义（纯逻辑，UI 在 EditorView）
//
// 诚实边界：这是本地正则 + 括号栈扫描出的索引，不是 SourceKit /
// 编译器语义分析。能可靠覆盖项目内 struct/class/enum/protocol/
// extension/typealias/func/init/var/let/enum case/associatedtype
// 声明；系统框架符号（String、VStack 等）不在索引内，跳转定义
// 查不到时会如实提示。注释与字符串先等长遮罩再扫描，里面的
// “声明”不会误报；偏移全部是 UTF-16，与 UITextView 选区对齐。

/// 一个项目文件的快照（编辑缓冲的当前内容，未保存也算）。
/// public：MXCodeLinter 的 public 入口以它为参数，
/// internal 类型会让那两个方法无法声明 public。
public struct ProjectFileSnapshot: Equatable, Sendable {
    public var path: String
    public var content: String

    public init(path: String, content: String) {
        self.path = path
        self.content = content
    }
}

enum SymbolKind: String, Equatable {
    case `struct`, `class`, `enum`, `protocol`, actor, `extension`
    case `typealias`, function, initializer, variable, constant
    case enumCase, associatedType

    var label: String {
        switch self {
        case .struct: return "struct"
        case .class: return "class"
        case .enum: return "enum"
        case .protocol: return "protocol"
        case .actor: return "actor"
        case .extension: return "extension"
        case .typealias: return "typealias"
        case .function: return "func"
        case .initializer: return "init"
        case .variable: return "var"
        case .constant: return "let"
        case .enumCase: return "case"
        case .associatedType: return "associatedtype"
        }
    }

    var systemImage: String {
        switch self {
        case .struct, .class, .actor: return "cube"
        case .enum, .enumCase: return "list.bullet"
        case .protocol, .associatedType: return "doc.text"
        case .extension: return "plus.square.on.square"
        case .typealias: return "arrow.triangle.branch"
        case .function, .initializer: return "function"
        case .variable, .constant: return "v.square"
        }
    }

    /// 类型声明优先于成员、extension 最后（同名时先跳到真声明）。
    var definitionRank: Int {
        switch self {
        case .struct, .class, .enum, .protocol, .actor, .typealias,
             .associatedType:
            return 0
        case .function, .initializer, .variable, .constant, .enumCase:
            return 1
        case .extension:
            return 2
        }
    }

    var isTypeLike: Bool { definitionRank == 0 || self == .extension }

    /// 有花括号体的类型（typealias/associatedtype 没有，
    /// 不能把后面第一个 { 当成它的体）。
    var hasBody: Bool {
        switch self {
        case .struct, .class, .enum, .protocol, .actor, .extension:
            return true
        default:
            return false
        }
    }
}

struct ProjectSymbol: Equatable, Identifiable {
    var name: String
    var kind: SymbolKind
    var filePath: String
    /// 1 起。
    var line: Int
    /// 名字在文件中的 UTF-16 区间（跳转时选中它）。
    var nameRange: NSRange
    /// 直接外层类型名（成员才有；局部变量为 nil）。
    var containerName: String?
    /// 声明行原文（截断），列表里展示签名。
    var detail: String
    /// 声明所在的花括号嵌套层数（顶层为 0）。文件大纲用它
    /// 区分顶层声明/类型成员与函数体内的局部声明。
    var depth: Int = 0
    /// 外层类型链（由外到内，如 ["Outer", "Inner"]）。
    /// 局部声明的外层链只含包住它的类型，不含函数帧；
    /// depth > containerPath.count 即说明在函数/闭包体内。
    var containerPath: [String] = []

    /// 是否进文件大纲：顶层声明与类型成员进，
    /// 函数/闭包/控制流体内的局部声明不进。
    var isOutlineWorthy: Bool { depth == containerPath.count }

    var id: String {
        "\(filePath):\(nameRange.location):\(name):\(kind.rawValue)"
    }

    var locationText: String {
        let file = (filePath as NSString).lastPathComponent
        if let containerName {
            return "\(containerName) · \(file):\(line)"
        }
        return "\(file):\(line)"
    }
}

// MARK: - 源码遮罩（注释/字符串等长替换为空格，保留换行与偏移）

enum SwiftSourceMask {
    /// 把注释与字符串字面量替换成空格（换行保留），返回与原文
    /// UTF-16 等长的字符串。支持 //、嵌套 /* */、"..."（含插值
    /// 整体遮罩）、"""...""" 与原始字符串 #"..."#。
    static func mask(_ source: String) -> String {
        let units = Array(source.utf16)
        var out = units
        let space: UInt16 = 0x20
        let newline: UInt16 = 0x0A

        func blank(_ range: Range<Int>) {
            for index in range
            where index < out.count && out[index] != newline {
                out[index] = space
            }
        }

        var i = 0
        while i < units.count {
            let c = units[i]
            // 行注释
            if c == 0x2F, i + 1 < units.count, units[i + 1] == 0x2F { // //
                var j = i
                while j < units.count, units[j] != newline { j += 1 }
                blank(i..<j)
                i = j
                continue
            }
            // 块注释（Swift 可嵌套）
            if c == 0x2F, i + 1 < units.count, units[i + 1] == 0x2A { // /*
                var depth = 1
                var j = i + 2
                while j < units.count, depth > 0 {
                    if units[j] == 0x2F, j + 1 < units.count,
                       units[j + 1] == 0x2A {
                        depth += 1
                        j += 2
                    } else if units[j] == 0x2A, j + 1 < units.count,
                              units[j + 1] == 0x2F {
                        depth -= 1
                        j += 2
                    } else {
                        j += 1
                    }
                }
                blank(i..<j)
                i = j
                continue
            }
            // 字符字面量（C/C++/Java 等的 'a' / '\n' / '\''）：
            // 整段遮罩，避免字符里的括号被误算为代码块。
            if c == 0x27 { // '
                // 只把真正的一字符/转义字符字面量当字符串遮罩，
                // 避免 Swift 代码里 stray apostrophe 或 C++ 数字
                // 分隔符 `1'000'000` 被误吞成“字符字面量”。
                var j = i + 1
                var valid = false
                if j < units.count, units[j] != newline {
                    if units[j] == 0x5C { // 反斜杠转义
                        j += 1
                        if j < units.count {
                            if units[j] == 0x75 { // \u{...}
                                j += 1
                                if j < units.count,
                                   units[j] == 0x7B { // {
                                    while j < units.count,
                                          units[j] != 0x7D { // }
                                        j += 1
                                    }
                                    if j < units.count { j += 1 }
                                } else if j < units.count {
                                    j += 1
                                }
                            } else {
                                j += 1
                            }
                        }
                    } else {
                        j += 1
                    }
                    if j < units.count, units[j] == 0x27 {
                        valid = true
                        j += 1
                    }
                }
                if valid {
                    blank(i..<min(j, units.count))
                    i = j
                    continue
                }
                // 不是合法字符字面量：按普通代码处理，不遮罩。
            }
            // 字符串：可选 # 前缀（原始字符串）+ " 或 """
            var hashCount = 0
            var quoteIndex = i
            if c == 0x23 { // #
                var j = i
                while j < units.count, units[j] == 0x23 { j += 1 }
                if j < units.count, units[j] == 0x22 {
                    hashCount = j - i
                    quoteIndex = j
                }
            }
            if units[quoteIndex] == 0x22 { // "
                let isMultiline = quoteIndex + 2 < units.count
                    && units[quoteIndex + 1] == 0x22
                    && units[quoteIndex + 2] == 0x22
                var j = quoteIndex + (isMultiline ? 3 : 1)
                var closed = false
                while j < units.count {
                    if units[j] == 0x5C { // 反斜杠转义 / 插值
                        // 原始字符串里只有 \# 是转义，其余反斜杠是字面量，
                        // 但跳过下一字符对遮罩无害（仍在字符串内）。
                        j += 2
                        continue
                    }
                    if units[j] == newline, !isMultiline {
                        break // 未闭合的单行字符串，到行尾为止
                    }
                    if units[j] == 0x22 {
                        if isMultiline {
                            if j + 2 < units.count,
                               units[j + 1] == 0x22, units[j + 2] == 0x22,
                               hashesFollow(units, after: j + 3,
                                            count: hashCount) {
                                j += 3 + hashCount
                                closed = true
                                break
                            }
                        } else if hashesFollow(units, after: j + 1,
                                               count: hashCount) {
                            j += 1 + hashCount
                            closed = true
                            break
                        }
                    }
                    j += 1
                }
                _ = closed
                blank(i..<min(j, units.count))
                i = j
                continue
            }
            i += 1
        }
        return String(decoding: out, as: UTF16.self)
    }

    private static func hashesFollow(
        _ units: [UInt16], after index: Int, count: Int
    ) -> Bool {
        guard count > 0 else { return true }
        guard index + count <= units.count else { return false }
        for k in 0..<count where units[index + k] != 0x23 {
            return false
        }
        return true
    }

    /// 某 UTF-16 偏移是否落在注释/字符串里（原文非空白、遮罩后为空格）。
    static func isMasked(offset: Int, original: String, masked: String) -> Bool {
        let originalUnits = Array(original.utf16)
        let maskedUnits = Array(masked.utf16)
        guard offset >= 0, offset < originalUnits.count,
              offset < maskedUnits.count else { return false }
        let o = originalUnits[offset]
        return o != 0x20 && o != 0x09 && o != 0x0A && maskedUnits[offset] == 0x20
    }
}

// MARK: - 符号索引

struct SymbolIndex: Equatable {
    private(set) var symbols: [ProjectSymbol] = []

    // 显式 init 代替 memberwise（private(set) 访问级别含糊）。
    init() {}
    init(symbols: [ProjectSymbol]) { self.symbols = symbols }

    static let empty = SymbolIndex()

    /// 只索引 .swift 文件；path 决定是否参与（无扩展名也尝试）。
    static func build(files: [ProjectFileSnapshot]) -> SymbolIndex {
        var all: [ProjectSymbol] = []
        for file in files where isSwiftPath(file.path) {
            all.append(contentsOf: scan(path: file.path, content: file.content))
        }
        return SymbolIndex(symbols: all)
    }

    static func isSwiftPath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "swift" || ext.isEmpty
    }

    func symbols(named name: String) -> [ProjectSymbol] {
        symbols.filter { $0.name == name }
    }

    /// 跳转定义候选：类型声明 > 成员 > extension；同级同文件优先，
    /// 再按路径/行号。查不到返回 []（系统符号不在索引内）。
    func definitions(
        of name: String, preferringFile currentPath: String? = nil
    ) -> [ProjectSymbol] {
        symbols(named: name).sorted { a, b in
            if a.kind.definitionRank != b.kind.definitionRank {
                return a.kind.definitionRank < b.kind.definitionRank
            }
            let aCurrent = a.filePath == currentPath
            let bCurrent = b.filePath == currentPath
            if aCurrent != bCurrent { return aCurrent }
            if a.filePath != b.filePath { return a.filePath < b.filePath }
            return a.line < b.line
        }
    }

    // MARK: 扫描单个文件

    /// `class func` / `class var` 里的 func/var 不是类型名。
    private static let reservedNames: Set<String> = [
        "func", "var", "let", "static", "class", "struct", "enum",
        "protocol", "extension", "typealias", "init", "case", "where",
        "associatedtype", "actor", "subscript", "operator",
    ]

    private struct Declaration {
        var name: String
        var kind: SymbolKind
        var nameRange: NSRange
        var matchStart: Int
    }

    private static func scan(path: String, content: String) -> [ProjectSymbol] {
        let masked = SwiftSourceMask.mask(content)
        let nsMasked = masked as NSString
        let full = NSRange(location: 0, length: nsMasked.length)
        var declarations: [Declaration] = []

        func collect(
            _ pattern: String,
            kind: @escaping (String) -> SymbolKind?
        ) {
            guard let regex = try? NSRegularExpression(pattern: pattern)
            else { return }
            regex.enumerateMatches(in: masked, range: full) { match, _, _ in
                guard let match, match.numberOfRanges >= 3 else { return }
                let keyword = nsMasked.substring(with: match.range(at: 1))
                let nameRange = match.range(at: 2)
                let name = nsMasked.substring(with: nameRange)
                guard let symbolKind = kind(keyword),
                      !Self.reservedNames.contains(name) else { return }
                declarations.append(Declaration(
                    name: name, kind: symbolKind,
                    nameRange: nameRange, matchStart: match.range.location
                ))
            }
        }

        let ident = "([A-Za-z_][A-Za-z0-9_]*)"
        collect(
            "\\b(struct|class|enum|protocol|actor|extension)\\s+\(ident)"
        ) { keyword in
            switch keyword {
            case "struct": return .struct
            case "class": return .class
            case "enum": return .enum
            case "protocol": return .protocol
            case "actor": return .actor
            default: return .extension
            }
        }
        collect("\\b(typealias|associatedtype)\\s+\(ident)") {
            $0 == "typealias" ? .typealias : .associatedType
        }
        collect("\\b(func)\\s+\(ident)") { _ in .function }
        collect("\\b(var|let)\\s+\(ident)") {
            $0 == "var" ? .variable : .constant
        }
        // enum case：先全部收集，容器判定在括号栈阶段做（非 enum 内的
        // switch case 丢弃）。多 case 一行 `case a, b` 补收后续名字。
        var caseDeclarations: [Declaration] = []
        if let regex = try? NSRegularExpression(
            pattern: "\\b(case)\\s+([a-z_][A-Za-z0-9_]*)"
        ) {
            regex.enumerateMatches(in: masked, range: full) { match, _, _ in
                guard let match else { return }
                caseDeclarations.append(Declaration(
                    name: nsMasked.substring(with: match.range(at: 2)),
                    kind: .enumCase,
                    nameRange: match.range(at: 2),
                    matchStart: match.range.location
                ))
                // `case a, b, c`：沿同一行继续找 `, name`
                var cursor = match.range.location + match.range.length
                while cursor < nsMasked.length {
                    let rest = NSRange(
                        location: cursor, length: nsMasked.length - cursor
                    )
                    guard let extra = try? NSRegularExpression(
                        pattern: "^\\s*(?:=[^,\\n]*)?,\\s*([a-z_][A-Za-z0-9_]*)"
                    ).firstMatch(in: masked, range: rest) else { break }
                    let nameRange = extra.range(at: 1)
                    caseDeclarations.append(Declaration(
                        name: nsMasked.substring(with: nameRange),
                        kind: .enumCase,
                        nameRange: nameRange,
                        matchStart: nameRange.location
                    ))
                    cursor = extra.range.location + extra.range.length
                }
            }
        }
        declarations.append(contentsOf: caseDeclarations)
        // init（名字固定为 init，区间指向 init 关键字本身）
        if let regex = try? NSRegularExpression(
            pattern: "\\b(init)\\s*[?!]?\\s*\\("
        ) {
            regex.enumerateMatches(in: masked, range: full) { match, _, _ in
                guard let match else { return }
                // super.init( / self.init( 是调用，不是声明。
                let start = match.range.location
                if start > 0,
                   nsMasked.character(at: start - 1) == 0x2E {
                    return
                }
                declarations.append(Declaration(
                    name: "init", kind: .initializer,
                    nameRange: match.range(at: 1),
                    matchStart: match.range.location
                ))
            }
        }

        declarations.sort { $0.matchStart < $1.matchStart }

        // 括号栈：每个 { 一帧，类型声明后的第一个 { 记类型名，
        // 其余帧为 nil。声明的 container = 栈顶帧名（直接外层），
        // 函数体内的局部变量栈顶为 nil，不冒充成员。
        let units = Array(masked.utf16)
        let lineStarts = Self.lineStarts(of: content)
        let lines = content.components(separatedBy: "\n")
        var result: [ProjectSymbol] = []
        var frames: [(name: String?, kind: SymbolKind?)] = []
        var pendingType: (name: String, kind: SymbolKind)?
        var declIndex = 0
        var offset = 0

        func emit(_ decl: Declaration) {
            let top = frames.last
            if decl.kind == .enumCase, top?.kind != .enum {
                return // switch 里的 case 不是声明
            }
            let line = Self.lineNumber(
                forOffset: decl.nameRange.location, lineStarts: lineStarts
            )
            var detail = ""
            if lines.indices.contains(line - 1) {
                detail = lines[line - 1]
                    .trimmingCharacters(in: .whitespaces)
                if detail.count > 90 {
                    detail = String(detail.prefix(90)) + "…"
                }
            }
            result.append(ProjectSymbol(
                name: decl.name,
                kind: decl.kind,
                filePath: path,
                line: line,
                nameRange: decl.nameRange,
                containerName: decl.kind == .extension ? nil : top?.name,
                detail: detail,
                depth: frames.count,
                containerPath: frames.compactMap { $0.name }
            ))
        }

        while offset < units.count {
            while declIndex < declarations.count,
                  declarations[declIndex].matchStart == offset {
                let decl = declarations[declIndex]
                emit(decl)
                if decl.kind.hasBody {
                    pendingType = (decl.name, decl.kind)
                }
                declIndex += 1
            }
            // 声明起点可能落在已被消费的区间内（如 case 补收的名字），
            // 用 <= 兜底，避免漏发。
            while declIndex < declarations.count,
                  declarations[declIndex].matchStart < offset {
                let decl = declarations[declIndex]
                emit(decl)
                if decl.kind.hasBody {
                    pendingType = (decl.name, decl.kind)
                }
                declIndex += 1
            }
            let c = units[offset]
            if c == 0x7B { // {
                if let pending = pendingType {
                    frames.append((pending.name, pending.kind))
                    pendingType = nil
                } else {
                    frames.append((nil, nil))
                }
            } else if c == 0x7D { // }
                if !frames.isEmpty { frames.removeLast() }
            } else if c == 0x3B { // ; 协议里无体的声明后清 pending
                pendingType = nil
            }
            offset += 1
        }
        while declIndex < declarations.count {
            emit(declarations[declIndex])
            declIndex += 1
        }
        return result
    }

    private static func lineStarts(of text: String) -> [Int] {
        var starts = [0]
        let units = Array(text.utf16)
        for (index, unit) in units.enumerated() where unit == 0x0A {
            starts.append(index + 1)
        }
        return starts
    }

    private static func lineNumber(
        forOffset offset: Int, lineStarts: [Int]
    ) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= offset {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low + 1
    }
}

// MARK: - 光标处单词 / 补全上下文

enum EditorWord {

    /// 光标（UTF-16 偏移）所在的标识符。光标在词尾、词中、词首
    /// 都算；$count 返回 count（区间不含 $）。注释/字符串内返回 nil。
    static func word(
        at offset: Int, in text: String
    ) -> (word: String, range: NSRange)? {
        let ns = text as NSString
        let clamped = min(max(0, offset), ns.length)
        var start = clamped
        while start > 0, isIdentifierUnit(ns.character(at: start - 1)) {
            start -= 1
        }
        var end = clamped
        while end < ns.length, isIdentifierUnit(ns.character(at: end)) {
            end += 1
        }
        guard end > start else { return nil }
        // 数字开头的不是标识符（如 123abc 是字面量残片）。
        let first = ns.character(at: start)
        guard !isDigit(first) else { return nil }
        let range = NSRange(location: start, length: end - start)
        let masked = SwiftSourceMask.mask(text)
        if SwiftSourceMask.isMasked(
            offset: start, original: text, masked: masked
        ) {
            return nil
        }
        return (ns.substring(with: range), range)
    }

    static func isIdentifierUnit(_ unit: unichar) -> Bool {
        if unit == 0x5F { return true } // _
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.alphanumerics.contains(scalar)
    }

    private static func isDigit(_ unit: unichar) -> Bool {
        unit >= 0x30 && unit <= 0x39
    }
}

struct CompletionContext: Equatable {
    /// 已输入的前缀（可能为空，如刚敲完 `.`）。
    var prefix: String
    /// 前缀在文本中的区间，选中补全时替换它。
    var range: NSRange
    /// 前缀前是 `.`（成员/修饰符补全）。
    var isMemberAccess: Bool
}

enum CompletionEngine {

    /// 光标处的补全上下文。无前缀且非成员访问、或在注释/字符串内，
    /// 返回 nil（不弹补全）。force 为真时空前缀也给上下文（⌃Space）。
    static func context(
        in text: String, cursorOffset: Int, force: Bool = false
    ) -> CompletionContext? {
        let ns = text as NSString
        let cursor = min(max(0, cursorOffset), ns.length)
        var start = cursor
        while start > 0,
              EditorWord.isIdentifierUnit(ns.character(at: start - 1)) {
            start -= 1
        }
        let prefixRange = NSRange(location: start, length: cursor - start)
        let prefix = ns.substring(with: prefixRange)
        if let first = prefix.utf16.first, first >= 0x30, first <= 0x39 {
            return nil // 数字字面量里不补全
        }
        let masked = SwiftSourceMask.mask(text)
        // 前缀或光标前一字符落在注释/字符串里 → 不补全。
        let probe = prefix.isEmpty ? cursor - 1 : start
        if probe >= 0,
           SwiftSourceMask.isMasked(
               offset: probe, original: text, masked: masked
           ) {
            return nil
        }
        var isMember = false
        if start > 0, ns.character(at: start - 1) == 0x2E { // .
            // `1.5` 的小数点不是成员访问；`...`/`..<` 也不是。
            let beforeDot = start - 2
            if beforeDot < 0
                || (ns.character(at: beforeDot) != 0x2E
                    && !(ns.character(at: beforeDot) >= 0x30
                         && ns.character(at: beforeDot) <= 0x39)) {
                isMember = true
            }
        }
        if prefix.isEmpty, !isMember, !force {
            return nil
        }
        return CompletionContext(
            prefix: prefix, range: prefixRange, isMemberAccess: isMember
        )
    }

    // MARK: 候选生成

    /// snippets 是片段库的全部片段（内置 + 用户，用户在前）：
    /// 触发词进候选、插入正文。默认只给内置，编辑器传
    /// MXSnippetStore.shared.allSnippets 让用户片段也进补全。
    static func completions(
        for context: CompletionContext,
        index: SymbolIndex,
        snippets: [MXCodeSnippet] = MXCodeSnippetCatalog.builtIns,
        limit: Int = 30
    ) -> [CompletionItem] {
        var pool: [CompletionItem] = []
        if context.isMemberAccess {
            // 成员访问：没有类型推断，给项目成员符号 + 常用 SwiftUI
            // 修饰符静态表（如实标注来源，不假装知道接收者类型）。
            pool.append(contentsOf: memberSymbolItems(index: index))
            pool.append(contentsOf: modifierItems)
        } else {
            pool.append(contentsOf: symbolItems(index: index))
            pool.append(contentsOf: builtinTypeItems)
            pool.append(contentsOf: keywordItems)
            pool.append(contentsOf: snippetItems(snippets))
        }
        let prefix = context.prefix
        let scored: [(score: Int, order: Int, item: CompletionItem)] =
            pool.enumerated().compactMap { pair in
                guard let score = matchScore(
                    label: pair.element.label, prefix: prefix
                ) else { return nil }
                return (score, pair.offset, pair.element)
            }
        return scored
            .sorted {
                if $0.score != $1.score { return $0.score < $1.score }
                if $0.item.kindRank != $1.item.kindRank {
                    return $0.item.kindRank < $1.item.kindRank
                }
                if $0.item.label.count != $1.item.label.count {
                    return $0.item.label.count < $1.item.label.count
                }
                return $0.order < $1.order
            }
            .prefix(limit)
            .map(\.item)
    }

    /// 0=大小写精确前缀，1=忽略大小写前缀，2=包含；不匹配 nil。
    /// 空前缀全部 1 分（成员访问刚敲完 `.` 时列全部）。
    static func matchScore(label: String, prefix: String) -> Int? {
        if prefix.isEmpty { return 1 }
        if label.hasPrefix(prefix) { return 0 }
        if label.lowercased().hasPrefix(prefix.lowercased()) { return 1 }
        if label.lowercased().contains(prefix.lowercased()) { return 2 }
        return nil
    }

    /// 把补全插入文本：替换前缀区间；插入文本含 <#占位#> 时返回
    /// 占位区间供选中（打字即覆盖），否则光标落在插入末尾。
    static func applying(
        _ item: CompletionItem, to text: String, replacing range: NSRange
    ) -> (text: String, selection: NSRange) {
        let ns = text as NSString
        let location = min(max(0, range.location), ns.length)
        let length = min(max(0, range.length), ns.length - location)
        let safe = NSRange(location: location, length: length)
        // 片段走片段插入逻辑：后续行按光标行缩进平移，
        // 与在片段库里点按插入的结果一致。
        if item.kind == .snippet {
            let insertion = MXSnippetInserter.insert(
                body: item.insertText, into: text, replacing: safe
            )
            return (insertion.text, insertion.selection)
        }
        let result = NSMutableString(string: text)
        result.replaceCharacters(in: safe, with: item.insertText)
        let insertNS = item.insertText as NSString
        let placeholder = insertNS.range(of: "<#")
        if placeholder.location != NSNotFound {
            let close = insertNS.range(
                of: "#>",
                range: NSRange(
                    location: placeholder.location,
                    length: insertNS.length - placeholder.location
                )
            )
            if close.location != NSNotFound {
                let selection = NSRange(
                    location: location + placeholder.location,
                    length: close.location + close.length
                        - placeholder.location
                )
                return (result as String, selection)
            }
        }
        return (
            result as String,
            NSRange(location: location + insertNS.length, length: 0)
        )
    }

    // MARK: 候选池

    private static func symbolItems(index: SymbolIndex) -> [CompletionItem] {
        var seen: Set<String> = []
        var items: [CompletionItem] = []
        // 类型声明排在 extension 前面，同名只留一个。
        let ordered = index.symbols.sorted {
            $0.kind.definitionRank < $1.kind.definitionRank
        }
        for symbol in ordered {
            let key = "\(symbol.name)|\(symbol.kind.rawValue)"
            guard seen.insert(key).inserted else { continue }
            items.append(CompletionItem(
                label: symbol.name,
                insertText: symbol.name,
                detail: symbol.containerName.map {
                    "\(symbol.kind.label) · \($0)"
                } ?? symbol.kind.label,
                kind: .symbol(symbol.kind)
            ))
        }
        return items
    }

    private static func memberSymbolItems(
        index: SymbolIndex
    ) -> [CompletionItem] {
        var seen: Set<String> = []
        var items: [CompletionItem] = []
        for symbol in index.symbols
        where symbol.containerName != nil || symbol.kind == .enumCase {
            guard seen.insert(symbol.name).inserted else { continue }
            items.append(CompletionItem(
                label: symbol.name,
                insertText: symbol.name,
                detail: symbol.containerName.map {
                    "\(symbol.kind.label) · \($0)"
                } ?? symbol.kind.label,
                kind: .symbol(symbol.kind)
            ))
        }
        return items
    }

    static let keywords: [String] = [
        "associatedtype", "actor", "async", "await", "break", "case",
        "catch", "class", "continue", "default", "defer", "deinit", "do",
        "else", "enum", "extension", "fallthrough", "false", "fileprivate",
        "final", "for", "func", "guard", "if", "import", "in", "init",
        "inout", "internal", "is", "as", "lazy", "let", "mutating", "nil",
        "nonisolated", "nonmutating", "open", "operator", "optional",
        "override", "precedencegroup", "private", "protocol", "public",
        "repeat", "required", "rethrows", "return", "self", "Self", "some",
        "any", "static", "struct", "subscript", "super", "switch", "throw",
        "throws", "true", "try", "typealias", "unowned", "var", "weak",
        "where", "while",
    ]

    private static var keywordItems: [CompletionItem] {
        keywords.map {
            CompletionItem(
                label: $0, insertText: $0, detail: "关键字", kind: .keyword
            )
        }
    }

    /// 常用 SwiftUI / 标准库类型静态表（不是 SDK 索引，详情里标注）。
    static let builtinTypes: [String] = [
        "VStack", "HStack", "ZStack", "LazyVStack", "LazyHStack", "Group",
        "Text", "Image", "Label", "Button", "Toggle", "TextField",
        "SecureField", "Picker", "Slider", "Stepper", "ProgressView",
        "Spacer", "Divider", "ScrollView", "List", "Form", "Section",
        "NavigationStack", "NavigationLink", "TabView", "ForEach",
        "GeometryReader", "Color", "Font", "RoundedRectangle", "Circle",
        "Capsule", "Rectangle", "Ellipse", "LinearGradient",
        "String", "Int", "Double", "Float", "Bool", "Array", "Dictionary",
        "Set", "Optional", "Result", "Date", "URL", "UUID", "Data",
        "View", "Scene", "App", "ObservableObject", "Published", "State",
        "Binding", "Environment", "EnvironmentObject", "StateObject",
        "ObservedObject", "AppStorage", "FocusState",
    ]

    private static var builtinTypeItems: [CompletionItem] {
        builtinTypes.map {
            CompletionItem(
                label: $0, insertText: $0,
                detail: "SwiftUI/标准库（静态表）", kind: .builtinType
            )
        }
    }

    /// 常用修饰符静态表（成员访问时给出；无类型推断）。
    static let modifiers: [String] = [
        "padding", "foregroundStyle", "foregroundColor", "background",
        "font", "fontWeight", "bold", "italic", "frame", "cornerRadius",
        "opacity", "lineLimit", "multilineTextAlignment", "navigationTitle",
        "buttonStyle", "listStyle", "tint", "disabled", "hidden", "border",
        "shadow", "offset", "scaleEffect", "rotationEffect", "clipShape",
        "resizable", "scaledToFit", "scaledToFill", "aspectRatio",
        "onTapGesture", "onAppear", "onDisappear", "onChange", "task",
        "sheet", "alert", "toolbar", "overlay", "mask", "id", "tag",
        "accessibilityLabel", "environmentObject", "animation",
        "transition", "fixedSize", "layoutPriority", "zIndex",
    ]

    private static var modifierItems: [CompletionItem] {
        modifiers.map {
            CompletionItem(
                label: $0, insertText: $0,
                detail: "修饰符（静态表）", kind: .modifier
            )
        }
    }

    /// 片段候选：触发词作标签、正文作插入文本。
    /// 无触发词的片段只在库里插入、不进补全；触发词重复
    /// （不区分大小写）只留靠前的一个——用户片段排在内置
    /// 前面，所以同触发词时用户版胜出。
    private static func snippetItems(
        _ snippets: [MXCodeSnippet]
    ) -> [CompletionItem] {
        var seen: Set<String> = []
        var items: [CompletionItem] = []
        for snippet in snippets where !snippet.trigger.isEmpty {
            guard seen.insert(snippet.trigger.lowercased()).inserted
            else { continue }
            items.append(CompletionItem(
                label: snippet.trigger,
                insertText: snippet.body,
                detail: "代码片段 · \(snippet.titleZH)",
                kind: .snippet,
                snippetID: snippet.id
            ))
        }
        return items
    }
}

struct CompletionItem: Equatable, Identifiable {
    enum Kind: Equatable {
        case keyword
        case snippet
        case builtinType
        case modifier
        case symbol(SymbolKind)
    }

    var label: String
    var insertText: String
    var detail: String
    var kind: Kind
    /// 片段候选对应的片段 id（插入后记最近使用）；其余候选为 nil。
    var snippetID: String? = nil

    var id: String { "\(label)|\(detail)|\(insertText)" }

    /// 同分时项目符号优先，其次静态表/关键字，片段最后。
    var kindRank: Int {
        switch kind {
        case .symbol: return 0
        case .builtinType, .modifier: return 1
        case .keyword: return 2
        case .snippet: return 3
        }
    }

    var systemImage: String {
        switch kind {
        case .keyword: return "k.square"
        case .snippet: return "curlybraces"
        case .builtinType: return "cube.transparent"
        case .modifier: return "wand.and.stars"
        case .symbol(let symbolKind): return symbolKind.systemImage
        }
    }
}
