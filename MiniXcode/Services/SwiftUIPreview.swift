import Foundation

// MARK: - SwiftUI 预览（本地解释渲染子集，纯逻辑，渲染在 PreviewView）
//
// 诚实边界：这不是编译运行，也不是 Xcode Canvas。它在本地解析
// SwiftUI 源码的一个子集（常用容器/控件/修饰符、字面量状态、
// 项目内自定义 View 展开、#Preview / PreviewProvider 入口），
// 解释成节点树再用真 SwiftUI 控件画出来。子集外的视图渲染成
// 占位框、子集外的修饰符忽略、条件分支只渲染 if 分支、交互
// 闭包不执行——每一处都进 diagnostics 列表，UI 顶部明示
// “本地解释渲染 · 子集预览，非编译运行”。

enum PreviewColor: Equatable {
    case named(String)
    case rgb(red: Double, green: Double, blue: Double, opacity: Double)
}

struct PreviewStyle: Equatable {
    var padding: Double?
    var paddingEdges: Set<String> = []
    var foreground: PreviewColor?
    var background: PreviewColor?
    var fill: PreviewColor?
    var stroke: PreviewColor?
    var strokeWidth: Double = 1
    var tint: PreviewColor?
    var fontName: String?
    var fontSize: Double?
    var fontWeight: String?
    var bold = false
    var italic = false
    var frameWidth: Double?
    var frameHeight: Double?
    var frameMinWidth: Double?
    var frameMinHeight: Double?
    var maxWidthInfinity = false
    var maxHeightInfinity = false
    var cornerRadius: Double?
    var clipCapsule = false
    var opacity: Double?
    var lineLimit: Int?
    var textAlignment: String?
    var navigationTitle: String?
    var buttonStyle: String?
    var disabled = false
    var hidden = false
    var borderColor: PreviewColor?
    var borderWidth: Double = 1
    var shadowRadius: Double?
    var offsetX: Double = 0
    var offsetY: Double = 0
    var scale: Double?
    var resizable = false
    var contentMode: String?
}

indirect enum PreviewNode: Equatable {
    case text(String, PreviewStyle)
    case image(systemName: String, PreviewStyle)
    case label(title: String, systemName: String?, PreviewStyle)
    case button(title: String?, children: [PreviewNode], PreviewStyle)
    case stack(axis: String, spacing: Double?, alignment: String?,
               children: [PreviewNode], PreviewStyle)
    case zstack(children: [PreviewNode], PreviewStyle)
    case group(children: [PreviewNode], PreviewStyle)
    case scrollView(axis: String, children: [PreviewNode], PreviewStyle)
    case list(children: [PreviewNode], PreviewStyle)
    case form(children: [PreviewNode], PreviewStyle)
    case section(header: String?, children: [PreviewNode], PreviewStyle)
    case navigationStack(children: [PreviewNode], PreviewStyle)
    case spacer(PreviewStyle)
    case divider(PreviewStyle)
    case toggle(title: String, isOn: Bool, PreviewStyle)
    case textField(placeholder: String, isSecure: Bool, PreviewStyle)
    case progressView(label: String?, value: Double?, PreviewStyle)
    case slider(value: Double, PreviewStyle)
    case stepper(title: String, PreviewStyle)
    case picker(title: String, options: [String], PreviewStyle)
    case color(PreviewColor, PreviewStyle)
    case shape(kind: String, cornerRadius: Double, PreviewStyle)
    case link(title: String, PreviewStyle)
    case unsupported(name: String, reason: String,
                     children: [PreviewNode], PreviewStyle)
    case empty(PreviewStyle)

    var style: PreviewStyle {
        switch self {
        case .text(_, let s), .image(_, let s),
             .label(_, _, let s), .button(_, _, let s),
             .stack(_, _, _, _, let s), .zstack(_, let s),
             .group(_, let s), .scrollView(_, _, let s),
             .list(_, let s), .form(_, let s),
             .section(_, _, let s), .navigationStack(_, let s),
             .spacer(let s), .divider(let s),
             .toggle(_, _, let s), .textField(_, _, let s),
             .progressView(_, _, let s), .slider(_, let s),
             .stepper(_, let s), .picker(_, _, let s),
             .color(_, let s), .shape(_, _, let s),
             .link(_, let s), .unsupported(_, _, _, let s),
             .empty(let s):
            return s
        }
    }

    func withStyle(
        _ transform: (inout PreviewStyle) -> Void
    ) -> PreviewNode {
        var s = style
        transform(&s)
        switch self {
        case .text(let v, _): return .text(v, s)
        case .image(let v, _): return .image(systemName: v, s)
        case .label(let t, let i, _):
            return .label(title: t, systemName: i, s)
        case .button(let t, let c, _):
            return .button(title: t, children: c, s)
        case .stack(let a, let sp, let al, let c, _):
            return .stack(axis: a, spacing: sp, alignment: al,
                          children: c, s)
        case .zstack(let c, _): return .zstack(children: c, s)
        case .group(let c, _): return .group(children: c, s)
        case .scrollView(let a, let c, _):
            return .scrollView(axis: a, children: c, s)
        case .list(let c, _): return .list(children: c, s)
        case .form(let c, _): return .form(children: c, s)
        case .section(let h, let c, _):
            return .section(header: h, children: c, s)
        case .navigationStack(let c, _):
            return .navigationStack(children: c, s)
        case .spacer: return .spacer(s)
        case .divider: return .divider(s)
        case .toggle(let t, let on, _):
            return .toggle(title: t, isOn: on, s)
        case .textField(let p, let secure, _):
            return .textField(placeholder: p, isSecure: secure, s)
        case .progressView(let l, let v, _):
            return .progressView(label: l, value: v, s)
        case .slider(let v, _): return .slider(value: v, s)
        case .stepper(let t, _): return .stepper(title: t, s)
        case .picker(let t, let o, _):
            return .picker(title: t, options: o, s)
        case .color(let c, _): return .color(c, s)
        case .shape(let k, let r, _):
            return .shape(kind: k, cornerRadius: r, s)
        case .link(let t, _): return .link(title: t, s)
        case .unsupported(let n, let r, let c, _):
            return .unsupported(name: n, reason: r, children: c, s)
        case .empty: return .empty(s)
        }
    }
}

struct PreviewDocument: Equatable {
    /// 当前渲染的根名称（View 名或 #Preview 名称）。
    var rootName: String?
    /// 可切换的根：#Preview 块 + 当前文件的 View 结构体。
    var availableRoots: [String] = []
    var root: PreviewNode?
    /// 子集外/无法求值的每一处说明（去重）。
    var diagnostics: [String] = []

    var isEmpty: Bool { root == nil }
}

// MARK: - 源码结构提取（View 结构体 / #Preview / PreviewProvider）

struct PreviewViewDefinition {
    var name: String
    var bodySource: String
    /// 存储属性字面量默认值（@State/let/var 的字面量初始值）。
    var defaults: [String: String]
    /// 同结构体内的计算 View 属性（var header: some View { ... }）。
    var subviews: [String: String]
    var filePath: String
}

enum SwiftUIPreview {

    /// 文件里有没有可预览的东西（决定编辑器是否显示预览按钮）。
    static func hasPreviewable(content: String) -> Bool {
        if content.contains("#Preview") { return true }
        let masked = SwiftSourceMask.mask(content)
        let hasStruct = firstMatch(
            pattern: "\\bstruct\\s+[A-Za-z_][A-Za-z0-9_]*\\s*(?::[^{]*)?\\{",
            in: masked
        ) != nil
        let conformsToView = firstMatch(
            pattern: "[:,]\\s*View\\b|PreviewProvider", in: masked
        ) != nil
        return hasStruct && conformsToView
    }

    /// 为当前文件生成预览文档。projectFiles 提供跨文件自定义
    /// View 展开；selectedRoot 为 nil 时优先 #Preview，其次当前
    /// 文件第一个 View 结构体，再次 PreviewProvider。
    static func document(
        filePath: String,
        content: String,
        projectFiles: [ProjectFileSnapshot],
        selectedRoot: String? = nil
    ) -> PreviewDocument {
        let registry = viewRegistry(
            projectFiles: projectFiles,
            currentPath: filePath,
            currentContent: content
        )
        let previews = previewBlocks(in: content)
        let currentViews = viewDefinitions(
            in: content, filePath: filePath
        ).map(\.name)
        var roots: [String] = []
        for name in previews.map(\.name) + currentViews
        where !roots.contains(name) {
            roots.append(name)
        }

        let parser = PreviewParser(registry: registry)
        var rootName: String?
        var nodes: [PreviewNode] = []

        if let selectedRoot,
           let block = previews.first(where: { $0.name == selectedRoot }) {
            rootName = block.name
            nodes = parser.parseViewList(source: block.source)
        } else if let selectedRoot,
                  let definition = registry[selectedRoot] {
            rootName = selectedRoot
            nodes = [parser.expand(definition: definition, overrides: [:])]
        } else if let block = previews.first {
            rootName = block.name
            nodes = parser.parseViewList(source: block.source)
        } else if let first = currentViews.first,
                  let definition = registry[first] {
            rootName = first
            nodes = [parser.expand(definition: definition, overrides: [:])]
        } else if let provider = previewProviderSource(in: content) {
            rootName = "PreviewProvider"
            nodes = parser.parseViewList(source: provider)
            if !roots.contains("PreviewProvider") {
                roots.append("PreviewProvider")
            }
        }

        var diagnostics = parser.diagnostics
        if nodes.isEmpty {
            diagnostics.append(
                "当前文件没有找到 View 结构体、#Preview 或 PreviewProvider，"
                + "无可预览内容。"
            )
            return PreviewDocument(
                rootName: nil, availableRoots: roots,
                root: nil, diagnostics: diagnostics
            )
        }
        let root = nodes.count == 1
            ? nodes[0]
            : PreviewNode.group(children: nodes, PreviewStyle())
        return PreviewDocument(
            rootName: rootName, availableRoots: roots,
            root: root, diagnostics: diagnostics
        )
    }

