import Foundation

// MARK: - 重构：重命名符号 / 提取方法 / 提取提示（纯逻辑，UI 在 EditorView）
//
// 诚实边界：与 SymbolIndex 同一口径——本地正则 + 括号栈扫描，
// 不是 SourceKit / 编译器语义分析，没有类型推断。所以：
// - 重命名先生成「计划」：逐条列出将改的出现位置（声明/引用/
//   成员访问）、跳过的位置及原因（参数标签、注释/字符串、同名
//   重载、作用域外），并报冲突；UI 预览里可逐条取消勾选，
//   确认后才写文件。同名成员在不同类型里无法靠文本区分，
//   计划会明说并请用户核对预览，不假装是语义重命名。
// - 局部变量/参数只在声明所在的块内改名，不误伤同名全局符号；
//   函数重载按调用处参数标签过滤，标签对不上的调用不改。
// - 提取方法先分析选区：自由变量变参数、选区内声明且后面
//   还用的变量变返回值、return/break 等跨界控制流直接拦下
//   并说明原因；类型推断不出时生成 <#Type#> 占位并提示补。
// 偏移全部是 UTF-16，与 UITextView 选区对齐。

enum RefactorIssueSeverity: Equatable {
    case blocker, warning, hint
}

struct RefactorIssue: Equatable, Identifiable {
    var severity: RefactorIssueSeverity
    var message: String
    var id: String { "\(severity)-\(message)" }
}

/// 一次重构对单个文件的改动。originalContent 供应用前核对
/// 「计划生成后文件没被改过」，对不上整批中止、不改任何文件。
struct RefactorFileChange: Equatable {
    var filePath: String
    var originalContent: String
    var newContent: String
    var editCount: Int
}

struct RefactorApplyOutcome: Equatable {
    var appliedFileCount = 0
    var appliedEditCount = 0
    var errorMessage: String?
}

// MARK: - 重命名符号

struct RenameOccurrence: Equatable, Identifiable {
    enum Kind: Equatable {
        case declaration, reference, memberAccess

        var label: String {
            switch self {
            case .declaration: return "声明"
            case .reference: return "引用"
            case .memberAccess: return "成员访问"
            }
        }
    }

    var filePath: String
    var range: NSRange
    /// 1 起。
    var line: Int
    var column: Int
    var kind: Kind
    var lineText: String
    var rangeInLineText: NSRange

    var id: String { "\(filePath):\(range.location)" }
    var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line):\(column)"
    }
}

/// 被跳过的同名出现（按原因计数，预览里明示，不静默漏改）。
struct RenameSkipped: Equatable {
    /// 参数标签，如 `foo(count: 1)` 里的 count。
    var argumentLabelCount = 0
    /// 成员访问（重命名类型时 `x.Foo` 不是类型引用）。
    var memberAccessCount = 0
    /// 注释/字符串里的同名文本（含字符串插值整体遮罩）。
    var commentOrStringCount = 0
    /// 局部符号作用域外的同名出现。
    var outOfScopeCount = 0
    /// 同名重载的声明/调用（参数标签对不上目标函数）。
    var otherOverloadCount = 0

    var total: Int {
        argumentLabelCount + memberAccessCount + commentOrStringCount
            + outOfScopeCount + otherOverloadCount
    }
}

struct SymbolRenamePlan: Equatable {
    var oldName: String
    var newName: String
    var target: ProjectSymbol
    var occurrences: [RenameOccurrence] = []
    var skipped = RenameSkipped()
    var issues: [RefactorIssue] = []
    /// 计划生成时的文件快照（按勾选子集重算改动用）。
    var sourceFiles: [ProjectFileSnapshot] = []

    var canApply: Bool {
        !occurrences.isEmpty
            && !issues.contains { $0.severity == .blocker }
    }

    /// 全部勾选时的文件改动。
    var changes: [RefactorFileChange] {
        changes(selectedOccurrenceIDs: Set(occurrences.map(\.id)))
    }

    /// 只应用勾选的出现位置（预览里逐条取消勾选后用）。
    func changes(
        selectedOccurrenceIDs: Set<String>
    ) -> [RefactorFileChange] {
        let selected = occurrences.filter {
            selectedOccurrenceIDs.contains($0.id)
        }
        var result: [RefactorFileChange] = []
        for file in sourceFiles {
            let edits = selected
                .filter { $0.filePath == file.path }
                .sorted { $0.range.location > $1.range.location }
            guard !edits.isEmpty else { continue }
            let text = NSMutableString(string: file.content)
            for edit in edits {
                text.replaceCharacters(in: edit.range, with: newName)
            }
            result.append(RefactorFileChange(
                filePath: file.path,
                originalContent: file.content,
                newContent: text as String,
                editCount: edits.count
            ))
        }
        return result
    }
}

// MARK: - 提取方法

struct ExtractParameter: Equatable {
    var name: String
    /// 推断出的类型；nil 表示要用 <#Type#> 占位、需用户补。
    var typeName: String?
}

struct ExtractMethodPlan: Equatable {
    var filePath: String
    var methodName: String
    /// 选区扩展到整行后的行范围（1 起，含两端）。
    var startLine: Int
    var endLine: Int
    var parameters: [ExtractParameter] = []
    /// 选区内声明、选区后还用的变量（变返回值）；无则 nil。
    var returnName: String?
    var returnTypeName: String?
    /// 返回变量原声明是 var 且后面被改写，调用处要用 var 接。
    var returnIsVariable = false
    /// 选区内被改写、但选区后不再用的入参（方法内影子拷贝）。
    var shadowedParameters: [String] = []
    var isAsync = false
    var isThrowing = false
    /// 替换选区的调用行（已带缩进与 let/var/try/await）。
    var callText = ""
    /// 生成的方法全文（已带缩进）。
    var methodText = ""
    var newContent = ""
    /// newContent 里调用处方法名的区间（应用后选中它）。
    var callNameRange = NSRange(location: 0, length: 0)
    var nameSuggestions: [String] = []
    var issues: [RefactorIssue] = []

    var canApply: Bool {
        !newContent.isEmpty
            && !issues.contains { $0.severity == .blocker }
    }

    var changes: [RefactorFileChange] {
        guard canApply else { return [] }
        return [RefactorFileChange(
            filePath: filePath,
            originalContent: originalContent,
            newContent: newContent,
            editCount: 1
        )]
    }

    /// 计划生成时的原文（应用前核对用）。
    var originalContent = ""
}

/// 一条「可考虑提取方法」的提示：过长函数 + 建议选区。
struct ExtractMethodHint: Equatable, Identifiable {
    var functionName: String
    /// 函数声明行（1 起）。
    var functionLine: Int
    var bodyLineCount: Int
    /// 建议提取的行范围；0 表示没找到合适的整块，需手动选。
    var suggestedStartLine = 0
    var suggestedEndLine = 0
    var message: String

    var id: String { "\(functionLine)-\(functionName)" }
    var hasSuggestion: Bool { suggestedStartLine > 0 }
}

enum Refactoring {

    // MARK: 标识符校验

    static let swiftKeywords: Set<String> = Set(
        CompletionEngine.keywords + [
            "Self", "self", "super", "Type", "Protocol", "deinit",
            "subscript", "operator", "precedencegroup", "indirect",
            "mutating", "nonmutating", "convenience", "dynamic",
            "final", "lazy", "optional", "override", "required",
            "static", "unowned", "weak", "willSet", "didSet",
            "get", "set", "inout", "isolated", "nonisolated",
        ]
    )

    /// 合法 Swift 标识符（与 SymbolIndex 同口径：ASCII 字母/下划线
    /// 开头）；不合法返回原因，合法返回 nil。
    static func identifierError(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "名字不能为空。" }
        if trimmed != name { return "名字不能带空格。" }
        guard let regex = try? NSRegularExpression(
            pattern: "^[A-Za-z_][A-Za-z0-9_]*$"
        ), regex.firstMatch(
            in: name, range: NSRange(location: 0, length: (name as NSString).length)
        ) != nil else {
            return "「\(name)」不是合法标识符（字母或下划线开头，只含字母/数字/下划线）。"
        }
        if swiftKeywords.contains(name) {
            return "「\(name)」是 Swift 关键字，不能用作名字（反引号转义暂不支持）。"
        }
        return nil
    }
}

// MARK: - 源码工具（行/括号/标识符扫描）

extension Refactoring {

    static func lineStarts(of text: String) -> [Int] {
        var starts = [0]
        for (index, unit) in text.utf16.enumerated() where unit == 0x0A {
            starts.append(index + 1)
        }
        return starts
    }

