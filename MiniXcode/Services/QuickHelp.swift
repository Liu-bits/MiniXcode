import Foundation

// MARK: - 快速帮助（Quick Help，纯逻辑，UI 在 QuickHelpView）
//
// 诚实边界：条目来自项目本地符号索引（SymbolIndex）+ 源码里声明
// 上方的文档注释解析，不是 SourceKit、没有 SDK 文档、没有类型
// 推断。同名符号可能有多个候选（重载/不同容器），全部列出让用户
// 选；系统框架符号不在索引内，只认得补全用的静态表（类型/修饰符/
// 关键字），如实说明没有文档，不编造说明文字。

/// 文档注释里一个参数条目。
struct DocParameterDoc: Equatable {
    var name: String
    var description: String
}

/// 文档注释里一个 callout（- Note: / - Warning: 等）。
struct DocCallout: Equatable {
    var title: String
    var body: String
}

/// 解析后的文档注释内容。
struct DocCommentContent: Equatable {
    /// 首段（摘要）。
    var summary: String = ""
    /// 摘要之后的段落（字段之前的讨论段 + 字段之后的段落）。
    var discussion: [String] = []
    var parameters: [DocParameterDoc] = []
    var returns: String?
    var throwsDescription: String?
    var callouts: [DocCallout] = []

    var isEmpty: Bool {
        summary.isEmpty && discussion.isEmpty && parameters.isEmpty
            && returns == nil && throwsDescription == nil
            && callouts.isEmpty
    }
}

enum DocCommentParser {

    /// 文档注释块的原始行 → 内容行（去掉 /// 或 /** */ 标记）。
    static func contentLines(fromBlockLines blockLines: [String]) -> [String] {
        let first = blockLines.first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if first.hasPrefix("/**") {
            var contents = blockLines.map { line in
                var content = line.trimmingCharacters(in: .whitespaces)
                if content.hasPrefix("/**") {
                    content = String(content.dropFirst(3))
                }
                if content.hasSuffix("*/") {
                    content = String(content.dropLast(2))
                }
                content = content.trimmingCharacters(in: .whitespaces)
                if content.hasPrefix("*") {
                    content = String(content.dropFirst())
                    if content.hasPrefix(" ") {
                        content = String(content.dropFirst())
                    }
                }
                return content
            }
            // 只去掉块首尾的空行，段落间的空行保留。
            while contents.first?.isEmpty == true { contents.removeFirst() }
            while contents.last?.isEmpty == true { contents.removeLast() }
            return contents
        }
        return blockLines.map { line in
            var content = line.trimmingCharacters(in: .whitespaces)
            if content.hasPrefix("///") {
                content = String(content.dropFirst(3))
                if content.hasPrefix(" ") {
                    content = String(content.dropFirst())
                }
            }
            return content
        }
    }

    private static let calloutTitles: [String: String] = [
        "note": "Note", "warning": "Warning", "important": "Important",
        "seealso": "See Also", "author": "Author", "authors": "Authors",
        "version": "Version", "since": "Since",
        "deprecated": "Deprecated", "precondition": "Precondition",
        "postcondition": "Postcondition", "requires": "Requires",
        "invariant": "Invariant", "complexity": "Complexity",
        "attention": "Attention", "bug": "Bug", "copyright": "Copyright",
        "date": "Date", "example": "Example", "experiment": "Experiment",
        "remark": "Remark", "remarks": "Remarks", "todo": "To Do",
        "keyword": "Keyword",
    ]

    /// 解析内容行：首段摘要、讨论段、- Parameter(s): / - Returns: /
    /// - Throws: 字段与已知 callout；字段的续行并入该字段，
    /// 未知 `- Foo:` 与普通列表项留在讨论段原文里。
    static func parse(lines: [String]) -> DocCommentContent {
        var content = DocCommentContent()
        var paragraph: [String] = []
        var seenField = false
        var inParameters = false
        // 续行目标：参数下标 / returns / throws / callout 下标。
        enum Target {
            case parameter(Int), returns, throwsField, callout(Int)
        }
        var target: Target?

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let text = paragraph.joined(separator: "\n")
            paragraph = []
            if content.summary.isEmpty, !seenField {
                content.summary = text
            } else {
                content.discussion.append(text)
            }
        }