    // MARK: 注册表

    static func viewRegistry(
        projectFiles: [ProjectFileSnapshot],
        currentPath: String,
        currentContent: String
    ) -> [String: PreviewViewDefinition] {
        var registry: [String: PreviewViewDefinition] = [:]
        // 先放其它文件，当前文件最后覆盖（同名以当前文件为准）。
        for file in projectFiles
        where file.path != currentPath
            && SymbolIndex.isSwiftPath(file.path) {
            for definition in viewDefinitions(
                in: file.content, filePath: file.path
            ) where registry[definition.name] == nil {
                registry[definition.name] = definition
            }
        }
        for definition in viewDefinitions(
            in: currentContent, filePath: currentPath
        ) {
            registry[definition.name] = definition
        }
        return registry
    }

    /// 文件中全部 View 结构体定义（含 body 源码与字面量默认值）。
    static func viewDefinitions(
        in content: String, filePath: String
    ) -> [PreviewViewDefinition] {
        var definitions: [PreviewViewDefinition] = []
        for structure in structs(in: content) {
            let computed = computedViews(in: structure.body)
            guard let body = computed.first(where: { $0.name == "body" })
            else { continue }
            let inheritanceWords = structure.inheritance
                .split { !$0.isLetter && $0 != "_" }
                .map(String.init)
            guard inheritanceWords.contains("View")
                || structure.body.contains("some View")
            else { continue }
            var subviews: [String: String] = [:]
            for view in computed where view.name != "body" {
                subviews[view.name] = view.source
            }
            definitions.append(PreviewViewDefinition(
                name: structure.name,
                bodySource: body.source,
                defaults: literalDefaults(
                    in: structure.body, excluding: computed.map(\.range)
                ),
                subviews: subviews,
                filePath: filePath
            ))
        }
        return definitions
    }

    struct StructDecl {
        var name: String
        var inheritance: String
        var body: String
    }

    static func structs(in content: String) -> [StructDecl] {
        let masked = SwiftSourceMask.mask(content)
        let nsMasked = masked as NSString
        let pattern = "\\bstruct\\s+([A-Za-z_][A-Za-z0-9_]*)"
            + "\\s*(?:<[^>{}]*>)?\\s*(?::([^{]*))?\\{"
        guard let regex = try? NSRegularExpression(pattern: pattern)
        else { return [] }
        var result: [StructDecl] = []
        let full = NSRange(location: 0, length: nsMasked.length)
        regex.enumerateMatches(in: masked, range: full) { match, _, _ in
            guard let match else { return }
            let name = nsMasked.substring(with: match.range(at: 1))
            var inheritance = ""
            if match.numberOfRanges > 2,
               match.range(at: 2).location != NSNotFound {
                inheritance = nsMasked.substring(with: match.range(at: 2))
            }
            // { 是匹配的最后一个字符。
            let braceOffset = match.range.location + match.range.length - 1
            guard let body = braceContent(
                in: content, openBraceUTF16Offset: braceOffset
            ) else { return }
            result.append(StructDecl(
                name: name, inheritance: inheritance, body: body
            ))
        }
        return result
    }

    struct ComputedView {
        var name: String
        var source: String
        /// 在结构体 body 中的 UTF-16 区间（算默认值时排除）。
        var range: NSRange
    }

    static func computedViews(in structBody: String) -> [ComputedView] {
        let masked = SwiftSourceMask.mask(structBody)
        let nsMasked = masked as NSString
        // var body: some View { / static var previews: some View {
        // 也兼容 var body: some View { 前有 @ViewBuilder 等属性。
        let pattern = "\\bvar\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*:\\s*some\\s+View\\s*\\{"
        guard let regex = try? NSRegularExpression(pattern: pattern)
        else { return [] }
        var result: [ComputedView] = []
        let full = NSRange(location: 0, length: nsMasked.length)
        regex.enumerateMatches(in: masked, range: full) { match, _, _ in
            guard let match else { return }
            let braceOffset = match.range.location + match.range.length - 1
            guard let source = braceContent(
                in: structBody, openBraceUTF16Offset: braceOffset
            ) else { return }
            result.append(ComputedView(
                name: nsMasked.substring(with: match.range(at: 1)),
                source: source,
                range: NSRange(
                    location: match.range.location,
                    length: braceOffset - match.range.location
                        + (source as NSString).length + 2
                )
            ))
        }
        return result
    }

    /// #Preview { ... } / #Preview("名称") { ... } 块。
    static func previewBlocks(
        in content: String
    ) -> [(name: String, source: String)] {
        let masked = SwiftSourceMask.mask(content)
        let nsMasked = masked as NSString
        let nsContent = content as NSString
        guard let regex = try? NSRegularExpression(pattern: "#Preview\\b")
        else { return [] }
        var result: [(name: String, source: String)] = []
        let full = NSRange(location: 0, length: nsMasked.length)
        regex.enumerateMatches(in: masked, range: full) { match, _, _ in
            guard let match else { return }
            // 找 #Preview 之后第一个 {（参数里一般没有闭包）。
            let search = NSRange(
                location: match.range.location + match.range.length,
                length: nsMasked.length
                    - match.range.location - match.range.length
            )
            let brace = nsMasked.range(of: "{", range: search)
            guard brace.location != NSNotFound,
                  let source = braceContent(
                      in: content, openBraceUTF16Offset: brace.location
                  ) else { return }
            // 名称：#Preview 与 { 之间的第一个字符串字面量。
            let between = nsContent.substring(with: NSRange(
                location: match.range.location,
                length: brace.location - match.range.location
            ))
            var name = "#Preview"
            if let nameMatch = firstMatch(
                pattern: "\"([^\"]+)\"", in: between
            ), nameMatch.numberOfRanges > 1 {
                name = (between as NSString)
                    .substring(with: nameMatch.range(at: 1))
            }
            if result.contains(where: { $0.name == name }) {
                name = "\(name) \(result.count + 1)"
            }
            result.append((name: name, source: source))
        }
        return result
    }

    static func previewProviderSource(in content: String) -> String? {
        for structure in structs(in: content)
        where structure.inheritance.contains("PreviewProvider") {
            if let previews = computedViews(in: structure.body)
                .first(where: { $0.name == "previews" }) {
                return previews.source
            }
        }
        return nil
    }

    /// 存储属性字面量默认值：let/var 名 (: 类型)? = 字面量。
    /// 排除计算 View 区间，避免把 body 里的局部变量算进来。
    static func literalDefaults(
        in structBody: String, excluding ranges: [NSRange]
    ) -> [String: String] {
        let scrubbed = NSMutableString(string: structBody)
        for range in ranges.sorted(by: { $0.location > $1.location }) {
            let safe = NSRange(
                location: min(range.location, scrubbed.length),
                length: min(
                    range.length,
                    max(0, scrubbed.length - range.location)
                )
            )
            if safe.length > 0 {
                scrubbed.replaceCharacters(
                    in: safe,
                    with: String(
                        repeating: " ", count: safe.length
                    )
                )
            }
        }
        let text = scrubbed as String
        let nsText = text as NSString
        let pattern = "(?:@\\w+(?:\\([^)]*\\))?\\s*)*"
            + "(?:private\\s+|public\\s+|internal\\s+|fileprivate\\s+"
            + "|static\\s+|final\\s+|lazy\\s+)*"
            + "(?:let|var)\\s+([A-Za-z_][A-Za-z0-9_]*)"
            + "\\s*(?::[^=\\n{]+)?=\\s*"
            + "(\"[^\"]*\"|-?\\d+(?:\\.\\d+)?|true|false)"
        guard let regex = try? NSRegularExpression(pattern: pattern)
        else { return [:] }
        var defaults: [String: String] = [:]
        let full = NSRange(location: 0, length: nsText.length)
        regex.enumerateMatches(in: text, range: full) { match, _, _ in
            guard let match else { return }
            let name = nsText.substring(with: match.range(at: 1))
            var value = nsText.substring(with: match.range(at: 2))
            if value.hasPrefix("\""), value.hasSuffix("\""),
               value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            if defaults[name] == nil {
                defaults[name] = value
            }
        }
        return defaults
    }

