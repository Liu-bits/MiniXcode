import Foundation

/// 跨 Task 的协作式取消标记：后台纯计算循环定期检查它，
/// 主线程取消后后台能尽快停下，旧结果也不会写回界面。
final class MXCancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

// MARK: - 全项目搜索/替换（纯逻辑，UI 在 ProjectSearchView）
//
// 对应 Xcode Find Navigator（⌘⇧F）：跨全部文件查找、按文件分组、
// 点结果跳转选中匹配、单处替换与全部替换。输入是编辑缓冲快照
// （ProjectFileSnapshot，未保存改动也算），偏移全部是 UTF-16，
// 与 UITextView 选区 / DefinitionJumpRequest 对齐。
//
// 语义约定（与单文件 EditorSearch 对齐并扩展）：
// - 默认字面量匹配，大小写/全词两个开关；开正则后 query 是
//   NSRegularExpression 模式（^/$ 按行匹配），替换文本支持
//   $1 捕获组展开；字面量模式替换不做 $ 展开。
// - 零宽匹配（如正则 a* 在无 a 处）一律忽略：它们在列表里
//   没法定位选中，全部替换还会往每个位置插入文本。
// - 结果有上限（maxMatches）：超限只截断展示并明示，全部替换
//   不受展示上限影响、处理全部匹配，确认框的计数走 countMatches
//   的真值，不拿截断数糊弄。
// - 含 NUL 的文件视为二进制跳过并计数；includePattern 过滤掉的
//   文件单独计数，两个数分开报，不混成「没搜到」。

struct ProjectSearchOptions: Equatable {
    var caseSensitive = false
    var wholeWord = false
    var useRegex = false
    /// 包含过滤，如 "*.swift, *.md"；空 = 全部文件。
    /// 规则见 ProjectSearch.pathMatchesInclude。
    var includePattern = ""
}

/// 一处匹配。lineText 是所在行去行首缩进后的原文（超长行截取
/// 匹配附近窗口并加 …），rangeInLineText 是匹配在 lineText 里的
/// UTF-16 区间，UI 高亮直接用，不再自己算偏移。
struct ProjectSearchMatch: Equatable, Identifiable {
    var filePath: String
    /// 匹配在文件中的 UTF-16 区间（跳转选中它）。
    var range: NSRange
    /// 1 起。
    var line: Int
    /// 1 起，按字符（grapheme）计，与编辑器行号槽口径一致。
    var column: Int
    var lineText: String
    var rangeInLineText: NSRange
    var matchedText: String

    var id: String {
        "\(filePath):\(range.location):\(range.length)"
    }

    var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line):\(column)"
    }
}

struct ProjectSearchFileResult: Equatable, Identifiable {
    var filePath: String
    var matches: [ProjectSearchMatch]
    var id: String { filePath }
}

struct ProjectSearchOutcome: Equatable {
    var results: [ProjectSearchFileResult] = []
    /// 展示的匹配数（截断时小于真实总数）。
    var shownMatchCount: Int = 0
    /// 真正搜过内容的文件数。
    var searchedFileCount: Int = 0
    /// 被 includePattern 过滤掉的文件数。
    var filteredFileCount: Int = 0
    /// 含 NUL 被当二进制跳过的文件数。
    var skippedBinaryCount: Int = 0
    /// 匹配超过上限、结果被截断展示。
    var isTruncated: Bool = false
    /// 正则不合法等错误（query 为空不是错误，结果为空）。
    var errorMessage: String?
}

/// 全部替换对单个文件的改动（新内容 + 替换处数）。
struct ProjectReplaceFileChange: Equatable {
    var filePath: String
    var newContent: String
    var count: Int
}

struct ProjectReplaceOutcome: Equatable {
    var changes: [ProjectReplaceFileChange] = []
    var errorMessage: String?

    var totalReplacements: Int { changes.reduce(0) { $0 + $1.count } }
    var changedFileCount: Int { changes.count }
}

enum ProjectSearch {

