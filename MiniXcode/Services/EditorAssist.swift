import Foundation

// MARK: - 编辑器辅助：代码折叠 / 括号匹配 / 自动缩进（纯逻辑，UI 在 EditorView）
//
// 全部用 NSRange（UTF-16 偏移）与 UITextView 选区对齐。括号扫描走
// SwiftSourceMask 遮罩，注释/字符串里的括号不算数（与 SymbolIndex、
// FileOutline 同一口径；正则字面量里的括号仍可能误报，是已知边界）。
//
// 折叠模型：只折 { } 块，隐藏的是块的内部行（startLine+1 ..< endLine），
// 头行与收尾行（} / } else {）始终可见，所以折叠后仍看得到块的边界，
// 且显示文本恰好是源码可见行的子序列——投影映射按行平移即可，
// 编辑显示文本能无损映射回源码（见 FoldProjection）。
// 折叠状态是「已折叠块的头行号集合」，按编辑器实例持有、不持久化；
// 编辑文本时用 adjustCollapsed 按行增量平移，失效的头行号由
// prunedCollapsed 清掉，不会把无关的块误折。

enum EditorAssist {

    /// 折叠/括号匹配/闭括号退格只对代码类文件启用（纯文本/ Markdown
    /// 里的花括号不是代码块）；回车保持缩进、Tab 插入缩进对所有文件生效。
    /// 无扩展名与 SymbolIndex 口径一致，按 Swift 源码对待。
    static func supportsCodeAssist(fileExtension: String) -> Bool {
        let codeExtensions: Set<String> = [
            "", "swift", "json", "js", "jsx", "ts", "tsx", "c", "h",
            "cpp", "cxx", "cc", "hpp", "hh", "hxx", "m", "mm",
            "java", "kt", "kts", "go", "rs", "cs", "php", "css", "scss", "sh",
        ]
        return codeExtensions.contains(fileExtension.lowercased())
    }

    // MARK: - 括号匹配

    /// 光标旁括号的匹配结果：成对（open < close）或落单。
    enum BracketMatch: Equatable {
        case pair(open: Int, close: Int)
        case unmatched(offset: Int)
    }

    private static let openers: Set<UInt16> = [0x28, 0x5B, 0x7B]   // ( [ {
    private static let closers: Set<UInt16> = [0x29, 0x5D, 0x7D]   // ) ] }

    private static func matchingCloser(for opener: UInt16) -> UInt16 {
        switch opener {
        case 0x28: return 0x29
        case 0x5B: return 0x5D
        default: return 0x7D
        }
    }

    /// 全文括号配对表（双向：open→close 与 close→open）。
    /// 栈扫描：闭括号与栈顶不匹配时记为落单且不弹栈，
    /// 后面正确的闭括号仍能与栈顶配对（写一半的代码不全盘错位）。
    /// 落单的括号不在表中。
    static func bracketPairs(in text: String) -> [Int: Int] {
        bracketPairs(units: Array(SwiftSourceMask.mask(text).utf16))
    }

    private static func bracketPairs(units: [UInt16]) -> [Int: Int] {
        var stack: [(offset: Int, unit: UInt16)] = []
        var pairs: [Int: Int] = [:]
        for (offset, unit) in units.enumerated() {
            if openers.contains(unit) {
                stack.append((offset, unit))
            } else if closers.contains(unit),
                      let top = stack.last,
                      matchingCloser(for: top.unit) == unit {
                stack.removeLast()
                pairs[top.offset] = offset
                pairs[offset] = top.offset
            }
        }
        return pairs
    }

    /// 光标相邻括号的匹配：先看光标左侧字符（刚敲完闭括号时它在左侧），
    /// 左侧不是括号再看右侧。两侧都不是括号（或在注释/字符串里）
    /// 返回 nil，UI 不高亮。
    static func bracketMatch(
        in text: String, cursorOffset: Int
    ) -> BracketMatch? {
        // 先看光标左右是不是括号字符：绝大多数光标位置都不是，
        // 直接返回 nil，不用为一次光标移动遮罩并复制整份源码。
        let ns = text as NSString
        let cursor = min(max(0, cursorOffset), ns.length)
        let candidates = [cursor - 1, cursor]
        var adjacentBracket = false
        for candidate in candidates
        where candidate >= 0 && candidate < ns.length {
            let unit = ns.character(at: candidate)
            if openers.contains(unit) || closers.contains(unit) {
                adjacentBracket = true
                break
            }
        }
        guard adjacentBracket else { return nil }
        let units = Array(SwiftSourceMask.mask(text).utf16)
        for candidate in candidates {
            guard candidate >= 0, candidate < units.count else { continue }
            let unit = units[candidate]
            guard openers.contains(unit) || closers.contains(unit)
            else { continue }
            let pairs = bracketPairs(units: units)
            if let partner = pairs[candidate] {
                return .pair(
                    open: min(candidate, partner),
                    close: max(candidate, partner)
                )
            }
            return .unmatched(offset: candidate)
        }
        return nil
    }

    // MARK: - 代码折叠区域

