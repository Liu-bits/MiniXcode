import Foundation

// MARK: - 代码格式化（纯逻辑，UI 在 EditorView，设置在 AppSettings）
//
// 本地格式化，不依赖 SwiftFormat/SourceKit：
// - Swift 与同类花括号语言（C/C++/Java/Kotlin/JS/TS/CSS/Go/Rust/
//   C#/PHP/Objective-C）：按括号栈重新缩进（相当于 Xcode 的
//   Re-Indent ⌃I），处理 switch case 与 case 体、} else {、
//   独立 else/catch、成员链 .modifier、运算符续行、where 子句；
//   缩进单位按设置或从文件现有风格推断（Tab/2/4 空格）。
// - JSON（含 .xcstrings）：真解析后美化，键顺序与字符串/数字
//   字面量原样保留（不经 JSONSerialization，不重排键、不改
//   转义），空对象/数组保持 {} / [] 一行；解析失败如实报错、
//   一个字都不改。选区格式化可对 JSON 片段（对象/数组/值）做。
// - XML/HTML/plist/entitlements：只重缩进以 < 开头的标签行，
//   纯文本行与注释/CDATA 内部原样保留（plist <string> 的
//   空白是内容，不能动）。
// - Markdown/纯文本：只去行尾空白（Markdown 双空格硬换行
//   保留）、补文末换行；围栏代码块内部不动，不折叠空行。
//
// 诚实边界：这不是 SwiftFormat——不重排声明、不折行/展开
// 长行、不改运算符间距与括号内排版（foo(a,b) 不会变成
// foo(a, b)），只动行首缩进与行尾/空行/文末换行这类空白。
// 字符串与注释内容永不改写：多行字符串（"""）与块注释的
// 内部行、收尾行原样保留（收尾 """ 的缩进决定内容剥离量，
// 动它就改了字符串值）；括号深度走 SwiftSourceMask 遮罩，
// 注释/字符串里的括号不算。正则字面量里的括号仍可能让深度
// 算错（与折叠/括号匹配同一已知边界）；括号不配平时照样
// 按现有结构缩进并在 warnings 里明说，不假装没事。

/// 缩进风格设置：跟随文件推断 / 固定 2 空格 / 4 空格 / Tab。
public enum MXFormatIndentStyle: String, Codable, CaseIterable,
    Equatable, Sendable {
    case infer
    case twoSpaces
    case fourSpaces
    case tab

    public func title(chinese: Bool) -> String {
        switch self {
        case .infer:
            return chinese ? "跟随文件" : "Infer from File"
        case .twoSpaces:
            return chinese ? "2 空格" : "2 Spaces"
        case .fourSpaces:
            return chinese ? "4 空格" : "4 Spaces"
        case .tab:
            return "Tab"
        }
    }

    /// 固定风格的缩进单位；.infer 返回 nil（由格式化器推断）。
    public var fixedUnit: String? {
        switch self {
        case .infer: return nil
        case .twoSpaces: return "  "
        case .fourSpaces: return "    "
        case .tab: return "\t"
        }
    }
}

/// 格式化选项（设置页四项与这里一一对应）。
public struct MXCodeFormatOptions: Equatable, Sendable {
    public var indentStyle: MXFormatIndentStyle = .infer
    /// 去掉行尾空白（受保护行除外；Markdown 保留双空格硬换行）。
    public var trimTrailingWhitespace: Bool = true
    /// 连续空行最多保留一行（仅代码/JSON/XML，纯文本不折叠）。
    public var collapseBlankLines: Bool = true
    /// 非空文件文末补一个换行（已有多个换行收成一个）。
    public var ensureFinalNewline: Bool = true

    public init() {}
}

/// 格式化识别出的语言类别（决定走哪套规则）。
public enum MXCodeFormatLanguage: String, Equatable, Sendable {
    case swift
    case braceCode
    case json
    case xml
    case plainText
}

/// 一次格式化的结果：新全文 + 改动统计 + 映射后的选区。
public struct MXCodeFormatResult: Equatable {
    public var text: String
    public var language: MXCodeFormatLanguage
    /// 实际使用的缩进单位（推断结果也如实报出）。
    public var indentUnit: String
    /// 被改动的行数（含被折叠掉的空行）；0 表示已是格式化状态。
    public var changedLineCount: Int
    /// 格式化后应恢复的选区（源码坐标）：整文件格式化映射原
    /// 选区端点，选区格式化选中格式化后的整行范围。
    public var selection: NSRange
    /// 诚实提醒：括号不配平、受保护行未动等。
    public var warnings: [String]

    public var didChange: Bool { changedLineCount > 0 }
}

public enum MXCodeFormatError: Error, Equatable {
    case unsupportedExtension(String)
    case invalidJSON(String)

    public func message(chinese: Bool) -> String {
        switch self {
        case .unsupportedExtension(let ext):
            return chinese
                ? "暂不支持格式化 .\(ext) 文件，未做任何改动。"
                : "Formatting .\(ext) files is not supported yet; "
                    + "nothing was changed."
        case .invalidJSON(let detail):
            return chinese
                ? "JSON 解析失败，未做任何改动：\(detail)"
                : "Invalid JSON; nothing was changed: \(detail)"
        }
    }
}

/// 格式化范围：全文，或选区触及的整行（JSON 为选区片段）。
public enum MXCodeFormatScope: Equatable {
    case document
    case selection(NSRange)
}

public enum MXCodeFormatter {

    private static let braceExtensions: Set<String> = [
        "c", "h", "cpp", "cxx", "cc", "hpp", "hh", "hxx", "m", "mm",
        "java", "kt", "kts", "js", "jsx", "ts", "tsx",
        "css", "scss", "go", "rs", "cs", "php",
    ]
    private static let xmlExtensions: Set<String> = [
        "xml", "html", "htm", "plist", "entitlements",
        "storyboard", "xib", "svg",
    ]
    private static let plainExtensions: Set<String> = [
        "md", "markdown", "txt", "text", "strings",
    ]

    /// 扩展名 → 语言类别；nil 表示不支持格式化。
    /// 无扩展名按 Swift 对待（与 SymbolIndex/EditorAssist 同口径）。
    public static func language(
        forExtension fileExtension: String
    ) -> MXCodeFormatLanguage? {
        let ext = fileExtension.lowercased()
        if ext.isEmpty || ext == "swift" { return .swift }
        if braceExtensions.contains(ext) { return .braceCode }
        if ext == "json" || ext == "xcstrings" { return .json }
        if xmlExtensions.contains(ext) { return .xml }
        if plainExtensions.contains(ext) { return .plainText }
        return nil
    }