    /// 展示上限：再多列表渲染与高亮都卡，Xcode 同样有结果上限。
    static let maxMatches = 2000

    // MARK: 搜索

    static func search(
        files: [ProjectFileSnapshot],
        query: String,
        options: ProjectSearchOptions,
        shouldCancel: () -> Bool = { false }
    ) -> ProjectSearchOutcome {
        var outcome = ProjectSearchOutcome()
        guard !query.isEmpty else { return outcome }
        let regex: NSRegularExpression
        switch compile(query: query, options: options) {
        case .success(let compiled): regex = compiled
        case .failure(let message):
            outcome.errorMessage = message
            return outcome
        }
        for file in files.sorted(by: { $0.path < $1.path }) {
            if shouldCancel() { return outcome }
            guard pathMatchesInclude(file.path, pattern: options.includePattern)
            else {
                outcome.filteredFileCount += 1
                continue
            }
            guard !file.content.contains("\0") else {
                outcome.skippedBinaryCount += 1
                continue
            }
            outcome.searchedFileCount += 1
            let found = checkingMatches(regex: regex, in: file.content)
            guard !found.isEmpty else { continue }
            let remaining = maxMatches - outcome.shownMatchCount
            if remaining <= 0 {
                outcome.isTruncated = true
                continue
            }
            let shown = Array(found.prefix(remaining))
            if shown.count < found.count {
                outcome.isTruncated = true
            }
            outcome.results.append(ProjectSearchFileResult(
                filePath: file.path,
                matches: makeMatches(
                    shown, filePath: file.path, content: file.content
                )
            ))
            outcome.shownMatchCount += shown.count
        }
        return outcome
    }

    /// 真实匹配总数与涉及文件数（不受展示上限影响），
    /// 全部替换确认框用。正则不合法时 errorMessage 非空、计数 0。
    static func countMatches(
        files: [ProjectFileSnapshot],
        query: String,
        options: ProjectSearchOptions,
        shouldCancel: () -> Bool = { false }
    ) -> (matches: Int, files: Int, errorMessage: String?) {
        guard !query.isEmpty else { return (0, 0, nil) }
        switch compile(query: query, options: options) {
        case .failure(let message):
            return (0, 0, message)
        case .success(let regex):
            var total = 0
            var fileCount = 0
            for file in files
            where pathMatchesInclude(file.path, pattern: options.includePattern)
                && !file.content.contains("\0") {
                if shouldCancel() { break }
                let count = checkingMatches(regex: regex, in: file.content).count
                if count > 0 {
                    total += count
                    fileCount += 1
                }
            }
            return (total, fileCount, nil)
        }
    }

    // MARK: 替换

    /// 全部替换（不受展示上限影响）。只返回真改了的文件；
    /// 调用方把 newContent 写回编辑缓冲并保存。
    static func replaceAll(
        files: [ProjectFileSnapshot],
        query: String,
        replacement: String,
        options: ProjectSearchOptions,
        shouldCancel: () -> Bool = { false }
    ) -> ProjectReplaceOutcome {
        var outcome = ProjectReplaceOutcome()
        guard !query.isEmpty else { return outcome }
        let regex: NSRegularExpression
        switch compile(query: query, options: options) {
        case .success(let compiled): regex = compiled
        case .failure(let message):
            outcome.errorMessage = message
            return outcome
        }
        for file in files.sorted(by: { $0.path < $1.path })
            where pathMatchesInclude(file.path, pattern: options.includePattern)
                && !file.content.contains("\0") {
            if shouldCancel() { return outcome }
            let found = checkingMatches(regex: regex, in: file.content)
            guard !found.isEmpty else { continue }
            outcome.changes.append(ProjectReplaceFileChange(
                filePath: file.path,
                newContent: applying(
                    found, regex: regex, in: file.content,
                    replacement: replacement, useRegex: options.useRegex
                ),
                count: found.count
            ))
        }
        return outcome
    }