    static func lineNumber(forOffset offset: Int, starts: [Int]) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low + 1
    }

    /// 某行在原文中的区间（不含换行符）。
    static func lineRange(
        _ line: Int, starts: [Int], length: Int
    ) -> NSRange {
        let start = starts[min(max(1, line), starts.count) - 1]
        let end = line < starts.count ? starts[line] - 1 : length
        return NSRange(location: start, length: max(0, end - start))
    }

    /// 一处出现位置的行文本（去行首缩进）与其中区间、列号。
    static func lineContext(
        offset: Int, length: Int, in content: String, starts: [Int]
    ) -> (line: Int, column: Int, lineText: String, rangeInLine: NSRange) {
        let ns = content as NSString
        let line = lineNumber(forOffset: offset, starts: starts)
        let range = lineRange(line, starts: starts, length: ns.length)
        let rawLine = ns.substring(with: range)
        let indentCount = rawLine.prefix { $0 == " " || $0 == "\t" }.count
        let lineText = String(rawLine.dropFirst(indentCount))
        let column = ns.substring(
            with: NSRange(
                location: range.location,
                length: max(0, offset - range.location)
            )
        ).count + 1
        let inLine = NSRange(
            location: max(0, offset - range.location - indentCount),
            length: length
        )
        return (line, column, lineText, inLine)
    }

    struct IdentifierHit: Equatable {
        var name: String
        var range: NSRange
    }

    /// 遮罩源码里的全部标识符（注释/字符串不算）。
    static func identifiers(inMasked masked: String) -> [IdentifierHit] {
        guard let regex = try? NSRegularExpression(
            pattern: "[A-Za-z_][A-Za-z0-9_]*"
        ) else { return [] }
        let ns = masked as NSString
        var hits: [IdentifierHit] = []
        regex.enumerateMatches(
            in: masked, range: NSRange(location: 0, length: ns.length)
        ) { match, _, _ in
            guard let match else { return }
            hits.append(IdentifierHit(
                name: ns.substring(with: match.range), range: match.range
            ))
        }
        return hits
    }

    /// 区间前一个非空格/Tab 字符（同行内找，跨行返回 nil）。
    static func unitBefore(
        _ offset: Int, in units: [UInt16]
    ) -> UInt16? {
        var index = offset - 1
        while index >= 0, units[index] == 0x20 || units[index] == 0x09 {
            index -= 1
        }
        guard index >= 0, units[index] != 0x0A else { return nil }
        return units[index]
    }

    /// 区间后第一个非空格/Tab 字符（同行内找）。
    static func unitAfter(
        _ offset: Int, in units: [UInt16]
    ) -> UInt16? {
        var index = offset
        while index < units.count,
              units[index] == 0x20 || units[index] == 0x09 {
            index += 1
        }
        guard index < units.count, units[index] != 0x0A else { return nil }
        return units[index]
    }

    /// 是否成员访问（`.name`；`...name` 是区间运算符，不算）。
    static func isMemberAccess(
        range: NSRange, units: [UInt16]
    ) -> Bool {
        guard unitBefore(range.location, in: units) == 0x2E else {
            return false
        }
        // 前一个点之前还是点（... / ..<）则不是成员访问。
        var index = range.location - 1
        while index >= 0, units[index] == 0x20 || units[index] == 0x09 {
            index -= 1
        }
        if index > 0, units[index - 1] == 0x2E { return false }
        return true
    }

    /// 是否参数标签（`foo(name: 1)` / `foo(a: 1, name: 2)`）。
    /// 字典字面量第二个键也会被判成标签而跳过——宁可漏改并
    /// 在预览里计数，也不误改。
    static func isArgumentLabel(
        range: NSRange, units: [UInt16]
    ) -> Bool {
        guard unitAfter(range.location + range.length, in: units) == 0x3A
        else { return false }
        let before = unitBefore(range.location, in: units)
        return before == 0x28 || before == 0x2C // ( 或 ,
    }

    struct BraceBlock: Equatable {
        var openOffset: Int
        var closeOffset: Int
        /// 外层花括号层数（顶层块为 0）。
        var depth: Int
    }

    /// 全部配对的 { } 块（遮罩源码，注释/字符串里的不算）。
    static func braceBlocks(inMasked masked: String) -> [BraceBlock] {
        var stack: [(offset: Int, depth: Int)] = []
        var blocks: [BraceBlock] = []
        for (offset, unit) in masked.utf16.enumerated() {
            if unit == 0x7B {
                stack.append((offset, stack.count))
            } else if unit == 0x7D, let top = stack.popLast() {
                blocks.append(BraceBlock(
                    openOffset: top.offset, closeOffset: offset,
                    depth: top.depth
                ))
            }
        }
        return blocks
    }

    /// 声明名之后第一个顶层 { 的块（函数/类型/计算属性的体）。
    /// 括号内的 {（默认参数闭包等）不算。
    static func bodyBlock(
        afterNameRange nameRange: NSRange,
        masked: String, blocks: [BraceBlock]
    ) -> BraceBlock? {
        let units = Array(masked.utf16)
        var parenDepth = 0
        var bracketDepth = 0
        var index = nameRange.location + nameRange.length
        while index < units.count {
            switch units[index] {
            case 0x28: parenDepth += 1
            case 0x29: parenDepth -= 1
            case 0x5B: bracketDepth += 1
            case 0x5D: bracketDepth -= 1
            case 0x7B where parenDepth == 0 && bracketDepth == 0:
                return blocks.first { $0.openOffset == index }
            case 0x7D where parenDepth == 0:
                return nil // 先遇到外层收尾，这声明没有体（协议要求等）
            case 0x3B where parenDepth == 0:
                return nil
            default:
                break
            }
            index += 1
        }
        return nil
    }

    /// 包住某偏移的最内层块。
    static func innermostBlock(
        containing offset: Int, blocks: [BraceBlock]
    ) -> BraceBlock? {
        blocks
            .filter { $0.openOffset < offset && offset < $0.closeOffset }
            .max { $0.depth < $1.depth }
    }

    static func leadingWhitespace(ofLine line: String) -> String {
        String(line.prefix { $0 == " " || $0 == "\t" })
    }
}

// MARK: - 参数表解析（重载标签过滤 / 提取方法参数类型）

extension Refactoring {

    struct ParameterInfo: Equatable {
        var label: String
        var name: String
        var typeName: String?
        /// 参数名在文件中的区间（重命名参数时定位声明）。
        var nameRange: NSRange
    }

    /// 声明名后参数表的区间（跳过泛型 <...>）；无参数表返回 nil。
    static func parameterListRange(
        afterNameRange nameRange: NSRange, masked: String
    ) -> NSRange? {
        let units = Array(masked.utf16)
        var index = nameRange.location + nameRange.length
        while index < units.count,
              units[index] == 0x20 || units[index] == 0x09
                || units[index] == 0x0A {
            index += 1
        }
        if index < units.count, units[index] == 0x3C { // < 泛型
            var depth = 0
            while index < units.count {
                if units[index] == 0x3C { depth += 1 }
                if units[index] == 0x3E {
                    depth -= 1
                    if depth == 0 { index += 1; break }
                }
                index += 1
            }
            while index < units.count,
                  units[index] == 0x20 || units[index] == 0x09
                    || units[index] == 0x0A {
                index += 1
            }
        }
        guard index < units.count, units[index] == 0x28 else { return nil }
        var depth = 0
        var cursor = index
        while cursor < units.count {
            if units[cursor] == 0x28 { depth += 1 }
            if units[cursor] == 0x29 {
                depth -= 1
                if depth == 0 {
                    return NSRange(
                        location: index, length: cursor - index + 1
                    )
                }
            }
            cursor += 1
        }
        return nil
    }