    /// 从 openBrace 处做花括号配平（跳过注释与字符串），
    /// 返回括号内源码。找不到配平返回 nil。
    static func braceContent(
        in content: String, openBraceUTF16Offset: Int
    ) -> String? {
        let units = Array(content.utf16)
        guard openBraceUTF16Offset >= 0,
              openBraceUTF16Offset < units.count,
              units[openBraceUTF16Offset] == 0x7B else { return nil }
        var depth = 0
        var i = openBraceUTF16Offset
        while i < units.count {
            let c = units[i]
            if c == 0x2F, i + 1 < units.count, units[i + 1] == 0x2F {
                while i < units.count, units[i] != 0x0A { i += 1 }
                continue
            }
            if c == 0x2F, i + 1 < units.count, units[i + 1] == 0x2A {
                var commentDepth = 1
                i += 2
                while i < units.count, commentDepth > 0 {
                    if units[i] == 0x2F, i + 1 < units.count,
                       units[i + 1] == 0x2A {
                        commentDepth += 1
                        i += 2
                    } else if units[i] == 0x2A, i + 1 < units.count,
                              units[i + 1] == 0x2F {
                        commentDepth -= 1
                        i += 2
                    } else {
                        i += 1
                    }
                }
                continue
            }
            if c == 0x22 { // 字符串整体跳过（插值里的括号不计数）
                let multiline = i + 2 < units.count
                    && units[i + 1] == 0x22 && units[i + 2] == 0x22
                i += multiline ? 3 : 1
                while i < units.count {
                    if units[i] == 0x5C {
                        i += 2
                        continue
                    }
                    if units[i] == 0x22 {
                        if multiline {
                            if i + 2 < units.count,
                               units[i + 1] == 0x22,
                               units[i + 2] == 0x22 {
                                i += 3
                                break
                            }
                        } else {
                            i += 1
                            break
                        }
                    }
                    if units[i] == 0x0A, !multiline { break }
                    i += 1
                }
                continue
            }
            if c == 0x7B { depth += 1 }
            if c == 0x7D {
                depth -= 1
                if depth == 0 {
                    let inner = units[(openBraceUTF16Offset + 1)..<i]
                    return String(decoding: Array(inner), as: UTF16.self)
                }
            }
            i += 1
        }
        return nil
    }

    static func firstMatch(
        pattern: String, in text: String
    ) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern)
        else { return nil }
        return regex.firstMatch(
            in: text,
            range: NSRange(location: 0, length: (text as NSString).length)
        )
    }
}

// MARK: - 分词

enum PreviewToken: Equatable {
    case ident(String)
    /// 字符串内容：转义已还原，插值保留为 \(表达式) 待求值。
    case string(String)
    case number(Double)
    case symbol(String)
    case newline
}

enum PreviewTokenizer {
    static func tokenize(_ source: String) -> [PreviewToken] {
        var tokens: [PreviewToken] = []
        let chars = Array(source)
        var i = 0

        func peek(_ ahead: Int = 0) -> Character? {
            let index = i + ahead
            return index < chars.count ? chars[index] : nil
        }

        while i < chars.count {
            let c = chars[i]
            if c == "\n" {
                tokens.append(.newline)
                i += 1
                continue
            }
            if c == " " || c == "\t" || c == "\r" {
                i += 1
                continue
            }
            // 注释
            if c == "/", peek(1) == "/" {
                while i < chars.count, chars[i] != "\n" { i += 1 }
                continue
            }
            if c == "/", peek(1) == "*" {
                var depth = 1
                i += 2
                while i < chars.count, depth > 0 {
                    if chars[i] == "/", peek(1) == "*" {
                        depth += 1
                        i += 2
                    } else if chars[i] == "*", peek(1) == "/" {
                        depth -= 1
                        i += 2
                    } else {
                        if chars[i] == "\n" { tokens.append(.newline) }
                        i += 1
                    }
                }
                continue
            }
            // 字符串（含多行与原始字符串的常见形态）
            var hashCount = 0
            var quoteIndex = i
            if c == "#" {
                var j = i
                while j < chars.count, chars[j] == "#" { j += 1 }
                if j < chars.count, chars[j] == "\"" {
                    hashCount = j - i
                    quoteIndex = j
                }
            }
            if chars[quoteIndex] == "\"" {
                let multiline = quoteIndex + 2 < chars.count
                    && chars[quoteIndex + 1] == "\""
                    && chars[quoteIndex + 2] == "\""
                var j = quoteIndex + (multiline ? 3 : 1)
                var value = ""
                while j < chars.count {
                    let ch = chars[j]
                    if ch == "\\" {
                        // 插值 \(...) 原样保留；转义还原常见几个。
                        var k = j + 1
                        var hashes = 0
                        while k < chars.count, chars[k] == "#" {
                            hashes += 1
                            k += 1
                        }
                        if k < chars.count, chars[k] == "(",
                           hashes == hashCount {
                            var depth = 0
                            var inner = ""
                            var m = k
                            while m < chars.count {
                                if chars[m] == "(" { depth += 1 }
                                if chars[m] == ")" {
                                    depth -= 1
                                    if depth == 0 { break }
                                }
                                if m > k { inner.append(chars[m]) }
                                m += 1
                            }
                            value += "\\(\(inner))"
                            j = min(m + 1, chars.count)
                            continue
                        }
                        if j + 1 < chars.count {
                            switch chars[j + 1] {
                            case "n": value.append("\n")
                            case "t": value.append("\t")
                            case "\"": value.append("\"")
                            case "\\": value.append("\\")
                            default: value.append(chars[j + 1])
                            }
                            j += 2
                            continue
                        }
                        j += 1
                        continue
                    }
                    if ch == "\"" {
                        if multiline {
                            if j + 2 < chars.count,
                               chars[j + 1] == "\"", chars[j + 2] == "\"" {
                                j += 3 + hashCount
                                break
                            }
                        } else {
                            j += 1 + hashCount
                            break
                        }
                    }
                    if ch == "\n", !multiline { break }
                    value.append(ch)
                    j += 1
                }
                if multiline {
                    value = value.trimmingCharacters(
                        in: CharacterSet(charactersIn: "\n")
                    )
                }
                tokens.append(.string(value))
                i = j
                continue
            }
            // 数字
            if c.isNumber {
                var text = ""
                var seenDot = false
                while i < chars.count {
                    let ch = chars[i]
                    if ch.isNumber || ch == "_" {
                        text.append(ch)
                        i += 1
                    } else if ch == ".", !seenDot,
                              let next = peek(1), next.isNumber {
                        seenDot = true
                        text.append(ch)
                        i += 1
                    } else {
                        break
                    }
                }
                let cleaned = text.replacingOccurrences(of: "_", with: "")
                tokens.append(.number(Double(cleaned) ?? 0))
                continue
            }
            // 标识符（$绑定、@属性、#宏、`关键字` 一并收）
            if c.isLetter || c == "_" || c == "$" || c == "@"
                || c == "#" || c == "`" {
                var text = ""
                if c == "$" || c == "@" || c == "#" || c == "`" {
                    text.append(c)
                    i += 1
                }
                while i < chars.count,
                      chars[i].isLetter || chars[i].isNumber
                        || chars[i] == "_" {
                    text.append(chars[i])
                    i += 1
                }
                if text.hasSuffix("`") || (text.hasPrefix("`")
                    && i < chars.count && chars[i] == "`") {
                    i += 1
                    text = text.replacingOccurrences(of: "`", with: "")
                }
                if text == "$" || text == "@" || text == "#" {
                    tokens.append(.symbol(text))
                } else {
                    tokens.append(.ident(text))
                }
                continue
            }
            // 多字符符号
            let three = String(chars[i..<min(i + 3, chars.count)])
            let two = String(chars[i..<min(i + 2, chars.count)])
            if three == "..." || three == "..<" {
                tokens.append(.symbol(three))
                i += 3
                continue
            }
            if ["->", "==", "!=", ">=", "<=", "&&", "||", "+=", "-=",
                "??", "?.", "*=", "/="].contains(two) {
                tokens.append(.symbol(two))
                i += 2
                continue
            }
            tokens.append(.symbol(String(c)))
            i += 1
        }
        return tokens
    }
}

// MARK: - 解释器

final class PreviewParser {
    private(set) var diagnostics: [String] = []
    private let registry: [String: PreviewViewDefinition]
    private var tokens: [PreviewToken] = []
    private var pos = 0
    private var env: [String: String] = [:]
    private var subviews: [String: String] = [:]
    private var expansionStack: [String] = []

    init(registry: [String: PreviewViewDefinition]) {
        self.registry = registry
    }

    private init(
        registry: [String: PreviewViewDefinition],
        env: [String: String],
        subviews: [String: String],
        expansionStack: [String],
        diagnostics: [String]
    ) {
        self.registry = registry
        self.env = env
        self.subviews = subviews
        self.expansionStack = expansionStack
        self.diagnostics = diagnostics
    }

    func diagnose(_ message: String) {
        if !diagnostics.contains(message) {
            diagnostics.append(message)
        }
    }

    /// 解析一段 ViewBuilder 源码为节点列表。
    func parseViewList(source: String) -> [PreviewNode] {
        tokens = PreviewTokenizer.tokenize(source)
        pos = 0
        return parseStatements()
    }