    /// 折叠块在起始行末尾显示的省略占位（仅投影文本，不进入源码）。
    static let foldedPlaceholder = " …"

    /// 一个可折叠的 { } 块。头行与收尾行可见，内部行可隐藏；
    /// 内部至少一行（endLine >= startLine + 2）才算可折叠，
    /// 空块 `{\n}` 折了什么都不藏，不进列表。
    struct FoldRegion: Equatable, Identifiable {
        var startLine: Int
        var endLine: Int
        var openOffset: Int
        var closeOffset: Int
        /// 花括号嵌套深度（顶层块为 0）。
        var depth: Int

        var id: Int { startLine }
        var hiddenLineCount: Int { max(0, endLine - startLine - 1) }

        func contains(line: Int) -> Bool {
            startLine <= line && line <= endLine
        }

        func hides(line: Int) -> Bool {
            startLine < line && line < endLine
        }
    }

    /// 全文可折叠区域，按头行、开括号位置排序。
    /// 同一行开多个块（如 `func f() { if x {`）各是一个区域，
    /// 但折叠状态按头行记，点行号槽折叠箭头会把该行开的块一起折
    /// （等效折最外层，内部行反正都被它藏住）。
    static func foldRegions(in text: String) -> [FoldRegion] {
        let units = Array(SwiftSourceMask.mask(text).utf16)
        let starts = lineStarts(of: text)
        var stack: [(offset: Int, unit: UInt16, braceDepth: Int)] = []
        var braceDepth = 0
        var regions: [FoldRegion] = []
        for (offset, unit) in units.enumerated() {
            if openers.contains(unit) {
                stack.append((offset, unit, braceDepth))
                if unit == 0x7B { braceDepth += 1 }
            } else if closers.contains(unit),
                      let top = stack.last,
                      matchingCloser(for: top.unit) == unit {
                stack.removeLast()
                if top.unit == 0x7B { braceDepth -= 1 }
                guard top.unit == 0x7B else { continue }
                let startLine = lineNumber(
                    forOffset: top.offset, lineStarts: starts
                )
                let endLine = lineNumber(
                    forOffset: offset, lineStarts: starts
                )
                guard endLine >= startLine + 2 else { continue }
                regions.append(FoldRegion(
                    startLine: startLine, endLine: endLine,
                    openOffset: top.offset, closeOffset: offset,
                    depth: top.braceDepth
                ))
            }
        }
        return regions.sorted {
            ($0.startLine, $0.openOffset) < ($1.startLine, $1.openOffset)
        }
    }

    /// 折叠状态下可见的源码行号（1 起，升序）。
    static func visibleLines(
        lineCount: Int, regions: [FoldRegion], collapsed: Set<Int>
    ) -> [Int] {
        let total = max(1, lineCount)
        var hidden = [Bool](repeating: false, count: total + 1)
        for region in regions where collapsed.contains(region.startLine) {
            let lower = max(1, region.startLine + 1)
            let upper = min(total, region.endLine - 1)
            guard lower <= upper else { continue }
            for line in lower...upper { hidden[line] = true }
        }
        return (1...total).filter { !hidden[$0] }
    }

    /// 只保留仍是某个区域头行的折叠记录（文本被外部改动后清理失效项）。
    static func prunedCollapsed(
        _ collapsed: Set<Int>, regions: [FoldRegion]
    ) -> Set<Int> {
        collapsed.intersection(Set(regions.map(\.startLine)))
    }

    // MARK: - 折叠状态持久化（按文件路径）

    static let foldStorageKeyPrefix = "MiniXcode.foldedHeads."

    static func foldStorageKey(for path: String) -> String {
        foldStorageKeyPrefix + path
    }

    static func foldStorageKey(forPath path: String) -> String {
        foldStorageKey(for: path)
    }

    static func loadCollapsedFoldLines(
        for path: String, defaults: UserDefaults = .standard
    ) -> Set<Int> {
        let raw = defaults.array(
            forKey: foldStorageKey(for: path)
        ) as? [Int] ?? []
        return Set(raw)
    }

    static func loadCollapsedFoldLines(
        forPath path: String, defaults: UserDefaults = .standard
    ) -> Set<Int> {
        loadCollapsedFoldLines(for: path, defaults: defaults)
    }

    static func loadCollapsedFoldLines(
        path: String, defaults: UserDefaults = .standard
    ) -> Set<Int> {
        loadCollapsedFoldLines(for: path, defaults: defaults)
    }

    static func saveCollapsedFoldLines(
        _ collapsed: Set<Int>, for path: String,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(
            Array(collapsed).sorted(),
            forKey: foldStorageKey(for: path)
        )
    }

    static func saveCollapsedFoldLines(
        _ collapsed: Set<Int>, forPath path: String,
        defaults: UserDefaults = .standard
    ) {
        saveCollapsedFoldLines(
            collapsed, for: path, defaults: defaults
        )
    }

    static func saveCollapsedFoldLines(
        _ collapsed: Set<Int>, path: String,
        defaults: UserDefaults = .standard
    ) {
        saveCollapsedFoldLines(
            collapsed, for: path, defaults: defaults
        )
    }