    /// 按顶层逗号切分（括号/方括号/花括号/尖括号内的逗号不切）。
    /// 返回每段在原文中的区间。
    static func topLevelSegments(
        in range: NSRange, masked: String
    ) -> [NSRange] {
        let units = Array(masked.utf16)
        var segments: [NSRange] = []
        var depth = 0
        var angleDepth = 0
        var start = range.location
        var index = range.location
        let end = min(range.location + range.length, units.count)
        while index < end {
            switch units[index] {
            case 0x28, 0x5B, 0x7B: depth += 1
            case 0x29, 0x5D, 0x7D: depth -= 1
            case 0x3C: angleDepth += 1
            case 0x3E: angleDepth = max(0, angleDepth - 1)
            case 0x2C where depth == 0 && angleDepth == 0:
                segments.append(NSRange(
                    location: start, length: index - start
                ))
                start = index + 1
            default:
                break
            }
            index += 1
        }
        segments.append(NSRange(location: start, length: end - start))
        return segments.filter {
            !(masked as NSString).substring(with: $0)
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// 解析声明参数表：标签/内部名/类型。解析不了返回 nil。
    static func parameters(
        afterNameRange nameRange: NSRange, masked: String
    ) -> [ParameterInfo]? {
        guard let list = parameterListRange(
            afterNameRange: nameRange, masked: masked
        ) else { return nil }
        let inner = NSRange(
            location: list.location + 1, length: max(0, list.length - 2)
        )
        let ns = masked as NSString
        if ns.substring(with: inner)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }
        var result: [ParameterInfo] = []
        for segment in topLevelSegments(in: inner, masked: masked) {
            guard let info = parseParameterSegment(
                segment, masked: masked
            ) else { return nil }
            result.append(info)
        }
        return result
    }

    private static func parseParameterSegment(
        _ segment: NSRange, masked: String
    ) -> ParameterInfo? {
        let ns = masked as NSString
        let text = ns.substring(with: segment)
        // 顶层冒号分开「标签 名」与类型（字典类型里的冒号在 <> 内）。
        let units = Array(text.utf16)
        var angleDepth = 0
        var parenDepth = 0
        var colonIndex: Int?
        for (index, unit) in units.enumerated() {
            switch unit {
            case 0x3C: angleDepth += 1
            case 0x3E: angleDepth = max(0, angleDepth - 1)
            case 0x28, 0x5B: parenDepth += 1
            case 0x29, 0x5D: parenDepth -= 1
            case 0x3A where angleDepth == 0 && parenDepth == 0:
                colonIndex = index
            default:
                break
            }
            if colonIndex != nil { break }
        }
        guard let colonIndex else { return nil }
        let head = String(text.prefix(colonIndex))
        // 头部词元：去掉 @属性，剩下 [标签, 名] 或 [名]。
        let tokens = head
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .map(String.init)
            .filter { !$0.hasPrefix("@") }
        guard let last = tokens.last else { return nil }
        let label = tokens.count >= 2 ? tokens[0] : last
        // 类型：冒号后到顶层 =（默认值）为止，去掉 inout/@escaping。
        var typeText = String(text.dropFirst(colonIndex + 1))
        if let equal = typeText.range(of: "="),
           !typeText[..<equal.lowerBound].contains("(") {
            typeText = String(typeText[..<equal.lowerBound])
        }
        typeText = typeText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["inout ", "@escaping ", "@autoclosure "] {
            if typeText.hasPrefix(prefix) {
                typeText = String(typeText.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        // 参数名区间：在段内找最后一个同名标识符（头部末尾）。
        let headRange = NSRange(
            location: segment.location, length: colonIndex
        )
        let nameHit = identifiers(inMasked: masked).last {
            $0.name == last
                && $0.range.location >= headRange.location
                && $0.range.location < headRange.location + headRange.length
        }
        return ParameterInfo(
            label: label,
            name: last,
            typeName: typeText.isEmpty ? nil : typeText,
            nameRange: nameHit?.range
                ?? NSRange(location: segment.location, length: last.count)
        )
    }

    /// 调用处参数标签序列；名字后不是 ( 返回 nil（函数值引用等）。
    static func callLabels(
        afterNameRange nameRange: NSRange, masked: String
    ) -> [String]? {
        guard let list = parameterListRange(
            afterNameRange: nameRange, masked: masked
        ) else { return nil }
        let inner = NSRange(
            location: list.location + 1, length: max(0, list.length - 2)
        )
        let ns = masked as NSString
        if ns.substring(with: inner)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }
        return topLevelSegments(in: inner, masked: masked).map { segment in
            let text = ns.substring(with: segment)
            guard let regex = try? NSRegularExpression(
                pattern: "^\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*:"
            ), let match = regex.firstMatch(
                in: text,
                range: NSRange(location: 0, length: (text as NSString).length)
            ) else { return "_" }
            return (text as NSString).substring(with: match.range(at: 1))
        }
    }

    /// 调用标签是否可能对应声明标签：完全一致，或调用省略了
    /// 尾部参数（默认值/尾随闭包）时为声明标签的前缀。
    static func labelsMatch(call: [String], declaration: [String]) -> Bool {
        guard call.count <= declaration.count else { return false }
        return Array(declaration.prefix(call.count)) == call
    }
}

// MARK: - 重命名计划

extension Refactoring {

    /// 光标处可重命名的目标：项目索引里的声明（extension 与
    /// 类型声明同名时只留类型声明，改名会一并改 extension）。
    static func renameTargets(
        word: String, index: SymbolIndex,
        preferringFile currentPath: String? = nil
    ) -> [ProjectSymbol] {
        let definitions = index.definitions(
            of: word, preferringFile: currentPath
        )
        let hasTypeDeclaration = definitions.contains {
            $0.kind.isTypeLike && $0.kind != .extension
        }
        return definitions.filter {
            !($0.kind == .extension && hasTypeDeclaration)
        }
    }

    /// 参数 / for / if let / guard let / 闭包参数等索引不收的
    /// 局部绑定：在包住光标的函数体内找最近的声明。
    /// 返回合成符号与它的作用域区间（函数体/闭包体）。
    static func localBinding(
        named name: String, filePath: String,
        content: String, cursorOffset: Int
    ) -> (symbol: ProjectSymbol, scope: NSRange)? {
        let masked = SwiftSourceMask.mask(content)
        let blocks = braceBlocks(inMasked: masked)
        let index = SymbolIndex.build(files: [
            ProjectFileSnapshot(path: filePath, content: content)
        ])
        let starts = lineStarts(of: content)

        func makeSymbol(
            nameRange: NSRange, container: String?
        ) -> ProjectSymbol {
            let line = lineNumber(
                forOffset: nameRange.location, starts: starts
            )
            return ProjectSymbol(
                name: name, kind: .variable, filePath: filePath,
                line: line, nameRange: nameRange,
                containerName: container,
                detail: "局部绑定",
                depth: 99, containerPath: []
            )
        }

        // 包住光标的最内层函数/init 体。
        let functions = index.symbols.filter {
            $0.kind == .function || $0.kind == .initializer
        }
        var enclosing: (symbol: ProjectSymbol, block: BraceBlock)?
        for function in functions {
            guard let block = bodyBlock(
                afterNameRange: function.nameRange,
                masked: masked, blocks: blocks
            ) else { continue }
            // 光标在函数体内，或正停在参数声明本身上，都算。
            let inBody = block.openOffset < cursorOffset
                && cursorOffset < block.closeOffset
            let inParameters = parameterListRange(
                afterNameRange: function.nameRange, masked: masked
            ).map {
                $0.location <= cursorOffset
                    && cursorOffset < $0.location + $0.length
            } ?? false
            guard inBody || inParameters else { continue }
            if enclosing == nil
                || block.depth > (enclosing?.block.depth ?? -1) {
                enclosing = (function, block)
            }
        }

        if let enclosing {
            let scope = NSRange(
                location: enclosing.block.openOffset,
                length: enclosing.block.closeOffset
                    - enclosing.block.openOffset + 1
            )
            // 函数参数。声明在参数表里、引用在函数体里，
            // 作用域必须同时覆盖参数声明与函数体，否则声明会被
            // 误判为作用域外而漏改。
            if let params = parameters(
                afterNameRange: enclosing.symbol.nameRange, masked: masked
            ), let param = params.first(where: { $0.name == name }) {
                let fullScope = NSRange(
                    location: min(scope.location, param.nameRange.location),
                    length: scope.location + scope.length
                        - min(scope.location, param.nameRange.location)
                )
                return (
                    makeSymbol(
                        nameRange: param.nameRange,
                        container: enclosing.symbol.name
                    ),
                    fullScope
                )
            }
            // for / if let / guard let / while let / catch let 绑定：
            // 取光标之前最近的一处声明。
            let patterns = [
                "\\bfor\\s+(?:case\\s+)?(\(name))\\b",
                "\\b(?:if|guard|while)\\s+let\\s+(\(name))\\b",
                "\\bcatch\\s+let\\s+(\(name))\\b",
            ]
            var best: NSRange?
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern)
                else { continue }
                regex.enumerateMatches(
                    in: masked, range: scope
                ) { match, _, _ in
                    guard let match else { return }
                    let range = match.range(at: 1)
                    if range.location <= cursorOffset,
                       best == nil || range.location > (best?.location ?? 0) {
                        best = range
                    }
                }
            }
            if let best {
                // 绑定作用域是它后面的块（for/if 体），不是整个函数；
                // 找不到块（如 guard let 后续整段）才用函数体。
                let bindingScope = blocks
                    .filter {
                        $0.openOffset > best.location
                            && $0.openOffset < cursorOffset
                            && cursorOffset < $0.closeOffset
                    }
                    .max { $0.depth < $1.depth }
                    .map {
                        NSRange(
                            location: $0.openOffset,
                            length: $0.closeOffset - $0.openOffset + 1
                        )
                    } ?? scope
                // 声明本身在块外，作用域要包含声明处才能改到它。
                let fullScope = NSRange(
                    location: min(bindingScope.location, best.location),
                    length: bindingScope.location + bindingScope.length
                        - min(bindingScope.location, best.location)
                )
                return (
                    makeSymbol(
                        nameRange: best, container: enclosing.symbol.name
                    ),
                    fullScope
                )
            }
        }

        // 闭包参数：{ name in ... } / { (name: Int) in ... }。
        let closurePatterns = [
            "\\{\\s*(\(name))\\s+in\\b",
            "\\{\\s*\\([^)]*?\\b(\(name))\\s*(?::[^)]*)?\\)\\s+in\\b",
        ]
        var closureHit: (nameRange: NSRange, openOffset: Int)?
        for pattern in closurePatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern)
            else { continue }
            regex.enumerateMatches(
                in: masked,
                range: NSRange(
                    location: 0, length: (masked as NSString).length
                )
            ) { match, _, _ in
                guard let match else { return }
                let nameRange = match.range(at: 1)
                guard nameRange.location <= cursorOffset,
                      let block = blocks.first(where: {
                          $0.openOffset == match.range.location
                      }),
                      cursorOffset < block.closeOffset else { return }
                if closureHit == nil
                    || nameRange.location > (closureHit?.nameRange.location ?? 0) {
                    closureHit = (nameRange, block.openOffset)
                }
            }
        }
        if let closureHit,
           let block = blocks.first(where: {
               $0.openOffset == closureHit.openOffset
           }) {
            return (
                makeSymbol(nameRange: closureHit.nameRange, container: nil),
                NSRange(
                    location: block.openOffset,
                    length: block.closeOffset - block.openOffset + 1
                )
            )
        }
        return nil
    }

    /// 生成重命名计划。scopeRange 非 nil 时只改该文件该区间内
    /// 的出现（参数/局部绑定用）；普通局部变量按声明所在块自动定界。
    static func renamePlan(
        files: [ProjectFileSnapshot],
        target: ProjectSymbol,
        newName rawNewName: String,
        scopeRange: NSRange? = nil
    ) -> SymbolRenamePlan {
        let newName = rawNewName.trimmingCharacters(in: .whitespaces)
        var plan = SymbolRenamePlan(
            oldName: target.name, newName: newName, target: target,
            sourceFiles: files.filter { SymbolIndex.isSwiftPath($0.path) }
        )
        if target.kind == .initializer {
            plan.issues.append(RefactorIssue(
                severity: .blocker,
                message: "init 不能重命名；要改的是它所在的类型名。"
            ))
            return plan
        }
        if let error = identifierError(newName) {
            plan.issues.append(RefactorIssue(
                severity: .blocker, message: error
            ))
            return plan
        }
        if newName == target.name {
            plan.issues.append(RefactorIssue(
                severity: .blocker, message: "新名字和旧名字相同。"
            ))
            return plan
        }

        let index = SymbolIndex.build(files: files)
        let definitions = index.symbols(named: target.name)
        let isLocal = target.depth > target.containerPath.count

        // 冲突检测：同容器同名声明直接拦下，其余同名给警告。
        let conflicts = index.symbols(named: newName)
        for conflict in conflicts {
            let sameContainer = conflict.containerPath == target.containerPath
                && conflict.filePath == target.filePath
            let bothTypes = conflict.kind.isTypeLike && target.kind.isTypeLike
            if (sameContainer && !isLocal) || bothTypes {
                plan.issues.append(RefactorIssue(
                    severity: .blocker,
                    message: "已存在同名声明「\(newName)」"
                        + "（\(conflict.kind.label) · \(conflict.locationText)），"
                        + "改过去会重名。"
                ))
            }
        }
        if plan.issues.contains(where: { $0.severity == .blocker }) {
            return plan
        }
        if !conflicts.isEmpty {
            plan.issues.append(RefactorIssue(
                severity: .warning,
                message: "项目里已有 \(conflicts.count) 处「\(newName)」的声明，"
                    + "改名后可能遮蔽或混淆，请确认。"
            ))
        }

        // 同名多声明的诚实提示（无类型推断，靠预览核对）。
        let sameKindDefinitions = definitions.filter {
            $0.kind == target.kind
        }
        if !isLocal, target.kind == .function,
           sameKindDefinitions.count > 1 {
            plan.issues.append(RefactorIssue(
                severity: .warning,
                message: "有 \(sameKindDefinitions.count) 个同名函数（重载或不同类型），"
                    + "已按调用处参数标签过滤；无括号的函数值引用无法区分，"
                    + "请逐条核对预览。"
            ))
        } else if !isLocal, !target.kind.isTypeLike,
                  sameKindDefinitions.count > 1 {
            plan.issues.append(RefactorIssue(
                severity: .warning,
                message: "有 \(sameKindDefinitions.count) 处同名\(target.kind.label)声明，"
                    + "本地索引没有类型推断，成员访问可能包含其他类型的同名成员，"
                    + "请逐条核对预览、可取消勾选。"
            ))
        }

        // 目标函数的声明标签（重载过滤用）。
        var targetLabels: [String]?
        if target.kind == .function,
           let targetFile = files.first(where: { $0.path == target.filePath }) {
            targetLabels = parameters(
                afterNameRange: target.nameRange,
                masked: SwiftSourceMask.mask(targetFile.content)
            )?.map(\.label)
        }

        for file in plan.sourceFiles {
            collectRenameOccurrences(
                file: file, target: target, isLocal: isLocal,
                definitions: definitions, targetLabels: targetLabels,
                scopeRange: scopeRange, plan: &plan
            )
        }
        plan.occurrences.sort {
            ($0.filePath, $0.range.location)
                < ($1.filePath, $1.range.location)
        }

        if plan.occurrences.isEmpty {
            plan.issues.append(RefactorIssue(
                severity: .blocker,
                message: "没找到可改名的出现位置（声明所在文件可能已被改动），"
                    + "请重新打开重命名。"
            ))
        }
        if plan.skipped.total > 0 {
            var parts: [String] = []
            if plan.skipped.argumentLabelCount > 0 {
                parts.append("参数标签 \(plan.skipped.argumentLabelCount) 处")
            }
            if plan.skipped.memberAccessCount > 0 {
                parts.append("成员访问 \(plan.skipped.memberAccessCount) 处")
            }
            if plan.skipped.commentOrStringCount > 0 {
                parts.append(
                    "注释/字符串 \(plan.skipped.commentOrStringCount) 处")
            }
            if plan.skipped.outOfScopeCount > 0 {
                parts.append("作用域外 \(plan.skipped.outOfScopeCount) 处")
            }
            if plan.skipped.otherOverloadCount > 0 {
                parts.append("同名重载 \(plan.skipped.otherOverloadCount) 处")
            }
            plan.issues.append(RefactorIssue(
                severity: .hint,
                message: "跳过不改：" + parts.joined(separator: "、")
                    + "。字符串里的类型名（如 Storyboard/NSClassFromString）"
                    + "也不会自动改。"
            ))
        }
        return plan
    }

    private static func collectRenameOccurrences(
        file: ProjectFileSnapshot,
        target: ProjectSymbol,
        isLocal: Bool,
        definitions: [ProjectSymbol],
        targetLabels: [String]?,
        scopeRange: NSRange?,
        plan: inout SymbolRenamePlan
    ) {
        let masked = SwiftSourceMask.mask(file.content)
        let units = Array(masked.utf16)
        let starts = lineStarts(of: file.content)
        let fileDefinitions = definitions.filter {
            $0.filePath == file.path
        }

        // 局部符号的作用域：显式 scopeRange，或声明所在的块。
        var scope: NSRange?
        if isLocal {
            guard file.path == target.filePath else {
                // 其他文件里的同名出现全部算作用域外（计数用）。
                plan.skipped.outOfScopeCount += identifiers(
                    inMasked: masked
                ).filter { $0.name == target.name }.count
                return
            }
            if let scopeRange {
                scope = scopeRange
            } else {
                let blocks = braceBlocks(inMasked: masked)
                if let block = innermostBlock(
                    containing: target.nameRange.location, blocks: blocks
                ) {
                    scope = NSRange(
                        location: block.openOffset,
                        length: block.closeOffset - block.openOffset + 1
                    )
                }
            }
        }

        // 注释/字符串里的同名文本：原文命中减去遮罩命中。
        let maskedHitLocations = Set(
            identifiers(inMasked: masked)
                .filter { $0.name == target.name }
                .map(\.range.location)
        )
        if let regex = try? NSRegularExpression(
            pattern: "\\b\(target.name)\\b"
        ) {
            let ns = file.content as NSString
            var maskedCount = 0
            regex.enumerateMatches(
                in: file.content,
                range: NSRange(location: 0, length: ns.length)
            ) { match, _, _ in
                guard let match else { return }
                if !maskedHitLocations.contains(match.range.location) {
                    maskedCount += 1
                }
            }
            plan.skipped.commentOrStringCount += maskedCount
        }

        for hit in identifiers(inMasked: masked)
        where hit.name == target.name {
            if let scope,
               hit.range.location < scope.location
                || hit.range.location >= scope.location + scope.length {
                plan.skipped.outOfScopeCount += 1
                continue
            }
            // 目标本身的声明（含参数/局部绑定等索引不收的声明）。
            if hit.range == target.nameRange,
               file.path == target.filePath {
                appendOccurrence(
                    hit, kind: .declaration, file: file,
                    starts: starts, plan: &plan
                )
                continue
            }
            let declaration = fileDefinitions.first {
                $0.nameRange == hit.range
            }
            let member = isMemberAccess(range: hit.range, units: units)
            let label = isArgumentLabel(range: hit.range, units: units)

            if let declaration {
                // 类型改名一并改 extension 声明；函数只改目标
                // 本身（同名重载声明跳过并计数）。
                let isTarget = declaration.nameRange == target.nameRange
                    && declaration.filePath == target.filePath
                let isExtensionOfTarget = target.kind.isTypeLike
                    && declaration.kind == .extension
                if isTarget || isExtensionOfTarget {
                    appendOccurrence(
                        hit, kind: .declaration, file: file,
                        starts: starts, plan: &plan
                    )
                } else if target.kind == .function {
                    plan.skipped.otherOverloadCount += 1
                } else if isLocal {
                    // 作用域内同名局部声明（遮蔽）：不改并计数。
                    plan.skipped.outOfScopeCount += 1
                } else {
                    // 同名成员/类型的其他声明：列入预览供核对，
                    // 警告已在计划层给出。
                    appendOccurrence(
                        hit, kind: .declaration, file: file,
                        starts: starts, plan: &plan
                    )
                }
                continue
            }
            if label {
                plan.skipped.argumentLabelCount += 1
                continue
            }
            if target.kind.isTypeLike, member {
                plan.skipped.memberAccessCount += 1
                continue
            }
            // 函数调用按参数标签过滤同名重载。
            if target.kind == .function, let targetLabels,
               let call = callLabels(
                   afterNameRange: hit.range, masked: masked
               ), !labelsMatch(call: call, declaration: targetLabels) {
                plan.skipped.otherOverloadCount += 1
                continue
            }
            appendOccurrence(
                hit, kind: member ? .memberAccess : .reference,
                file: file, starts: starts, plan: &plan
            )
        }
    }

    private static func appendOccurrence(
        _ hit: IdentifierHit, kind: RenameOccurrence.Kind,
        file: ProjectFileSnapshot, starts: [Int],
        plan: inout SymbolRenamePlan
    ) {
        let context = lineContext(
            offset: hit.range.location, length: hit.range.length,
            in: file.content, starts: starts
        )
        plan.occurrences.append(RenameOccurrence(
            filePath: file.path, range: hit.range,
            line: context.line, column: context.column, kind: kind,
            lineText: context.lineText,
            rangeInLineText: context.rangeInLine
        ))
    }
}