    /// 展开项目内自定义 View（带字面量参数覆盖默认值）。
    func expand(
        definition: PreviewViewDefinition,
        overrides: [String: String]
    ) -> PreviewNode {
        if expansionStack.contains(definition.name) {
            diagnose("自定义 View \(definition.name) 递归引用自身，"
                + "已停止展开。")
            return .unsupported(
                name: definition.name, reason: "递归引用，未展开",
                children: [], PreviewStyle()
            )
        }
        if expansionStack.count >= 12 {
            diagnose("自定义 View 展开超过 12 层，已停止。")
            return .unsupported(
                name: definition.name, reason: "展开层数过深",
                children: [], PreviewStyle()
            )
        }
        var mergedEnv = definition.defaults
        for (key, value) in overrides { mergedEnv[key] = value }
        let child = PreviewParser(
            registry: registry,
            env: mergedEnv,
            subviews: definition.subviews,
            expansionStack: expansionStack + [definition.name],
            diagnostics: diagnostics
        )
        let nodes = child.parseViewList(source: definition.bodySource)
        diagnostics = child.diagnostics
        if nodes.isEmpty { return .empty(PreviewStyle()) }
        if nodes.count == 1 { return nodes[0] }
        return .group(children: nodes, PreviewStyle())
    }

    // MARK: token 游标

    private var current: PreviewToken? {
        pos < tokens.count ? tokens[pos] : nil
    }

    private func peek(_ ahead: Int = 1) -> PreviewToken? {
        let index = pos + ahead
        return index < tokens.count ? tokens[index] : nil
    }

    @discardableResult
    private func advance() -> PreviewToken? {
        defer { pos += 1 }
        return current
    }

    private func skipNewlines() {
        while current == .newline { pos += 1 }
    }

    private func isSymbol(_ symbol: String, at token: PreviewToken?) -> Bool {
        token == .symbol(symbol)
    }

    // MARK: 语句列表

    private func parseStatements() -> [PreviewNode] {
        var nodes: [PreviewNode] = []
        while true {
            skipNewlines()
            if current == nil || isSymbol("}", at: current) { break }
            if isSymbol(";", at: current) {
                pos += 1
                continue
            }
            if case .ident(let keyword) = current {
                switch keyword {
                case "let", "var":
                    parseBinding()
                    continue
                case "if":
                    nodes.append(contentsOf: parseIf())
                    continue
                case "return":
                    pos += 1
                    if let node = parseViewExpr() { nodes.append(node) }
                    continue
                case "switch", "for", "while", "do":
                    diagnose("\(keyword) 语句不在预览子集内，已跳过。")
                    skipStatement()
                    nodes.append(.unsupported(
                        name: keyword, reason: "不在预览子集内",
                        children: [], PreviewStyle()
                    ))
                    continue
                default:
                    break
                }
                if keyword.hasPrefix("@") {
                    pos += 1
                    continue
                }
            }
            let before = pos
            if let node = parseViewExpr() {
                nodes.append(node)
            } else {
                diagnose("有一段源码无法解析，已跳过。")
                skipToNewline()
                if pos == before { pos += 1 }
            }
        }
        return nodes
    }

    /// let/var 绑定：字面量进 env，其余跳过整句。
    private func parseBinding() {
        pos += 1 // let/var
        skipNewlines()
        var name: String?
        if case .ident(let ident) = current {
            name = ident
            pos += 1
        }
        // 跳到 = 或行尾
        var depth = 0
        while let token = current {
            if depth == 0, token == .newline || isSymbol("}", at: token) {
                return
            }
            if depth == 0, isSymbol("=", at: token) {
                pos += 1
                break
            }
            depth += bracketDelta(token)
            pos += 1
        }
        skipNewlines()
        if let name, let literal = parseLiteralValue() {
            env[name] = literal
        }
        skipToNewline()
    }

    /// 字面量求值：字符串/数字/布尔/已知变量/负数。失败返回 nil。
    private func parseLiteralValue() -> String? {
        switch current {
        case .string(let value):
            pos += 1
            return resolveInterpolation(value)
        case .number(let value):
            pos += 1
            return Self.formatNumber(value)
        case .symbol("-"):
            if case .number(let value) = peek() {
                pos += 2
                return Self.formatNumber(-value)
            }
            return nil
        case .ident(let ident):
            if ident == "true" || ident == "false" {
                pos += 1
                return ident
            }
            if let known = env[ident] {
                pos += 1
                return known
            }
            return nil
        default:
            return nil
        }
    }

    private func parseIf() -> [PreviewNode] {
        pos += 1 // if
        // 条件：收集到深度 0 的 {
        var condition: [PreviewToken] = []
        var depth = 0
        while let token = current {
            if depth == 0, isSymbol("{", at: token) { break }
            if depth == 0, token == .newline,
               !condition.isEmpty,
               !isSymbol("{", at: peekSkippingNewlines()) {
                break
            }
            depth += bracketDelta(token)
            if token != .newline { condition.append(token) }
            pos += 1
        }
        let thenNodes = parseClosureChildren().children
        var elseNodes: [PreviewNode] = []
        let saved = pos
        skipNewlines()
        if current == .ident("else") {
            pos += 1
            skipNewlines()
            if current == .ident("if") {
                elseNodes = parseIf()
            } else {
                elseNodes = parseClosureChildren().children
            }
        } else {
            pos = saved
        }
        // 条件是字面量/已知布尔变量时真求值，否则渲染 if 分支并标注。
        if condition.count == 1, case .ident(let name) = condition[0] {
            let value = name == "true" ? "true"
                : name == "false" ? "false" : env[name]
            if value == "true" { return thenNodes }
            if value == "false" { return elseNodes }
        }
        diagnose("条件分支无法求值，仅渲染 if 分支（else 分支未渲染）。")
        return thenNodes
    }

    private func peekSkippingNewlines() -> PreviewToken? {
        var index = pos
        while index < tokens.count, tokens[index] == .newline {
            index += 1
        }
        return index < tokens.count ? tokens[index] : nil
    }

    private func bracketDelta(_ token: PreviewToken) -> Int {
        switch token {
        case .symbol("("), .symbol("["), .symbol("{"): return 1
        case .symbol(")"), .symbol("]"), .symbol("}"): return -1
        default: return 0
        }
    }

    private func skipToNewline() {
        var depth = 0
        while let token = current {
            if depth == 0, token == .newline { return }
            if depth == 0, isSymbol("}", at: token) { return }
            depth += bracketDelta(token)
            if depth < 0 { return }
            pos += 1
        }
    }

    private func skipStatement() {
        // 跳到语句的 { ... } 块结束，或行尾。
        var depth = 0
        var sawBrace = false
        while let token = current {
            if depth == 0, !sawBrace, token == .newline { return }
            if isSymbol("{", at: token) { sawBrace = true }
            depth += bracketDelta(token)
            pos += 1
            if sawBrace, depth == 0 { return }
            if depth < 0 { return }
        }
    }

    // MARK: 闭包

    /// 当前是 { 时解析闭包体（处理 `item in` 参数），返回子节点。
    private func parseClosureChildren()
        -> (children: [PreviewNode], params: [String])
    {
        skipNewlines()
        guard isSymbol("{", at: current) else { return ([], []) }
        pos += 1
        let params = consumeClosureParams()
        let children = parseStatements()
        skipNewlines()
        if isSymbol("}", at: current) { pos += 1 }
        return (children, params)
    }

    private func consumeClosureParams() -> [String] {
        // 形如 `item in` / `(key, value) in` / `_ in`，且 in 在行尾前。
        var index = pos
        var params: [String] = []
        var scanned = 0
        while index < tokens.count, scanned < 12 {
            switch tokens[index] {
            case .ident("in"):
                pos = index + 1
                return params
            case .ident(let name):
                params.append(name)
            case .symbol(","), .symbol("("), .symbol(")"),
                 .symbol(":"), .symbol("_"):
                break
            default:
                return []
            }
            index += 1
            scanned += 1
        }
        return []
    }

    /// 把闭包原样收走（动作闭包不解释），返回内部 token。
    private func captureClosureTokens() -> [PreviewToken]? {
        skipNewlines()
        guard isSymbol("{", at: current) else { return nil }
        pos += 1
        var depth = 1
        var captured: [PreviewToken] = []
        while let token = current {
            if isSymbol("{", at: token) { depth += 1 }
            if isSymbol("}", at: token) {
                depth -= 1
                if depth == 0 {
                    pos += 1
                    return captured
                }
            }
            captured.append(token)
            pos += 1
        }
        return captured
    }

    /// 解释一段已捕获的闭包 token（可带额外 env，如 ForEach 元素）。
    private func interpretClosure(
        _ captured: [PreviewToken], extraEnv: [String: String] = [:]
    ) -> [PreviewNode] {
        var mergedEnv = env
        for (key, value) in extraEnv { mergedEnv[key] = value }
        let child = PreviewParser(
            registry: registry, env: mergedEnv, subviews: subviews,
            expansionStack: expansionStack, diagnostics: diagnostics
        )
        child.tokens = captured
        child.pos = 0
        _ = child.consumeClosureParams()
        let nodes = child.parseStatements()
        diagnostics = child.diagnostics
        return nodes
    }