    /// 从持久化存储恢复时，只保留当前文件仍有效的折叠头行。
    static func restoredCollapsedFoldLines(
        _ stored: [Int], regions: [FoldRegion]
    ) -> Set<Int> {
        prunedCollapsed(Set(stored), regions: regions)
    }

    static func restoredCollapsedFoldLines(
        stored: [Int], regions: [FoldRegion]
    ) -> Set<Int> {
        restoredCollapsedFoldLines(stored, regions: regions)
    }

    static func restoredCollapsedFoldLines(
        from stored: [Int], regions: [FoldRegion]
    ) -> Set<Int> {
        restoredCollapsedFoldLines(stored, regions: regions)
    }

    /// 要让某行可见必须展开的已折叠头行（查找/跳转落进折叠区时用）。
    static func collapsedHeadsHiding(
        line: Int, regions: [FoldRegion], collapsed: Set<Int>
    ) -> Set<Int> {
        Set(regions
            .filter { collapsed.contains($0.startLine) && $0.hides(line: line) }
            .map(\.startLine))
    }

    /// 「折叠/展开当前代码块」的目标区域：
    /// 折叠时取包住光标行的最内层未折区域，光标在头行上则取该行
    /// 开的最外层（与点行号槽箭头一致）；展开时取包住光标行的
    /// 最内层已折区域，光标在已折头行上取该头行区域。
    static func foldTarget(
        atLine line: Int, regions: [FoldRegion],
        collapsed: Set<Int>, folding: Bool
    ) -> FoldRegion? {
        let candidates = regions.filter {
            $0.contains(line: line)
                && collapsed.contains($0.startLine) != folding
        }
        if let head = candidates.filter({ $0.startLine == line })
            .min(by: { $0.depth < $1.depth }) {
            return head
        }
        return candidates.max {
            ($0.depth, -$0.hiddenLineCount) < ($1.depth, -$1.hiddenLineCount)
        }
    }

    /// 文本编辑后平移折叠头行号：编辑区之前的头行不动，之后的按
    /// 行增量平移，头行本身被删掉的记录丢弃（其余失效项靠
    /// prunedCollapsed 在投影时清理）。
    static func adjustCollapsed(
        _ collapsed: Set<Int>, replacing range: NSRange,
        with replacement: String, in text: String
    ) -> Set<Int> {
        guard !collapsed.isEmpty else { return collapsed }
        let starts = lineStarts(of: text)
        let ns = text as NSString
        let location = min(max(0, range.location), ns.length)
        let length = min(max(0, range.length), ns.length - location)
        let end = location + length
        let editStartLine = lineNumber(forOffset: location, lineStarts: starts)
        let editEndLine = lineNumber(forOffset: end, lineStarts: starts)
        let removedNewlines = ns.substring(
            with: NSRange(location: location, length: length)
        ).filter { $0 == "\n" }.count
        let delta = replacement.filter { $0 == "\n" }.count - removedNewlines

        var result: Set<Int> = []
        for head in collapsed {
            if head < editStartLine {
                result.insert(head)
            } else if head > editEndLine {
                result.insert(head + delta)
            } else if head == editEndLine, head > editStartLine,
                      head <= starts.count, end == starts[head - 1] {
                // 编辑恰好结束在头行行首（删掉上一整行之类），
                // 头行内容没被碰，按增量平移。
                result.insert(head + delta)
            } else if head == editStartLine {
                // 编辑在头行内：行首插入多行会把头行整体推下去；
                // 编辑跨过头行且从行首开始则头行已被删。
                let headStart = head <= starts.count ? starts[head - 1] : 0
                if location == headStart, length == 0, delta > 0 {
                    result.insert(head + delta)
                } else if location <= headStart, editEndLine > head {
                    continue
                } else {
                    result.insert(head)
                }
            }
            // 其余情况头行落在被替换区间内部，记录丢弃。
        }
        return result
    }

    // MARK: - 折叠投影（源码 ↔ 显示文本映射）

    /// 折叠后的显示文本与双向偏移映射。显示文本是源码可见行
    /// 以 \n 连接（不加占位符），所以行内列偏移原样对应，
    /// 只有行号/行首偏移需要平移。
    struct FoldProjection: Equatable {
        var displayText: String
        /// 显示行（下标 0 起）对应的源码行号（1 起）。
        var visibleSourceLines: [Int]
        var sourceLineStarts: [Int]
        var displayLineStarts: [Int]
        var sourceLength: Int
        var displayLength: Int
        /// 被藏源码行 → 藏它的可见头行（跳转落进折叠区时钳到头行尾）。
        var hiddenLineHeads: [Int: Int]
        /// 源码总行数；无折叠（identity）时不用建行表也能回答行号。
        var lineCount: Int
        /// 已折叠的头行集合（显示占位附加在这些行末尾）。
        var foldedHeads: Set<Int> = []
        /// 折叠占位文本（仅显示，不进入源码）。
        var placeholder: String = EditorAssist.foldedPlaceholder

        var displayLineCount: Int {
            isIdentity ? max(1, lineCount) : visibleSourceLines.count
        }
        var isIdentity: Bool { hiddenLineHeads.isEmpty }