    /// 替换指定一处。先按当前内容重新匹配并核对区间还在
    /// （搜索后文件被改过、该处已不是匹配时返回 nil，不误替换）。
    static func replaceMatch(
        in content: String,
        match: ProjectSearchMatch,
        query: String,
        replacement: String,
        options: ProjectSearchOptions
    ) -> String? {
        guard !query.isEmpty,
              case .success(let regex) = compile(query: query, options: options)
        else { return nil }
        let found = checkingMatches(regex: regex, in: content)
        guard let target = found.first(where: { $0.range == match.range })
        else { return nil }
        return applying(
            [target], regex: regex, in: content,
            replacement: replacement, useRegex: options.useRegex
        )
    }

    // MARK: 包含过滤

    /// includePattern 判定：逗号/分号/空格分隔多个模式，任一命中
    /// 即包含；空模式 = 全部包含。单个模式规则：
    /// - 含 * 或 ?：通配符匹配文件名或完整相对路径（不区分大小写）；
    /// - 以 . 开头（如 ".swift"）：扩展名相等；
    /// - 其余：相对路径包含该子串（不区分大小写），如 "Views"。
    static func pathMatchesInclude(_ path: String, pattern: String) -> Bool {
        let patterns = pattern
            .split(whereSeparator: { ",; \t\n".contains($0) })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !patterns.isEmpty else { return true }
        let name = (path as NSString).lastPathComponent
        return patterns.contains { single in
            if single.contains("*") || single.contains("?") {
                return wildcardMatch(single, in: name)
                    || wildcardMatch(single, in: path)
            }
            if single.hasPrefix(".") {
                return (path as NSString).pathExtension.lowercased()
                    == single.dropFirst().lowercased()
            }
            return path.localizedCaseInsensitiveContains(single)
        }
    }