    private func closureParams(
        in captured: [PreviewToken]
    ) -> [String] {
        let probe = PreviewParser(
            registry: registry, env: env, subviews: subviews,
            expansionStack: expansionStack, diagnostics: diagnostics
        )
        probe.tokens = captured
        probe.pos = 0
        return probe.consumeClosureParams()
    }

    // MARK: 参数

    enum ArgValue {
        case string(String)
        case number(Double)
        case bool(Bool)
        case ident(String)      // .red / Color.red / leading / infinity
        case binding(String)    // $count
        case color(PreviewColor)
        case view(PreviewNode)
        case closure([PreviewToken])
        case range(Int, Int, Bool)
        case array([String])
        case call(String, [Arg])
        case unknown
    }

    struct Arg {
        var label: String?
        var value: ArgValue
    }

    /// 当前是 ( 时解析参数表。
    private func parseArguments() -> [Arg] {
        guard isSymbol("(", at: current) else { return [] }
        pos += 1
        var args: [Arg] = []
        while true {
            skipNewlines()
            if current == nil { break }
            if isSymbol(")", at: current) {
                pos += 1
                break
            }
            var label: String?
            if case .ident(let name) = current,
               isSymbol(":", at: peek()) {
                label = name
                pos += 2
                skipNewlines()
            }
            let value = parseArgumentValue()
            args.append(Arg(label: label, value: value))
            skipNewlines()
            if isSymbol(",", at: current) {
                pos += 1
                continue
            }
            if isSymbol(")", at: current) {
                pos += 1
                break
            }
            if current == nil { break }
            // 残余 token（运算符表达式等）跳到逗号或右括号。
            skipToArgumentBoundary()
            skipNewlines()
            if isSymbol(",", at: current) {
                pos += 1
                continue
            }
            if isSymbol(")", at: current) {
                pos += 1
                break
            }
        }
        return args
    }

    private func skipToArgumentBoundary() {
        var depth = 0
        while let token = current {
            if depth == 0,
               isSymbol(",", at: token) || isSymbol(")", at: token) {
                return
            }
            depth += bracketDelta(token)
            if depth < 0 { return }
            pos += 1
        }
    }

    private func parseArgumentValue() -> ArgValue {
        skipNewlines()
        switch current {
        case .string(let value):
            pos += 1
            // "a" + "b" 字面量拼接
            var combined = value
            while isSymbol("+", at: current),
                  case .string(let next) = peek() {
                combined += next
                pos += 2
            }
            return .string(combined)
        case .number(let value):
            pos += 1
            if isSymbol("..<", at: current) || isSymbol("...", at: current) {
                let closed = isSymbol("...", at: current)
                pos += 1
                if case .number(let end) = current {
                    pos += 1
                    return .range(Int(value), Int(end), closed)
                }
                return .unknown
            }
            return .number(value)
        case .symbol("-"):
            if case .number(let value) = peek() {
                pos += 2
                return .number(-value)
            }
            pos += 1
            return .unknown
        case .symbol("."):
            // .red / .largeTitle / .infinity
            var name = ""
            while isSymbol(".", at: current),
                  case .ident(let part) = peek() {
                name += "." + part
                pos += 2
            }
            if name.isEmpty { return .unknown }
            // .system(size:weight:) / .red.opacity(0.5)
            if isSymbol("(", at: current) {
                return .call(name, parseArguments())
            }
            return .ident(name)
        case .symbol("{"):
            if let captured = captureClosureTokens() {
                return .closure(captured)
            }
            return .unknown
        case .symbol("["):
            return parseArrayLiteral()
        case .symbol("("):
            pos += 1
            let inner = parseArgumentValue()
            skipToArgumentBoundary()
            if isSymbol(")", at: current) { pos += 1 }
            return inner
        case .ident(let name):
            if name == "true" || name == "false" {
                pos += 1
                return .bool(name == "true")
            }
            if name.hasPrefix("$") {
                pos += 1
                return .binding(String(name.dropFirst()))
            }
            // Color(red:green:blue:) / Color(.systemBlue)
            if name == "Color", isSymbol("(", at: peek()) {
                pos += 1
                let args = parseArguments()
                if let color = colorFromArguments(args) {
                    return .color(color)
                }
                return .unknown
            }
            // 已知 View / 自定义 View 作为参数（如 header: Text("x")）
            if isViewName(name),
               isSymbol("(", at: peek()) || isSymbol("{", at: peek()) {
                if let node = parseViewExpr() {
                    return .view(node)
                }
                return .unknown
            }
            // 点链：Color.red / Font.title / alignment.leading
            var chain = name
            pos += 1
            while isSymbol(".", at: current),
                  case .ident(let part) = peek() {
                chain += "." + part
                pos += 2
            }
            if isSymbol("(", at: current) {
                return .call(chain, parseArguments())
            }
            return .ident(chain)
        default:
            if current != nil { pos += 1 }
            return .unknown
        }
    }

    private func parseArrayLiteral() -> ArgValue {
        pos += 1 // [
        var elements: [String] = []
        var depth = 1
        while let token = current, depth > 0 {
            switch token {
            case .symbol("["): depth += 1
            case .symbol("]"): depth -= 1
            case .string(let value) where depth == 1:
                elements.append(resolveInterpolation(value))
            case .number(let value) where depth == 1:
                elements.append(Self.formatNumber(value))
            case .ident(let name) where depth == 1:
                if let known = env[name] { elements.append(known) }
            default:
                break
            }
            pos += 1
        }
        return .array(elements)
    }

    private func colorFromArguments(_ args: [Arg]) -> PreviewColor? {
        func component(_ label: String) -> Double? {
            for arg in args where arg.label == label {
                if case .number(let value) = arg.value { return value }
            }
            return nil
        }
        if let red = component("red"), let green = component("green"),
           let blue = component("blue") {
            return .rgb(
                red: red, green: green, blue: blue,
                opacity: component("opacity") ?? 1
            )
        }
        for arg in args {
            if case .ident(let name) = arg.value {
                return .named(String(name.drop(while: { $0 == "." })))
            }
        }
        return nil
    }

    // MARK: 视图表达式

    private func isViewName(_ name: String) -> Bool {
        Self.knownViews.contains(name) || registry[name] != nil
            || subviews[name] != nil
    }

    func parseViewExpr() -> PreviewNode? {
        guard var node = parsePrimary() else { return nil }
        // 修饰符链：.name(args) / .name { }，可跨行（下一行以 . 开头）
        while true {
            let saved = pos
            skipNewlines()
            guard isSymbol(".", at: current),
                  case .ident(let modifier) = peek() else {
                pos = saved
                break
            }
            pos += 2
            skipNewlines()
            var args: [Arg] = []
            if isSymbol("(", at: current) {
                args = parseArguments()
            }
            var closure: [PreviewToken]?
            let beforeClosure = pos
            skipNewlines()
            if isSymbol("{", at: current) {
                closure = captureClosureTokens()
            } else {
                pos = beforeClosure
            }
            node = applyModifier(
                node, name: modifier, args: args, closure: closure
            )
        }
        return node
    }

    private func parsePrimary() -> PreviewNode? {
        skipNewlines()
        switch current {
        case .symbol("("):
            pos += 1
            let node = parseViewExpr()
            skipNewlines()
            if isSymbol(")", at: current) { pos += 1 }
            return node
        case .symbol("."):
            // .red 这类隐式成员作为视图（多为颜色）
            if case .ident(let name) = peek() {
                pos += 2
                if Self.colorNames.contains(name) {
                    return .color(.named(name), PreviewStyle())
                }
                diagnose(".\(name) 不在预览子集内。")
                return .unsupported(
                    name: ".\(name)", reason: "不在预览子集内",
                    children: [], PreviewStyle()
                )
            }
            return nil
        case .string(let value):
            pos += 1
            return .text(resolveInterpolation(value), PreviewStyle())
        case .ident(let name):
            return parseNamedView(name)
        default:
            return nil
        }
    }

    /// 尾随闭包：{ ... } 以及随后的 label: { ... } / header: { ... }。
    private func parseTrailingClosures()
        -> (main: [PreviewToken]?, labeled: [String: [PreviewToken]])
    {
        var main: [PreviewToken]?
        var labeled: [String: [PreviewToken]] = [:]
        let saved = pos
        skipNewlines()
        if isSymbol("{", at: current) {
            main = captureClosureTokens()
        } else {
            pos = saved
            return (nil, labeled)
        }
        while true {
            let beforeLabel = pos
            skipNewlines()
            if case .ident(let label) = current,
               isSymbol(":", at: peek()) {
                pos += 2
                skipNewlines()
                if isSymbol("{", at: current) {
                    labeled[label] = captureClosureTokens()
                    continue
                }
            }
            pos = beforeLabel
            break
        }
        return (main, labeled)
    }