// MARK: - 提取方法分析

extension Refactoring {

    /// 分析选区并生成提取计划。methodName 为空时用第一个建议名。
    /// 选区会扩展到整行并去掉首尾空行；有 blocker 时 newContent
    /// 为空、canApply 为假，但参数/返回值/建议名仍尽量给出，
    /// UI 能把原因讲清楚而不是只报失败。
    static func extractMethodPlan(
        filePath: String, content: String,
        selection: NSRange, methodName rawMethodName: String
    ) -> ExtractMethodPlan {
        let ns = content as NSString
        let masked = SwiftSourceMask.mask(content)
        let starts = lineStarts(of: content)
        let lines = content.components(separatedBy: "\n")

        let selLocation = min(max(0, selection.location), ns.length)
        let selEnd = min(ns.length, selLocation + max(0, selection.length))
        var startLine = lineNumber(forOffset: selLocation, starts: starts)
        var endLine = lineNumber(
            forOffset: max(selLocation, selEnd - 1), starts: starts
        )
        // 去掉首尾空行。
        while startLine <= endLine,
              lines[startLine - 1]
                .trimmingCharacters(in: .whitespaces).isEmpty {
            startLine += 1
        }
        while endLine >= startLine,
              lines[endLine - 1]
                .trimmingCharacters(in: .whitespaces).isEmpty {
            endLine -= 1
        }

        var plan = ExtractMethodPlan(
            filePath: filePath, methodName: "",
            startLine: startLine, endLine: endLine,
            originalContent: content
        )
        guard startLine <= endLine else {
            plan.issues.append(RefactorIssue(
                severity: .blocker,
                message: "先选中要提取的代码行（触摸长按拖选，或点「提取提示」选建议块）。"
            ))
            plan.methodName = rawMethodName
            return plan
        }
        if !SymbolIndex.isSwiftPath(filePath) {
            plan.issues.append(RefactorIssue(
                severity: .blocker,
                message: "提取方法只支持 Swift 文件。"
            ))
        }

        let selectionStart = starts[startLine - 1]
        let selectionEnd = endLine < starts.count
            ? starts[endLine] - 1 : ns.length
        let selectedMasked = (masked as NSString).substring(
            with: NSRange(
                location: selectionStart,
                length: selectionEnd - selectionStart
            )
        )
        let selectedLines = Array(lines[(startLine - 1)...(endLine - 1)])
        let callIndent = leadingWhitespace(
            ofLine: selectedLines.first {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            } ?? ""
        )

        // 选区括号必须自洽：切开代码块提取出来必然编译不过。
        var braceDepth = 0
        var minDepth = 0
        for unit in selectedMasked.utf16 {
            if unit == 0x7B { braceDepth += 1 }
            if unit == 0x7D {
                braceDepth -= 1
                minDepth = min(minDepth, braceDepth)
            }
        }
        if braceDepth != 0 || minDepth < 0 {
            plan.issues.append(RefactorIssue(
                severity: .blocker,
                message: "选区切开了代码块（花括号不配平），"
                    + "请把整个块一起选中再提取。"
            ))
        }
        if endLine - startLine + 1 == 1 {
            plan.issues.append(RefactorIssue(
                severity: .hint,
                message: "只选了一行，提取成方法的收益不大；"
                    + "多选几行或用「提取提示」的建议块。"
            ))
        }
        if endLine - startLine + 1 > 30 {
            plan.issues.append(RefactorIssue(
                severity: .hint,
                message: "选区超过 30 行，提取后的方法仍然很长，"
                    + "可考虑分两次提取。"
            ))
        }

        // 上下文：包住选区的函数与类型。
        let index = SymbolIndex.build(files: [
            ProjectFileSnapshot(path: filePath, content: content)
        ])
        let blocks = braceBlocks(inMasked: masked)
        let enclosingFunction = index.symbols
            .filter { $0.kind == .function || $0.kind == .initializer }
            .compactMap { symbol -> (ProjectSymbol, BraceBlock)? in
                guard let block = bodyBlock(
                    afterNameRange: symbol.nameRange,
                    masked: masked, blocks: blocks
                ), block.openOffset < selectionStart,
                   selectionEnd <= block.closeOffset else { return nil }
                return (symbol, block)
            }
            .max { $0.1.depth < $1.1.depth }
        let enclosingType = index.symbols
            .filter { $0.kind.hasBody }
            .compactMap { symbol -> (ProjectSymbol, BraceBlock)? in
                guard let block = bodyBlock(
                    afterNameRange: symbol.nameRange,
                    masked: masked, blocks: blocks
                ), block.openOffset < selectionStart,
                   selectionEnd <= block.closeOffset else { return nil }
                return (symbol, block)
            }
            .max { $0.1.depth < $1.1.depth }

        // 选区本身是声明（函数/类型头行）不能提取。
        if index.symbols.contains(where: {
            $0.nameRange.location >= selectionStart
                && $0.nameRange.location < selectionEnd
                && ($0.kind.hasBody || $0.kind == .function)
                && $0.depth == $0.containerPath.count
        }) {
            plan.issues.append(RefactorIssue(
                severity: .blocker,
                message: "选区里包含类型/函数声明本身，"
                    + "提取方法应选函数体内的语句。"
            ))
        }

        if enclosingFunction == nil, enclosingType != nil {
            plan.issues.append(RefactorIssue(
                severity: .warning,
                message: "选区不在函数体内（如计算属性），新方法会插在"
                    + "该代码块之后；若选区是 View 等表达式，"
                    + "提取后需自己补返回值类型与 return。"
            ))
        } else if enclosingFunction == nil {
            plan.issues.append(RefactorIssue(
                severity: .hint,
                message: "选区在顶层，新方法会作为顶层函数插入。"
            ))
        }

        analyzeExtractDataFlow(
            plan: &plan, content: content, masked: masked,
            index: index, enclosingFunction: enclosingFunction,
            selectionStart: selectionStart, selectionEnd: selectionEnd,
            selectedMasked: selectedMasked
        )
        analyzeExtractControlFlow(
            plan: &plan, selectedMasked: selectedMasked
        )

        // 建议名与最终名字。
        plan.nameSuggestions = extractNameSuggestions(
            lines: lines,
            startLine: startLine, selectedMasked: selectedMasked,
            returnName: plan.returnName,
            enclosingFunctionName: enclosingFunction?.0.name,
            existingNames: Set(index.symbols.map(\.name))
        )
        let requested = rawMethodName
            .trimmingCharacters(in: .whitespaces)
        plan.methodName = requested.isEmpty
            ? (plan.nameSuggestions.first ?? "extractedMethod")
            : requested
        if let error = identifierError(plan.methodName) {
            plan.issues.append(RefactorIssue(
                severity: .blocker, message: error
            ))
        } else if index.symbols.contains(where: {
            $0.name == plan.methodName && $0.kind == .function
                && $0.containerPath == (enclosingType.map { [$0.0.name] } ?? [])
        }) {
            plan.issues.append(RefactorIssue(
                severity: .blocker,
                message: "已存在同名方法「\(plan.methodName)」，换个名字。"
            ))
        }

        guard !plan.issues.contains(where: { $0.severity == .blocker })
        else { return plan }

        // 生成调用行与方法文本。
        let arguments = plan.parameters
            .map { "\($0.name): \($0.name)" }
            .joined(separator: ", ")
        var call = ""
        if let returnName = plan.returnName {
            call += "\(plan.returnIsVariable ? "var" : "let") "
                + "\(returnName) = "
        }
        if plan.isThrowing { call += "try " }
        if plan.isAsync { call += "await " }
        call += "\(plan.methodName)(\(arguments))"
        plan.callText = callIndent + call

        let indentUnit = EditorAssist.indentUnit(in: content)
        let methodIndent: String
        let insertAfterLine: Int
        if let enclosingFunction {
            methodIndent = leadingWhitespace(
                ofLine: lines[enclosingFunction.0.line - 1]
            )
            insertAfterLine = lineNumber(
                forOffset: enclosingFunction.1.closeOffset, starts: starts
            )
        } else if let enclosingType {
            methodIndent = leadingWhitespace(
                ofLine: lines[enclosingType.0.line - 1]
            ) + indentUnit
            // 插在包住选区的最内层块（如 body 计算属性）之后。
            let inner = innermostBlock(
                containing: selectionStart, blocks: blocks
            )
            insertAfterLine = inner.map {
                lineNumber(forOffset: $0.closeOffset, starts: starts)
            } ?? endLine
        } else {
            methodIndent = ""
            let inner = innermostBlock(
                containing: selectionStart, blocks: blocks
            )
            insertAfterLine = inner.map {
                lineNumber(forOffset: $0.closeOffset, starts: starts)
            } ?? endLine
        }

        var modifiers = ""
        if let enclosingFunction {
            let declLine = lines[enclosingFunction.0.line - 1]
            if declLine.contains("private ") { modifiers += "private " }
            if declLine.contains("fileprivate ") {
                modifiers += "fileprivate "
            }
            if declLine.contains("static ")
                || declLine.contains("class func") {
                modifiers += "static "
            }
            // mutating 方法里提取的方法若改属性也需要 mutating。
            if declLine.contains("mutating ") {
                modifiers += "mutating "
            }
            if enclosingFunction.0.kind == .initializer {
                plan.issues.append(RefactorIssue(
                    severity: .hint,
                    message: "选区在 init 里：新方法在 init 中被调用，"
                        + "若它访问尚未初始化的属性需自己调整顺序。"
                ))
            }
        }
        let parameterText = plan.parameters.map { parameter in
            "\(parameter.name): \(parameter.typeName ?? "<#Type#>")"
        }.joined(separator: ", ")
        var signature = "\(methodIndent)\(modifiers)func "
            + "\(plan.methodName)(\(parameterText))"
        if plan.isAsync { signature += " async" }
        if plan.isThrowing { signature += " throws" }
        if plan.returnName != nil {
            signature += " -> \(plan.returnTypeName ?? "<#Type#>")"
        }
        signature += " {"

        // 方法体：去公共缩进后按方法缩进重排；被改写的入参
        // 先影子拷贝（参数是 let，直接赋值编译不过）。
        let commonIndent = commonLeadingWhitespace(of: selectedLines)
        var bodyLines: [String] = []
        for name in plan.shadowedParameters {
            bodyLines.append(
                methodIndent + indentUnit + "var \(name) = \(name)"
            )
        }
        for line in selectedLines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                bodyLines.append("")
            } else {
                let dedented = line.hasPrefix(commonIndent)
                    ? String(line.dropFirst(commonIndent.count)) : line
                bodyLines.append(methodIndent + indentUnit + dedented)
            }
        }
        if let returnName = plan.returnName {
            bodyLines.append(
                methodIndent + indentUnit + "return \(returnName)"
            )
        }
        plan.methodText = ([signature] + bodyLines + [methodIndent + "}"])
            .joined(separator: "\n")

        // 组装新内容：选区换成调用行，方法插到插入行之后。
        var newLines = lines
        newLines.replaceSubrange(
            (startLine - 1)...(endLine - 1), with: [plan.callText]
        )
        let removedCount = (endLine - startLine + 1) - 1
        let insertIndex = min(
            newLines.count, max(0, insertAfterLine - removedCount)
        )
        let methodLines = [""] + plan.methodText
            .components(separatedBy: "\n")
        newLines.insert(contentsOf: methodLines, at: insertIndex)
        plan.newContent = newLines.joined(separator: "\n")

        // 调用处方法名区间（应用后选中）。
        let newStarts = lineStarts(of: plan.newContent)
        let callLineStart = newStarts[startLine - 1]
        let callSearchStart = plan.callText.range(of: "=")
            .map { $0.upperBound } ?? plan.callText.startIndex
        if let nameRange = plan.callText.range(
            of: plan.methodName,
            range: callSearchStart..<plan.callText.endIndex
        ) {
            let prefix = String(plan.callText[..<nameRange.lowerBound])
            plan.callNameRange = NSRange(
                location: callLineStart + (prefix as NSString).length,
                length: (plan.methodName as NSString).length
            )
        }
        return plan
    }

    private static func commonLeadingWhitespace(
        of lines: [String]
    ) -> String {
        let indents = lines
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { leadingWhitespace(ofLine: $0) }
        guard var common = indents.first else { return "" }
        for indent in indents.dropFirst() {
            while !indent.hasPrefix(common), !common.isEmpty {
                common = String(common.dropLast())
            }
        }
        return common
    }
}

