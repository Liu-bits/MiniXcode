import Foundation

// MARK: - 声明解析 + 文档注释生成（⌥⌘/，纯逻辑，UI 在 EditorView）
//
// 诚实边界：与 SymbolIndex 同一口径——本地正则 + 括号栈扫描，
// 不是 SourceKit。注释/字符串先等长遮罩（SwiftSourceMask）再扫描，
// 里面的“声明”不算数；偏移全部是 UTF-16，与 UITextView 选区对齐。
// 能可靠覆盖类型/extension/typealias/associatedtype/func（含运算符
// 函数）/init/deinit/subscript/var/let/enum case 声明的签名、参数
// （外部标签/内部名/类型/默认值里的逗号与闭包）、throws 与返回类型。
// 计算属性访问器里的 throws（`var x: Int { get throws }`）不解析，
// 生成的模板不会带 Throws 条目，需要时手动补。

/// 声明种类。比 SymbolKind 多 subscript / deinit / parameter
/// （SymbolIndex 不索引前两者，参数是快速帮助的局部条目）。
enum DocDeclKind: String, Equatable {
    case `struct`, `class`, `enum`, `protocol`, actor, `extension`
    case `typealias`, function, initializer, deinitializer
    case subscriptDecl = "subscript"
    case variable, constant, enumCase, associatedType, parameter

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
        case .deinitializer: return "deinit"
        case .subscriptDecl: return "subscript"
        case .variable: return "var"
        case .constant: return "let"
        case .enumCase: return "case"
        case .associatedType: return "associatedtype"
        case .parameter: return "parameter"
        }
    }

    var systemImage: String {
        switch self {
        case .struct, .class, .actor: return "cube"
        case .enum, .enumCase: return "list.bullet"
        case .protocol, .associatedType: return "doc.text"
        case .extension: return "plus.square.on.square"
        case .typealias: return "arrow.triangle.branch"
        case .function, .initializer, .deinitializer: return "function"
        case .subscriptDecl: return "list.bullet.rectangle"
        case .variable, .constant, .parameter: return "v.square"
        }
    }

    init(symbolKind: SymbolKind) {
        switch symbolKind {
        case .struct: self = .struct
        case .class: self = .class
        case .enum: self = .enum
        case .protocol: self = .protocol
        case .actor: self = .actor
        case .extension: self = .extension
        case .typealias: self = .typealias
        case .function: self = .function
        case .initializer: self = .initializer
        case .variable: self = .variable
        case .constant: self = .constant
        case .enumCase: self = .enumCase
        case .associatedType: self = .associatedType
        }
    }

    /// 合成跳转符号时用的种类（subscript/deinit/参数不在索引里，
    /// 跳转只用文件/行/区间，种类取最接近的）。
    var symbolKind: SymbolKind {
        switch self {
        case .struct: return .struct
        case .class: return .class
        case .enum: return .enum
        case .protocol: return .protocol
        case .actor: return .actor
        case .extension: return .extension
        case .typealias: return .typealias
        case .function, .deinitializer, .subscriptDecl: return .function
        case .initializer: return .initializer
        case .variable, .parameter: return .variable
        case .constant: return .constant
        case .enumCase: return .enumCase
        case .associatedType: return .associatedType
        }
    }

    /// 有花括号体的类型（括号栈里记容器帧用）。
    var hasBody: Bool {
        switch self {
        case .struct, .class, .enum, .protocol, .actor, .extension:
            return true
        default:
            return false
        }
    }
}

/// 函数/init/subscript 的一个参数。
struct DocParameter: Equatable {
    /// 内部名（文档注释 `- Parameter` 里写的名字）；`_` 表示无名。
    var name: String
    /// 外部标签（`_` 表示调用时省略；与内部名相同时即内部名）。
    var label: String
    /// 类型原文（不含默认值）。
    var type: String
    /// 内部名在文件中的 UTF-16 区间（快速帮助点参数名用）。
    var nameRange: NSRange
}

/// 一条 Swift 声明的解析结果（签名范围、参数、容器、已有文档注释位置）。
struct SwiftDeclaration: Equatable {
    var kind: DocDeclKind
    var name: String
    /// 同一行声明的全部名字（`case a, b` 有两个，其余只有一个）。
    var names: [String]
    /// 名字区间（enum case 多名字时是第一个名字的区间）。
    var nameRange: NSRange
    /// 声明起点（含同行修饰符/属性，不含缩进）。
    var startOffset: Int
    /// 属性首行首个非空白字符的偏移（无属性行时为声明行缩进之后）。
    var attributeStartOffset: Int
    /// 签名结束（不含函数体 `{`、var/let 的 `=` 初始化器）。
    var signatureEndOffset: Int
    var startLine: Int
    /// 属性首行（无属性行时等于 startLine）。
    var attributeStartLine: Int
    var signatureEndLine: Int
    /// 已有文档注释块的首行（紧贴属性/声明行上方才算），无则 nil。
    var docStartLine: Int?
    /// 声明最上方相关行（文档注释/属性谁在上面取谁，光标定位用）。
    var leadingStartLine: Int
    /// 签名起始行（含文档注释上方的属性行，快速帮助签名用）。
    var signatureStartLine: Int
    /// 属性/声明行的缩进原文，生成的文档注释与它对齐。
    var indent: String
    var parameters: [DocParameter] = []
    var returnType: String?
    var isThrowing: Bool = false
    /// 直接外层类型名（成员才有；extension 成员是被扩展的类型名）。
    var containerName: String?
    var containerKind: DocDeclKind?