    public static func supports(fileExtension: String) -> Bool {
        language(forExtension: fileExtension) != nil
    }

    /// 格式化。scope 为 .document 格式化全文（cursor 供映射
    /// 格式化后的光标位置）；.selection 扩展到整行只格式化
    /// 选区触及的行（JSON 则解析选区片段本身），选区外的行
    /// 一个字不动。选区长度为 0 时格式化光标所在行
    /// （与 Xcode ⌃I 无选区时一致）。
    public static func format(
        text: String,
        fileExtension: String,
        scope: MXCodeFormatScope = .document,
        cursor: NSRange? = nil,
        options: MXCodeFormatOptions = MXCodeFormatOptions()
    ) throws -> MXCodeFormatResult {
        let selection: NSRange?
        switch scope {
        case .document: selection = nil
        case .selection(let range): selection = range
        }
        guard let language = language(forExtension: fileExtension)
        else {
            throw MXCodeFormatError.unsupportedExtension(
                fileExtension.lowercased()
            )
        }
        let normalized = normalizeLineEndings(text)
        if normalized.isEmpty {
            return MXCodeFormatResult(
                text: normalized, language: language,
                indentUnit: indentUnit(
                    for: normalized, language: language,
                    options: options
                ),
                changedLineCount: 0,
                selection: cursor ?? NSRange(location: 0, length: 0),
                warnings: []
            )
        }
        switch language {
        case .json:
            return try formatJSON(
                text: normalized, selection: selection,
                cursor: cursor, options: options
            )
        case .swift, .braceCode:
            return formatBraceCode(
                text: normalized, language: language,
                selection: selection, cursor: cursor,
                options: options
            )
        case .xml:
            return formatXML(
                text: normalized, selection: selection,
                cursor: cursor, options: options
            )
        case .plainText:
            return formatPlainText(
                text: normalized,
                isMarkdown: ["md", "markdown"].contains(
                    fileExtension.lowercased()
                ),
                selection: selection, cursor: cursor,
                options: options
            )
        }
    }