        func sourceLine(forDisplayLine displayLine: Int) -> Int {
            if isIdentity {
                return min(max(1, displayLine), max(1, lineCount))
            }
            let index = min(max(1, displayLine), displayLineCount) - 1
            return visibleSourceLines[index]
        }

        func displayLine(forSourceLine sourceLine: Int) -> Int? {
            guard hiddenLineHeads[sourceLine] == nil else { return nil }
            if isIdentity {
                return sourceLine >= 1 && sourceLine <= max(1, lineCount)
                    ? sourceLine : nil
            }
            // visibleSourceLines 升序，二分查找。
            var low = 0
            var high = visibleSourceLines.count - 1
            while low <= high {
                let mid = (low + high) / 2
                if visibleSourceLines[mid] == sourceLine { return mid + 1 }
                if visibleSourceLines[mid] < sourceLine {
                    low = mid + 1
                } else {
                    high = mid - 1
                }
            }
            return nil
        }

        func isSourceLineVisible(_ sourceLine: Int) -> Bool {
            displayLine(forSourceLine: sourceLine) != nil
        }

        /// 显示偏移 → 源码偏移。落在行尾换行符上映射到源码该行行尾，
        /// 落在下一行行首映射到源码下一可见行行首（两者相差被藏行，
        /// 选区跨折叠区删除时会连被藏代码一起删，与 Xcode 一致）。
        func sourceOffset(forDisplayOffset offset: Int) -> Int {
            if isIdentity {
                return min(max(0, offset), sourceLength)
            }
            let clamped = min(max(0, offset), displayLength)
            let displayLine = lineNumber(
                forOffset: clamped, lineStarts: displayLineStarts
            )
            let sourceLine = sourceLine(forDisplayLine: displayLine)
            let column = clamped - displayLineStarts[displayLine - 1]
            return sourceLineStarts[sourceLine - 1]
                + min(column, sourceLineLength(sourceLine))
        }

        /// 源码偏移 → 显示偏移；落在被藏行返回 nil。
        func displayOffset(forSourceOffset offset: Int) -> Int? {
            if isIdentity {
                return min(max(0, offset), sourceLength)
            }
            let clamped = min(max(0, offset), sourceLength)
            let sourceLine = lineNumber(
                forOffset: clamped, lineStarts: sourceLineStarts
            )
            guard let displayLine = displayLine(forSourceLine: sourceLine)
            else { return nil }
            let column = clamped - sourceLineStarts[sourceLine - 1]
            return displayLineStarts[displayLine - 1]
                + min(column, sourceLineLength(sourceLine))
        }

        /// 源码偏移 → 显示偏移，被藏时钳到藏它的头行行尾
        /// （选区请求来不及展开折叠时的兜底，不把光标放进看不见处）。
        func nearestDisplayOffset(forSourceOffset offset: Int) -> Int {
            if isIdentity {
                return min(max(0, offset), sourceLength)
            }
            if let display = displayOffset(forSourceOffset: offset) {
                return display
            }
            let clamped = min(max(0, offset), sourceLength)
            let sourceLine = lineNumber(
                forOffset: clamped, lineStarts: sourceLineStarts
            )
            guard let head = hiddenLineHeads[sourceLine],
                  let headDisplayLine = displayLine(forSourceLine: head)
            else { return 0 }
            return displayLineStarts[headDisplayLine - 1]
                + sourceLineLength(head)
        }

        func sourceRange(forDisplayRange range: NSRange) -> NSRange {
            let start = sourceOffset(forDisplayOffset: range.location)
            let end = sourceOffset(
                forDisplayOffset: range.location + range.length
            )
            return NSRange(
                location: min(start, end), length: abs(end - start)
            )
        }

        /// 源码区间 → 显示区间；任一端落在被藏行返回 nil
        /// （查找匹配在折叠区内时不高亮，跳过去时先展开）。
        func displayRange(forSourceRange range: NSRange) -> NSRange? {
            guard let start = displayOffset(forSourceOffset: range.location),
                  let end = displayOffset(
                      forSourceOffset: range.location + range.length
                  )
            else { return nil }
            return NSRange(
                location: min(start, end), length: abs(end - start)
            )
        }

        private func sourceLineLength(_ sourceLine: Int) -> Int {
            let start = sourceLineStarts[sourceLine - 1]
            let end = sourceLine < sourceLineStarts.count
                ? sourceLineStarts[sourceLine] - 1
                : sourceLength
            return max(0, end - start)
        }
    }