    /// 返回类型是否需要 `- Returns:` 条目（Void / () 不需要）。
    var needsReturnsEntry: Bool {
        guard let returnType else { return false }
        let normalized = returnType
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()
        return !normalized.isEmpty
            && normalized != "Void"
            && normalized != "Swift.Void"
            && normalized != "()"
    }
}

// MARK: - 声明解析

enum DeclarationParser {

    /// 解析一个 Swift 文件的全部声明（按出现顺序）。
    static func declarations(in text: String) -> [SwiftDeclaration] {
        let masked = SwiftSourceMask.mask(text)
        let nsMasked = masked as NSString
        let nsText = text as NSString
        let starts = lineStarts(of: text)
        let lines = text.components(separatedBy: "\n")
        let maskedLines = masked.components(separatedBy: "\n")
        let pairs = EditorAssist.bracketPairs(in: text)

        var candidates = collectCandidates(masked: masked)
        candidates.sort { $0.matchStart < $1.matchStart }
        // 同一名字区间被多条规则命中时只留一条（如 class func）。
        var seen: Set<String> = []
        candidates = candidates.filter {
            seen.insert(
                "\($0.nameRange.location):\($0.nameRange.length)"
                    + ":\($0.kind.rawValue)"
            ).inserted
        }

        // 括号栈：与 SymbolIndex 同一口径，类型声明后的第一个 {
        // 记类型帧，其余帧为 nil。enum case 只在 enum 帧内成立，
        // 函数体内的局部声明容器为 nil，不冒充成员。
        let units = Array(masked.utf16)
        var frames: [(name: String?, kind: DocDeclKind?)] = []
        var pendingType: (name: String, kind: DocDeclKind)?
        var result: [SwiftDeclaration] = []
        var candidateIndex = 0
        var offset = 0

        func emit(_ candidate: Candidate) {
            let top = frames.last
            if candidate.kind == .enumCase, top?.kind != .enum {
                return // switch 里的 case 不是声明
            }
            let startLine = lineNumber(
                forOffset: candidate.matchStart, lineStarts: starts
            )
            let lineStart = starts[startLine - 1]
            let startOffset = declarationStart(
                matchStart: candidate.matchStart,
                lineStart: lineStart, masked: masked
            )
            let attrStartLine = attributeStartLine(
                above: startLine, maskedLines: maskedLines
            )
            let attributeLineStart = starts[attrStartLine - 1]
            let indent = leadingWhitespace(
                ofLine: attrStartLine, lines: lines
            )
            let signatureEnd = signatureEndOffset(
                from: startOffset, kind: candidate.kind,
                masked: masked, lineStarts: starts
            )
            let docStart = docBlockStartLine(
                above: attrStartLine, lines: lines
            )
            // 属性也可能写在文档注释上方（@available 在 /// 之上）：
            // 签名要包含它，光标落在那一行也算该声明。
            var signatureStartLine = attrStartLine
            if let docStart {
                let aboveDoc = attributeStartLine(
                    above: docStart, maskedLines: maskedLines
                )
                if aboveDoc < docStart {
                    signatureStartLine = aboveDoc
                }
            }
            var declaration = SwiftDeclaration(
                kind: candidate.kind,
                name: candidate.name,
                names: candidate.names,
                nameRange: candidate.nameRange,
                startOffset: startOffset,
                attributeStartOffset: attributeLineStart
                    + (indent as NSString).length,
                signatureEndOffset: signatureEnd,
                startLine: startLine,
                attributeStartLine: attrStartLine,
                signatureEndLine: lineNumber(
                    forOffset: max(startOffset, signatureEnd - 1),
                    lineStarts: starts
                ),
                docStartLine: docStart,
                leadingStartLine: min(
                    docStart ?? attrStartLine, signatureStartLine
                ),
                signatureStartLine: signatureStartLine,
                indent: indent,
                containerName: candidate.kind == .extension
                    ? nil : top?.name,
                containerKind: candidate.kind == .extension
                    ? nil : top?.kind
            )
            if candidate.kind == .function
                || candidate.kind == .initializer
                || candidate.kind == .subscriptDecl {
                fillCallable(
                    &declaration, text: text, masked: masked,
                    nsText: nsText, nsMasked: nsMasked, pairs: pairs
                )
            }
            result.append(declaration)
        }

        while offset < units.count {
            while candidateIndex < candidates.count,
                  candidates[candidateIndex].matchStart <= offset {
                let candidate = candidates[candidateIndex]
                emit(candidate)
                if candidate.kind.hasBody {
                    pendingType = (candidate.name, candidate.kind)
                }
                candidateIndex += 1
            }
            let unit = units[offset]
            if unit == 0x7B { // {
                if let pending = pendingType {
                    frames.append((pending.name, pending.kind))
                    pendingType = nil
                } else {
                    frames.append((nil, nil))
                }
            } else if unit == 0x7D { // }
                if !frames.isEmpty { frames.removeLast() }
            } else if unit == 0x3B { // ;
                pendingType = nil
            }
            offset += 1
        }
        while candidateIndex < candidates.count {
            emit(candidates[candidateIndex])
            candidateIndex += 1
        }
        return result
    }

    /// 光标所在声明：光标落在声明签名行、属性行或已有文档注释行
    /// 上都算；落在函数体/类型体内不算（返回 nil，不猜）。
    /// 同一行多个声明（`struct A { func f() {} }`）取光标处最内层。
    static func declaration(
        atCursorOffset cursor: Int, in text: String
    ) -> SwiftDeclaration? {
        let starts = lineStarts(of: text)
        let cursorLine = lineNumber(
            forOffset: min(max(0, cursor), (text as NSString).length),
            lineStarts: starts
        )
        let candidates = declarations(in: text).filter { declaration in
            return declaration.leadingStartLine <= cursorLine
                && cursorLine <= declaration.signatureEndLine
        }
        return candidates.sorted { a, b in
            // 光标在声明起点之前（同行靠左的另一个声明）排后面。
            let aBefore = cursor < a.startOffset
                && cursorLine == a.startLine
            let bBefore = cursor < b.startOffset
                && cursorLine == b.startLine
            if aBefore != bBefore { return !aBefore }
            let aSpan = a.signatureEndLine - a.attributeStartLine
            let bSpan = b.signatureEndLine - b.attributeStartLine
            if aSpan != bSpan { return aSpan < bSpan }
            return a.startOffset > b.startOffset
        }.first
    }

