import Foundation

// MARK: - 文件大纲 / 符号导航（纯逻辑，UI 在 OutlineView）
//
// 数据来自 SymbolIndex 对单个文件的扫描（本地正则 + 括号栈，
// 不是 SourceKit）：顶层声明与类型成员进大纲，函数体内的
// 局部声明不进（ProjectSymbol.isOutlineWorthy）；// MARK: 注释
// 作为分组条目进大纲（函数体内的 MARK 不进）。父子关系按
// 类型体花括号区间包含判定，所以 extension 的成员挂在
// extension 节点下、与同名 struct 的成员分开，不靠名字猜。
// 诚实边界与 SymbolIndex 一致：宏展开、条件编译分支里的
// 声明按源码字面收录，不做语义消解。

/// 大纲条目：符号声明或 // MARK: 分组。
enum OutlineEntry: Equatable {
    case symbol(ProjectSymbol)
    case mark(title: String, line: Int, range: NSRange)
    case file(path: String)

    var line: Int {
        switch self {
        case .symbol(let symbol): return symbol.line
        case .mark(_, let line, _): return line
        case .file: return 1
        }
    }

    /// 声明名在源码中的 UTF-16 区间（跳转时选中它）。
    var nameRange: NSRange {
        switch self {
        case .symbol(let symbol): return symbol.nameRange
        case .mark(_, _, let range): return range
        case .file: return NSRange(location: 0, length: 0)
        }
    }

    var title: String {
        switch self {
        case .symbol(let symbol): return symbol.name
        case .mark(let title, _, _): return title
        case .file(let path): return (path as NSString).lastPathComponent
        }
    }

    var isMark: Bool {
        if case .mark = self { return true }
        return false
    }

    var isFileGroup: Bool {
        if case .file = self { return true }
        return false
    }

    var symbol: ProjectSymbol? {
        if case .symbol(let symbol) = self { return symbol }
        return nil
    }

    var id: String {
        switch self {
        case .symbol(let symbol): return "symbol:\(symbol.id)"
        case .mark(let title, let line, let range):
            return "mark:\(line):\(range.location):\(title)"
        case .file(let path):
            return "file:\(path)"
        }
    }
}

/// 大纲树节点。endLine 是该条目覆盖到的最后一行
/// （类型取体结束行，叶子取下一个同级条目之前一行，
/// 面包屑「光标在哪个符号里」靠它判定）。
struct OutlineNode: Equatable, Identifiable {
    var entry: OutlineEntry
    var children: [OutlineNode] = []
    var endLine: Int

    var id: String { entry.id }
    var line: Int { entry.line }
}

/// 拍平后的一行（UI 列表直接渲染，depth 决定缩进）。
struct OutlineRow: Equatable, Identifiable {
    var node: OutlineNode
    var depth: Int
    var hasChildren: Bool
    var isCollapsed: Bool

    var id: String { node.id }
}

/// 大纲筛选：全部 / 只看类型 / 只看成员（func/var/case 等）。
enum OutlineFilter: String, Equatable, CaseIterable {
    case all
    case types
    case functions
    case properties
    case members

    var label: String {
        switch self {
        case .all: return "全部"
        case .types: return "类型"
        case .functions: return "函数"
        case .properties: return "属性"
        case .members: return "成员"
        }
    }

    func includes(_ entry: OutlineEntry) -> Bool {
        switch self {
        case .all:
            return true
        case .types:
            // MARK/文件分组是路标，筛类型时保留。
            if entry.isMark || entry.isFileGroup { return true }
            guard let symbol = entry.symbol else { return false }
            return symbol.kind.isTypeLike
        case .functions:
            if entry.isMark || entry.isFileGroup { return true }
            guard let symbol = entry.symbol else { return false }
            return symbol.kind == .function || symbol.kind == .initializer
        case .properties:
            if entry.isMark || entry.isFileGroup { return true }
            guard let symbol = entry.symbol else { return false }
            return symbol.kind == .variable || symbol.kind == .constant
        case .members:
            if entry.isMark || entry.isFileGroup { return true }
            guard let symbol = entry.symbol else { return false }
            return !symbol.kind.isTypeLike
        }
    }
}