// MARK: - 提取方法数据流 / 控制流分析

extension Refactoring {

    /// 一处变量声明（名字、种类、推断类型）。
    struct VariableDeclaration: Equatable {
        var name: String
        var isVariable: Bool
        var typeName: String?
        var nameRange: NSRange
    }

    /// 区间内的 let/var 声明（元组解构等复杂形式不收，如实靠
    /// 后续「多输出」拦截兜底）。
    static func variableDeclarations(
        in range: NSRange, content: String, masked: String
    ) -> [VariableDeclaration] {
        guard let regex = try? NSRegularExpression(
            pattern: "\\b(let|var)\\s+([A-Za-z_][A-Za-z0-9_]*)"
        ) else { return [] }
        let nsMasked = masked as NSString
        var result: [VariableDeclaration] = []
        regex.enumerateMatches(in: masked, range: range) { match, _, _ in
            guard let match else { return }
            let nameRange = match.range(at: 2)
            result.append(VariableDeclaration(
                name: nsMasked.substring(with: nameRange),
                isVariable: nsMasked.substring(
                    with: match.range(at: 1)
                ) == "var",
                typeName: declaredType(
                    afterNameRange: nameRange,
                    content: content, masked: masked
                ),
                nameRange: nameRange
            ))
        }
        return result
    }