    // MARK: 候选收集

    private struct Candidate {
        var kind: DocDeclKind
        var name: String
        var names: [String]
        var nameRange: NSRange
        var matchStart: Int
    }

    /// `class func` / `class var` 里的 func/var 不是类型名。
    private static let reservedNames: Set<String> = [
        "func", "var", "let", "static", "class", "struct", "enum",
        "protocol", "extension", "typealias", "init", "case", "where",
        "associatedtype", "actor", "subscript", "operator",
    ]

    private static func collectCandidates(masked: String) -> [Candidate] {
        let nsMasked = masked as NSString
        let full = NSRange(location: 0, length: nsMasked.length)
        var candidates: [Candidate] = []

        func collect(
            _ pattern: String,
            nameGroup: Int = 2,
            kind: @escaping (String) -> DocDeclKind?,
            validate: @escaping (NSTextCheckingResult) -> Bool = { _ in true }
        ) {
            guard let regex = try? NSRegularExpression(pattern: pattern)
            else { return }
            regex.enumerateMatches(in: masked, range: full) { match, _, _ in
                guard let match, match.numberOfRanges > nameGroup,
                      validate(match) else { return }
                let keyword = nsMasked.substring(with: match.range(at: 1))
                let nameRange = match.range(at: nameGroup)
                let name = nsMasked.substring(with: nameRange)
                guard let declKind = kind(keyword),
                      !Self.reservedNames.contains(name)
                        || declKind == .initializer
                        || declKind == .deinitializer
                        || declKind == .subscriptDecl
                else { return }
                candidates.append(Candidate(
                    kind: declKind, name: name, names: [name],
                    nameRange: nameRange,
                    matchStart: match.range.location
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
        // 运算符函数名是符号串（==、+、<< 等）。
        collect(
            "\\b(func)\\s+([A-Za-z_][A-Za-z0-9_]*"
                + "|==|!=|<=|>=|<<|>>|\\.\\.\\.|\\.\\.<"
                + "|[-+*/%<>&|^~])"
        ) { _ in .function }
        collect("\\b(var|let)\\s+\(ident)") {
            $0 == "var" ? .variable : .constant
        } validate: { match in
            // `if let` / `guard let` / `case let` / `for let` 不是
            // 声明行：var/let 之前同行只能是修饰符/属性/行首/{/;。
            Self.isDeclarationPrefix(
                before: match.range.location, masked: masked
            )
        }
        // init / deinit / subscript：名字固定，区间指向关键字。
        // `self.init(` / `super.init(` 是调用，不是声明。
        collect("\\b(init)\\s*[?!]?\\s*\\(", nameGroup: 1) { _ in .initializer }
            validate: { match in
                !Self.isPrecededByDot(match.range.location, masked: masked)
            }
        collect("\\b(deinit)\\b\\s*\\{", nameGroup: 1) { _ in .deinitializer }
        collect("\\b(subscript)\\s*(?:<|\\()", nameGroup: 1) { _ in .subscriptDecl }

        // enum case：先全部收集，容器判定在括号栈阶段做。
        // `case a(Int), b = 2, c` 沿同行补收后续名字。
        if let regex = try? NSRegularExpression(
            pattern: "\\b(case)\\s+([a-z_][A-Za-z0-9_]*)"
        ) {
            regex.enumerateMatches(in: masked, range: full) { match, _, _ in
                guard let match else { return }
                let firstName = nsMasked.substring(
                    with: match.range(at: 2)
                )
                var names = [firstName]
                var cursor = match.range.location + match.range.length
                let units = Array(masked.utf16)
                var depth = 0
                var expectingName = false
                while cursor < units.count {
                    let unit = units[cursor]
                    if unit == 0x0A { break }
                    if unit == 0x28 || unit == 0x5B { depth += 1 }
                    if unit == 0x29 || unit == 0x5D { depth -= 1 }
                    if depth == 0, unit == 0x2C { // ,
                        expectingName = true
                        cursor += 1
                        continue
                    }
                    if expectingName, depth == 0 {
                        if unit == 0x20 || unit == 0x09 {
                            cursor += 1
                            continue
                        }
                        // 逗号后应是下一个 case 名；不是标识符就停
                        // （如 raw value 表达式里的逗号已被 depth/
                        // 等号逻辑挡住，这里兜底）。
                        let rest = NSRange(
                            location: cursor,
                            length: nsMasked.length - cursor
                        )
                        guard let extra = try? NSRegularExpression(
                            pattern: "^([a-z_][A-Za-z0-9_]*)"
                        ).firstMatch(in: masked, range: rest) else { break }
                        names.append(
                            nsMasked.substring(with: extra.range(at: 1))
                        )
                        cursor += extra.range.length
                        expectingName = false
                        continue
                    }
                    cursor += 1
                }
                candidates.append(Candidate(
                    kind: .enumCase, name: firstName, names: names,
                    nameRange: match.range(at: 2),
                    matchStart: match.range.location
                ))
            }
        }
        return candidates
    }

    private static func isPrecededByDot(
        _ offset: Int, masked: String
    ) -> Bool {
        let ns = masked as NSString
        return offset > 0 && ns.character(at: offset - 1) == 0x2E
    }

    /// var/let 之前同行内容是否只含修饰符/属性（声明上下文）。
    private static func isDeclarationPrefix(
        before offset: Int, masked: String
    ) -> Bool {
        let ns = masked as NSString
        var lineStart = offset
        while lineStart > 0, ns.character(at: lineStart - 1) != 0x0A {
            lineStart -= 1
        }
        var prefix = ns.substring(
            with: NSRange(location: lineStart, length: offset - lineStart)
        )
        // 同行前一个声明/块之后：只看最后一个 { 或 ; 之后的部分。
        if let lastBrace = prefix.lastIndex(where: { $0 == "{" || $0 == ";" }) {
            prefix = String(prefix[prefix.index(after: lastBrace)...])
        }
        return isModifierOnly(prefix)
    }

    private static let modifierWords: Set<String> = [
        "public", "private", "fileprivate", "internal", "open",
        "package", "final", "static", "class", "override", "mutating",
        "nonmutating", "lazy", "weak", "unowned", "required",
        "convenience", "dynamic", "optional", "indirect", "isolated",
        "nonisolated", "consuming", "borrowing", "sending", "prefix",
        "postfix", "infix",
    ]

    /// 一段文本去掉属性与 `(set)`/`(unsafe)` 后是否只剩修饰符词。
    private static func isModifierOnly(_ text: String) -> Bool {
        var rest = text
        // 属性 @Name / @Name(...)
        rest = replacing(
            pattern: "@[A-Za-z_][A-Za-z0-9_]*(\\s*\\([^()]*\\))?",
            in: rest, with: " "
        )
        rest = replacing(
            pattern: "\\b(private|fileprivate|internal|public|open)"
                + "\\s*\\(\\s*set\\s*\\)",
            in: rest, with: " "
        )
        rest = replacing(
            pattern: "\\bnonisolated\\s*\\(\\s*unsafe\\s*\\)",
            in: rest, with: " "
        )
        let words = rest.split(whereSeparator: {
            $0 == " " || $0 == "\t"
        }).map(String.init)
        return words.allSatisfy { modifierWords.contains($0) }
    }

    private static func replacing(
        pattern: String, in text: String, with replacement: String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern)
        else { return text }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: (text as NSString).length),
            withTemplate: replacement
        )
    }

    /// 从关键字位置向左吞同行修饰符/属性，得到声明起点。
    private static func declarationStart(
        matchStart: Int, lineStart: Int, masked: String
    ) -> Int {
        let ns = masked as NSString
        var prefix = ns.substring(
            with: NSRange(
                location: lineStart, length: matchStart - lineStart
            )
        )
        let tailPattern = "(?:@[A-Za-z_][A-Za-z0-9_]*"
            + "(?:\\s*\\([^\\n]*\\))?"
            + "|\\b(?:public|private|fileprivate|internal|open|package"
            + "|final|static|class|override|mutating|nonmutating|lazy"
            + "|weak|unowned|required|convenience|dynamic|optional"
            + "|indirect|isolated|consuming|borrowing|sending"
            + "|prefix|postfix|infix)\\b"
            + "|\\b(?:private|fileprivate|internal|public|open)"
            + "\\s*\\(\\s*set\\s*\\)"
            + "|\\bnonisolated(?:\\s*\\(\\s*unsafe\\s*\\))?)\\s*$"
        guard let regex = try? NSRegularExpression(pattern: tailPattern)
        else { return matchStart }
        while true {
            let range = NSRange(
                location: 0, length: (prefix as NSString).length
            )
            guard let match = regex.firstMatch(in: prefix, range: range),
                  match.range.length > 0 else { break }
            prefix = (prefix as NSString).substring(
                to: match.range.location
            )
        }
        // prefix 尾部可能留空格；声明起点在它之后。
        return lineStart + (prefix as NSString).length
    }

    /// 属性/修饰符独占行向上的连续行首行号。
    private static func attributeStartLine(
        above startLine: Int, maskedLines: [String]
    ) -> Int {
        var line = startLine
        while line > 1 {
            let above = maskedLines[line - 2]
            let trimmed = above.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, isModifierOnly(trimmed),
                  trimmed.contains("@")
                    || modifierWords.contains(
                        trimmed.split(separator: " ").first
                            .map(String.init) ?? ""
                    )
            else { break }
            line -= 1
        }
        return line
    }

    /// 紧贴 attributeStartLine 上方的文档注释块首行（/// 连续行
    /// 或 /** */ 块），没有返回 nil。普通 // 注释不算文档注释。
    static func docBlockStartLine(
        above line: Int, lines: [String]
    ) -> Int? {
        guard line > 1, lines.indices.contains(line - 2) else { return nil }
        let above = lines[line - 2]
            .trimmingCharacters(in: .whitespaces)
        if above.hasPrefix("///"), !above.hasPrefix("////") {
            var first = line - 1
            while first > 1 {
                let candidate = lines[first - 2]
                    .trimmingCharacters(in: .whitespaces)
                guard candidate.hasPrefix("///"),
                      !candidate.hasPrefix("////") else { break }
                first -= 1
            }
            return first
        }
        if above.hasSuffix("*/") {
            var first = line - 1
            while first >= 1 {
                let candidate = lines[first - 1]
                    .trimmingCharacters(in: .whitespaces)
                if candidate.hasPrefix("/**"), candidate != "/**/" {
                    return first
                }
                // 块注释中间行或单行 /** ... */ 都在这一行内找头。
                if candidate.contains("/**") {
                    return first
                }
                if first == line - 1, !candidate.hasPrefix("*"),
                   !candidate.contains("/*") {
                    return nil
                }
                first -= 1
                if line - first > 200 { return nil }
            }
        }
        return nil
    }

    // MARK: 签名范围

    /// 签名结束偏移：函数体 `{`、var/let 初始化器 `=`、`;`、
    /// 同层 `}` 或签名逻辑行尾（续行规则见内注释）之前。
    private static func signatureEndOffset(
        from start: Int, kind: DocDeclKind,
        masked: String, lineStarts starts: [Int]
    ) -> Int {
        let units = Array(masked.utf16)
        let maskedLines = masked.components(separatedBy: "\n")
        var parenDepth = 0
        var bracketDepth = 0
        var angleDepth = 0
        var index = start
        while index < units.count {
            let unit = units[index]
            switch unit {
            case 0x28: parenDepth += 1 // (
            case 0x29: parenDepth = max(0, parenDepth - 1) // )
            case 0x5B: bracketDepth += 1 // [
            case 0x5D: bracketDepth = max(0, bracketDepth - 1) // ]
            case 0x3C: // <
                // 泛型尖括号：前一非空白是标识符/>/] 且不是 <=/<<。
                if parenDepth == 0, bracketDepth == 0,
                   index + 1 < units.count,
                   units[index + 1] != 0x3D, units[index + 1] != 0x3C,
                   let prev = previousNonSpace(units, before: index),
                   isIdentifierUnit(prev) || prev == 0x3E || prev == 0x5D {
                    angleDepth += 1
                }
            case 0x3E: // >
                if angleDepth > 0,
                   !(index > 0 && units[index - 1] == 0x2D) { // ->
                    angleDepth -= 1
                }
            case 0x7B: // {
                if parenDepth == 0, bracketDepth == 0 {
                    return index
                }
            case 0x7D: // }
                if parenDepth == 0, bracketDepth == 0 {
                    return index
                }
            case 0x3B: // ;
                if parenDepth == 0, bracketDepth == 0 {
                    return index
                }
            case 0x3D: // =
                // var/let 签名到初始化器为止；== 不是赋值。
                if kind == .variable || kind == .constant,
                   parenDepth == 0, bracketDepth == 0, angleDepth == 0,
                   !(index + 1 < units.count && units[index + 1] == 0x3D),
                   !(index > 0 && (units[index - 1] == 0x3D
                       || units[index - 1] == 0x21
                       || units[index - 1] == 0x3C
                       || units[index - 1] == 0x3E)) {
                    return index
                }
            case 0x0A: // 换行
                if parenDepth == 0, bracketDepth == 0, angleDepth == 0 {
                    let line = lineNumber(
                        forOffset: index, lineStarts: starts
                    )
                    if !isContinuation(
                        line: line, maskedLines: maskedLines
                    ) {
                        return index
                    }
                }
            default:
                break
            }
            index += 1
        }
        return units.count
    }

    /// 签名是否在下一行续行：本行以 , / -> / : / = / where 结尾，
    /// 或下一非空行以 -> / where 开头。协议里无体的声明靠这个
    /// 停在行尾，不把下一条声明吞进签名。
    private static func isContinuation(
        line: Int, maskedLines: [String]
    ) -> Bool {
        guard maskedLines.indices.contains(line - 1) else { return false }
        let current = maskedLines[line - 1]
            .trimmingCharacters(in: .whitespaces)
        if current.hasSuffix(",") || current.hasSuffix("->")
            || current.hasSuffix(":") || current.hasSuffix("=")
            || current.hasSuffix("where") {
            return true
        }
        let next = line + 1
        while next <= maskedLines.count {
            let candidate = maskedLines[next - 1]
                .trimmingCharacters(in: .whitespaces)
            if candidate.isEmpty {
                return false // 空行断开签名
            }
            return candidate.hasPrefix("->")
                || candidate.hasPrefix("where ")
                || candidate == "where"
        }
        return false
    }

    private static func previousNonSpace(
        _ units: [UInt16], before index: Int
    ) -> UInt16? {
        var cursor = index - 1
        while cursor >= 0 {
            if units[cursor] != 0x20, units[cursor] != 0x09 {
                return units[cursor]
            }
            cursor -= 1
        }
        return nil
    }

    private static func isIdentifierUnit(_ unit: UInt16) -> Bool {
        unit == 0x5F
            || (unit >= 0x41 && unit <= 0x5A)
            || (unit >= 0x61 && unit <= 0x7A)
            || (unit >= 0x30 && unit <= 0x39)
    }

    // MARK: 参数 / 返回 / throws

    private static func fillCallable(
        _ declaration: inout SwiftDeclaration,
        text: String, masked: String,
        nsText: NSString, nsMasked: NSString,
        pairs: [Int: Int]
    ) {
        // 名字之后第一个 ( 是参数表（泛型 <...> 在它之前，
        // 里面没有括号；运算符函数名本身不含括号）。
        var openParen: Int?
        var cursor = declaration.nameRange.location
            + declaration.nameRange.length
        while cursor < declaration.signatureEndOffset {
            let unit = nsMasked.character(at: cursor)
            if unit == 0x28 { openParen = cursor; break }
            if unit == 0x7B || unit == 0x3D { break }
            cursor += 1
        }
        guard let openParen, let closeParen = pairs[openParen] else {
            return
        }
        declaration.parameters = parseParameters(
            openParen: openParen, closeParen: closeParen,
            text: text, masked: masked
        )
        // 参数表之后到签名结束：async/throws/-> 返回类型/where 子句。
        let tailStart = closeParen + 1
        guard tailStart < declaration.signatureEndOffset else { return }
        let tailRange = NSRange(
            location: tailStart,
            length: declaration.signatureEndOffset - tailStart
        )
        let maskedTail = nsMasked.substring(with: tailRange)
        if let regex = try? NSRegularExpression(
            pattern: "\\b(throws|rethrows)\\b"
        ), regex.firstMatch(
            in: maskedTail,
            range: NSRange(location: 0, length: (maskedTail as NSString).length)
        ) != nil {
            declaration.isThrowing = true
        }
        guard let arrow = maskedTail.range(of: "->") else { return }
        let arrowEnd = maskedTail.distance(
            from: maskedTail.startIndex, to: arrow.upperBound
        )
        var returnMasked = String(maskedTail.dropFirst(arrowEnd))
        var returnLength = (returnMasked as NSString).length
        if let whereRegex = try? NSRegularExpression(
            pattern: "\\bwhere\\b"
        ), let whereMatch = whereRegex.firstMatch(
            in: returnMasked,
            range: NSRange(location: 0, length: returnLength)
        ) {
            returnLength = whereMatch.range.location
            returnMasked = (returnMasked as NSString)
                .substring(to: returnLength)
        }
        _ = returnMasked
        let returnStart = tailStart
            + ((maskedTail as NSString).length
                - (String(maskedTail.dropFirst(arrowEnd)) as NSString).length)
        let returnText = nsText.substring(
            with: NSRange(location: returnStart, length: returnLength)
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        declaration.returnType = returnText.isEmpty ? nil : returnText
    }

    /// 参数表拆分：顶层逗号分隔（括号/方括号/花括号/泛型尖括号
    /// 内的逗号不算；默认值里的比较符号不误开尖括号深度）。
    private static func parseParameters(
        openParen: Int, closeParen: Int,
        text: String, masked: String
    ) -> [DocParameter] {
        let nsMasked = masked as NSString
        let nsText = text as NSString
        let units = Array(masked.utf16)
        var segments: [(start: Int, end: Int)] = []
        var depth = 0
        var angleDepth = 0
        var sawEquals = false
        var segmentStart = openParen + 1
        var index = segmentStart
        while index < closeParen {
            let unit = units[index]
            switch unit {
            case 0x28, 0x5B, 0x7B:
                depth += 1
            case 0x29, 0x5D, 0x7D:
                depth = max(0, depth - 1)
            case 0x3C where depth == 0 && !sawEquals:
                if index + 1 < units.count,
                   units[index + 1] != 0x3D, units[index + 1] != 0x3C {
                    angleDepth += 1
                }
            case 0x3E where depth == 0 && !sawEquals:
                if angleDepth > 0,
                   !(index > 0 && units[index - 1] == 0x2D) {
                    angleDepth -= 1
                }
            case 0x3D where depth == 0 && angleDepth == 0:
                sawEquals = true
            case 0x2C where depth == 0 && angleDepth == 0: // ,
                segments.append((segmentStart, index))
                segmentStart = index + 1
                sawEquals = false
            default:
                break
            }
            index += 1
        }
        segments.append((segmentStart, closeParen))

        var parameters: [DocParameter] = []
        for segment in segments {
            let maskedSegment = nsMasked.substring(
                with: NSRange(
                    location: segment.start,
                    length: segment.end - segment.start
                )
            )
            if maskedSegment
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                continue
            }
            // 参数冒号：顶层第一个 :（字典/元组类型里的冒号在
            // 括号深度内；闭包类型的冒号在参数冒号之后）。
            guard let colon = topLevelColon(
                in: masked, from: segment.start, to: segment.end
            ) else { continue }
            let labelPart = nsMasked.substring(
                with: NSRange(
                    location: segment.start, length: colon - segment.start
                )
            )
            let tokens = labelPart
                .split(whereSeparator: {
                    $0 == " " || $0 == "\t" || $0 == "\n"
                })
                .map(String.init)
                .filter { !$0.hasPrefix("@") }
            // 反引号转义的关键字参数名（`class`: Int）去掉反引号。
            let stripped = tokens.map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            }
            guard let internalName = stripped.last,
                  internalName == "_"
                    || internalName.range(
                        of: "^[A-Za-z_][A-Za-z0-9_]*$",
                        options: .regularExpression
                    ) != nil
            else { continue }
            let label = stripped.count >= 2
                ? stripped[stripped.count - 2] : internalName
            // 内部名区间：冒号之前最后一次出现的位置。
            let nameSearchRange = NSRange(
                location: segment.start, length: colon - segment.start
            )
            let nameRange = nsMasked.range(
                of: internalName,
                options: .backwards,
                range: nameSearchRange
            )
            // 类型：冒号之后到顶层 = 默认值之前。
            var typeEnd = segment.end
            if let equals = topLevelEquals(
                in: masked, from: colon + 1, to: segment.end
            ) {
                typeEnd = equals
            }
            let type = nsText.substring(
                with: NSRange(
                    location: colon + 1, length: typeEnd - colon - 1
                )
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            parameters.append(DocParameter(
                name: internalName,
                label: label,
                type: type,
                nameRange: nameRange.location == NSNotFound
                    ? NSRange(location: segment.start, length: 0)
                    : nameRange
            ))
        }
        return parameters
    }

    private static func topLevelColon(
        in masked: String, from start: Int, to end: Int
    ) -> Int? {
        let units = Array(masked.utf16)
        var depth = 0
        var angleDepth = 0
        var index = start
        while index < end {
            switch units[index] {
            case 0x28, 0x5B, 0x7B: depth += 1
            case 0x29, 0x5D, 0x7D: depth = max(0, depth - 1)
            case 0x3C where depth == 0: angleDepth += 1
            case 0x3E where depth == 0:
                angleDepth = max(0, angleDepth - 1)
            case 0x3A where depth == 0 && angleDepth == 0:
                return index
            default: break
            }
            index += 1
        }
        return nil
    }

    private static func topLevelEquals(
        in masked: String, from start: Int, to end: Int
    ) -> Int? {
        let units = Array(masked.utf16)
        var depth = 0
        var angleDepth = 0
        var index = start
        while index < end {
            switch units[index] {
            case 0x28, 0x5B, 0x7B: depth += 1
            case 0x29, 0x5D, 0x7D: depth = max(0, depth - 1)
            case 0x3C where depth == 0:
                if index + 1 < units.count,
                   units[index + 1] != 0x3D {
                    angleDepth += 1
                }
            case 0x3E where depth == 0:
                if !(index > 0 && units[index - 1] == 0x2D) {
                    angleDepth = max(0, angleDepth - 1)
                }
            case 0x3D where depth == 0 && angleDepth == 0:
                // == 是比较（默认值表达式里），单个 = 才是默认值分隔。
                let prevOK = index == start
                    || (units[index - 1] != 0x3D
                        && units[index - 1] != 0x21
                        && units[index - 1] != 0x3C
                        && units[index - 1] != 0x3E)
                let nextOK = index + 1 >= end || units[index + 1] != 0x3D
                if prevOK, nextOK { return index }
            default: break
            }
            index += 1
        }
        return nil
    }

    // MARK: 行工具（与 SymbolIndex/EditorAssist 同口径的本地副本）

    static func lineStarts(of text: String) -> [Int] {
        var starts = [0]
        for (index, unit) in text.utf16.enumerated() where unit == 0x0A {
            starts.append(index + 1)
        }
        return starts
    }

    static func lineNumber(
        forOffset offset: Int, lineStarts starts: [Int]
    ) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low + 1
    }