        func appendContinuation(_ text: String) {
            switch target {
            case .parameter(let index):
                content.parameters[index].description = joined(
                    content.parameters[index].description, text
                )
            case .returns:
                content.returns = joined(content.returns ?? "", text)
            case .throwsField:
                content.throwsDescription = joined(
                    content.throwsDescription ?? "", text
                )
            case .callout(let index):
                content.callouts[index].body = joined(
                    content.callouts[index].body, text
                )
            case nil:
                paragraph.append(text)
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
                target = nil
                inParameters = false
                continue
            }
            // - Parameters: 列表项（缩进的 - name: 说明）。
            if inParameters, trimmed.hasPrefix("- "),
               line.hasPrefix(" ") || line.hasPrefix("\t"),
               let item = parameterItem(from: trimmed) {
                content.parameters.append(item)
                target = .parameter(content.parameters.count - 1)
                continue
            }
            if trimmed.hasPrefix("- "),
               let field = field(from: trimmed) {
                flushParagraph()
                seenField = true
                inParameters = false
                switch field {
                case .parametersHeader:
                    inParameters = true
                    target = nil
                case .parameter(let item):
                    content.parameters.append(item)
                    target = .parameter(content.parameters.count - 1)
                case .returns(let value):
                    content.returns = value
                    target = .returns
                case .throwsField(let value):
                    content.throwsDescription = value
                    target = .throwsField
                case .callout(let callout):
                    content.callouts.append(callout)
                    target = .callout(content.callouts.count - 1)
                }
                continue
            }
            // 普通行：字段续行或段落行。
            if target != nil {
                appendContinuation(trimmed)
            } else {
                paragraph.append(trimmed)
            }
        }
        flushParagraph()
        return content
    }

    private static func joined(_ existing: String, _ addition: String) -> String {
        existing.isEmpty ? addition : existing + " " + addition
    }

    private enum Field {
        case parametersHeader
        case parameter(DocParameterDoc)
        case returns(String)
        case throwsField(String)
        case callout(DocCallout)
    }

    /// `- Name: value` 字段行；不是已知字段返回 nil。
    private static func field(from trimmed: String) -> Field? {
        let rest = String(trimmed.dropFirst(2))
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let name = String(rest[..<colon])
            .trimmingCharacters(in: .whitespaces)
        let value = String(rest[rest.index(after: colon)...])
            .trimmingCharacters(in: .whitespaces)
        let parts = name.split(separator: " ").map(String.init)
        if parts.count == 2, parts[0].lowercased() == "parameter" {
            return .parameter(DocParameterDoc(
                name: parts[1], description: value
            ))
        }
        guard parts.count == 1 else { return nil }
        switch parts[0].lowercased() {
        case "parameters":
            return .parametersHeader
        case "returns", "return":
            return .returns(value)
        case "throws", "throw":
            return .throwsField(value)
        default:
            if let title = calloutTitles[parts[0].lowercased()] {
                return .callout(DocCallout(title: title, body: value))
            }
            return nil
        }
    }

    /// `- name: 说明` 列表项（- Parameters: 之下）。
    private static func parameterItem(
        from trimmed: String
    ) -> DocParameterDoc? {
        let rest = String(trimmed.dropFirst(2))
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let name = String(rest[..<colon])
            .trimmingCharacters(in: .whitespaces)
        guard name == "_"
            || name.range(
                of: "^[A-Za-z_][A-Za-z0-9_]*$",
                options: .regularExpression
            ) != nil
        else { return nil }
        let value = String(rest[rest.index(after: colon)...])
            .trimmingCharacters(in: .whitespaces)
        return DocParameterDoc(name: name, description: value)
    }
}

// MARK: - 快速帮助条目与查询