    private func children(
        from trailing: (main: [PreviewToken]?,
                        labeled: [String: [PreviewToken]]),
        args: [Arg] = []
    ) -> [PreviewNode] {
        if let main = trailing.main {
            return interpretClosure(main)
        }
        for arg in args where arg.label == "content" || arg.label == nil {
            if case .closure(let captured) = arg.value {
                return interpretClosure(captured)
            }
        }
        return []
    }
}

// MARK: - 已知视图 / 修饰符 / 求值辅助

extension PreviewParser {

    static let knownViews: Set<String> = [
        "VStack", "HStack", "ZStack", "LazyVStack", "LazyHStack",
        "LazyVGrid", "LazyHGrid", "Group", "Text", "Image", "Label",
        "Button", "Toggle", "TextField", "SecureField", "Picker",
        "Slider", "Stepper", "ProgressView", "Spacer", "Divider",
        "ScrollView", "List", "Form", "Section", "NavigationStack",
        "NavigationView", "NavigationLink", "TabView", "ForEach",
        "GeometryReader", "Color", "RoundedRectangle", "Circle",
        "Capsule", "Rectangle", "Ellipse", "Link", "EmptyView",
        "AnyView", "ViewThatFits", "Menu", "DisclosureGroup",
        "ContentUnavailableView", "Gauge", "DatePicker",
    ]

    static let colorNames: Set<String> = [
        "red", "orange", "yellow", "green", "mint", "teal", "cyan",
        "blue", "indigo", "purple", "pink", "brown", "gray", "black",
        "white", "clear", "primary", "secondary", "accentColor",
    ]

    private func arg(
        _ args: [Arg], label: String
    ) -> ArgValue? {
        args.first(where: { $0.label == label })?.value
    }

    private func firstUnlabeled(_ args: [Arg]) -> ArgValue? {
        args.first(where: { $0.label == nil })?.value
    }

    private func stringValue(_ value: ArgValue?) -> String? {
        switch value {
        case .string(let raw): return resolveInterpolation(raw)
        case .ident(let name):
            if let known = env[name] { return known }
            return nil
        case .number(let number): return Self.formatNumber(number)
        default: return nil
        }
    }

    private func numberValue(_ value: ArgValue?) -> Double? {
        switch value {
        case .number(let number): return number
        case .ident(let name):
            if name.hasSuffix("infinity") { return .infinity }
            if let known = env[name] { return Double(known) }
            return nil
        case .call(_, let callArgs):
            // CGFloat(100) 这类单数字参数调用
            if callArgs.count == 1 {
                return numberValue(callArgs[0].value)
            }
            return nil
        default: return nil
        }
    }

    private func colorValue(_ value: ArgValue?) -> PreviewColor? {
        switch value {
        case .color(let color):
            return color
        case .ident(let name):
            var cleaned = name
            if cleaned.hasPrefix("Color.") {
                cleaned = String(cleaned.dropFirst("Color.".count))
            }
            cleaned = String(cleaned.drop(while: { $0 == "." }))
            // .opacity(...) 链在参数里已被当函数调用丢弃，这里只剩名字。
            return cleaned.isEmpty ? nil : .named(cleaned)
        case .view(let node):
            if case .color(let color, _) = node { return color }
            return nil
        case .call(let name, _):
            // .red.opacity(0.5)：取颜色名，不透明度近似忽略。
            var cleaned = name
            if cleaned.hasSuffix(".opacity") {
                cleaned = String(cleaned.dropLast(".opacity".count))
            }
            if cleaned.hasPrefix("Color.") {
                cleaned = String(cleaned.dropFirst("Color.".count))
            }
            cleaned = String(cleaned.drop(while: { $0 == "." }))
            return cleaned.isEmpty ? nil : .named(cleaned)
        default:
            return nil
        }
    }