    /// 从声明处推断类型：显式标注优先，其次字面量/构造调用。
    /// 推断不出返回 nil（生成占位并提示，不编造类型）。
    static func declaredType(
        afterNameRange nameRange: NSRange,
        content: String, masked: String
    ) -> String? {
        let nsMasked = masked as NSString
        let starts = lineStarts(of: content)
        let line = lineNumber(forOffset: nameRange.location, starts: starts)
        let range = lineRange(
            line, starts: starts, length: nsMasked.length
        )
        let tailStart = nameRange.location + nameRange.length
        guard tailStart < range.location + range.length else { return nil }
        let maskedTail = nsMasked.substring(with: NSRange(
            location: tailStart,
            length: range.location + range.length - tailStart
        ))
        let originalTail = (content as NSString).substring(with: NSRange(
            location: tailStart,
            length: range.location + range.length - tailStart
        ))
        let trimmed = maskedTail
            .trimmingCharacters(in: .whitespaces)
        // 显式标注：: Type = ... / : Type { / : Type 行尾
        if trimmed.hasPrefix(":") {
            var typeText = String(trimmed.dropFirst())
            if let equal = typeText.range(of: "=") {
                typeText = String(typeText[..<equal.lowerBound])
            }
            if let brace = typeText.range(of: "{") {
                typeText = String(typeText[..<brace.lowerBound])
            }
            typeText = typeText.trimmingCharacters(in: .whitespaces)
            // 计算属性/闭包类型等带空格的复杂标注原样保留。
            return typeText.isEmpty ? nil : typeText
        }
        // 字面量赋值：= 123 / 1.5 / "s" / true / [1, 2] / Type(...)
        guard trimmed.hasPrefix("=") else { return nil }
        let value = originalTail
            .trimmingCharacters(in: .whitespaces)
            .dropFirst()
            .trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\"") { return "String" }
        if value == "true" || value == "false"
            || value.hasPrefix("true ") || value.hasPrefix("false ") {
            return "Bool"
        }
        if let regex = try? NSRegularExpression(
            pattern: "^-?\\d[\\d_]*$"
        ), regex.firstMatch(
            in: value,
            range: NSRange(location: 0, length: (value as NSString).length)
        ) != nil {
            return "Int"
        }
        if let regex = try? NSRegularExpression(
            pattern: "^-?\\d[\\d_]*\\.\\d+$"
        ), regex.firstMatch(
            in: value,
            range: NSRange(location: 0, length: (value as NSString).length)
        ) != nil {
            return "Double"
        }
        if value.hasPrefix("[") {
            // [1, 2] -> [Int]；元素推断不出就不猜。
            let inner = value.dropFirst()
                .trimmingCharacters(in: .whitespaces)
            if inner.hasPrefix("\"") { return "[String]" }
            if inner.first?.isNumber == true { return "[Int]" }
            return nil
        }
        // 构造调用：= SomeType(...) / = SomeType.shared（后者不猜）。
        if let regex = try? NSRegularExpression(
            pattern: "^([A-Z][A-Za-z0-9_]*)\\s*\\("
        ), let match = regex.firstMatch(
            in: value,
            range: NSRange(location: 0, length: (value as NSString).length)
        ) {
            return (value as NSString).substring(with: match.range(at: 1))
        }
        return nil
    }

    /// 名字在一段遮罩源码里是否被赋值改写（= / += / &name 等）。
    static func isMutated(_ name: String, inMasked segment: String) -> Bool {
        let patterns = [
            "\\b\(name)\\s*(?:\\+|-|\\*|/|%|&|\\||\\^)?=(?!=)",
            "&\\s*\(name)\\b",
            "\\b\(name)\\s*\\.(?:append|insert|remove|sort|reverse)\\s*\\(",
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               regex.firstMatch(
                   in: segment,
                   range: NSRange(
                       location: 0,
                       length: (segment as NSString).length
                   )
               ) != nil {
                return true
            }
        }
        return false
    }

    /// 从赋值表达式推断类型：单标识符、算术/比较表达式，
    /// 操作数类型都已知才推，推不出返回 nil 不猜。
    static func inferredExpressionType(
        declaration: VariableDeclaration,
        knownTypes: [String: String],
        content: String, masked: String
    ) -> String? {
        let starts = lineStarts(of: content)
        let line = lineNumber(
            forOffset: declaration.nameRange.location, starts: starts
        )
        let range = lineRange(
            line, starts: starts, length: (masked as NSString).length
        )
        let tailStart = declaration.nameRange.location
            + declaration.nameRange.length
        guard tailStart < range.location + range.length else { return nil }
        let tail = (masked as NSString).substring(with: NSRange(
            location: tailStart,
            length: range.location + range.length - tailStart
        )).trimmingCharacters(in: .whitespaces)
        guard tail.hasPrefix("="), !tail.hasPrefix("==") else { return nil }
        let expression = String(tail.dropFirst())
            .trimmingCharacters(in: .whitespaces)
        // 比较表达式结果是 Bool（操作数不用管）。
        for comparison in ["==", "!=", "<=", ">="] {
            if expression.contains(comparison) { return "Bool" }
        }
        // 操作数序列：标识符/数字，中间是算术运算符。
        let operandPattern = "[A-Za-z_][A-Za-z0-9_]*|-?\\d[\\d_]*(?:\\.\\d+)?"
        guard let regex = try? NSRegularExpression(
            pattern: "^\\(?\\s*(\(operandPattern))"
                + "(?:\\s*[-+*/%]\\s*\\(?\\s*(\(operandPattern))\\s*\\)?)*"
                + "\\s*\\)?$"
        ), regex.firstMatch(
            in: expression,
            range: NSRange(
                location: 0, length: (expression as NSString).length
            )
        ) != nil else { return nil }
        var operandTypes: [String] = []
        for hit in identifiers(inMasked: expression) {
            guard let typeName = knownTypes[hit.name] else { return nil }
            operandTypes.append(typeName)
        }
        if expression.contains("."),
           let numberRegex = try? NSRegularExpression(
               pattern: "\\d\\.\\d"
           ), numberRegex.firstMatch(
               in: expression,
               range: NSRange(
                   location: 0, length: (expression as NSString).length
               )
           ) != nil {
            operandTypes.append("Double")
        } else if expression.rangeOfCharacter(
            from: .decimalDigits
        ) != nil {
            operandTypes.append("Int")
        }
        if operandTypes.contains("String") { return "String" }
        if operandTypes.contains("Double") { return "Double" }
        if !operandTypes.isEmpty,
           operandTypes.allSatisfy({ $0 == "Int" }) {
            return "Int"
        }
        return operandTypes.count == 1 ? operandTypes[0] : nil
    }

    private static func analyzeExtractDataFlow(
        plan: inout ExtractMethodPlan,
        content: String, masked: String,
        index: SymbolIndex,
        enclosingFunction: (ProjectSymbol, BraceBlock)?,
        selectionStart: Int, selectionEnd: Int,
        selectedMasked: String
    ) {
        let selectionRange = NSRange(
            location: selectionStart, length: selectionEnd - selectionStart
        )
        let declaredInside = variableDeclarations(
            in: selectionRange, content: content, masked: masked
        )
        let declaredInsideNames = Set(declaredInside.map(\.name))

        // 选区前已声明的局部变量与参数（自由变量候选）。
        var declaredBefore: [String: String?] = [:]
        if let enclosingFunction {
            if let params = parameters(
                afterNameRange: enclosingFunction.0.nameRange,
                masked: masked
            ) {
                for param in params {
                    // 值本身是可选类型，必须用 updateValue，
                    // 直接赋 nil 会把键删掉、参数就丢了。
                    declaredBefore.updateValue(
                        param.typeName, forKey: param.name
                    )
                }
            }
            let beforeRange = NSRange(
                location: enclosingFunction.1.openOffset,
                length: max(
                    0, selectionStart - enclosingFunction.1.openOffset
                )
            )
            for declaration in variableDeclarations(
                in: beforeRange, content: content, masked: masked
            ) {
                declaredBefore.updateValue(
                    declaration.typeName, forKey: declaration.name
                )
            }
            // for 循环变量等绑定（类型推断不出，占位提示）。
            if let regex = try? NSRegularExpression(
                pattern: "\\bfor\\s+(?:case\\s+)?([A-Za-z_][A-Za-z0-9_]*)\\s+in\\b"
            ) {
                let nsMasked = masked as NSString
                regex.enumerateMatches(
                    in: masked, range: beforeRange
                ) { match, _, _ in
                    guard let match else { return }
                    let name = nsMasked.substring(
                        with: match.range(at: 1)
                    )
                    if declaredBefore.index(forKey: name) == nil {
                        declaredBefore.updateValue(nil, forKey: name)
                    }
                }
            }
        }

        // 选区后（同一函数体内）用到的名字。
        let scopeEnd = enclosingFunction?.1.closeOffset
            ?? (masked as NSString).length
        let afterRange = NSRange(
            location: selectionEnd,
            length: max(0, scopeEnd - selectionEnd)
        )
        let afterMasked = (masked as NSString).substring(with: afterRange)
        let units = Array(masked.utf16)
        func plainUsedNames(
            in range: NSRange, segment: String
        ) -> Set<String> {
            var names: Set<String> = []
            for hit in identifiers(inMasked: segment) {
                let absolute = NSRange(
                    location: range.location + hit.range.location,
                    length: hit.range.length
                )
                if isMemberAccess(range: absolute, units: units) { continue }
                if isArgumentLabel(range: absolute, units: units) { continue }
                names.insert(hit.name)
            }
            return names
        }
        let usedAfter = plainUsedNames(in: afterRange, segment: afterMasked)

        // 选区内声明的类型补推断：let taxed = subtotal + 10 这类
        // 算术表达式，操作数类型已知（参数/前置声明）时能推出。
        var knownTypes: [String: String] = [:]
        for (name, typeName) in declaredBefore {
            if let typeName { knownTypes[name] = typeName }
        }
        for declaration in declaredInside {
            if let typeName = declaration.typeName {
                knownTypes[declaration.name] = typeName
            }
        }
        var inferredTypes: [String: String] = [:]
        var changed = true
        while changed {
            changed = false
            for declaration in declaredInside
            where knownTypes[declaration.name] == nil {
                if let typeName = inferredExpressionType(
                    declaration: declaration, knownTypes: knownTypes,
                    content: content, masked: masked
                ) {
                    knownTypes[declaration.name] = typeName
                    inferredTypes[declaration.name] = typeName
                    changed = true
                }
            }
        }

        // 输出：选区内声明、选区后还用、且不是遮蔽外层同名变量。
        let outputs = declaredInside.filter {
            usedAfter.contains($0.name)
                && declaredBefore[$0.name] == nil
        }
        // 同名去重（选区内重复声明同名只算一个输出）。
        var seenOutputs: Set<String> = []
        let uniqueOutputs = outputs.filter {
            seenOutputs.insert($0.name).inserted
        }
        if uniqueOutputs.count > 1 {
            plan.issues.append(RefactorIssue(
                severity: .blocker,
                message: "选区里声明的 "
                    + uniqueOutputs.map(\.name).joined(separator: "、")
                    + " 在后面都还要用，提取成方法需要多个返回值。"
                    + "请缩小选区，或先把它们收进一个结构体/元组。"
            ))
        } else if let output = uniqueOutputs.first {
            plan.returnName = output.name
            plan.returnTypeName = output.typeName
                ?? inferredTypes[output.name]
            plan.returnIsVariable = output.isVariable
                && isMutated(output.name, inMasked: afterMasked)
            if plan.returnTypeName == nil {
                plan.issues.append(RefactorIssue(
                    severity: .warning,
                    message: "返回值「\(output.name)」的类型推断不出，"
                        + "已生成 <#Type#> 占位，提取后请补上真实类型。"
                ))
            }
        }

        // 输入：选区用到、选区前声明、选区内没重新声明的变量。
        // 类型成员（属性）不在 declaredBefore 里，由新方法
        // 直接访问，不变参数。
        var parameterNames: [String] = []
        for hit in identifiers(inMasked: selectedMasked) {
            let name = hit.name
            guard declaredBefore[name] != nil,
                  !declaredInsideNames.contains(name),
                  !parameterNames.contains(name) else { continue }
            let absolute = NSRange(
                location: selectionStart + hit.range.location,
                length: hit.range.length
            )
            if isMemberAccess(range: absolute, units: units) { continue }
            if isArgumentLabel(range: absolute, units: units) { continue }
            parameterNames.append(name)
        }
        for name in parameterNames {
            let typeName = declaredBefore[name] ?? nil
            plan.parameters.append(ExtractParameter(
                name: name, typeName: typeName
            ))
            if typeName == nil {
                plan.issues.append(RefactorIssue(
                    severity: .warning,
                    message: "参数「\(name)」的类型推断不出，"
                        + "已生成 <#Type#> 占位，提取后请补上真实类型。"
                ))
            }
            if isMutated(name, inMasked: selectedMasked) {
                if usedAfter.contains(name) {
                    plan.issues.append(RefactorIssue(
                        severity: .blocker,
                        message: "选区改写了「\(name)」且后面还要用改后的值，"
                            + "提取需要 inout 参数，暂不支持自动生成。"
                            + "请缩小选区，或把改写留在选区外。"
                    ))
                } else {
                    plan.shadowedParameters.append(name)
                    plan.issues.append(RefactorIssue(
                        severity: .hint,
                        message: "选区内改写了参数「\(name)」，"
                            + "方法内已加 var 影子拷贝，不影响外面。"
                    ))
                }
            }
        }
    }

    private static func analyzeExtractControlFlow(
        plan: inout ExtractMethodPlan, selectedMasked: String
    ) {
        // 逐个花括号帧判断 return/break 等归属：闭包/嵌套函数
        // 内的 return 是它自己的；循环/switch 内的 break 是
        // 它们自己的；其余跨界控制流提取后语义会变，拦下。
        enum FrameKind { case block, closure, loop }
        var frames: [FrameKind] = []
        let units = Array(selectedMasked.utf16)
        let ns = selectedMasked as NSString
        var scanIndex = 0
        var lastBoundary = 0
        var reportedReturn = false
        var reportedBreak = false
        var reportedDefer = false
        var hasThrowOrTry = false
        var hasCatch = false
        var hasAwait = false

        func frameKind(openBraceAt offset: Int) -> FrameKind {
            // 闭包参数在 { 之后：{ name in / { (name: Int) in。
            let lookahead = ns.substring(with: NSRange(
                location: offset + 1,
                length: min(200, max(0, ns.length - offset - 1))
            ))
            if let regex = try? NSRegularExpression(
                pattern: "^\\s*(?:\\([^)]*\\)|[A-Za-z_][A-Za-z0-9_,\\s]*)\\s+in\\b"
            ), regex.firstMatch(
                in: lookahead,
                range: NSRange(
                    location: 0, length: (lookahead as NSString).length
                )
            ) != nil {
                return .closure
            }
            // 头部取上一个边界到 { 之间的最后一行非空文本。
            let header = ns.substring(with: NSRange(
                location: lastBoundary,
                length: max(0, offset - lastBoundary)
            ))
            let lastLine = header
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .last { !$0.isEmpty } ?? ""
            // 头部最后一行的词元集合（整词匹配，不误伤 doWork 这类名字）。
            let words = Set(
                identifiers(inMasked: lastLine).map(\.name)
            )
            if words.contains("func") {
                return .closure // 嵌套函数，return 是它自己的
            }
            if !words.isDisjoint(with: ["for", "while", "switch", "repeat"]) {
                return .loop
            }
            if !words.isDisjoint(with: [
                "if", "else", "guard", "do", "catch", "defer",
                "struct", "class", "enum", "extension",
                "protocol", "actor", "init",
            ]) {
                return .block
            }
            // 赋值闭包：let f = { ... }（计算属性没有 =）。
            if lastLine.contains("="), !lastLine.contains("==") {
                return .closure
            }
            if !words.isDisjoint(with: ["var", "let"]) {
                return .block // 计算属性体
            }
            // 尾随闭包：头部是调用表达式。
            if lastLine.hasSuffix(")")
                || lastLine.last?.isLetter == true {
                return .closure
            }
            return .block
        }

        func advanceFrames(to offset: Int) {
            while scanIndex < min(offset, units.count) {
                let unit = units[scanIndex]
                if unit == 0x7B {
                    frames.append(frameKind(openBraceAt: scanIndex))
                    lastBoundary = scanIndex + 1
                } else if unit == 0x7D {
                    if !frames.isEmpty { frames.removeLast() }
                    lastBoundary = scanIndex + 1
                } else if unit == 0x3B {
                    lastBoundary = scanIndex + 1
                }
                scanIndex += 1
            }
        }

        for hit in identifiers(inMasked: selectedMasked) {
            advanceFrames(to: hit.range.location)
            switch hit.name {
            case "return" where !frames.contains(.closure):
                if !reportedReturn {
                    reportedReturn = true
                    plan.issues.append(RefactorIssue(
                        severity: .blocker,
                        message: "选区里有 return，提取后会变成从新方法返回，"
                            + "语义不同。请把 return 留在选区外，"
                            + "或改成先算出结果再由外面 return。"
                    ))
                }
            case "break" where !frames.contains(.loop)
                    && !frames.contains(.closure),
                 "continue" where !frames.contains(.loop)
                    && !frames.contains(.closure),
                 "fallthrough" where !frames.contains(.loop)
                    && !frames.contains(.closure):
                if !reportedBreak {
                    reportedBreak = true
                    plan.issues.append(RefactorIssue(
                        severity: .blocker,
                        message: "选区里有 \(hit.name) 跳出外层循环/switch，"
                            + "提取后跳不出去。请把整个循环一起选中，"
                            + "或把 \(hit.name) 留在选区外。"
                    ))
                }
            case "defer" where !frames.contains(.closure):
                if !reportedDefer {
                    reportedDefer = true
                    plan.issues.append(RefactorIssue(
                        severity: .blocker,
                        message: "选区里有 defer，提取后执行时机变成新方法结束时，"
                            + "语义不同。请把 defer 留在选区外。"
                    ))
                }
            case "throw", "try":
                if !frames.contains(.closure) { hasThrowOrTry = true }
            case "catch":
                hasCatch = true
            case "await":
                if !frames.contains(.closure) { hasAwait = true }
            default:
                break
            }
        }
        plan.isThrowing = hasThrowOrTry && !hasCatch
        plan.isAsync = hasAwait
        if plan.isThrowing {
            plan.issues.append(RefactorIssue(
                severity: .hint,
                message: "选区会抛错，新方法已标 throws、调用处已加 try。"
            ))
        }
        if plan.isAsync {
            plan.issues.append(RefactorIssue(
                severity: .hint,
                message: "选区里有 await，新方法已标 async、调用处已加 await。"
            ))
        }
    }

    /// 建议名：返回值 > 上方注释 > 选区首个调用 > 函数名+Step。
    static func extractNameSuggestions(
        lines: [String],
        startLine: Int, selectedMasked: String,
        returnName: String?, enclosingFunctionName: String?,
        existingNames: Set<String>
    ) -> [String] {
        var suggestions: [String] = []
        func add(_ name: String) {
            guard identifierError(name) == nil,
                  !suggestions.contains(name),
                  !existingNames.contains(name) else { return }
            suggestions.append(name)
        }
        if let returnName {
            let capitalized = returnName.prefix(1).uppercased()
                + returnName.dropFirst()
            add("make\(capitalized)")
            add("compute\(capitalized)")
        }
        // 选区上方紧邻的注释（// 计算总价并校验 -> 英文词才拼名）。
        if startLine >= 2 {
            let above = lines[startLine - 2]
                .trimmingCharacters(in: .whitespaces)
            if above.hasPrefix("//") {
                let words = above.dropFirst(2)
                    .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                    .map(String.init)
                    .filter { $0.allSatisfy { $0.isASCII } }
                if !words.isEmpty {
                    var name = words[0].lowercased()
                    for word in words.dropFirst() {
                        name += word.prefix(1).uppercased()
                            + word.dropFirst().lowercased()
                    }
                    add(name)
                }
            }
        }
        // 选区里第一个普通函数调用。
        let units = Array(selectedMasked.utf16)
        for hit in identifiers(inMasked: selectedMasked) {
            guard !swiftKeywords.contains(hit.name),
                  unitAfter(
                      hit.range.location + hit.range.length, in: units
                  ) == 0x28,
                  !isMemberAccess(range: hit.range, units: units)
            else { continue }
            add("perform\(hit.name.prefix(1).uppercased())"
                + hit.name.dropFirst())
            break
        }
        if let enclosingFunctionName {
            add("\(enclosingFunctionName)Step")
        }
        add("extractedMethod")
        return suggestions
    }
}