struct QuickHelpEntry: Equatable, Identifiable {
    var name: String
    var kind: DocDeclKind
    var containerName: String?
    var filePath: String
    var line: Int
    /// 完整签名（属性 + 声明，多行折成一行；@available 单独列）。
    var signature: String
    var availability: [String] = []
    var doc: DocCommentContent?
    /// 跳转定义用（索引符号或合成符号）。
    var symbol: ProjectSymbol

    var id: String {
        "\(filePath):\(line):\(name):\(kind.rawValue)"
    }

    var locationText: String {
        let file = (filePath as NSString).lastPathComponent
        if let containerName {
            return "\(containerName) · \(file):\(line)"
        }
        return "\(file):\(line)"
    }
}

enum QuickHelpResult: Equatable {
    /// 一个或多个候选（多个时 UI 先列列表，点开看详情）。
    case entries([QuickHelpEntry])
    /// 只在补全静态表里认得的系统符号，没有 SDK 文档可展示。
    case builtin(name: String, category: String)
    /// 项目内与静态表都查不到。
    case notFound(name: String)
    /// 光标不在符号上。
    case noSymbol
}

enum QuickHelp {

    /// 光标处符号的快速帮助。
    /// 优先级：光标正落在声明名上 → 该声明；落在参数名上 → 参数
    /// 条目；落在声明关键字上 → 该声明；否则项目索引全部同名候选；
    /// 再否则静态表 / 查不到。
    static func lookup(
        cursorOffset: Int, currentPath: String,
        files: [ProjectFileSnapshot], index: SymbolIndex
    ) -> QuickHelpResult {
        let currentContent = files.first { $0.path == currentPath }?.content
            ?? ""
        guard let found = EditorWord.word(
            at: cursorOffset, in: currentContent
        ) else { return .noSymbol }

        let candidates = index.definitions(
            of: found.word, preferringFile: currentPath
        )
        // 光标落在某个声明的名字上：就是它（重载也不弹列表）。
        if let exact = candidates.first(where: {
            $0.filePath == currentPath
                && cursorOffset >= $0.nameRange.location
                && cursorOffset
                    <= $0.nameRange.location + $0.nameRange.length
        }) {
            return .entries([entry(for: exact, files: files)])
        }

        let declaration = DeclarationParser.declaration(
            atCursorOffset: cursorOffset, in: currentContent
        )
        // 光标落在参数名上：参数条目，说明取声明文档里对应条目。
        if let declaration,
           let parameter = declaration.parameters.first(where: {
               cursorOffset >= $0.nameRange.location
                   && cursorOffset
                       <= $0.nameRange.location + $0.nameRange.length
           }) {
            return .entries([parameterEntry(
                parameter, of: declaration,
                filePath: currentPath, content: currentContent
            )])
        }
        // 光标落在声明关键字上（func/var/struct…）：该声明的帮助。
        let declarationKeywords: Set<String> = [
            "func", "var", "let", "struct", "class", "enum", "protocol",
            "actor", "extension", "typealias", "associatedtype", "case",
        ]
        if let declaration, declarationKeywords.contains(found.word),
           DeclarationParser.lineNumber(
               forOffset: cursorOffset,
               lineStarts: DeclarationParser.lineStarts(of: currentContent)
           ) == declaration.startLine {
            return .entries([entry(
                for: declaration, filePath: currentPath,
                content: currentContent
            )])
        }

        if !candidates.isEmpty {
            return .entries(candidates.map {
                entry(for: $0, files: files)
            })
        }
        // 索引不收的声明（subscript/deinit/运算符函数）：
        // 光标在声明名上时直接用声明解析结果。
        if let declaration, declaration.names.contains(found.word),
           cursorOffset >= declaration.nameRange.location,
           cursorOffset <= declaration.nameRange.location
               + declaration.nameRange.length {
            return .entries([entry(
                for: declaration, filePath: currentPath,
                content: currentContent
            )])
        }
        if CompletionEngine.builtinTypes.contains(found.word) {
            return .builtin(
                name: found.word, category: "SwiftUI/标准库类型（静态表）"
            )
        }
        if CompletionEngine.modifiers.contains(found.word) {
            return .builtin(
                name: found.word, category: "常用修饰符（静态表）"
            )
        }
        if CompletionEngine.keywords.contains(found.word) {
            return .builtin(name: found.word, category: "Swift 关键字")
        }
        return .notFound(name: found.word)
    }