    private static func wildcardMatch(_ pattern: String, in text: String) -> Bool {
        var regexPattern = "^"
        for character in pattern {
            switch character {
            case "*": regexPattern += ".*"
            case "?": regexPattern += "."
            default:
                regexPattern += NSRegularExpression.escapedPattern(
                    for: String(character)
                )
            }
        }
        regexPattern += "$"
        guard let regex = try? NSRegularExpression(
            pattern: regexPattern, options: [.caseInsensitive]
        ) else { return false }
        let full = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, range: full) != nil
    }

    // MARK: 内部

    private enum CompileResult {
        case success(NSRegularExpression)
        case failure(String)
    }

    private static func compile(
        query: String, options: ProjectSearchOptions
    ) -> CompileResult {
        var pattern = options.useRegex
            ? query
            : NSRegularExpression.escapedPattern(for: query)
        if options.wholeWord {
            pattern = "\\b(?:\(pattern))\\b"
        }
        var regexOptions: NSRegularExpression.Options = []
        if !options.caseSensitive { regexOptions.insert(.caseInsensitive) }
        if options.useRegex { regexOptions.insert(.anchorsMatchLines) }
        do {
            return .success(try NSRegularExpression(
                pattern: pattern, options: regexOptions
            ))
        } catch {
            return .failure("正则表达式不合法：\(error.localizedDescription)")
        }
    }

    /// 全部非零宽匹配（零宽忽略，理由见文件头）。
    private static func checkingMatches(
        regex: NSRegularExpression, in content: String
    ) -> [NSTextCheckingResult] {
        let full = NSRange(location: 0, length: (content as NSString).length)
        return regex.matches(in: content, range: full)
            .filter { $0.range.length > 0 }
    }

    /// 从后往前替换，前面的偏移不受影响。正则模式替换文本按
    /// 模板展开 $1 等捕获组；字面量模式原样插入。
    private static func applying(
        _ matches: [NSTextCheckingResult],
        regex: NSRegularExpression,
        in content: String,
        replacement: String,
        useRegex: Bool
    ) -> String {
        let result = NSMutableString(string: content)
        for match in matches.reversed() {
            let text = useRegex
                ? regex.replacementString(
                    for: match, in: content, offset: 0, template: replacement
                )
                : replacement
            result.replaceCharacters(in: match.range, with: text)
        }
        return result as String
    }

    /// 把匹配区间补上行号/列号/行原文。匹配按位置升序，
    /// 行指针只往前走，整文件一遍。
    private static func makeMatches(
        _ found: [NSTextCheckingResult],
        filePath: String,
        content: String
    ) -> [ProjectSearchMatch] {
        let ns = content as NSString
        // 每行行首的 UTF-16 偏移（末行无换行也算一行）。
        var lineStarts: [Int] = [0]
        for index in 0..<ns.length where ns.character(at: index) == 0x0A {
            lineStarts.append(index + 1)
        }
        var lineIndex = 0
        return found.map { match in
            while lineIndex + 1 < lineStarts.count,
                  lineStarts[lineIndex + 1] <= match.range.location {
                lineIndex += 1
            }
            let lineStart = lineStarts[lineIndex]
            let lineEnd = lineIndex + 1 < lineStarts.count
                ? lineStarts[lineIndex + 1] - 1 // 去掉行尾 \n
                : ns.length
            let rawLine = ns.substring(
                with: NSRange(location: lineStart, length: lineEnd - lineStart)
            )
            let column = ns.substring(
                with: NSRange(
                    location: lineStart,
                    length: match.range.location - lineStart
                )
            ).count + 1
            let (lineText, rangeInLine) = displayLine(
                rawLine: rawLine,
                matchOffsetInLine: match.range.location - lineStart,
                matchLength: match.range.length
            )
            return ProjectSearchMatch(
                filePath: filePath,
                range: match.range,
                line: lineIndex + 1,
                column: column,
                lineText: lineText,
                rangeInLineText: rangeInLine,
                matchedText: ns.substring(with: match.range)
            )
        }
    }

    /// 行展示文本：去行首空白/制表符与行尾 \r；超长行（压缩的
    /// JSON、minified 源码）只截匹配前后各约 80 字符并加 …，
    /// 返回的区间已换算到展示文本内。按字符截取，不切碎
    /// emoji/组合字符。
    private static func displayLine(
        rawLine: String, matchOffsetInLine: Int, matchLength: Int
    ) -> (text: String, matchRange: NSRange) {
        var line = rawLine
        if line.hasSuffix("\r") { line.removeLast() }
        let ns = line as NSString
        // 跨行匹配（正则 \n 等）在本行只高亮到行尾，区间不越界。
        let clampedMatchLength = min(
            matchLength, max(0, ns.length - matchOffsetInLine)
        )
        var leading = 0
        while leading < ns.length {
            let unit = ns.character(at: leading)
            guard unit == 0x20 || unit == 0x09 else { break }
            leading += 1
        }
        // 匹配本身在行首空白里时（搜空格）不裁掉匹配。
        let trim = min(leading, matchOffsetInLine)
        let trimmed = ns.substring(from: trim)
        let matchStart = matchOffsetInLine - trim
        let matchRange = NSRange(location: matchStart, length: clampedMatchLength)
        guard trimmed.count > 240 else { return (trimmed, matchRange) }

        let trimmedNS = trimmed as NSString
        let matchCharStart = trimmedNS.substring(to: matchStart).count
        let matchCharLength = trimmedNS.substring(with: matchRange).count
        let characters = Array(trimmed)
        let windowStart = max(0, matchCharStart - 80)
        let windowEnd = min(
            characters.count, matchCharStart + matchCharLength + 80
        )
        var window = String(characters[windowStart..<windowEnd])
        let prefix = windowStart > 0 ? "…" : ""
        let suffix = windowEnd < characters.count ? "…" : ""
        window = prefix + window + suffix
        let windowMatchStart = (prefix as NSString).length
            + (String(characters[windowStart..<matchCharStart]) as NSString).length
        return (
            window,
            NSRange(location: windowMatchStart, length: clampedMatchLength)
        )
    }
}