    private static func leadingWhitespace(
        ofLine line: Int, lines: [String]
    ) -> String {
        guard lines.indices.contains(line - 1) else { return "" }
        return String(lines[line - 1].prefix {
            $0 == " " || $0 == "\t"
        })
    }
}

// MARK: - 文档注释生成 / 补全

enum DocCommentResult: Equatable {
    /// 新插入完整模板；edit.selection 是首个占位符区间。
    case inserted(
        edit: EditorAssist.TextEdit, name: String, kind: DocDeclKind
    )
    /// 已有 /// 文档注释，只补缺失条目（保留原文）；
    /// added 是补了什么（如 ["参数 x", "Throws"]）。
    case updated(
        edit: EditorAssist.TextEdit, name: String,
        kind: DocDeclKind, added: [String]
    )
    /// 已有完整文档注释（或 /** */ 块，不改动）；
    /// selection 是其中首个未填占位符，没有则 nil。
    case alreadyComplete(
        selection: NSRange?, name: String, kind: DocDeclKind
    )
    /// 光标不在任何声明的签名/属性/文档注释行上。
    case noDeclaration
}

enum DocCommentGenerator {

    /// Xcode ⌥⌘/ 式模板行（不含缩进）：
    /// 单参数用 `- Parameter name:`，多参数用 `- Parameters:` 列表；
    /// throws 在 Returns 之前，与 Xcode 生成顺序一致；
    /// Void/无返回不带 Returns，非 throws 不带 Throws。
    static func templateLines(
        for declaration: SwiftDeclaration
    ) -> [String] {
        var lines = ["/// <#Description#>"]
        lines.append(contentsOf: parameterLines(
            for: declaration.parameters, existingCount: 0
        ))
        if declaration.isThrowing {
            lines.append("/// - Throws: <#description#>")
        }
        if declaration.needsReturnsEntry {
            lines.append("/// - Returns: <#description#>")
        }
        return lines
    }