    /// 索引符号 → 条目：回源文件解析声明拿完整签名与文档注释；
    /// 解析对不上时退回符号的单行 detail + 上方文档注释。
    static func entry(
        for symbol: ProjectSymbol, files: [ProjectFileSnapshot]
    ) -> QuickHelpEntry {
        let content = files.first { $0.path == symbol.filePath }?.content
            ?? ""
        let declarations = DeclarationParser.declarations(in: content)
        let matched = declarations.first {
            $0.nameRange == symbol.nameRange
        } ?? declarations.first {
            $0.startLine == symbol.line && $0.names.contains(symbol.name)
        }
        if let declaration = matched {
            var entry = entry(
                for: declaration, filePath: symbol.filePath,
                content: content
            )
            entry.symbol = symbol
            entry.name = symbol.name
            return entry
        }
        return QuickHelpEntry(
            name: symbol.name,
            kind: DocDeclKind(symbolKind: symbol.kind),
            containerName: symbol.containerName,
            filePath: symbol.filePath,
            line: symbol.line,
            signature: symbol.detail,
            doc: docContent(aboveLine: symbol.line, content: content),
            symbol: symbol
        )
    }

    /// 声明解析结果 → 条目。
    static func entry(
        for declaration: SwiftDeclaration,
        filePath: String, content: String
    ) -> QuickHelpEntry {
        let (signature, availability) = signatureAndAvailability(
            of: declaration, content: content
        )
        let symbol = ProjectSymbol(
            name: declaration.name,
            kind: declaration.kind.symbolKind,
            filePath: filePath,
            line: declaration.startLine,
            nameRange: declaration.nameRange,
            containerName: declaration.containerName,
            detail: signature
        )
        return QuickHelpEntry(
            name: declaration.name,
            kind: declaration.kind,
            containerName: declaration.containerName,
            filePath: filePath,
            line: declaration.startLine,
            signature: signature,
            availability: availability,
            doc: docContent(of: declaration, content: content),
            symbol: symbol
        )
    }

    private static func parameterEntry(
        _ parameter: DocParameter, of declaration: SwiftDeclaration,
        filePath: String, content: String
    ) -> QuickHelpEntry {
        let signature: String
        if parameter.label != parameter.name, parameter.label != "_" {
            signature = "\(parameter.label) \(parameter.name): "
                + parameter.type
        } else if parameter.label == "_", parameter.name != "_" {
            signature = "_ \(parameter.name): \(parameter.type)"
        } else {
            signature = "\(parameter.name): \(parameter.type)"
        }
        var doc: DocCommentContent?
        if let declarationDoc = docContent(
            of: declaration, content: content
        ), let item = declarationDoc.parameters.first(
            where: { $0.name == parameter.name }
        ), !item.description.isEmpty {
            doc = DocCommentContent(summary: item.description)
        }
        let line = DeclarationParser.lineNumber(
            forOffset: parameter.nameRange.location,
            lineStarts: DeclarationParser.lineStarts(of: content)
        )
        let symbol = ProjectSymbol(
            name: parameter.name, kind: .variable, filePath: filePath,
            line: line, nameRange: parameter.nameRange,
            containerName: declaration.name, detail: signature
        )
        return QuickHelpEntry(
            name: parameter.name, kind: .parameter,
            containerName: declaration.name, filePath: filePath,
            line: line, signature: signature, doc: doc, symbol: symbol
        )
    }

    // MARK: 签名与文档注释提取