    static func projection(
        text: String, collapsed: Set<Int>,
        regions: [FoldRegion]? = nil
    ) -> FoldProjection {
        let allRegions = regions ?? foldRegions(in: text)
        let effective = prunedCollapsed(collapsed, regions: allRegions)
        let nsLength = (text as NSString).length
        if effective.isEmpty {
            // 无折叠：显示文本就是源码。不重建行表/逐行拼字符串，
            // 大文件每敲一个字都省掉一次整文件 O(n) 拼接。
            var lines = 1
            for unit in text.utf16 where unit == 0x0A { lines += 1 }
            return FoldProjection(
                displayText: text,
                visibleSourceLines: Array(1...max(1, lines)),
                sourceLineStarts: [],
                displayLineStarts: [],
                sourceLength: nsLength,
                displayLength: nsLength,
                hiddenLineHeads: [:],
                lineCount: lines
            )
        }
        let starts = lineStarts(of: text)
        let visible = visibleLines(
            lineCount: starts.count, regions: allRegions,
            collapsed: effective
        )
        let ns = text as NSString
        var displayText = ""
        var displayStarts: [Int] = []
        var displayLength = 0
        for (index, line) in visible.enumerated() {
            if index > 0 {
                displayText += "\n"
                displayLength += 1
            }
            displayStarts.append(displayLength)
            let lineStart = starts[line - 1]
            let lineEnd = line < starts.count
                ? starts[line] - 1 : ns.length
            let content = ns.substring(
                with: NSRange(location: lineStart, length: lineEnd - lineStart)
            )
            displayText += content
            displayLength += (content as NSString).length
            // 折叠块在起始行末尾显示省略占位，提示下方藏了内容；
            // 占位只在投影文本中，不写回源码，映射时按源码行长钳制。
            if effective.contains(line) {
                displayText += EditorAssist.foldedPlaceholder
                displayLength += (
                    EditorAssist.foldedPlaceholder as NSString
                ).length
            }
        }
        // 被藏行 → 藏它的最外层已折区域头行（该头行本身可见）。
        var hiddenHeads: [Int: Int] = [:]
        for region in allRegions where effective.contains(region.startLine) {
            // 嵌套折叠时同一行被多层藏住，取最外层头行（它可见）：
            // 外层头行号最小，逐层取 min 即可。
            for line in (region.startLine + 1)..<region.endLine {
                if let existing = hiddenHeads[line] {
                    hiddenHeads[line] = min(existing, region.startLine)
                } else {
                    hiddenHeads[line] = region.startLine
                }
            }
        }
        return FoldProjection(
            displayText: displayText,
            visibleSourceLines: visible,
            sourceLineStarts: starts,
            displayLineStarts: displayStarts,
            sourceLength: ns.length,
            displayLength: displayLength,
            hiddenLineHeads: hiddenHeads,
            lineCount: starts.count,
            foldedHeads: effective,
            placeholder: EditorAssist.foldedPlaceholder
        )
    }

    // MARK: - 自动缩进

    /// 一次程序化文本编辑（源码坐标）：替换 range 为 replacement，
    /// 编辑后选区落在 selection。
    struct TextEdit: Equatable {
        var range: NSRange
        var replacement: String
        var selection: NSRange

        func applying(to text: String) -> String {
            let ns = text as NSString
            let location = min(max(0, range.location), ns.length)
            let length = min(max(0, range.length), ns.length - location)
            let result = NSMutableString(string: text)
            result.replaceCharacters(
                in: NSRange(location: location, length: length),
                with: replacement
            )
            return result as String
        }
    }