    private static func parameterLines(
        for parameters: [DocParameter], existingCount: Int
    ) -> [String] {
        guard !parameters.isEmpty else { return [] }
        if existingCount == 0, parameters.count > 1 {
            return ["/// - Parameters:"]
                + parameters.map {
                    "///   - \($0.name): <#\($0.name) description#>"
                }
        }
        return parameters.map {
            "/// - Parameter \($0.name): <#\($0.name) description#>"
        }
    }

    /// 在光标所在声明上方生成/补全文档注释。
    static func generate(
        in text: String, cursorOffset: Int
    ) -> DocCommentResult {
        guard let declaration = DeclarationParser.declaration(
            atCursorOffset: cursorOffset, in: text
        ) else { return .noDeclaration }

        let lines = text.components(separatedBy: "\n")
        let starts = DeclarationParser.lineStarts(of: text)
        let indent = declaration.indent

        if let docStart = declaration.docStartLine {
            let docEnd = declaration.attributeStartLine - 1
            let blockLines = Array(lines[(docStart - 1)...(docEnd - 1)])
            let firstTrimmed = blockLines.first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            if firstTrimmed.hasPrefix("/**") {
                // 块式文档注释不改动，避免把 /** */ 搅乱。
                return .alreadyComplete(
                    selection: firstPlaceholder(
                        in: text, lines: docStart...docEnd, starts: starts
                    ),
                    name: declaration.name, kind: declaration.kind
                )
            }
            return merge(
                declaration: declaration, blockLines: blockLines,
                docStartLine: docStart, indent: indent, starts: starts
            )
        }

        let insertOffset = starts[declaration.attributeStartLine - 1]
        let inserted = templateLines(for: declaration)
            .map { indent + $0 }
            .joined(separator: "\n") + "\n"
        let placeholder = placeholderRange(
            in: inserted, baseOffset: insertOffset
        )
        return .inserted(
            edit: EditorAssist.TextEdit(
                range: NSRange(location: insertOffset, length: 0),
                replacement: inserted,
                selection: placeholder
                    ?? NSRange(location: insertOffset, length: 0)
            ),
            name: declaration.name, kind: declaration.kind
        )
    }