enum FileOutline {
    /// 单文件大纲树。非 Swift 文件返回 []（UI 明说无大纲，
    /// 不编造符号）；空文件/无声明同样 []。
    static func build(path: String, content: String) -> [OutlineNode] {
        guard SymbolIndex.isSwiftPath(path) else { return [] }
        let index = SymbolIndex.build(files: [
            ProjectFileSnapshot(path: path, content: content)
        ])
        let symbols = index.symbols.filter(\.isOutlineWorthy)
        let masked = SwiftSourceMask.mask(content)
        let bodies = typeBodies(symbols: symbols, masked: masked)
        let marks = markEntries(
            content: content, masked: masked, bodies: bodies
        )

        // 每个条目找包住它的最小类型体作父节点；
        // 类型条目自己不算自己的父节点（按区间严格包含
        // 声明名位置判定，声明名在体外所以天然排除）。
        var entries: [OutlineEntry] = symbols.map(OutlineEntry.symbol)
        entries.append(contentsOf: marks)
        entries.sort { $0.nameRange.location < $1.nameRange.location }

        let totalLines = max(1, content.components(separatedBy: "\n").count)
        return assemble(
            entries: entries, bodies: bodies, totalLines: totalLines
        )
    }

    // MARK: 拍平 / 筛选 / 搜索

    /// 全项目符号跳转的目标路径：符号带文件路径时用它，
    /// MARK/文件分组等无路径条目回退到当前文件路径。
    static func jumpTargetPath(
        for entry: OutlineEntry, fallback: String = ""
    ) -> String {
        entry.symbol?.filePath ?? fallback
    }

    /// 全项目符号大纲：按文件分组，每个文件节点下挂该文件的
    /// 符号树（与单文件大纲一致）。空文件/无符号文件不出现。
    static func buildProject(files: [ProjectFileSnapshot]) -> [OutlineNode] {
        files
            .filter { SymbolIndex.isSwiftPath($0.path) }
            .sorted { $0.path < $1.path }
            .compactMap { file in
                let children = FileOutline.build(
                    path: file.path, content: file.content
                )
                guard !children.isEmpty else { return nil }
                let totalLines = max(
                    1, file.content.components(separatedBy: "\n").count
                )
                return OutlineNode(
                    entry: .file(path: file.path),
                    children: children,
                    endLine: totalLines
                )
            }
    }

    /// 按折叠状态拍平为可见行（折叠节点的子级不出现）。
    static func visibleRows(
        _ nodes: [OutlineNode], collapsed: Set<String> = []
    ) -> [OutlineRow] {
        var rows: [OutlineRow] = []
        func walk(_ nodes: [OutlineNode], depth: Int) {
            for node in nodes {
                let isCollapsed = collapsed.contains(node.id)
                rows.append(OutlineRow(
                    node: node, depth: depth,
                    hasChildren: !node.children.isEmpty,
                    isCollapsed: isCollapsed
                ))
                if !isCollapsed {
                    walk(node.children, depth: depth + 1)
                }
            }
        }
        walk(nodes, depth: 0)
        return rows
    }