// MARK: - 提取方法提示（长函数扫描）

extension Refactoring {

    /// 扫描文件里过长的函数，给出可考虑提取的提示与建议选区。
    /// 建议选区取函数体顶层、空行分隔的整块（3–20 行，
    /// 上方有注释/MARK 的优先）；找不到整块时只提示函数过长、
    /// 需手动选，不硬凑一个会切开代码块的范围。
    static func extractHints(
        filePath: String, content: String,
        longFunctionThreshold: Int = 40
    ) -> [ExtractMethodHint] {
        guard SymbolIndex.isSwiftPath(filePath) else { return [] }
        let masked = SwiftSourceMask.mask(content)
        let blocks = braceBlocks(inMasked: masked)
        let starts = lineStarts(of: content)
        let lines = content.components(separatedBy: "\n")
        let index = SymbolIndex.build(files: [
            ProjectFileSnapshot(path: filePath, content: content)
        ])

        // 每行行首的花括号深度。
        var depthAtLineStart: [Int] = []
        var depth = 0
        var unitIndex = 0
        let units = Array(masked.utf16)
        for lineStart in starts {
            while unitIndex < lineStart, unitIndex < units.count {
                if units[unitIndex] == 0x7B { depth += 1 }
                if units[unitIndex] == 0x7D { depth -= 1 }
                unitIndex += 1
            }
            depthAtLineStart.append(depth)
        }

        var hints: [ExtractMethodHint] = []
        for symbol in index.symbols where symbol.kind == .function {
            guard let block = bodyBlock(
                afterNameRange: symbol.nameRange,
                masked: masked, blocks: blocks
            ) else { continue }
            let openLine = lineNumber(
                forOffset: block.openOffset, starts: starts
            )
            let closeLine = lineNumber(
                forOffset: block.closeOffset, starts: starts
            )
            let bodyLines = closeLine - openLine - 1
            guard bodyLines >= longFunctionThreshold else { continue }

            // 函数体顶层深度 = 开括号所在行行首深度 + 1。
            let bodyDepth = depthAtLineStart[openLine - 1] + 1
            var best: (start: Int, end: Int, score: Int)?
            var segmentStart: Int?
            func closeSegment(endLine: Int) {
                guard let start = segmentStart else { return }
                segmentStart = nil
                let count = endLine - start + 1
                guard (3...20).contains(count) else { return }
                var score = count
                // 上方紧邻注释/MARK 的块通常是独立步骤，优先。
                if start >= 2 {
                    let above = lines[start - 2]
                        .trimmingCharacters(in: .whitespaces)
                    if above.hasPrefix("//") { score += 5 }
                }
                if best == nil || score > (best?.score ?? 0) {
                    best = (start, endLine, score)
                }
            }
            if openLine + 1 <= closeLine - 1 {
                for line in (openLine + 1)...(closeLine - 1) {
                    let text = lines[line - 1]
                    let isBlank = text
                        .trimmingCharacters(in: .whitespaces).isEmpty
                    let atBodyDepth = depthAtLineStart[line - 1] == bodyDepth
                    if isBlank || !atBodyDepth {
                        closeSegment(endLine: line - 1)
                    } else if segmentStart == nil {
                        segmentStart = line
                    }
                }
                closeSegment(endLine: closeLine - 1)
            }

            var hint = ExtractMethodHint(
                functionName: symbol.name,
                functionLine: symbol.line,
                bodyLineCount: bodyLines,
                message: ""
            )
            if let best {
                hint.suggestedStartLine = best.start
                hint.suggestedEndLine = best.end
                hint.message = "函数 \(symbol.name) 有 \(bodyLines) 行，"
                    + "可考虑把第 \(best.start)–\(best.end) 行提取成方法。"
            } else {
                hint.message = "函数 \(symbol.name) 有 \(bodyLines) 行，"
                    + "但没找到空行分隔的整块，选中一段语句后手动提取。"
            }
            hints.append(hint)
        }
        return hints.sorted { $0.bodyLineCount > $1.bodyLineCount }
    }
}