    /// 已有 /// 块：只补缺失的参数/Throws/Returns 条目，
    /// 原有文字逐行保留；什么都不缺则 alreadyComplete。
    private static func merge(
        declaration: SwiftDeclaration, blockLines: [String],
        docStartLine: Int, indent: String, starts: [Int]
    ) -> DocCommentResult {
        let content = DocCommentParser.contentLines(
            fromBlockLines: blockLines
        )
        let parsed = DocCommentParser.parse(lines: content)
        let existingNames = Set(parsed.parameters.map(\.name))
        let missing = declaration.parameters.filter {
            !existingNames.contains($0.name)
        }
        let needThrows = declaration.isThrowing
            && parsed.throwsDescription == nil
        let needReturns = declaration.needsReturnsEntry
            && parsed.returns == nil
        let blockStartOffset = starts[docStartLine - 1]
        let blockEndLine = docStartLine + blockLines.count - 1
        let blockEndOffset = blockEndLine < starts.count
            ? starts[blockEndLine] - 1
            : blockStartOffset
                + (blockLines.joined(separator: "\n") as NSString).length

        guard !missing.isEmpty || needThrows || needReturns else {
            return .alreadyComplete(
                selection: firstPlaceholder(
                    in: blockLines.joined(separator: "\n"),
                    baseOffset: blockStartOffset
                ),
                name: declaration.name, kind: declaration.kind
            )
        }

        var newLines = blockLines
        var added: [String] = []
        var firstInsertedLineIndex: Int?

        if !missing.isEmpty {
            added.append(contentsOf: missing.map { "参数 \($0.name)" })
            if let lastItem = lastParameterItemIndex(in: content) {
                // 已有 - Parameters: 列表：缺失项接在列表末尾。
                let items = missing.map {
                    indent + "///   - \($0.name): "
                        + "<#\($0.name) description#>"
                }
                newLines.insert(
                    contentsOf: items, at: lastItem + 1
                )
                firstInsertedLineIndex = lastItem + 1
            } else {
                let linesToAdd = parameterLines(
                    for: missing,
                    existingCount: parsed.parameters.count
                ).map { indent + $0 }
                firstInsertedLineIndex = newLines.count
                newLines.append(contentsOf: linesToAdd)
            }
        }
        if needThrows {
            added.append("Throws")
            if firstInsertedLineIndex == nil {
                firstInsertedLineIndex = newLines.count
            }
            newLines.append(indent + "/// - Throws: <#description#>")
        }
        if needReturns {
            added.append("Returns")
            if firstInsertedLineIndex == nil {
                firstInsertedLineIndex = newLines.count
            }
            newLines.append(indent + "/// - Returns: <#description#>")
        }

        let replacement = newLines.joined(separator: "\n")
        // 首个插入占位符的选区：插入行之前各行长度累加定位。
        var selection = NSRange(location: blockStartOffset, length: 0)
        if let lineIndex = firstInsertedLineIndex,
           newLines.indices.contains(lineIndex) {
            var offset = blockStartOffset
            for index in 0..<lineIndex {
                offset += (newLines[index] as NSString).length + 1
            }
            if let placeholder = placeholderRange(
                in: newLines[lineIndex], baseOffset: offset
            ) {
                selection = placeholder
            }
        }
        return .updated(
            edit: EditorAssist.TextEdit(
                range: NSRange(
                    location: blockStartOffset,
                    length: blockEndOffset - blockStartOffset
                ),
                replacement: replacement,
                selection: selection
            ),
            name: declaration.name, kind: declaration.kind,
            added: added
        )
    }