    /// 搜索：名字/签名/容器链任一包含查询词（不分大小写），
    /// 结果拍平按行号排，depth 归零（UI 用容器链文本示意位置）。
    /// 查询为空返回 []，调用方走 visibleRows 树形展示。
    static func search(
        _ nodes: [OutlineNode], query: String,
        filter: OutlineFilter = .all
    ) -> [OutlineRow] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        var matches: [OutlineNode] = []
        func collectSymbols(
            _ nodes: [OutlineNode], into result: inout [OutlineNode]
        ) {
            for node in nodes {
                if filter.includes(node.entry), matchesQuery(node, trimmed) {
                    result.append(node)
                }
                collectSymbols(node.children, into: &result)
            }
        }
        func walk(_ nodes: [OutlineNode]) {
            for node in nodes {
                if node.entry.isFileGroup {
                    // 全项目文件分组：只保留组内有匹配符号的组，
                    // 不把空组或仅文件名命中的空组放进结果。
                    var groupMatches: [OutlineNode] = []
                    collectSymbols(node.children, into: &groupMatches)
                    if !groupMatches.isEmpty {
                        matches.append(node)
                        matches.append(contentsOf: groupMatches)
                    }
                } else {
                    if filter.includes(node.entry), matchesQuery(node, trimmed) {
                        matches.append(node)
                    }
                    walk(node.children)
                }
            }
        }
        walk(nodes)
        let hasFileGroup = matches.contains { $0.entry.isFileGroup }
        if !hasFileGroup {
            matches.sort { $0.line < $1.line }
        }
        return matches
            .map {
                OutlineRow(
                    node: $0, depth: 0,
                    hasChildren: !$0.children.isEmpty,
                    isCollapsed: false
                )
            }
    }

    /// 只按种类筛选时仍保持树形：命中的条目保留，
    /// 不命中但有命中子级的祖先也保留（否则成员找不到家）。
    static func filtered(
        _ nodes: [OutlineNode], filter: OutlineFilter
    ) -> [OutlineNode] {
        guard filter != .all else { return nodes }
        func prune(_ node: OutlineNode) -> OutlineNode? {
            let children = node.children.compactMap(prune)
            // 全项目文件分组：过滤后若组内没有符号，把空组剪掉，
            // 不留只有文件名或 MARK 路标的空分组。
            if node.entry.isFileGroup {
                guard children.contains(where: hasSymbol) else { return nil }
            }
            guard filter.includes(node.entry) || !children.isEmpty
            else { return nil }
            var copy = node
            copy.children = children
            return copy
        }

        func hasSymbol(_ node: OutlineNode) -> Bool {
            if node.entry.symbol != nil { return true }
            return node.children.contains(where: hasSymbol)
        }
        return nodes.compactMap(prune)
    }

    private static func matchesQuery(
        _ node: OutlineNode, _ query: String
    ) -> Bool {
        if node.entry.title.localizedCaseInsensitiveContains(query) {
            return true
        }
        guard let symbol = node.entry.symbol else { return false }
        if symbol.detail.localizedCaseInsensitiveContains(query) {
            return true
        }
        return symbol.containerPath.contains {
            $0.localizedCaseInsensitiveContains(query)
        }
    }

    // MARK: 面包屑（光标所在符号链）

    /// 光标行所在的符号链（由外到内，如 [ContentView, body]）。
    /// MARK 不进链（它是分组不是作用域）；行不在任何符号内
    /// （文件头 import 区等）返回 []。
    static func symbolChain(
        _ nodes: [OutlineNode], atLine line: Int
    ) -> [OutlineNode] {
        var chain: [OutlineNode] = []
        var level = nodes
        while let hit = level.first(where: {
            !$0.entry.isMark && !$0.entry.isFileGroup && $0.line <= line && line <= $0.endLine
        }) {
            chain.append(hit)
            level = hit.children
        }
        return chain
    }

    /// 大纲里符号总数（不含 MARK），UI 标题计数用。
    static func symbolCount(_ nodes: [OutlineNode]) -> Int {
        nodes.reduce(0) {
            $0 + ($1.entry.isMark ? 0 : 1) + symbolCount($1.children)
        }
    }

    // MARK: 类型体区间 / MARK 扫描（内部）

    /// 一个类型声明的体区间（UTF-16 偏移，含花括号）。
    private struct TypeBody {
        var entryID: String
        var range: NSRange
        var endLine: Int
    }

    /// 对每个有体的类型声明，在遮罩源码里找声明名之后第一个
    /// { 并做花括号配对。找不到 { 或配对不闭合（源码写一半）
    /// 时该类型没有体区间，成员退回挂到更外层/顶层，
    /// 大纲仍可用，不崩。
    private static func typeBodies(
        symbols: [ProjectSymbol], masked: String
    ) -> [TypeBody] {
        let units = Array(masked.utf16)
        let lineStarts = lineStarts(of: masked)
        var bodies: [TypeBody] = []
        for symbol in symbols where symbol.kind.hasBody {
            var cursor = symbol.nameRange.location
                + symbol.nameRange.length
            // 声明名与体之间可能有泛型/继承/where 子句，
            // 但不会跨过下一个声明的 ; 或 }——越过就放弃，
            // 避免把后面无关的 { 当成它的体。
            var open: Int?
            while cursor < units.count {
                let unit = units[cursor]
                if unit == 0x7B { open = cursor; break }       // {
                if unit == 0x3B || unit == 0x7D { break }       // ; }
                cursor += 1
            }
            guard let open else { continue }
            var depth = 0
            var close: Int?
            var scan = open
            while scan < units.count {
                if units[scan] == 0x7B { depth += 1 }
                if units[scan] == 0x7D {
                    depth -= 1
                    if depth == 0 { close = scan; break }
                }
                scan += 1
            }
            guard let close else { continue }
            bodies.append(TypeBody(
                entryID: OutlineEntry.symbol(symbol).id,
                range: NSRange(
                    location: open, length: close - open + 1
                ),
                endLine: lineNumber(
                    forOffset: close, lineStarts: lineStarts
                )
            ))
        }
        return bodies
    }

    /// // MARK: 标题扫描。遮罩源码里注释已被抹掉，
    /// 所以在原文里找，但要求该位置在遮罩里确实是注释
    /// （字符串里的 "// MARK:" 不算）。只收顶层与类型体
    /// 直接层级的 MARK：花括号深度等于包住它的类型体个数
    /// 才算，函数体内的 MARK 深度更大、被排除。
    private static func markEntries(
        content: String, masked: String, bodies: [TypeBody]
    ) -> [OutlineEntry] {
        let pattern = #"//[ \t]*MARK:[ \t]*-?[ \t]*(.+?)[ \t]*$"#
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.anchorsMatchLines]
        ) else { return [] }
        let nsContent = content as NSString
        let full = NSRange(location: 0, length: nsContent.length)
        let maskedUnits = Array(masked.utf16)
        let lineStarts = lineStarts(of: content)
        var result: [OutlineEntry] = []
        regex.enumerateMatches(in: content, range: full) { match, _, _ in
            guard let match, match.numberOfRanges >= 2 else { return }
            let start = match.range.location
            // 原文是 / 而遮罩里被抹成空格 → 真注释；
            // 字符串里遮罩同样抹掉，所以再要求行首到此处
            // 只有空白（MARK 独占一行，Xcode 的惯例写法）。
            guard start < maskedUnits.count,
                  maskedUnits[start] == 0x20 else { return }
            let lineStart = lineStarts[
                lineNumber(forOffset: start, lineStarts: lineStarts) - 1
            ]
            let prefix = nsContent.substring(
                with: NSRange(
                    location: lineStart, length: start - lineStart
                )
            )
            guard prefix.trimmingCharacters(in: .whitespaces).isEmpty
            else { return }
            let depth = braceDepth(at: start, units: maskedUnits)
            let enclosing = bodies.filter {
                NSLocationInRange(start, $0.range)
            }.count
            guard depth == enclosing else { return }
            let title = nsContent.substring(with: match.range(at: 1))
                .trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return }
            result.append(.mark(
                title: title,
                line: lineNumber(
                    forOffset: start, lineStarts: lineStarts
                ),
                range: match.range(at: 1)
            ))
        }
        return result
    }

    private static func braceDepth(
        at offset: Int, units: [unichar]
    ) -> Int {
        var depth = 0
        var index = 0
        while index < min(offset, units.count) {
            if units[index] == 0x7B { depth += 1 }
            if units[index] == 0x7D { depth = max(0, depth - 1) }
            index += 1
        }
        return depth
    }

    /// 按体区间包含关系组树，并补每个节点的 endLine：
    /// 类型用体结束行；其余条目到下一个同级条目前一行
    /// （或父节点 endLine / 文件末行）。
    private static func assemble(
        entries: [OutlineEntry], bodies: [TypeBody], totalLines: Int
    ) -> [OutlineNode] {
        let bodyByEntry = Dictionary(
            bodies.map { ($0.entryID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        func parentID(of entry: OutlineEntry) -> String? {
            bodies
                .filter {
                    $0.entryID != entry.id
                        && NSLocationInRange(
                            entry.nameRange.location, $0.range
                        )
                }
                .min { $0.range.length < $1.range.length }?
                .entryID
        }
        var childrenByParent: [String: [OutlineEntry]] = [:]
        var roots: [OutlineEntry] = []
        for entry in entries {
            if let parent = parentID(of: entry) {
                childrenByParent[parent, default: []].append(entry)
            } else {
                roots.append(entry)
            }
        }
        func build(
            _ entry: OutlineEntry, siblingNextLine: Int?,
            parentEndLine: Int
        ) -> OutlineNode {
            let ownEnd = bodyByEntry[entry.id]?.endLine
                ?? min(
                    siblingNextLine.map { $0 - 1 } ?? parentEndLine,
                    parentEndLine
                )
            let endLine = max(entry.line, ownEnd)
            let children = childrenByParent[entry.id] ?? []
            let childNodes = children.enumerated().map { index, child in
                build(
                    child,
                    siblingNextLine: index + 1 < children.count
                        ? children[index + 1].line : nil,
                    parentEndLine: endLine
                )
            }
            return OutlineNode(
                entry: entry, children: childNodes, endLine: endLine
            )
        }
        return roots.enumerated().map { index, entry in
            build(
                entry,
                siblingNextLine: index + 1 < roots.count
                    ? roots[index + 1].line : nil,
                parentEndLine: totalLines
            )
        }
    }

    private static func lineStarts(of text: String) -> [Int] {
        var starts = [0]
        for (index, unit) in text.utf16.enumerated() where unit == 0x0A {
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