    private func parseNamedView(_ name: String) -> PreviewNode? {
        pos += 1 // 名字
        skipNewlines()
        var args: [Arg] = []
        if isSymbol("(", at: current) {
            args = parseArguments()
        }
        let trailing = parseTrailingClosures()

        switch name {
        case "VStack", "LazyVStack", "LazyVGrid":
            return .stack(
                axis: "vertical",
                spacing: numberValue(arg(args, label: "spacing")),
                alignment: alignmentName(arg(args, label: "alignment")),
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "HStack", "LazyHStack", "LazyHGrid":
            return .stack(
                axis: "horizontal",
                spacing: numberValue(arg(args, label: "spacing")),
                alignment: alignmentName(arg(args, label: "alignment")),
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "ZStack":
            return .zstack(
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "Group", "AnyView":
            return .group(
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "ViewThatFits":
            let kids = children(from: trailing, args: args)
            diagnose("ViewThatFits 仅渲染第一个候选。")
            return kids.first ?? .empty(PreviewStyle())
        case "GeometryReader":
            diagnose("GeometryReader 的尺寸按预览区近似，未真模拟。")
            return .group(
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "ScrollView":
            var axis = "vertical"
            if case .ident(let value) = firstUnlabeled(args),
               value.contains("horizontal") {
                axis = "horizontal"
            }
            return .scrollView(
                axis: axis,
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "List":
            return .list(
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "Form":
            return .form(
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "Section":
            var header = stringValue(firstUnlabeled(args))
            if header == nil, let headerClosure = trailing.labeled["header"] {
                header = textOfFirstNode(interpretClosure(headerClosure))
            }
            return .section(
                header: header,
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "NavigationStack", "NavigationView":
            return .navigationStack(
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "TabView":
            let kids = children(from: trailing, args: args)
            diagnose("TabView 仅渲染第一个标签页，标签栏未模拟。")
            return kids.first ?? .empty(PreviewStyle())
        case "NavigationLink":
            // 尾随闭包是目的地（不导航）；label: 才是显示内容。
            if let label = trailing.labeled["label"] {
                return .button(
                    title: nil, children: interpretClosure(label),
                    PreviewStyle()
                )
            }
            if arg(args, label: "destination") != nil,
               let main = trailing.main {
                // NavigationLink(destination:) { 标签 }
                return .button(
                    title: nil, children: interpretClosure(main),
                    PreviewStyle()
                )
            }
            let title = stringValue(firstUnlabeled(args)) ?? "链接"
            return .button(title: title, children: [], PreviewStyle())
        case "Menu":
            let title = stringValue(firstUnlabeled(args)) ?? "菜单"
            diagnose("Menu 仅渲染标题，菜单项未展开。")
            return .button(title: title, children: [], PreviewStyle())
        case "DisclosureGroup":
            let title = stringValue(firstUnlabeled(args)) ?? ""
            return .section(
                header: title.isEmpty ? nil : title,
                children: children(from: trailing, args: args),
                PreviewStyle()
            )
        case "ForEach":
            return parseForEach(args: args, trailing: trailing)
        case "Text":
            let value = arg(args, label: "verbatim")
                ?? firstUnlabeled(args)
            if let text = stringValue(value) {
                return .text(text, PreviewStyle())
            }
            if case .ident(let ident) = value {
                diagnose("Text(\(ident)) 的值无法求值，显示占位。")
                return .text("‹\(ident)›", PreviewStyle())
            }
            if case .view(let node) = value { return node }
            diagnose("Text 的内容无法求值，显示占位。")
            return .text("‹Text›", PreviewStyle())
        case "Image":
            if let systemName = stringValue(arg(args, label: "systemName")) {
                return .image(systemName: systemName, PreviewStyle())
            }
            if let asset = stringValue(firstUnlabeled(args)) {
                diagnose("图片资源 \(asset) 不在预览子集内（无资源目录），"
                    + "显示占位。")
                return .unsupported(
                    name: "Image(\"\(asset)\")", reason: "资源图片未渲染",
                    children: [], PreviewStyle()
                )
            }
            return .unsupported(
                name: "Image", reason: "参数无法求值",
                children: [], PreviewStyle()
            )
        case "Label":
            let title = stringValue(firstUnlabeled(args))
                ?? textOfFirstNode(
                    trailing.main.map { interpretClosure($0) } ?? []
                ) ?? ""
            let systemName = stringValue(arg(args, label: "systemImage"))
            return .label(
                title: title, systemName: systemName, PreviewStyle()
            )
        case "Button":
            return parseButton(args: args, trailing: trailing)
        case "Toggle":
            let title = stringValue(firstUnlabeled(args))
                ?? textOfFirstNode(
                    trailing.main.map { interpretClosure($0) } ?? []
                ) ?? ""
            var isOn = false
            if case .binding(let binding) = arg(args, label: "isOn") {
                if let known = env[binding] {
                    isOn = known == "true"
                } else {
                    diagnose("Toggle 的状态 $\(binding) 无法求值，"
                        + "按关闭渲染。")
                }
            }
            return .toggle(title: title, isOn: isOn, PreviewStyle())
        case "TextField", "SecureField":
            let placeholder = stringValue(firstUnlabeled(args)) ?? ""
            return .textField(
                placeholder: placeholder,
                isSecure: name == "SecureField",
                PreviewStyle()
            )
        case "Picker":
            let title = stringValue(firstUnlabeled(args)) ?? ""
            let options = children(from: trailing, args: args)
                .compactMap { textOfFirstNode([$0]) }
            return .picker(
                title: title, options: options, PreviewStyle()
            )
        case "Slider":
            var value = 0.5
            if case .binding(let binding) = arg(args, label: "value"),
               let known = env[binding], let number = Double(known) {
                value = number
            }
            return .slider(value: value, PreviewStyle())
        case "Stepper":
            let title = stringValue(firstUnlabeled(args)) ?? ""
            return .stepper(title: title, PreviewStyle())
        case "ProgressView":
            let label = stringValue(firstUnlabeled(args))
            var value: Double?
            if let raw = numberValue(arg(args, label: "value")) {
                let total = numberValue(arg(args, label: "total")) ?? 1
                value = total > 0 ? min(max(raw / total, 0), 1) : nil
            }
            return .progressView(
                label: label, value: value, PreviewStyle()
            )
        case "Gauge":
            diagnose("Gauge 近似渲染为进度条。")
            return .progressView(
                label: stringValue(firstUnlabeled(args)),
                value: numberValue(arg(args, label: "value")),
                PreviewStyle()
            )
        case "DatePicker":
            let title = stringValue(firstUnlabeled(args)) ?? "日期"
            diagnose("DatePicker 仅渲染标题行。")
            return .stepper(title: title, PreviewStyle())
        case "ContentUnavailableView":
            let title = stringValue(firstUnlabeled(args)) ?? "无内容"
            return .label(
                title: title,
                systemName: stringValue(arg(args, label: "systemImage")),
                PreviewStyle()
            )
        case "Spacer":
            return .spacer(PreviewStyle())
        case "Divider":
            return .divider(PreviewStyle())
        case "EmptyView":
            return .empty(PreviewStyle())
        case "Color":
            if let color = colorFromArguments(args) {
                return .color(color, PreviewStyle())
            }
            return .color(.named("clear"), PreviewStyle())
        case "RoundedRectangle", "Circle", "Capsule", "Rectangle",
             "Ellipse":
            let radius = numberValue(arg(args, label: "cornerRadius")) ?? 0
            return .shape(
                kind: name, cornerRadius: radius, PreviewStyle()
            )
        case "Link":
            let title = stringValue(firstUnlabeled(args)) ?? "链接"
            return .link(title: title, PreviewStyle())
        default:
            break
        }

        // Color.red 这类点链在 parsePrimary 不会出现（名字后跟 .），
        // 修饰符链会把 .red 当修饰符——在 applyModifier 里处理。
        if name == "Color" {
            return .color(.named("clear"), PreviewStyle())
        }
        // 项目内自定义 View：字面量参数覆盖默认值后展开。
        if let definition = registry[name] {
            if trailing.main != nil {
                diagnose("\(name) 的尾随闭包内容未渲染"
                    + "（自定义 View 内容参数不在子集内）。")
            }
            var overrides: [String: String] = [:]
            for arg in args {
                guard let label = arg.label,
                      let value = stringValue(arg.value) else { continue }
                overrides[label] = value
            }
            return expand(definition: definition, overrides: overrides)
        }
        // 同结构体计算 View 属性。
        if let source = subviews[name] {
            let child = PreviewParser(
                registry: registry, env: env, subviews: subviews,
                expansionStack: expansionStack, diagnostics: diagnostics
            )
            let nodes = child.parseViewList(source: source)
            diagnostics = child.diagnostics
            if nodes.count == 1 { return nodes[0] }
            return .group(children: nodes, PreviewStyle())
        }
        // 未知视图：占位框，尾随闭包子内容照常渲染在框内。
        let kids = trailing.main.map { interpretClosure($0) } ?? []
        if name.first?.isUppercase == true {
            diagnose("\(name) 暂不支持实时预览，显示空白框。")
            return .unsupported(
                name: name, reason: "不在预览子集内",
                children: kids, PreviewStyle()
            )
        }
        diagnose("表达式 \(name) 无法求值，显示占位。")
        return .unsupported(
            name: name, reason: "无法求值", children: kids,
            PreviewStyle()
        )
    }

    private func parseButton(
        args: [Arg],
        trailing: (main: [PreviewToken]?,
                   labeled: [String: [PreviewToken]])
    ) -> PreviewNode {
        // Button("标题") { 动作 } / Button { 动作 } label: { 内容 }
        // Button(action: {}) { 内容 }
        if let label = trailing.labeled["label"] {
            return .button(
                title: nil, children: interpretClosure(label),
                PreviewStyle()
            )
        }
        if let title = stringValue(firstUnlabeled(args)) {
            return .button(title: title, children: [], PreviewStyle())
        }
        if arg(args, label: "action") != nil, let main = trailing.main {
            return .button(
                title: nil, children: interpretClosure(main),
                PreviewStyle()
            )
        }
        if let main = trailing.main {
            // Button { 内容 }（无标题参数时尾随闭包是标签的旧写法少见，
            // 但 Button(role:) { } label: 已在上面处理；这里按标签渲染
            // 并标注动作未执行。）
            diagnose("Button 的动作闭包不执行，仅渲染标签。")
            return .button(
                title: nil, children: interpretClosure(main),
                PreviewStyle()
            )
        }
        return .button(title: "Button", children: [], PreviewStyle())
    }

    private func parseForEach(
        args: [Arg],
        trailing: (main: [PreviewToken]?,
                   labeled: [String: [PreviewToken]])
    ) -> PreviewNode {
        guard let main = trailing.main else {
            return .empty(PreviewStyle())
        }
        let params = closureParams(in: main)
        let param = params.first ?? "item"
        if case .range(let start, let end, let closed) = firstUnlabeled(args) {
            let count = max(0, (closed ? end + 1 : end) - start)
            let capped = min(count, 20)
            if count > capped {
                diagnose("ForEach 范围共 \(count) 项，预览只渲染前 "
                    + "\(capped) 项。")
            }
            var nodes: [PreviewNode] = []
            for index in 0..<capped {
                nodes.append(contentsOf: interpretClosure(
                    main, extraEnv: [param: String(start + index)]
                ))
            }
            return .group(children: nodes, PreviewStyle())
        }
        if case .array(let elements) = firstUnlabeled(args) {
            var nodes: [PreviewNode] = []
            for element in elements.prefix(20) {
                nodes.append(contentsOf: interpretClosure(
                    main, extraEnv: [param: element]
                ))
            }
            return .group(children: nodes, PreviewStyle())
        }
        if case .ident(let collection) = firstUnlabeled(args),
           let known = env[collection] {
            _ = known
        }
        diagnose("ForEach 的集合无法求值，仅渲染一项占位。")
        let nodes = interpretClosure(
            main, extraEnv: [param: "‹\(param)›"]
        )
        return .group(children: nodes, PreviewStyle())
    }

    private func alignmentName(_ value: ArgValue?) -> String? {
        if case .ident(let name) = value {
            return String(name.split(separator: ".").last ?? "")
        }
        return nil
    }

    private func textOfFirstNode(_ nodes: [PreviewNode]) -> String? {
        for node in nodes {
            switch node {
            case .text(let text, _):
                return text
            case .label(let title, _, _):
                return title
            case .group(let children, _):
                if let found = textOfFirstNode(children) { return found }
            default:
                continue
            }
        }
        return nil
    }

    // MARK: 修饰符

    private func applyModifier(
        _ node: PreviewNode, name: String,
        args: [Arg], closure: [PreviewToken]?
    ) -> PreviewNode {
        // Color.red：parseNamedView 返回 clear 占位，.red 在这里补上。
        if case .color = node, Self.colorNames.contains(name) {
            return .color(.named(name), node.style)
        }
        switch name {
        case "padding":
            var amount = 16.0
            var edges: Set<String> = []
            for arg in args {
                switch arg.value {
                case .number(let value):
                    amount = value
                case .ident(let ident):
                    for part in ident.split(separator: ".")
                    where !part.isEmpty {
                        edges.insert(String(part))
                    }
                default:
                    break
                }
            }
            return node.withStyle {
                $0.padding = amount
                $0.paddingEdges = edges
            }
        case "foregroundStyle", "foregroundColor":
            guard let color = colorValue(firstUnlabeled(args)) else {
                diagnose(".\(name) 的颜色无法求值，已忽略。")
                return node
            }
            return node.withStyle { $0.foreground = color }
        case "background":
            if closure != nil {
                diagnose(".background { } 内容不在子集内，已忽略。")
                return node
            }
            guard let color = colorValue(firstUnlabeled(args)) else {
                diagnose(".background 的颜色无法求值，已忽略。")
                return node
            }
            return node.withStyle { $0.background = color }
        case "fill":
            guard let color = colorValue(firstUnlabeled(args)) else {
                return node
            }
            return node.withStyle { $0.fill = color }
        case "stroke":
            guard let color = colorValue(firstUnlabeled(args)) else {
                return node
            }
            let width = numberValue(arg(args, label: "lineWidth")) ?? 1
            return node.withStyle {
                $0.stroke = color
                $0.strokeWidth = width
            }
        case "tint":
            guard let color = colorValue(firstUnlabeled(args)) else {
                return node
            }
            return node.withStyle { $0.tint = color }
        case "font":
            return node.withStyle { style in
                if case .call(let callName, let callArgs)
                    = firstUnlabeled(args),
                   callName.hasSuffix("system") {
                    // .font(.system(size:weight:design:))
                    if let size = numberValue(
                        arg(callArgs, label: "size")
                    ) {
                        style.fontSize = size
                    }
                    if case .ident(let weight)
                        = arg(callArgs, label: "weight") {
                        style.fontWeight = String(
                            weight.split(separator: ".").last ?? ""
                        )
                    }
                }
                if case .ident(let ident) = firstUnlabeled(args) {
                    style.fontName = String(
                        ident.split(separator: ".").last ?? ""
                    )
                }
                if let size = numberValue(arg(args, label: "size")) {
                    style.fontSize = size
                    style.fontName = nil
                }
                if case .ident(let weight) = arg(args, label: "weight") {
                    style.fontWeight = String(
                        weight.split(separator: ".").last ?? ""
                    )
                }
            }
        case "fontWeight":
            return node.withStyle { style in
                if case .ident(let weight) = firstUnlabeled(args) {
                    style.fontWeight = String(
                        weight.split(separator: ".").last ?? ""
                    )
                }
            }
        case "bold":
            return node.withStyle { $0.bold = true }
        case "italic":
            return node.withStyle { $0.italic = true }
        case "frame":
            return node.withStyle { style in
                if let width = numberValue(arg(args, label: "width")) {
                    if width.isInfinite {
                        style.maxWidthInfinity = true
                    } else {
                        style.frameWidth = width
                    }
                }
                if let height = numberValue(arg(args, label: "height")) {
                    if height.isInfinite {
                        style.maxHeightInfinity = true
                    } else {
                        style.frameHeight = height
                    }
                }
                if let minWidth = numberValue(
                    arg(args, label: "minWidth")
                ) {
                    style.frameMinWidth = minWidth
                }
                if let minHeight = numberValue(
                    arg(args, label: "minHeight")
                ) {
                    style.frameMinHeight = minHeight
                }
                if let maxWidth = numberValue(
                    arg(args, label: "maxWidth")
                ) {
                    if maxWidth.isInfinite {
                        style.maxWidthInfinity = true
                    } else {
                        style.frameWidth = maxWidth
                    }
                }
                if let maxHeight = numberValue(
                    arg(args, label: "maxHeight")
                ) {
                    if maxHeight.isInfinite {
                        style.maxHeightInfinity = true
                    } else {
                        style.frameHeight = maxHeight
                    }
                }
            }
        case "cornerRadius":
            let radius = numberValue(firstUnlabeled(args)) ?? 0
            return node.withStyle { $0.cornerRadius = radius }
        case "clipShape":
            if case .view(let shape) = firstUnlabeled(args),
               case .shape(let kind, let radius, _) = shape {
                return node.withStyle {
                    if kind == "Capsule" {
                        $0.clipCapsule = true
                    } else {
                        $0.cornerRadius = radius
                    }
                }
            }
            diagnose(".clipShape 的形状无法求值，已忽略。")
            return node
        case "opacity":
            let value = numberValue(firstUnlabeled(args)) ?? 1
            return node.withStyle { $0.opacity = value }
        case "lineLimit":
            let value = numberValue(firstUnlabeled(args))
            return node.withStyle {
                $0.lineLimit = value.map { Int($0) }
            }
        case "multilineTextAlignment":
            return node.withStyle { style in
                if case .ident(let ident) = firstUnlabeled(args) {
                    style.textAlignment = String(
                        ident.split(separator: ".").last ?? ""
                    )
                }
            }
        case "navigationTitle":
            let title = stringValue(firstUnlabeled(args))
            return node.withStyle { $0.navigationTitle = title }
        case "buttonStyle":
            return node.withStyle { style in
                if case .ident(let ident) = firstUnlabeled(args) {
                    style.buttonStyle = String(
                        ident.split(separator: ".").last ?? ""
                    )
                }
            }
        case "disabled":
            var disabled = true
            if case .bool(let value) = firstUnlabeled(args) {
                disabled = value
            }
            return node.withStyle { $0.disabled = disabled }
        case "hidden":
            return node.withStyle { $0.hidden = true }
        case "border":
            guard let color = colorValue(firstUnlabeled(args)) else {
                return node
            }
            let width = numberValue(arg(args, label: "width")) ?? 1
            return node.withStyle {
                $0.borderColor = color
                $0.borderWidth = width
            }
        case "shadow":
            let radius = numberValue(arg(args, label: "radius")) ?? 4
            return node.withStyle { $0.shadowRadius = radius }
        case "offset":
            return node.withStyle { style in
                style.offsetX = numberValue(arg(args, label: "x")) ?? 0
                style.offsetY = numberValue(arg(args, label: "y")) ?? 0
            }
        case "scaleEffect":
            let scale = numberValue(firstUnlabeled(args))
                ?? numberValue(arg(args, label: "x"))
            return node.withStyle { $0.scale = scale }
        case "resizable":
            return node.withStyle { $0.resizable = true }
        case "scaledToFit":
            return node.withStyle { $0.contentMode = "fit" }
        case "scaledToFill":
            return node.withStyle { $0.contentMode = "fill" }
        case "aspectRatio":
            return node.withStyle { style in
                if case .ident(let ident) = arg(args, label: "contentMode")
                    ?? args.last?.value {
                    style.contentMode = ident.contains("fill")
                        ? "fill" : "fit"
                }
            }
        case "id", "tag", "accessibilityLabel", "accessibilityHint",
             "accessibilityHidden", "environmentObject", "environment",
             "layoutPriority", "zIndex", "fixedSize", "listStyle",
             "pickerStyle", "toggleStyle", "textFieldStyle",
             "keyboardType", "autocorrectionDisabled", "focused",
             "submitLabel", "textInputAutocapitalization",
             "scrollIndicators", "ignoresSafeArea", "safeAreaInset",
             "listRowSeparator", "listRowBackground", "tabItem",
             "badge", "searchable", "refreshable", "swipeActions",
             "contextMenu", "help":
            // 非视觉或不影响子集渲染的修饰符：静默忽略不算造假，
            // 但 tabItem/searchable 等会影响真实界面，标注一下。
            if ["tabItem", "searchable", "toolbar"].contains(name) {
                diagnose(".\(name) 未在预览中模拟。")
            }
            return node
        case "onTapGesture", "onAppear", "onDisappear", "onChange",
             "task", "sheet", "alert", "confirmationDialog", "popover",
             "fullScreenCover", "onSubmit", "onLongPressGesture",
             "gesture", "draggable", "dropDestination":
            diagnose(".\(name) 是交互/生命周期修饰符，预览不执行。")
            return node
        case "toolbar":
            diagnose(".toolbar 未在预览中模拟。")
            return node
        case "overlay", "mask":
            diagnose(".\(name) 内容不在预览子集内，已忽略。")
            return node
        case "animation", "transition", "rotationEffect",
             "matchedGeometryEffect", "blur", "brightness", "contrast",
             "saturation", "grayscale", "hueRotation", "colorMultiply":
            diagnose(".\(name) 未在预览中模拟。")
            return node
        default:
            diagnose("修饰符 .\(name) 不在预览子集内，已忽略。")
            return node
        }
    }

    // MARK: 字符串插值求值

    func resolveInterpolation(_ raw: String) -> String {
        var result = ""
        var rest = Substring(raw)
        while let start = rest.range(of: "\\(") {
            result += rest[..<start.lowerBound]
            let after = rest[start.upperBound...]
            // 找配平的 )
            var depth = 1
            var index = after.startIndex
            var expr = ""
            while index < after.endIndex {
                let ch = after[index]
                if ch == "(" { depth += 1 }
                if ch == ")" {
                    depth -= 1
                    if depth == 0 { break }
                }
                expr.append(ch)
                index = after.index(after: index)
            }
            result += evaluateInterpolation(expr)
            rest = index < after.endIndex
                ? after[after.index(after: index)...]
                : ""
        }
        result += rest
        return result
    }

    private func evaluateInterpolation(_ expr: String) -> String {
        let trimmed = expr.trimmingCharacters(in: .whitespaces)
        if let known = env[trimmed] {
            return known.contains("\\(")
                ? resolveInterpolation(known) : known
        }
        // 简单算术：name + 1 / name - 1 / name * 2
        for op in ["+", "-", "*"] {
            let parts = trimmed.components(separatedBy: op)
            if parts.count == 2 {
                let lhs = parts[0].trimmingCharacters(in: .whitespaces)
                let rhs = parts[1].trimmingCharacters(in: .whitespaces)
                let leftValue = env[lhs].flatMap(Double.init)
                    ?? Double(lhs)
                let rightValue = env[rhs].flatMap(Double.init)
                    ?? Double(rhs)
                if let leftValue, let rightValue {
                    let value: Double
                    switch op {
                    case "+": value = leftValue + rightValue
                    case "-": value = leftValue - rightValue
                    default: value = leftValue * rightValue
                    }
                    return Self.formatNumber(value)
                }
            }
        }
        diagnose("插值 \\(\(trimmed)) 无法求值，显示占位。")
        return "‹\(trimmed)›"
    }

    static func formatNumber(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int(value))
        }
        return String(value)
    }
}