    /// 从文件现有缩进推断缩进单位：以 Tab 缩进为主返回 "\t"，
    /// 空格缩进取各行缩进量的最大公约数（2/4 空格文件都能认），
    /// 推断不出（空文件/无缩进）默认 4 空格，与 Xcode 默认一致。
    static func indentUnit(in text: String) -> String {
        var tabLines = 0
        var spaceCounts: [Int] = []
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if line.hasPrefix("\t") {
                tabLines += 1
            } else if line.hasPrefix(" ") {
                spaceCounts.append(line.prefix { $0 == " " }.count)
            }
        }
        if tabLines > 0, tabLines >= spaceCounts.count {
            return "\t"
        }
        guard !spaceCounts.isEmpty else { return "    " }
        var divisor = spaceCounts[0]
        for count in spaceCounts.dropFirst() {
            divisor = gcd(divisor, count)
        }
        if (2...8).contains(divisor) {
            return String(repeating: " ", count: divisor)
        }
        return "    "
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var a = a
        var b = b
        while b != 0 {
            (a, b) = (b, a % b)
        }
        return a
    }

    /// 回车编辑：新行继承当前行缩进；当前行以开括号结尾、括号净
    /// 未闭合、或以 case/default 标签结尾时多缩进一级；
    /// 光标恰在成对括号之间（`{|}`、`foo(|)`）时展开成三行，
    /// 光标落在中间行。选区非空时替换选区，缩进按选区起点行算。
    static func newlineEdit(
        in text: String, selection: NSRange, indentUnit unit: String? = nil
    ) -> TextEdit {
        let ns = text as NSString
        let indent = unit ?? indentUnit(in: text)
        let location = min(max(0, selection.location), ns.length)
        let length = min(max(0, selection.length), ns.length - location)
        let safeSelection = NSRange(location: location, length: length)

        if length == 0,
           let expansion = bracketExpansionEdit(
               in: text, cursor: location, indentUnit: indent
           ) {
            return expansion
        }

        let starts = lineStarts(of: text)
        let line = lineNumber(forOffset: location, lineStarts: starts)
        let lineStart = starts[line - 1]
        let lineIndent = leadingWhitespace(ofLine: line, in: text, starts: starts)
        let column = location - lineStart

        let insertedIndent: String
        if length == 0, column <= (lineIndent as NSString).length {
            // 光标在行首缩进内回车：补齐被推到下一行的那部分缩进，
            // 代码行缩进保持不变（行首回车即在上方插入空行）。
            insertedIndent = String(lineIndent.prefix(column))
        } else {
            let masked = SwiftSourceMask.mask(text)
            let segment = (masked as NSString).substring(
                with: NSRange(location: lineStart, length: location - lineStart)
            )
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            var extra = false
            if let last = trimmed.last, "{([".contains(last) {
                extra = true
            } else if bracketDelta(in: segment) > 0 {
                extra = true
            } else if isCaseLabel(trimmed) {
                extra = true
            }
            insertedIndent = lineIndent + (extra ? indent : "")
        }
        let replacement = "\n" + insertedIndent
        return TextEdit(
            range: safeSelection,
            replacement: replacement,
            selection: NSRange(
                location: location + (replacement as NSString).length,
                length: 0
            )
        )
    }

    /// 光标在成对括号之间回车的三行展开；不在则 nil。
    private static func bracketExpansionEdit(
        in text: String, cursor: Int, indentUnit indent: String
    ) -> TextEdit? {
        let units = Array(SwiftSourceMask.mask(text).utf16)
        var prev = cursor - 1
        while prev >= 0, units[prev] == 0x20 || units[prev] == 0x09 {
            prev -= 1
        }
        var next = cursor
        while next < units.count, units[next] == 0x20 || units[next] == 0x09 {
            next += 1
        }
        guard prev >= 0, next < units.count,
              openers.contains(units[prev]),
              matchingCloser(for: units[prev]) == units[next]
        else { return nil }
        let starts = lineStarts(of: text)
        let openerLine = lineNumber(forOffset: prev, lineStarts: starts)
        let outerIndent = leadingWhitespace(
            ofLine: openerLine, in: text, starts: starts
        )
        let replacement = "\n" + outerIndent + indent
            + "\n" + outerIndent
        let cursorAfter = prev + 1 + 1
            + (outerIndent as NSString).length
            + (indent as NSString).length
        return TextEdit(
            range: NSRange(location: prev + 1, length: next - prev - 1),
            replacement: replacement,
            selection: NSRange(location: cursorAfter, length: 0)
        )
    }

    /// 在只有缩进的行上敲闭括号：先把缩进对齐到配对开括号所在行
    /// 的缩进再插入（找不到配对开括号则退一级）。行上有代码、
    /// 或缩进已对齐时返回 nil，走系统默认插入。
    static func closingBracketEdit(
        in text: String, selection: NSRange, bracket: Character,
        indentUnit unit: String? = nil
    ) -> TextEdit? {
        let ns = text as NSString
        let location = min(max(0, selection.location), ns.length)
        guard selection.length == 0 else { return nil }
        let starts = lineStarts(of: text)
        let line = lineNumber(forOffset: location, lineStarts: starts)
        let lineStart = starts[line - 1]
        let prefix = ns.substring(
            with: NSRange(location: lineStart, length: location - lineStart)
        )
        guard !prefix.isEmpty,
              prefix.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }

        let indent = unit ?? indentUnit(in: text)
        let target: String
        if let openerOffset = unmatchedOpener(
            in: text, before: location, matching: bracket
        ) {
            let openerLine = lineNumber(
                forOffset: openerOffset, lineStarts: starts
            )
            target = leadingWhitespace(
                ofLine: openerLine, in: text, starts: starts
            )
        } else if prefix.hasSuffix(indent) {
            target = String(prefix.dropLast(indent.count))
        } else {
            return nil
        }
        guard target != prefix else { return nil }
        let replacement = target + String(bracket)
        return TextEdit(
            range: NSRange(location: lineStart, length: location - lineStart),
            replacement: replacement,
            selection: NSRange(
                location: lineStart + (replacement as NSString).length,
                length: 0
            )
        )
    }

    /// 敲冒号完成 case/default 标签时把该行缩进对齐到 switch 行
    /// （回车进 switch 体时多缩了一级，标签应退回与 switch 齐平，
    /// 随后回车再给标签体加一级，见 newlineEdit 的 case 规则）。
    /// 不是标签行或已对齐返回 nil。
    static func caseColonEdit(
        in text: String, selection: NSRange
    ) -> TextEdit? {
        let ns = text as NSString
        let location = min(max(0, selection.location), ns.length)
        guard selection.length == 0 else { return nil }
        let starts = lineStarts(of: text)
        let line = lineNumber(forOffset: location, lineStarts: starts)
        let lineStart = starts[line - 1]
        let prefix = ns.substring(
            with: NSRange(location: lineStart, length: location - lineStart)
        )
        let trimmed = prefix.trimmingCharacters(in: .whitespaces)
        guard isCaseLabel(trimmed + ":") else { return nil }
        let currentIndent = leadingWhitespace(
            ofLine: line, in: text, starts: starts
        )
        guard let openerOffset = unmatchedOpener(
            in: text, before: location, matching: "}"
        ) else { return nil }
        let openerLine = lineNumber(
            forOffset: openerOffset, lineStarts: starts
        )
        let target = leadingWhitespace(
            ofLine: openerLine, in: text, starts: starts
        )
        guard target != currentIndent else { return nil }
        let replacement = target
            + String(prefix.dropFirst(currentIndent.count)) + ":"
        return TextEdit(
            range: NSRange(location: lineStart, length: location - lineStart),
            replacement: replacement,
            selection: NSRange(
                location: lineStart + (replacement as NSString).length,
                length: 0
            )
        )
    }

    /// Tab 编辑：无选区时在光标处插入一个缩进单位；
    /// 有选区时把选区触及的每一行整体右移一级并保持选中原代码
    /// （选区恰好结束在行首时该行不算触及；空行不加尾随空白）。
    static func tabEdit(
        in text: String, selection: NSRange, indentUnit unit: String? = nil
    ) -> TextEdit {
        let ns = text as NSString
        let indent = unit ?? indentUnit(in: text)
        let location = min(max(0, selection.location), ns.length)
        let length = min(max(0, selection.length), ns.length - location)
        if length == 0 {
            return TextEdit(
                range: NSRange(location: location, length: 0),
                replacement: indent,
                selection: NSRange(
                    location: location + (indent as NSString).length,
                    length: 0
                )
            )
        }
        let starts = lineStarts(of: text)
        let startLine = lineNumber(forOffset: location, lineStarts: starts)
        var endLine = lineNumber(
            forOffset: location + length, lineStarts: starts
        )
        if endLine > startLine,
           location + length == starts[endLine - 1] {
            endLine -= 1
        }
        let rangeStart = starts[startLine - 1]
        let rangeEnd = endLine < starts.count
            ? starts[endLine] - 1 : ns.length
        var replacement = ""
        var startShift = 0
        var endShift = 0
        for line in startLine...endLine {
            if line > startLine { replacement += "\n" }
            let lineStart = starts[line - 1]
            let lineEnd = line < starts.count
                ? starts[line] - 1 : ns.length
            let content = ns.substring(
                with: NSRange(
                    location: lineStart, length: lineEnd - lineStart
                )
            )
            let prefixed = !content
                .trimmingCharacters(in: .whitespaces).isEmpty
            if prefixed {
                replacement += indent
                let shift = (indent as NSString).length
                if line <= startLine { startShift += shift }
                endShift += shift
            }
            replacement += content
        }
        return TextEdit(
            range: NSRange(
                location: rangeStart, length: rangeEnd - rangeStart
            ),
            replacement: replacement,
            selection: NSRange(
                location: location + startShift,
                length: length + endShift - startShift
            )
        )
    }

    /// ⌘/ 行注释切换：对选区触及的每一行（无选区时当前行）加上
    /// 或去掉 `// ` 前缀；空行保持原样，全部已注释时取消注释。
    /// 不支持的扩展名、或选区全是空行时返回 nil。
    static func toggleLineComment(
        in text: String,
        selection: NSRange,
        fileExtension: String
    ) -> TextEdit? {
        guard MXSourceLanguage.supportsLineComments(
            fileExtension: fileExtension
        ) else { return nil }
        let ns = text as NSString
        let location = min(max(0, selection.location), ns.length)
        let length = min(max(0, selection.length), ns.length - location)
        let starts = lineStarts(of: text)
        let startLine = lineNumber(forOffset: location, lineStarts: starts)
        var endLine = lineNumber(
            forOffset: location + length, lineStarts: starts
        )
        if length > 0, endLine > startLine,
           location + length == starts[endLine - 1] {
            endLine -= 1
        }
        let rangeStart = starts[startLine - 1]
        let rangeEnd = endLine < starts.count
            ? starts[endLine] - 1 : ns.length
        var lines: [String] = []
        for line in startLine...endLine {
            let lineStart = starts[line - 1]
            let lineEnd = line < starts.count
                ? starts[line] - 1 : ns.length
            lines.append(ns.substring(with: NSRange(
                location: lineStart, length: lineEnd - lineStart
            )))
        }
        let nonEmpty = lines.filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard !nonEmpty.isEmpty else { return nil }
        let allCommented = nonEmpty.allSatisfy {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
        }
        var changed = false
        var newLines: [String] = []
        newLines.reserveCapacity(lines.count)
        var addedLengths = Array(repeating: 0, count: lines.count)
        var removedLengths = Array(repeating: 0, count: lines.count)
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else {
                newLines.append(line)
                continue
            }
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            let body = line.dropFirst(indent.count)
            if allCommented {
                guard body.hasPrefix("//") else {
                    newLines.append(line)
                    continue
                }
                let after = body.dropFirst(2)
                let removeSpace = after.first == " " ? 1 : 0
                let newLine = String(indent)
                    + String(after.dropFirst(removeSpace))
                newLines.append(newLine)
                removedLengths[index] = (line as NSString).length
                    - (newLine as NSString).length
                changed = true
            } else {
                let newLine = String(indent) + "// " + String(body)
                newLines.append(newLine)
                addedLengths[index] = (newLine as NSString).length
                    - (line as NSString).length
                changed = true
            }
        }
        guard changed else { return nil }
        let replacement = newLines.joined(separator: "\n")
        let newRangeLength = (replacement as NSString).length
        let newSelection: NSRange
        if length == 0 {
            // 零长度选区只涉及光标所在这一行，lines 只有一个元素。
            let column = location - starts[startLine - 1]
            let oldLine = lines[0]
            let indent = oldLine.prefix {
                $0 == " " || $0 == "\t"
            }.count
            var newColumn = column
            if addedLengths[0] > 0 {
                if column > indent {
                    newColumn = column + addedLengths[0]
                }
            } else if removedLengths[0] > 0 {
                if column > indent {
                    newColumn = max(indent, column - removedLengths[0])
                }
            }
            let lineLength = (newLines[0] as NSString).length
            newSelection = NSRange(
                location: rangeStart + min(newColumn, lineLength),
                length: 0
            )
        } else {
            newSelection = NSRange(
                location: rangeStart, length: newRangeLength
            )
        }
        return TextEdit(
            range: NSRange(location: rangeStart, length: rangeEnd - rangeStart),
            replacement: replacement,
            selection: newSelection
        )
    }

    /// 在行首缩进里退格：一次删到上一个缩进级边界，
    /// 而不是一个空格一个空格删。只删一个字符就够、
    /// 或不在纯空格缩进里时返回 nil，走系统默认删除。
    /// deletingRange 是系统提议删除的区间（光标前一个字符）。
    static func backspaceEdit(
        in text: String, deletingRange: NSRange,
        indentUnit unit: String? = nil
    ) -> TextEdit? {
        let ns = text as NSString
        guard deletingRange.length == 1,
              deletingRange.location >= 0,
              deletingRange.location < ns.length,
              ns.character(at: deletingRange.location) == 0x20
        else { return nil }
        let cursor = deletingRange.location + 1
        let starts = lineStarts(of: text)
        let line = lineNumber(forOffset: cursor, lineStarts: starts)
        let lineStart = starts[line - 1]
        let prefix = ns.substring(
            with: NSRange(location: lineStart, length: cursor - lineStart)
        )
        guard prefix.allSatisfy({ $0 == " " }) else { return nil }
        let indent = unit ?? indentUnit(in: text)
        let unitLength = indent == "\t" ? 4 : max(1, indent.count)
        let column = cursor - lineStart
        let targetColumn = ((column - 1) / unitLength) * unitLength
        let deleteCount = column - targetColumn
        guard deleteCount > 1 else { return nil }
        return TextEdit(
            range: NSRange(
                location: cursor - deleteCount, length: deleteCount
            ),
            replacement: "",
            selection: NSRange(location: cursor - deleteCount, length: 0)
        )
    }

    // MARK: 内部工具

    private static func isCaseLabel(_ trimmed: String) -> Bool {
        guard trimmed.hasSuffix(":") else { return false }
        return trimmed.hasPrefix("case ")
            || trimmed.hasPrefix("case\t")
            || trimmed == "default:"
            || trimmed.hasPrefix("@unknown default")
    }

    /// 一段遮罩源码的括号净增量（开 - 闭）。
    private static func bracketDelta(in segment: String) -> Int {
        var delta = 0
        for unit in segment.utf16 {
            if openers.contains(unit) { delta += 1 }
            if closers.contains(unit) { delta -= 1 }
        }
        return delta
    }

    /// 光标之前最近的、与给定闭括号配对的未闭合开括号位置。
    private static func unmatchedOpener(
        in text: String, before offset: Int, matching closer: Character
    ) -> Int? {
        let units = Array(SwiftSourceMask.mask(text).utf16)
        let wanted: UInt16
        switch closer {
        case ")": wanted = 0x28
        case "]": wanted = 0x5B
        default: wanted = 0x7B
        }
        var stack: [(offset: Int, unit: UInt16)] = []
        for index in 0..<min(offset, units.count) {
            let unit = units[index]
            if openers.contains(unit) {
                stack.append((index, unit))
            } else if closers.contains(unit),
                      let top = stack.last,
                      matchingCloser(for: top.unit) == unit {
                stack.removeLast()
            }
        }
        return stack.last { $0.unit == wanted }?.offset
    }

    private static func leadingWhitespace(
        ofLine line: Int, in text: String, starts: [Int]
    ) -> String {
        let ns = text as NSString
        guard line >= 1, line <= starts.count else { return "" }
        var index = starts[line - 1]
        while index < ns.length {
            let unit = ns.character(at: index)
            guard unit == 0x20 || unit == 0x09 else { break }
            index += 1
        }
        return ns.substring(
            with: NSRange(
                location: starts[line - 1],
                length: index - starts[line - 1]
            )
        )
    }

    private static func lineStarts(of text: String) -> [Int] {
        var starts = [0]
        for (index, unit) in text.utf16.enumerated() where unit == 0x0A {
            starts.append(index + 1)
        }
        return starts
    }

    private static func lineNumber(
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
}