    /// 签名原文（属性行到签名结束，多行折一行）与 @available 列表
    /// （从签名里摘出单独展示，和 Xcode 快速帮助一致）。
    private static func signatureAndAvailability(
        of declaration: SwiftDeclaration, content: String
    ) -> (signature: String, availability: [String]) {
        let ns = content as NSString
        // 签名从属性首行起（属性可能在文档注释上方）。
        let starts = DeclarationParser.lineStarts(of: content)
        let lines = content.components(separatedBy: "\n")
        var start = declaration.attributeStartOffset
        if declaration.signatureStartLine
            < declaration.attributeStartLine,
           starts.indices.contains(declaration.signatureStartLine - 1),
           lines.indices.contains(declaration.signatureStartLine - 1) {
            let indent = lines[declaration.signatureStartLine - 1]
                .prefix { $0 == " " || $0 == "\t" }
            start = starts[declaration.signatureStartLine - 1]
                + (String(indent) as NSString).length
        }
        start = min(start, ns.length)
        let end = min(
            max(start, declaration.signatureEndOffset), ns.length
        )
        var signature = ns.substring(
            with: NSRange(location: start, length: end - start)
        )
        // 属性在文档注释上方时签名区间跨过文档块：等长空格盖掉
        // 文档行（保持偏移不变，后面摘 @available 还能用相对区间）。
        if let docStart = declaration.docStartLine,
           starts.indices.contains(docStart - 1),
           starts.indices.contains(declaration.attributeStartLine - 1) {
            let docRange = NSRange(
                location: starts[docStart - 1],
                length: starts[declaration.attributeStartLine - 1]
                    - starts[docStart - 1]
            )
            if docRange.location >= start,
               docRange.location + docRange.length <= end {
                signature = (signature as NSString).replacingCharacters(
                    in: NSRange(
                        location: docRange.location - start,
                        length: docRange.length
                    ),
                    with: String(
                        repeating: " ", count: docRange.length
                    )
                )
            }
        }
        var availability: [String] = []
        // 在遮罩文本上找 @available(...) 的区间（字符串参数已遮罩，
        // 括号配对可靠），再从原文里摘掉。
        let masked = SwiftSourceMask.mask(content)
        let pairs = EditorAssist.bracketPairs(in: content)
        if let regex = try? NSRegularExpression(
            pattern: "@available\\s*\\("
        ) {
            let searchRange = NSRange(location: start, length: end - start)
            var spans: [NSRange] = []
            regex.enumerateMatches(
                in: masked, range: searchRange
            ) { match, _, _ in
                guard let match else { return }
                let openParen = match.range.location
                    + match.range.length - 1
                guard let closeParen = pairs[openParen] else { return }
                spans.append(NSRange(
                    location: match.range.location,
                    length: closeParen + 1 - match.range.location
                ))
            }
            for span in spans.reversed() {
                let text = ns.substring(with: span)
                availability.insert(
                    collapseWhitespace(text), at: 0
                )
                let relative = NSRange(
                    location: span.location - start, length: span.length
                )
                signature = (signature as NSString)
                    .replacingCharacters(in: relative, with: " ")
            }
        }
        return (collapseWhitespace(signature), availability)
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func docContent(
        of declaration: SwiftDeclaration, content: String
    ) -> DocCommentContent? {
        guard let docStart = declaration.docStartLine else { return nil }
        let lines = content.components(separatedBy: "\n")
        let docEnd = declaration.attributeStartLine - 1
        guard docStart >= 1, docEnd <= lines.count, docStart <= docEnd
        else { return nil }
        let block = Array(lines[(docStart - 1)...(docEnd - 1)])
        let parsed = DocCommentParser.parse(
            lines: DocCommentParser.contentLines(fromBlockLines: block)
        )
        return parsed.isEmpty ? nil : parsed
    }

    private static func docContent(
        aboveLine line: Int, content: String
    ) -> DocCommentContent? {
        let lines = content.components(separatedBy: "\n")
        guard let docStart = DeclarationParser.docBlockStartLine(
            above: line, lines: lines
        ) else { return nil }
        let block = Array(lines[(docStart - 1)...(line - 2)])
        let parsed = DocCommentParser.parse(
            lines: DocCommentParser.contentLines(fromBlockLines: block)
        )
        return parsed.isEmpty ? nil : parsed
    }
}