    /// `- Parameters:` 列表最后一项在内容行中的下标（没有列表 nil）。
    private static func lastParameterItemIndex(
        in content: [String]
    ) -> Int? {
        var inParameters = false
        var last: Int?
        for (index, line) in content.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- Parameters:") {
                inParameters = true
                continue
            }
            if inParameters {
                if line.hasPrefix(" ") || line.hasPrefix("\t"),
                   !trimmed.isEmpty {
                    // 列表项或其续行：缺失项接在续行之后，
                    // 不把续行抢给新插入的条目。
                    last = index
                } else if !trimmed.isEmpty {
                    inParameters = false
                }
            }
        }
        return last
    }

    private static func placeholderRange(
        in text: String, baseOffset: Int
    ) -> NSRange? {
        let ns = text as NSString
        let open = ns.range(of: "<#")
        guard open.location != NSNotFound else { return nil }
        let close = ns.range(
            of: "#>",
            range: NSRange(
                location: open.location,
                length: ns.length - open.location
            )
        )
        guard close.location != NSNotFound else { return nil }
        return NSRange(
            location: baseOffset + open.location,
            length: close.location + close.length - open.location
        )
    }

    private static func firstPlaceholder(
        in text: String, lines: ClosedRange<Int>, starts: [Int]
    ) -> NSRange? {
        let allLines = text.components(separatedBy: "\n")
        guard lines.lowerBound >= 1,
              lines.upperBound <= allLines.count else { return nil }
        let block = allLines[(lines.lowerBound - 1)...(lines.upperBound - 1)]
            .joined(separator: "\n")
        return placeholderRange(
            in: block, baseOffset: starts[lines.lowerBound - 1]
        )
    }

    private static func firstPlaceholder(
        in blockText: String, baseOffset: Int
    ) -> NSRange? {
        placeholderRange(in: blockText, baseOffset: baseOffset)
    }
}