    /// CRLF/CR 统一成 LF。注意：这会改多行字符串字面量里的
    /// 行尾——Swift 源码里多行字符串的换行本来就按 LF 解释，
    /// 且项目文件由编辑器以 LF 保存，实际影响为零；仍在
    /// warnings 逻辑之外如实写在这里，不藏。
    private static func normalizeLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func indentUnit(
        for text: String, language: MXCodeFormatLanguage,
        options: MXCodeFormatOptions
    ) -> String {
        if let fixed = options.indentStyle.fixedUnit { return fixed }
        let inferred = EditorAssist.indentUnit(in: text)
        // 推断不出时 EditorAssist 默认 4 空格；JSON/XML 惯例
        // 是 2 空格（文件已有缩进时推断结果优先，不受影响）。
        let hasIndent = text.components(separatedBy: "\n").contains {
            ($0.hasPrefix(" ") || $0.hasPrefix("\t"))
                && !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
        if !hasIndent, language == .json || language == .xml {
            return "  "
        }
        return inferred
    }

    // MARK: - 行模型（选区扩展 / 组装 / 选区映射共用）

    /// 一行输出及其来源行号（1 起）；被折叠的空行不产生输出行。
    private struct OutputLine {
        var text: String
        var sourceLine: Int
    }

    private static func lines(of text: String) -> [String] {
        // 空文本也是一行（与编辑器行号口径一致）。
        text.components(separatedBy: "\n")
    }

    /// 选区触及的整行范围（1 起，含端点）；nil 选区 = 全文。
    /// 选区恰好结束在行首时该行不算触及（与 Tab 整块右移一致）。
    private static func targetLineRange(
        selection: NSRange?, in text: String
    ) -> ClosedRange<Int> {
        let all = lines(of: text)
        guard let selection else { return 1...all.count }
        let ns = text as NSString
        let location = min(max(0, selection.location), ns.length)
        let length = min(max(0, selection.length), ns.length - location)
        let starts = lineStarts(of: text)
        let startLine = lineNumber(forOffset: location, starts: starts)
        var endLine = lineNumber(
            forOffset: location + length, starts: starts
        )
        if length > 0, endLine > startLine,
           location + length == starts[endLine - 1] {
            endLine -= 1
        }
        return startLine...max(startLine, endLine)
    }

    private static func lineStarts(of text: String) -> [Int] {
        var starts = [0]
        for (index, unit) in text.utf16.enumerated() where unit == 0x0A {
            starts.append(index + 1)
        }
        return starts
    }

    private static func lineNumber(
        forOffset offset: Int, starts: [Int]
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

    /// 把目标行范围的输出行与范围外原行组装成全文，
    /// 并算改动行数与映射后的选区。
    private static func assemble(
        originalText: String,
        targetRange: ClosedRange<Int>,
        formatted: [OutputLine],
        selection: NSRange?,
        isSelectionFormat: Bool,
        options: MXCodeFormatOptions,
        applyFinalNewline: Bool
    ) -> (text: String, changedLineCount: Int, selection: NSRange) {
        let originalLines = lines(of: originalText)
        var output: [OutputLine] = []
        for line in 1..<targetRange.lowerBound {
            output.append(OutputLine(
                text: originalLines[line - 1], sourceLine: line
            ))
        }
        output.append(contentsOf: formatted)
        if targetRange.upperBound < originalLines.count {
            for line in (targetRange.upperBound + 1)...originalLines.count {
                output.append(OutputLine(
                    text: originalLines[line - 1], sourceLine: line
                ))
            }
        }

        // 文末换行：只在格式化范围触及文末时处理，
        // 选区格式化不顺手改文件尾巴。
        if applyFinalNewline, options.ensureFinalNewline,
           targetRange.upperBound == originalLines.count {
            while output.count > 1, output.last?.text.isEmpty == true {
                output.removeLast()
            }
            if !(output.count == 1 && output[0].text.isEmpty) {
                output.append(OutputLine(
                    text: "", sourceLine: originalLines.count
                ))
            }
        }

        var changed = 0
        let formattedBySource = Dictionary(
            formatted.map { ($0.sourceLine, $0.text) },
            uniquingKeysWith: { first, _ in first }
        )
        for line in targetRange {
            if let newText = formattedBySource[line] {
                if newText != originalLines[line - 1] { changed += 1 }
            } else {
                changed += 1 // 被折叠掉的行
            }
        }
        // 文末换行增删也算改动（否则「已格式化」判断会漏）。
        let newText = output.map(\.text).joined(separator: "\n")
        if changed == 0, newText != originalText { changed = 1 }

        let mapped = mapSelection(
            selection: selection,
            isSelectionFormat: isSelectionFormat,
            targetRange: targetRange,
            originalLines: originalLines,
            output: output,
            newText: newText
        )
        return (newText, changed, mapped)
    }

    private static func mapSelection(
        selection: NSRange?,
        isSelectionFormat: Bool,
        targetRange: ClosedRange<Int>,
        originalLines: [String],
        output: [OutputLine],
        newText: String
    ) -> NSRange {
        let newStarts = lineStarts(of: newText)
        func offset(ofOutputIndex index: Int, column: Int) -> Int {
            let clamped = min(max(0, index), output.count - 1)
            let lineLength = (output[clamped].text as NSString).length
            return newStarts[clamped] + min(max(0, column), lineLength)
        }
        if isSelectionFormat {
            // 选中格式化后的整行范围（不含尾随换行）。
            let indices = output.indices.filter {
                targetRange.contains(output[$0].sourceLine)
            }
            guard let first = indices.first, let last = indices.last
            else { return NSRange(location: 0, length: 0) }
            let start = newStarts[first]
            let end = offset(
                ofOutputIndex: last,
                column: (output[last].text as NSString).length
            )
            return NSRange(location: start, length: max(0, end - start))
        }
        guard let selection else {
            return NSRange(location: 0, length: 0)
        }
        // 整文件格式化：逐端点按「同源行 + 列随缩进平移」映射；
        // 源行被折叠掉时落到前一个保留行的行尾。
        let originalStarts = lineStarts(
            of: originalLines.joined(separator: "\n")
        )
        func mapOffset(_ rawOffset: Int) -> Int {
            let total = (originalStarts.last ?? 0)
                + ((originalLines.last ?? "") as NSString).length
            let clamped = min(max(0, rawOffset), total)
            let sourceLine = lineNumber(
                forOffset: clamped, starts: originalStarts
            )
            let column = clamped - originalStarts[sourceLine - 1]
            let originalLine = originalLines[sourceLine - 1]
            let originalIndent = leadingWhitespaceLength(originalLine)
            if let index = output.firstIndex(
                where: { $0.sourceLine == sourceLine }
            ) {
                let newIndent = leadingWhitespaceLength(output[index].text)
                let newColumn = column <= originalIndent
                    ? min(column, newIndent)
                    : column + (newIndent - originalIndent)
                return offset(ofOutputIndex: index, column: newColumn)
            }
            // 被折叠的空行：落到它之前最后一个保留行行尾。
            let before = output.indices.filter {
                output[$0].sourceLine < sourceLine
            }
            guard let index = before.last else { return 0 }
            return offset(
                ofOutputIndex: index,
                column: (output[index].text as NSString).length
            )
        }
        let start = mapOffset(selection.location)
        let end = mapOffset(selection.location + selection.length)
        return NSRange(
            location: min(start, end), length: abs(end - start)
        )
    }

    private static func leadingWhitespaceLength(_ line: String) -> Int {
        var count = 0
        for unit in line.utf16 {
            guard unit == 0x20 || unit == 0x09 else { break }
            count += 1
        }
        return count
    }

    private static func trimmedTrailing(_ line: String) -> String {
        var result = line
        while let last = result.last, last == " " || last == "\t" {
            result.removeLast()
        }
        return result
    }

    // MARK: - 花括号语言重新缩进

    private struct Frame {
        var opener: Character // { ( [
        var isSwitch: Bool = false
    }

    private static func formatBraceCode(
        text: String,
        language: MXCodeFormatLanguage,
        selection: NSRange?,
        cursor: NSRange?,
        options: MXCodeFormatOptions
    ) -> MXCodeFormatResult {
        let unit = indentUnit(
            for: text, language: language, options: options
        )
        let allLines = lines(of: text)
        let target = targetLineRange(selection: selection, in: text)
        let maskedLines = lines(of: maskForBraceCode(
            text, language: language
        ))
        let protected = protectedLines(in: text, language: language)

        var warnings: [String] = []
        let protectedInTarget = protected.filter { target.contains($0) }
        if !protectedInTarget.isEmpty {
            warnings.append(
                "多行字符串/块注释内部 \(protectedInTarget.count) 行"
                    + "原样保留，未重新缩进。"
            )
        }

        var stack: [Frame] = []
        var pendingSwitch = false
        var previousLevel = 0
        var previousMaskedTrimmed = ""
        var previousWasBlank = true
        var previousWasComment = false
        var continuationPending = false
        var sawUnbalanced = false
        var formatted: [OutputLine] = []
        var blankRun = 0

        for lineNumber in 1...allLines.count {
            let original = allLines[lineNumber - 1]
            let masked = lineNumber <= maskedLines.count
                ? maskedLines[lineNumber - 1] : ""
            let maskedTrimmed = masked.trimmingCharacters(
                in: .whitespaces
            )
            let isBlank = original.trimmingCharacters(
                in: .whitespaces
            ).isEmpty
            let inTarget = target.contains(lineNumber)

            if isBlank {
                blankRun += 1
                let collapse = inTarget && options.collapseBlankLines
                    && blankRun > 1
                    // 文件开头的空行整段去掉（格式化惯例），
                    // 但选区格式化只动选区内的，不碰文件头。
                    || (inTarget && options.collapseBlankLines
                        && selection == nil && formatted.isEmpty)
                if inTarget && !collapse {
                    formatted.append(OutputLine(
                        text: "", sourceLine: lineNumber
                    ))
                }
                previousWasBlank = true
                previousWasComment = false
                continue
            }
            blankRun = 0

            // 受保护行（多行字符串/块注释内部与收尾）原样保留，
            // 但仍要更新括号栈？不需要：遮罩后它们是空白，
            // 深度不受影响；收尾行之后的 } 在同一行时遮罩里
            // 能看到（收尾行只有字符串部分被遮罩）。
            if protected.contains(lineNumber) {
                if inTarget {
                    formatted.append(OutputLine(
                        text: original, sourceLine: lineNumber
                    ))
                }
                updateStack(
                    maskedTrimmed: maskedTrimmed, stack: &stack,
                    pendingSwitch: &pendingSwitch,
                    sawUnbalanced: &sawUnbalanced
                )
                previousWasBlank = false
                previousWasComment = false
                continue
            }

            let level = indentLevel(
                maskedTrimmed: maskedTrimmed,
                stack: stack,
                previousLevel: previousLevel,
                previousMaskedTrimmed: previousMaskedTrimmed,
                previousWasBlank: previousWasBlank,
                previousWasComment: previousWasComment,
                continuationPending: continuationPending
            )

            if inTarget {
                var content = String(original.dropFirst(
                    leadingWhitespaceLength(original)
                ))
                if options.trimTrailingWhitespace {
                    content = trimmedTrailing(content)
                }
                let indent = String(
                    repeating: unit, count: max(0, level)
                )
                formatted.append(OutputLine(
                    text: indent + content, sourceLine: lineNumber
                ))
            }

            updateStack(
                maskedTrimmed: maskedTrimmed, stack: &stack,
                pendingSwitch: &pendingSwitch,
                sawUnbalanced: &sawUnbalanced
            )
            // 纯注释行（遮罩后为空）结束续行状态，但不更新
            // 成员链上下文：视图与 .modifier 之间夹一行注释，
            // 修饰符仍应与视图齐平；而语句后的注释不应让
            // 下一行继续按续行多缩一级。
            if maskedTrimmed.isEmpty {
                continuationPending = false
            } else {
                continuationPending = endsWithContinuation(
                    maskedTrimmed
                )
                previousLevel = level
                previousMaskedTrimmed = maskedTrimmed
            }
            previousWasComment = maskedTrimmed.isEmpty && !isBlank
            previousWasBlank = false
        }

        if sawUnbalanced || !stack.isEmpty {
            warnings.append(
                "括号不配平，已按现有结构缩进；补齐括号后再格式化一次更准。"
            )
        }

        let assembled = assemble(
            originalText: text,
            targetRange: target,
            formatted: formatted,
            selection: selection ?? cursor,
            isSelectionFormat: selection != nil,
            options: options,
            applyFinalNewline: selection == nil
        )
        return MXCodeFormatResult(
            text: assembled.text,
            language: language,
            indentUnit: unit,
            changedLineCount: assembled.changedLineCount,
            selection: assembled.selection,
            warnings: warnings
        )
    }

    /// 一行的缩进级数。stack 是本行之前的括号栈。
    private static func indentLevel(
        maskedTrimmed: String,
        stack: [Frame],
        previousLevel: Int,
        previousMaskedTrimmed: String,
        previousWasBlank: Bool,
        previousWasComment: Bool,
        continuationPending: Bool
    ) -> Int {
        let depth = stack.count
        // 纯注释行（遮罩后为空）只按当前括号深度缩进：不跟随上一行
        // 的续行（如 `let s =` 后的注释不应多缩一级）。
        if maskedTrimmed.isEmpty { return depth }
        // 行首连续闭括号：}) / ] / } else { 逐个退级。
        var leadingClosers = 0
        for character in maskedTrimmed {
            if character == "}" || character == ")"
                || character == "]" {
                leadingClosers += 1
            } else {
                break
            }
        }
        if leadingClosers > 0 {
            return max(0, depth - leadingClosers)
        }
        // switch 的 case/default 与 switch 行齐平。
        if isSwitchCaseLabel(maskedTrimmed, stack: stack) {
            return max(0, depth - 1)
        }
        // C++ 类内访问说明符与 class 行齐平。
        if ["public:", "private:", "protected:"]
            .contains(maskedTrimmed), stack.last?.opener == "{" {
            return max(0, depth - 1)
        }
        // 独立 else/catch/finally（上一行是 }）与 switch 齐平逻辑：
        // 退一级与配对的 if/do 齐平。
        if startsWithKeyword(maskedTrimmed, ["else", "catch", "finally"]) {
            return max(0, depth - 1)
        }
        // case 体自然是 depth 级：case 标签退一级与 switch
        // 齐平，体内行比标签多一级正好是栈深度，不再叠加。
        let level = depth
        // 成员链 .modifier：
        // - 上一行也是链式行 → 与它齐平；
        // - 上一行以 } 收尾（SwiftUI 视图后接修饰符）→ 与
        //   收尾块的头行齐平，即当前深度；
        // - 否则是表达式续行 → 多一级。
        if maskedTrimmed.hasPrefix(".") {
            // 视图与 .modifier 之间夹注释时，注释行不更新上下文，
            // 修饰符应与视图齐平，而不是被当成表达式续行多缩一级。
            if previousWasComment {
                return level
            }
            if previousMaskedTrimmed.hasPrefix(".") {
                return previousLevel
            }
            if previousMaskedTrimmed.hasPrefix("}")
                || previousMaskedTrimmed.hasSuffix("}") {
                return level
            }
            return level + 1
        }
        if startsWithKeyword(maskedTrimmed, ["where"]) {
            return level + 1
        }
        // 续行：上一行以运算符/逗号/等号结尾，或本行以
        // 二元运算符/三目 ? : 开头。括号内续行深度已含 +1，
        // 这里只对同级续行补一级；上一行本身已是续行时
        // previousLevel 已含这一级，保持齐平不累加。
        let startsWithOperator = ["+", "-", "*", "/", "%", "&&", "||",
                                  "?", ":"].contains {
            maskedTrimmed.hasPrefix($0)
        }
        if continuationPending || startsWithOperator {
            if previousWasBlank { return level }
            // 括号/方括号内的续行深度已含一级（参数、数组元素），
            // 不再叠加；花括号同级续行才补一级，连续续行保持齐平。
            if let top = stack.last, top.opener != "{" {
                return level
            }
            return previousLevel > level ? previousLevel : level + 1
        }
        return level
    }

    private static func startsWithKeyword(
        _ line: String, _ keywords: [String]
    ) -> Bool {
        keywords.contains { keyword in
            guard line.hasPrefix(keyword) else { return false }
            let rest = line.dropFirst(keyword.count)
            guard let first = rest.first else { return true }
            return !first.isLetter && !first.isNumber && first != "_"
        }
    }

    /// 是否 switch 里的 case/default 标签（enum 的 case 不算，
    /// 它应留在枚举体内一级）。要求栈顶正是 switch 的花括号，
    /// （case 体内的嵌套块栈顶不是 switch，不误判）。
    private static func isSwitchCaseLabel(
        _ maskedTrimmed: String, stack: [Frame]
    ) -> Bool {
        guard let top = stack.last, top.isSwitch else { return false }
        return isCaseLabelText(maskedTrimmed)
    }

    private static func isCaseLabelText(_ line: String) -> Bool {
        guard line.contains(":") else { return false }
        if startsWithKeyword(line, ["case"]) { return true }
        if line.hasPrefix("default") {
            let rest = line.dropFirst("default".count)
                .trimmingCharacters(in: .whitespaces)
            return rest.hasPrefix(":")
        }
        if line.hasPrefix("@unknown default") { return true }
        return false
    }

    private static func endsWithContinuation(_ line: String) -> Bool {
        guard let last = line.last else { return false }
        // 逗号在括号内由深度处理；同级逗号是多绑定/参数续行。
        // 冒号不算（case/标签/字典已另行处理）。
        return "+-*/%=<>!&|^,.".contains(last)
            || line.hasSuffix("->") || line.hasSuffix("&&")
            || line.hasSuffix("||")
    }

    /// 按一行遮罩文本更新括号栈。switch 花括号要标记，
    /// 之后 case 标签才知道退级；`switch` 与 `{` 分行时
    /// pendingSwitch 跨行记住。
    private static func updateStack(
        maskedTrimmed: String,
        stack: inout [Frame],
        pendingSwitch: inout Bool,
        sawUnbalanced: inout Bool
    ) {
        if containsKeyword(maskedTrimmed, "switch") {
            pendingSwitch = true
        }
        for character in maskedTrimmed {
            switch character {
            case "{", "(", "[":
                let isSwitch = character == "{" && pendingSwitch
                if character == "{" { pendingSwitch = false }
                stack.append(Frame(
                    opener: character, isSwitch: isSwitch
                ))
            case "}", ")", "]":
                let wanted: Character = character == "}"
                    ? "{" : (character == ")" ? "(" : "[")
                if let index = stack.lastIndex(
                    where: { $0.opener == wanted }
                ) {
                    // 闭括号与栈顶不匹配时弹到配对处为止，
                    // 写一半的代码不让后面全盘错位。
                    if index != stack.count - 1 {
                        sawUnbalanced = true
                    }
                    stack.removeSubrange(index...)
                } else {
                    sawUnbalanced = true
                }
            default:
                break
            }
        }
        // 一行里 switch 后没有 { 且行尾是完整语句时不跨行等：
        // pendingSwitch 只保留到下一个 { 或分号。
        if maskedTrimmed.contains(";") {
            pendingSwitch = false
        }
    }

    private static func containsKeyword(
        _ line: String, _ keyword: String
    ) -> Bool {
        var search = line[...]
        while let range = search.range(of: keyword) {
            let beforeOK = range.lowerBound == search.startIndex
                || !isIdentifierCharacter(
                    search[search.index(before: range.lowerBound)]
                )
            let afterOK = range.upperBound == search.endIndex
                || !isIdentifierCharacter(search[range.upperBound])
            if beforeOK && afterOK { return true }
            search = search[range.upperBound...]
        }
        return false
    }

    private static func isIdentifierCharacter(
        _ character: Character
    ) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    /// 遮罩：Swift 用 SwiftSourceMask；其它花括号语言再把
    /// 单引号字符/字符串与 JS 模板字符串遮掉，避免其中的
    /// 括号干扰深度（Swift 的单引号不是字符串，不遮）。
    private static func maskForBraceCode(
        _ text: String, language: MXCodeFormatLanguage
    ) -> String {
        let masked = SwiftSourceMask.mask(text)
        guard language == .braceCode else { return masked }
        var units = Array(masked.utf16)
        var i = 0
        while i < units.count {
            let unit = units[i]
            if unit == 0x27 || unit == 0x60 { // ' 或 `
                let quote = unit
                var j = i + 1
                while j < units.count {
                    if units[j] == 0x5C { j += 2; continue }
                    if units[j] == quote { j += 1; break }
                    if units[j] == 0x0A, quote == 0x27 { break }
                    j += 1
                }
                for index in i..<min(j, units.count)
                where units[index] != 0x0A {
                    units[index] = 0x20
                }
                i = j
            } else {
                i += 1
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// 多行字符串/块注释/模板字符串的内部行与收尾行集合
    /// （1 起）。这些行原样保留：动缩进会改字符串内容或
    /// 破坏注释对齐。起始行不在内（可正常重缩进）。
    private static func protectedLines(
        in text: String, language: MXCodeFormatLanguage
    ) -> Set<Int> {
        let units = Array(text.utf16)
        var protected: Set<Int> = []
        var line = 1
        var i = 0

        func markProtected(from startLine: Int, to endLine: Int) {
            guard endLine > startLine else { return }
            for value in (startLine + 1)...endLine {
                protected.insert(value)
            }
        }
        func advance(to target: Int) {
            while i < min(target, units.count) {
                if units[i] == 0x0A { line += 1 }
                i += 1
            }
        }

        while i < units.count {
            let unit = units[i]
            if unit == 0x0A { line += 1; i += 1; continue }
            // 行注释
            if unit == 0x2F, i + 1 < units.count, units[i + 1] == 0x2F {
                var j = i
                while j < units.count, units[j] != 0x0A { j += 1 }
                advance(to: j)
                continue
            }
            // 块注释（可嵌套，与 Swift 一致；C 语言不嵌套，
            // 嵌套写法在 C 里本就是注释内容，按嵌套处理只会
            // 多保护几行，不改内容，安全）。
            if unit == 0x2F, i + 1 < units.count, units[i + 1] == 0x2A {
                let startLine = line
                var depth = 1
                var j = i + 2
                while j < units.count, depth > 0 {
                    if units[j] == 0x2F, j + 1 < units.count,
                       units[j + 1] == 0x2A {
                        depth += 1; j += 2
                    } else if units[j] == 0x2A, j + 1 < units.count,
                              units[j + 1] == 0x2F {
                        depth -= 1; j += 2
                    } else {
                        j += 1
                    }
                }
                advance(to: j)
                markProtected(from: startLine, to: line)
                continue
            }
            // 字符串：可选 # 前缀 + " / """（Swift 原始字符串）
            var hashCount = 0
            var quoteIndex = i
            if unit == 0x23 {
                var j = i
                while j < units.count, units[j] == 0x23 { j += 1 }
                if j < units.count, units[j] == 0x22 {
                    hashCount = j - i
                    quoteIndex = j
                }
            }
            if units[quoteIndex] == 0x22 {
                let isMultiline = quoteIndex + 2 < units.count
                    && units[quoteIndex + 1] == 0x22
                    && units[quoteIndex + 2] == 0x22
                let startLine = line
                var j = quoteIndex + (isMultiline ? 3 : 1)
                while j < units.count {
                    if units[j] == 0x5C { j += 2; continue }
                    if units[j] == 0x0A, !isMultiline { break }
                    if units[j] == 0x22 {
                        if isMultiline {
                            if j + 2 < units.count,
                               units[j + 1] == 0x22,
                               units[j + 2] == 0x22,
                               hashesFollow(
                                   units, after: j + 3, count: hashCount
                               ) {
                                j += 3 + hashCount
                                break
                            }
                        } else if hashesFollow(
                            units, after: j + 1, count: hashCount
                        ) {
                            j += 1 + hashCount
                            break
                        }
                    }
                    j += 1
                }
                advance(to: min(j, units.count))
                if isMultiline {
                    markProtected(from: startLine, to: line)
                }
                continue
            }
            // JS/TS 模板字符串
            if language == .braceCode, unit == 0x60 {
                let startLine = line
                var j = i + 1
                while j < units.count {
                    if units[j] == 0x5C { j += 2; continue }
                    if units[j] == 0x60 { j += 1; break }
                    j += 1
                }
                advance(to: min(j, units.count))
                markProtected(from: startLine, to: line)
                continue
            }
            // 其它语言单引号字符串（Swift 跳过）
            if language == .braceCode, unit == 0x27 {
                var j = i + 1
                while j < units.count, units[j] != 0x0A {
                    if units[j] == 0x5C { j += 2; continue }
                    if units[j] == 0x27 { j += 1; break }
                    j += 1
                }
                advance(to: min(j, units.count))
                continue
            }
            i += 1
        }
        return protected
    }

    private static func hashesFollow(
        _ units: [UInt16], after index: Int, count: Int
    ) -> Bool {
        guard count > 0 else { return true }
        guard index + count <= units.count else { return false }
        for offset in 0..<count where units[index + offset] != 0x23 {
            return false
        }
        return true
    }

    // MARK: - JSON 真解析美化（保键序、保字面量）

    private static func formatJSON(
        text: String,
        selection: NSRange?,
        cursor: NSRange?,
        options: MXCodeFormatOptions
    ) throws -> MXCodeFormatResult {
        let unit = indentUnit(
            for: text, language: .json, options: options
        )
        let ns = text as NSString
        if let selection, selection.length > 0,
           !(selection.location == 0
                && selection.length == ns.length) {
            // 选区片段：解析选中的 JSON 值，原位替换，
            // 后续行按选区起始行缩进平移。
            let location = min(max(0, selection.location), ns.length)
            let length = min(
                max(0, selection.length), ns.length - location
            )
            let fragment = ns.substring(
                with: NSRange(location: location, length: length)
            )
            let pretty = try prettyJSON(fragment, unit: unit)
            let starts = lineStarts(of: text)
            let startLine = lineNumber(
                forOffset: location, starts: starts
            )
            let lineStart = starts[startLine - 1]
            let baseIndent = ns.substring(
                with: NSRange(
                    location: lineStart, length: location - lineStart
                )
            )
            // 选区片段美化后的续行只需与源行的缩进对齐，
            // 不应把选区前的键名（如 "a": ）整段前缀到续行。
            var lineIndent = ""
            for character in baseIndent {
                if character == " " || character == "\t" {
                    lineIndent.append(character)
                } else {
                    break
                }
            }
            let shifted = pretty.components(separatedBy: "\n")
                .enumerated()
                .map { index, line in
                    index == 0 || line.isEmpty ? line : lineIndent + line
                }
                .joined(separator: "\n")
            let result = NSMutableString(string: text)
            result.replaceCharacters(
                in: NSRange(location: location, length: length),
                with: shifted
            )
            let newText = result as String
            return MXCodeFormatResult(
                text: newText,
                language: .json,
                indentUnit: unit,
                changedLineCount: shifted == fragment ? 0 : 1,
                selection: NSRange(
                    location: location,
                    length: (shifted as NSString).length
                ),
                warnings: []
            )
        }
        let trimmed = text.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !trimmed.isEmpty else {
            return MXCodeFormatResult(
                text: text, language: .json, indentUnit: unit,
                changedLineCount: 0,
                selection: cursor ?? NSRange(location: 0, length: 0),
                warnings: []
            )
        }
        var pretty = try prettyJSON(text, unit: unit)
        if options.ensureFinalNewline { pretty += "\n" }
        let oldLines = lines(of: text)
        let newLines = lines(of: pretty)
        var changed = abs(oldLines.count - newLines.count)
        for index in 0..<min(oldLines.count, newLines.count)
        where oldLines[index] != newLines[index] {
            changed += 1
        }
        if pretty == text { changed = 0 }
        // 行结构重组后选区按行列钳制映射（不假装精确对应）。
        let mapped: NSRange
        if let selection = cursor {
            let starts = lineStarts(of: text)
            let location = min(max(0, selection.location), ns.length)
            let line = lineNumber(forOffset: location, starts: starts)
            let column = location - starts[line - 1]
            let newStarts = lineStarts(of: pretty)
            let newLine = min(line, newLines.count)
            let newColumn = min(
                column, (newLines[newLine - 1] as NSString).length
            )
            mapped = NSRange(
                location: newStarts[newLine - 1] + newColumn, length: 0
            )
        } else {
            mapped = NSRange(location: 0, length: 0)
        }
        return MXCodeFormatResult(
            text: pretty,
            language: .json,
            indentUnit: unit,
            changedLineCount: changed,
            selection: mapped,
            warnings: []
        )
    }

    /// 递归下降解析 JSON 并直接输出美化文本。字符串/数字/
    /// true/false/null 的字面量原文照抄，只重排空白。
    private static func prettyJSON(
        _ text: String, unit: String
    ) throws -> String {
        var parser = JSONPrettyParser(text: text, unit: unit)
        return try parser.parseDocument()
    }

    private struct JSONPrettyParser {
        let units: [UInt16]
        let unit: String
        var index = 0

        init(text: String, unit: String) {
            self.units = Array(text.utf16)
            self.unit = unit
        }

        mutating func parseDocument() throws -> String {
            skipWhitespace()
            let value = try parseValue(depth: 0)
            skipWhitespace()
            guard index == units.count else {
                throw error("值之后还有多余内容")
            }
            return value
        }

        private func error(_ detail: String) -> MXCodeFormatError {
            // 报行列方便定位（按 UTF-16 偏移换算）。
            var line = 1
            var column = 1
            for offset in 0..<min(index, units.count) {
                if units[offset] == 0x0A {
                    line += 1
                    column = 1
                } else {
                    column += 1
                }
            }
            return .invalidJSON("第 \(line) 行第 \(column) 列：\(detail)")
        }

        private mutating func skipWhitespace() {
            while index < units.count,
                  units[index] == 0x20 || units[index] == 0x09
                    || units[index] == 0x0A || units[index] == 0x0D {
                index += 1
            }
        }

        private func peek() -> UInt16? {
            index < units.count ? units[index] : nil
        }

        private mutating func parseValue(depth: Int) throws -> String {
            guard depth < 512 else { throw error("嵌套太深") }
            skipWhitespace()
            guard let unit = peek() else {
                throw error("缺少值")
            }
            switch unit {
            case 0x7B: return try parseObject(depth: depth) // {
            case 0x5B: return try parseArray(depth: depth) // [
            case 0x22: return try parseString() // "
            case 0x74: return try parseLiteral("true")
            case 0x66: return try parseLiteral("false")
            case 0x6E: return try parseLiteral("null")
            default: return try parseNumber()
            }
        }

        private mutating func parseObject(depth: Int) throws -> String {
            index += 1 // {
            skipWhitespace()
            if peek() == 0x7D { index += 1; return "{}" }
            var entries: [String] = []
            while true {
                skipWhitespace()
                guard peek() == 0x22 else {
                    throw error("对象键必须是字符串")
                }
                let key = try parseString()
                skipWhitespace()
                guard peek() == 0x3A else {
                    throw error("键之后缺少冒号")
                }
                index += 1
                let value = try parseValue(depth: depth + 1)
                entries.append(key + ": " + value)
                skipWhitespace()
                if peek() == 0x2C { index += 1; continue }
                if peek() == 0x7D { index += 1; break }
                throw error("对象里缺少逗号或右花括号")
            }
            let inner = String(repeating: unit, count: depth + 1)
            let outer = String(repeating: unit, count: depth)
            return "{\n"
                + entries.map { inner + $0 }.joined(separator: ",\n")
                + "\n" + outer + "}"
        }

        private mutating func parseArray(depth: Int) throws -> String {
            index += 1 // [
            skipWhitespace()
            if peek() == 0x5D { index += 1; return "[]" }
            var elements: [String] = []
            while true {
                elements.append(try parseValue(depth: depth + 1))
                skipWhitespace()
                if peek() == 0x2C { index += 1; continue }
                if peek() == 0x5D { index += 1; break }
                throw error("数组里缺少逗号或右方括号")
            }
            let inner = String(repeating: unit, count: depth + 1)
            let outer = String(repeating: unit, count: depth)
            return "[\n"
                + elements.map { inner + $0 }.joined(separator: ",\n")
                + "\n" + outer + "]"
        }

        /// 字符串字面量原文照抄（含转义），只校验闭合与转义合法。
        private mutating func parseString() throws -> String {
            let start = index
            index += 1 // 开引号
            while index < units.count {
                let unit = units[index]
                if unit == 0x22 {
                    index += 1
                    return String(
                        decoding: units[start..<index], as: UTF16.self
                    )
                }
                if unit == 0x0A {
                    throw error("字符串未闭合")
                }
                if unit == 0x5C {
                    guard index + 1 < units.count else {
                        throw error("字符串转义不完整")
                    }
                    let escaped = units[index + 1]
                    if escaped == 0x75 { // \uXXXX
                        guard index + 5 < units.count,
                              (2...5).allSatisfy({
                                  isHexDigit(units[index + $0])
                              })
                        else { throw error("\\u 转义需要 4 位十六进制") }
                        index += 6
                    } else if "\"\\/bfnrt".utf16.contains(escaped) {
                        index += 2
                    } else {
                        throw error("不合法的字符串转义")
                    }
                    continue
                }
                if unit < 0x20 {
                    throw error("字符串里有未转义的控制字符")
                }
                index += 1
            }
            throw error("字符串未闭合")
        }

        private func isHexDigit(_ unit: UInt16) -> Bool {
            (0x30...0x39).contains(unit)
                || (0x41...0x46).contains(unit)
                || (0x61...0x66).contains(unit)
        }

        private mutating func parseLiteral(
            _ literal: String
        ) throws -> String {
            let expected = Array(literal.utf16)
            guard index + expected.count <= units.count,
                  Array(units[index..<(index + expected.count)])
                    == expected
            else { throw error("不合法的字面量") }
            index += expected.count
            return literal
        }

        private mutating func parseNumber() throws -> String {
            let start = index
            if peek() == 0x2D { index += 1 } // -
            guard let first = peek(),
                  (0x30...0x39).contains(first)
            else { throw error("不合法的值") }
            if first == 0x30 {
                index += 1
            } else {
                while let unit = peek(),
                      (0x30...0x39).contains(unit) {
                    index += 1
                }
            }
            if peek() == 0x2E { // .
                index += 1
                guard let digit = peek(),
                      (0x30...0x39).contains(digit)
                else { throw error("小数点后缺少数字") }
                while let unit = peek(),
                      (0x30...0x39).contains(unit) {
                    index += 1
                }
            }
            if let unit = peek(), unit == 0x65 || unit == 0x45 { // e/E
                index += 1
                if let sign = peek(), sign == 0x2B || sign == 0x2D {
                    index += 1
                }
                guard let digit = peek(),
                      (0x30...0x39).contains(digit)
                else { throw error("指数部分缺少数字") }
                while let digit = peek(),
                      (0x30...0x39).contains(digit) {
                    index += 1
                }
            }
            return String(
                decoding: units[start..<index], as: UTF16.self
            )
        }
    }

    // MARK: - XML 标签行重缩进

    private static func formatXML(
        text: String,
        selection: NSRange?,
        cursor: NSRange?,
        options: MXCodeFormatOptions
    ) -> MXCodeFormatResult {
        let unit = indentUnit(
            for: text, language: .xml, options: options
        )
        let allLines = lines(of: text)
        let target = targetLineRange(selection: selection, in: text)
        var depth = 0
        var inCommentOrCDATA = false
        var formatted: [OutputLine] = []
        var blankRun = 0

        for lineNumber in 1...allLines.count {
            let original = allLines[lineNumber - 1]
            let trimmed = original.trimmingCharacters(
                in: .whitespaces
            )
            let inTarget = target.contains(lineNumber)
            if trimmed.isEmpty {
                blankRun += 1
                let collapse = inTarget && options.collapseBlankLines
                    && (blankRun > 1
                        || (selection == nil && formatted.isEmpty))
                if inTarget && !collapse {
                    formatted.append(OutputLine(
                        text: "", sourceLine: lineNumber
                    ))
                }
                continue
            }
            blankRun = 0

            // 注释/CDATA 内部与纯文本行原样保留（内容空白
            // 可能有意义），只更新状态不重缩进。
            let startsProtected = inCommentOrCDATA
                || !trimmed.hasPrefix("<")
            if startsProtected {
                if inTarget {
                    formatted.append(OutputLine(
                        text: original, sourceLine: lineNumber
                    ))
                }
                if trimmed.contains("<!--")
                    && !trimmed.contains("-->") {
                    inCommentOrCDATA = true
                }
                if trimmed.contains("<![CDATA[")
                    && !trimmed.contains("]]>") {
                    inCommentOrCDATA = true
                }
                if trimmed.contains("-->") || trimmed.contains("]]>") {
                    inCommentOrCDATA = false
                }
                continue
            }

            let delta = xmlDepthDelta(trimmed)
            let lineDepth = trimmed.hasPrefix("</")
                ? max(0, depth - 1) : depth
            if inTarget {
                var content = trimmed
                if !options.trimTrailingWhitespace {
                    // trimmed 已去掉行尾；关掉选项时保留原行尾
                    // 空白需要从原行取回。
                    let trailing = original.suffix(
                        original.count - trimmedTrailing(original).count
                    )
                    content = trimmed + trailing
                }
                formatted.append(OutputLine(
                    text: String(repeating: unit, count: lineDepth)
                        + content,
                    sourceLine: lineNumber
                ))
            }
            depth = max(0, depth + delta)
            if trimmed.contains("<!--") && !trimmed.contains("-->") {
                inCommentOrCDATA = true
            }
            if trimmed.contains("<![CDATA[")
                && !trimmed.contains("]]>") {
                inCommentOrCDATA = true
            }
        }

        let assembled = assemble(
            originalText: text,
            targetRange: target,
            formatted: formatted,
            selection: selection ?? cursor,
            isSelectionFormat: selection != nil,
            options: options,
            applyFinalNewline: selection == nil
        )
        return MXCodeFormatResult(
            text: assembled.text,
            language: .xml,
            indentUnit: unit,
            changedLineCount: assembled.changedLineCount,
            selection: assembled.selection,
            warnings: []
        )
    }

    /// 一行标签的深度增量：开标签 +1、闭标签 -1，
    /// 自闭合/声明/同行开闭为 0。属性值里的 < > 不算
    /// （简单引号遮罩）。
    private static func xmlDepthDelta(_ line: String) -> Int {
        var delta = 0
        var index = line.startIndex
        while index < line.endIndex {
            guard line[index] == "<" else {
                index = line.index(after: index)
                continue
            }
            // 找到配对的 >（跳过引号内）。
            var cursor = line.index(after: index)
            var quote: Character?
            var tag = ""
            while cursor < line.endIndex {
                let character = line[cursor]
                if let activeQuote = quote {
                    if character == activeQuote { quote = nil }
                } else if character == "\"" || character == "'" {
                    quote = character
                } else if character == ">" {
                    break
                }
                tag.append(character)
                cursor = line.index(after: cursor)
            }
            let tagTrimmed = tag.trimmingCharacters(
                in: .whitespaces
            )
            if tagTrimmed.hasPrefix("/") {
                delta -= 1
            } else if tagTrimmed.hasPrefix("?")
                || tagTrimmed.hasPrefix("!")
                || tagTrimmed.hasSuffix("/") {
                // 声明/注释/自闭合：深度不变
            } else if !tagTrimmed.isEmpty {
                delta += 1
            }
            index = cursor < line.endIndex
                ? line.index(after: cursor) : line.endIndex
        }
        return delta
    }

    // MARK: - 纯文本 / Markdown

    private static func formatPlainText(
        text: String,
        isMarkdown: Bool,
        selection: NSRange?,
        cursor: NSRange?,
        options: MXCodeFormatOptions
    ) -> MXCodeFormatResult {
        let allLines = lines(of: text)
        let target = targetLineRange(selection: selection, in: text)
        var inFence = false
        var formatted: [OutputLine] = []
        for lineNumber in 1...allLines.count {
            guard target.contains(lineNumber) else {
                if isMarkdown,
                   allLines[lineNumber - 1].trimmingCharacters(
                       in: .whitespaces
                   ).hasPrefix("```") {
                    inFence.toggle()
                }
                continue
            }
            let original = allLines[lineNumber - 1]
            let trimmed = original.trimmingCharacters(
                in: .whitespaces
            )
            if isMarkdown && trimmed.hasPrefix("```") {
                inFence.toggle()
                formatted.append(OutputLine(
                    text: options.trimTrailingWhitespace
                        ? trimmedTrailing(original) : original,
                    sourceLine: lineNumber
                ))
                continue
            }
            if inFence || !options.trimTrailingWhitespace {
                formatted.append(OutputLine(
                    text: original, sourceLine: lineNumber
                ))
                continue
            }
            var content = trimmedTrailing(original)
            // Markdown 行尾双空格是硬换行，只保留恰好两个；
            // 三个及以上空格按普通行尾空白去掉。
            if isMarkdown, !content.isEmpty,
               original == content + "  " {
                content += "  "
            }
            formatted.append(OutputLine(
                text: content, sourceLine: lineNumber
            ))
        }
        let assembled = assemble(
            originalText: text,
            targetRange: target,
            formatted: formatted,
            selection: selection ?? cursor,
            isSelectionFormat: selection != nil,
            options: options,
            applyFinalNewline: selection == nil
        )
        return MXCodeFormatResult(
            text: assembled.text,
            language: .plainText,
            indentUnit: "",
            changedLineCount: assembled.changedLineCount,
            selection: assembled.selection,
            warnings: []
        )
    }
}
