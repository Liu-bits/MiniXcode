import Foundation

// MARK: - 编辑器查找/替换/跳转行（纯逻辑，UI 在 EditorView）
//
// 全部用 NSRange（UTF-16 偏移）与 UITextView 选区对齐。查找是字面量
// 匹配（不是正则），大小写/全词两个开关；替换不做 $ 捕获组展开。

enum EditorSearch {

    /// 查找/替换反复用同一查询词时复用编译好的正则，避免每次按键重建。
    private static let regexCache: NSCache<NSString, NSRegularExpression> = {
        let cache = NSCache<NSString, NSRegularExpression>()
        cache.countLimit = 64
        return cache
    }()

    private static func regex(pattern: String, options: NSRegularExpression.Options)
        -> NSRegularExpression? {
        let key = "\(options.rawValue)|\(pattern)" as NSString
        if let cached = regexCache.object(forKey: key) { return cached }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options)
        else { return nil }
        regexCache.setObject(regex, forKey: key)
        return regex
    }

    /// 全部匹配位置（按出现顺序）。query 为空返回 []。
    static func matches(
        of query: String,
        in text: String,
        caseSensitive: Bool,
        wholeWord: Bool
    ) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let pattern = wholeWord
            ? "\\b\(NSRegularExpression.escapedPattern(for: query))\\b"
            : NSRegularExpression.escapedPattern(for: query)
        var options: NSRegularExpression.Options = []
        if !caseSensitive { options.insert(.caseInsensitive) }
        guard let regex = regex(pattern: pattern, options: options)
        else { return [] }
        let full = NSRange(location: 0, length: (text as NSString).length)
        return regex.matches(in: text, range: full).map(\.range)
    }

    /// 从光标位置找下一个匹配下标（循环）。没有匹配返回 nil；
    /// 光标在某匹配内时从下一个开始（和 Xcode ⌘G 一致）。
    static func nextMatchIndex(
        in matches: [NSRange],
        afterOffset offset: Int,
        forward: Bool = true
    ) -> Int? {
        guard !matches.isEmpty else { return nil }
        if forward {
            if let index = matches.firstIndex(where: { $0.location >= offset }) {
                // 光标正好在匹配起点且不是第一个字符位置时跳到下一个，
                // 避免 ⌘G 原地不动；offset==0 的首个匹配正常选中。
                if matches[index].location == offset, offset > 0 {
                    return (index + 1) % matches.count
                }
                return index
            }
            return 0
        } else {
            if let index = matches.lastIndex(where: {
                $0.location + $0.length <= offset
            }) {
                return index
            }
            return matches.count - 1
        }
    }

    /// 替换全部，返回新文本与替换次数。无匹配时原样返回、次数 0。
    static func replaceAll(
        in text: String,
        query: String,
        replacement: String,
        caseSensitive: Bool,
        wholeWord: Bool
    ) -> (text: String, count: Int) {
        let found = matches(
            of: query, in: text,
            caseSensitive: caseSensitive, wholeWord: wholeWord
        )
        guard !found.isEmpty else { return (text, 0) }
        let result = NSMutableString(string: text)
        // 从后往前替换，前面的偏移不受影响。
        for range in found.reversed() {
            result.replaceCharacters(in: range, with: replacement)
        }
        return (result as String, found.count)
    }

    /// 替换指定一个匹配（校验该处确实是 query，防文本已变时误替换）。
    /// 成功返回新文本与替换后光标应落的位置（替换文本末尾）。
    static func replaceMatch(
        in text: String,
        range: NSRange,
        query: String,
        replacement: String,
        caseSensitive: Bool
    ) -> (text: String, cursorOffset: Int)? {
        let ns = text as NSString
        guard range.location >= 0,
              range.location + range.length <= ns.length else { return nil }
        let existing = ns.substring(with: range)
        let equal = caseSensitive
            ? existing == query
            : existing.lowercased() == query.lowercased()
        guard equal else { return nil }
        let result = NSMutableString(string: text)
        result.replaceCharacters(in: range, with: replacement)
        return (result as String, range.location + (replacement as NSString).length)
    }

    // MARK: 跳转行

    static func lineCount(in text: String) -> Int {
        // 等价于 components(separatedBy: "\n").count，但只扫一遍
        // 数换行、不分配整组行字符串：行号槽每次滚动重绘都读它。
        var count = 1
        for byte in text.utf8 where byte == 0x0A {
            count += 1
        }
        return count
    }

    /// 第 line 行（1 起，自动钳到 [1, 行数]）行首的 UTF-16 偏移。
    static func offsetForLine(_ line: Int, in text: String) -> Int {
        let target = min(max(1, line), lineCount(in: text))
        guard target > 1 else { return 0 }
        let ns = text as NSString
        var current = 1
        var start = 0
        while current < target {
            let search = NSRange(location: start, length: ns.length - start)
            let newline = ns.range(of: "\n", range: search)
            guard newline.location != NSNotFound else { return ns.length }
            start = newline.location + 1
            current += 1
        }
        return start
    }

    /// 某 UTF-16 偏移所在行号（1 起）。
    static func lineNumber(forOffset offset: Int, in text: String) -> Int {
        let length = (text as NSString).length
        let clamped = min(max(0, offset), length)
        guard clamped > 0 else { return 1 }
        // 只数换行，不截子串、不分配整组行字符串：光标每次移动都会
        // 调用这里，长文件里 substring + components 会造成打字卡顿。
        var line = 1
        var index = 0
        for unit in text.utf16 {
            if index >= clamped { break }
            if unit == 0x0A { line += 1 }
            index += 1
        }
        return line
    }
}
