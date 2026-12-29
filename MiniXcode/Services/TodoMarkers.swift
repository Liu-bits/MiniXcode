import Foundation

// MARK: - TODO 标记导航（纯逻辑，UI 在 ProjectSearchView 标记页签）
//
// 对应 Xcode Issue Navigator 里的 TODO/FIXME/MARK 标记：
// 扫全部文件注释里的标记，按文件分组、按种类筛选、点条目
// 跳到标记处选中关键字。输入是编辑缓冲快照，未保存也算。
//
// 诚实边界（本地扫描，不是编译器）：
// - 只认注释里的标记：//、/* */（Swift 嵌套块注释）、#（脚本类
//   文件）、<!-- -->（HTML/XML）；字符串字面量里的 "TODO:" 不算。
//   注释识别是轻量状态机，Swift 字符串（含 """ 与 #"..."#）
//   能跳过，其它语言的特殊字符串语法（如 C++ raw string）
//   可能误判，标记多/少一两条时以源码为准。
// - Markdown/纯文本没有注释语法，按正文里的关键字收录；
//   JSON/plist/xcstrings 等数据文件不扫（里面的 TODO 是数据）。
// - TODO/FIXME/XXX/HACK 后可直接跟空格文字；MARK/NOTE 必须带
//   冒号（// MARK: / // NOTE:），免得正文 "note that…" 误报。
//   关键字不区分大小写（// todo: 也算）。

enum CodeMarkerKind: String, CaseIterable, Equatable {
    case todo = "TODO"
    case fixme = "FIXME"
    case mark = "MARK"
    case note = "NOTE"
    case xxx = "XXX"
    case hack = "HACK"

    var label: String { rawValue }

    var systemImage: String {
        switch self {
        case .todo: return "checklist"
        case .fixme: return "wrench.and.screwdriver"
        case .mark: return "bookmark"
        case .note: return "note.text"
        case .xxx: return "exclamationmark.triangle"
        case .hack: return "bandage"
        }
    }

    /// MARK/NOTE 必须带冒号才算标记（见文件头）。
    var requiresColon: Bool { self == .mark || self == .note }
}

struct CodeMarker: Equatable, Identifiable {
    var kind: CodeMarkerKind
    var filePath: String
    /// 1 起。
    var line: Int
    /// 关键字在文件中的 UTF-16 区间（跳转选中它）。
    var range: NSRange
    /// 关键字后的说明文字（去掉冒号/分隔线与注释尾巴）；
    /// 无说明时为空串，UI 回退显示行原文。
    var message: String
    /// 所在行去行首缩进后的原文。
    var lineText: String

    var id: String {
        "\(filePath):\(range.location):\(kind.rawValue)"
    }

    var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line)"
    }
}

struct CodeMarkerFileGroup: Equatable, Identifiable {
    var filePath: String
    var markers: [CodeMarker]
    var id: String { filePath }
}

enum TodoMarkers {

    /// 扫全部文件，按路径 → 行 → 偏移排序。
    static func scan(
        files: [ProjectFileSnapshot],
        shouldCancel: () -> Bool = { false }
    ) -> [CodeMarker] {
        var result: [CodeMarker] = []
        for file in files.sorted(by: { $0.path < $1.path }) {
            if shouldCancel() { break }
            result.append(contentsOf: scan(path: file.path, content: file.content))
        }
        return result
    }

    static func scan(path: String, content: String) -> [CodeMarker] {
        guard !content.contains("\0"),
              let syntax = CommentSyntax.forPath(path)
        else { return [] }
        let regions = commentRegions(in: content, syntax: syntax)
        guard !regions.isEmpty else { return [] }

        let ns = content as NSString
        var lineStarts: [Int] = [0]
        for index in 0..<ns.length where ns.character(at: index) == 0x0A {
            lineStarts.append(index + 1)
        }
        func lineInfo(at offset: Int) -> (line: Int, text: String) {
            var low = 0
            var high = lineStarts.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if lineStarts[mid] <= offset { low = mid } else { high = mid - 1 }
            }
            let start = lineStarts[low]
            let end = low + 1 < lineStarts.count
                ? lineStarts[low + 1] - 1 : ns.length
            var text = ns.substring(
                with: NSRange(location: start, length: end - start)
            )
            if text.hasSuffix("\r") { text.removeLast() }
            text = String(text.drop(while: { $0 == " " || $0 == "\t" }))
            return (low + 1, text)
        }

        var markers: [CodeMarker] = []
        for region in regions {
            let regionText = ns.substring(with: region)
            for match in keywordRegex.matches(
                in: regionText,
                range: NSRange(location: 0, length: (regionText as NSString).length)
            ) {
                let keyword = (regionText as NSString).substring(
                    with: match.range(at: 1)
                )
                guard let kind = CodeMarkerKind(
                    rawValue: keyword.uppercased()
                ) else { continue }
                // 关键字后紧跟的字符决定是否算标记：
                // MARK/NOTE 必须冒号；其余冒号/括号/分隔线/空白/
                // 行尾都可以（正则已保证后面不是字母数字下划线）。
                let after = match.range.location + match.range.length
                let regionNS = regionText as NSString
                let next: unichar? = after < regionNS.length
                    ? regionNS.character(at: after) : nil
                if kind.requiresColon, next != 0x3A { continue } // :
                let keywordRange = NSRange(
                    location: region.location + match.range(at: 1).location,
                    length: match.range(at: 1).length
                )
                let info = lineInfo(at: keywordRange.location)
                markers.append(CodeMarker(
                    kind: kind,
                    filePath: path,
                    line: info.line,
                    range: keywordRange,
                    message: message(
                        in: regionText, after: after, syntax: syntax
                    ),
                    lineText: info.text
                ))
            }
        }
        return markers.sorted {
            ($0.range.location) < ($1.range.location)
        }
    }

    static func grouped(_ markers: [CodeMarker]) -> [CodeMarkerFileGroup] {
        var order: [String] = []
        var byPath: [String: [CodeMarker]] = [:]
        for marker in markers {
            if byPath[marker.filePath] == nil {
                order.append(marker.filePath)
            }
            byPath[marker.filePath, default: []].append(marker)
        }
        return order.map {
            CodeMarkerFileGroup(filePath: $0, markers: byPath[$0] ?? [])
        }
    }

    static func counts(
        _ markers: [CodeMarker]
    ) -> [CodeMarkerKind: Int] {
        var result: [CodeMarkerKind: Int] = [:]
        for marker in markers { result[marker.kind, default: 0] += 1 }
        return result
    }

    /// 按种类（nil = 全部）与关键字（匹配说明/行原文/路径，
    /// 不区分大小写）筛选，保持原顺序。
    static func filtered(
        _ markers: [CodeMarker],
        kind: CodeMarkerKind?,
        query: String
    ) -> [CodeMarker] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return markers.filter { marker in
            if let kind, marker.kind != kind { return false }
            guard !trimmed.isEmpty else { return true }
            return marker.message.localizedCaseInsensitiveContains(trimmed)
                || marker.lineText.localizedCaseInsensitiveContains(trimmed)
                || marker.filePath.localizedCaseInsensitiveContains(trimmed)
                || marker.kind.rawValue
                    .localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// 上一个/下一个标记（跨文件，循环）。markers 须已按
    /// 路径 → 偏移排序（scan 的输出即是）。当前位置用
    /// (filePath, line) 表示；不在任何文件里时从头/尾开始。
    static func adjacentMarker(
        in markers: [CodeMarker],
        afterFilePath filePath: String?,
        line: Int?,
        forward: Bool
    ) -> CodeMarker? {
        guard !markers.isEmpty else { return nil }
        guard let filePath, let line else {
            return forward ? markers.first : markers.last
        }
        if forward {
            return markers.first {
                $0.filePath > filePath
                    || ($0.filePath == filePath && $0.line > line)
            } ?? markers.first
        }
        return markers.last {
            $0.filePath < filePath
                || ($0.filePath == filePath && $0.line < line)
        } ?? markers.last
    }

    // MARK: 内部

    /// 关键字后不能紧跟字母/数字/下划线（TODOS、notebook 不算）。
    private static let keywordRegex: NSRegularExpression = {
        // 模式写死且已验证，编译失败只可能是改坏了字面量。
        try! NSRegularExpression(
            pattern: "\\b(TODO|FIXME|MARK|NOTE|XXX|HACK)(?![A-Za-z0-9_])",
            options: [.caseInsensitive]
        )
    }()

    /// 提取说明文字：关键字后同一行剩余部分，去掉开头的
    /// 冒号/括号/分隔线与注释结尾（*/、-->），截断防超长行。
    private static func message(
        in regionText: String, after offset: Int, syntax: CommentSyntax
    ) -> String {
        let ns = regionText as NSString
        guard offset < ns.length else { return "" }
        var end = offset
        while end < ns.length, ns.character(at: end) != 0x0A { end += 1 }
        var text = ns.substring(
            with: NSRange(location: offset, length: end - offset)
        )
        for tail in ["*/", "-->"] where text.hasSuffix(tail) {
            text = String(text.dropLast(tail.count))
        }
        text = text.trimmingCharacters(in: .whitespaces)
        // 去掉分隔符：": 说明" / "(说明)" / "- 说明" / "— 说明"。
        while let first = text.first, ":：-—(".contains(first) {
            text.removeFirst()
            text = text.trimmingCharacters(in: .whitespaces)
        }
        if text.hasSuffix(")"), text.contains("(") == false {
            text.removeLast()
            text = text.trimmingCharacters(in: .whitespaces)
        }
        if text.count > 160 {
            text = String(text.prefix(160)) + "…"
        }
        return text
    }

    // MARK: 注释区域提取

    private enum CommentSyntax {
        case slash(nestedBlock: Bool) // // 与 /* */
        case hash                     // #（脚本类）
        case html                     // <!-- -->
        case plain                    // 无注释语法，按正文扫

        static func forPath(_ path: String) -> CommentSyntax? {
            let name = (path as NSString).lastPathComponent.lowercased()
            let ext = (path as NSString).pathExtension.lowercased()
            // 数据文件不扫：里面的 TODO 是数据不是标记。
            if ["json", "xcstrings", "plist", "entitlements", "lock", "csv", "tsv"]
                .contains(ext) {
                return nil
            }
            let slashExtensions: Set<String> = [
                "swift", "m", "mm", "h", "hh", "c", "cc", "cpp", "cxx",
                "hpp", "hxx", "js", "jsx", "ts", "tsx", "java", "kt", "kts",
                "scala", "go", "rs", "css", "scss", "less", "cs", "dart",
                "groovy", "zig", "metal", "strings", "php",
            ]
            if slashExtensions.contains(ext) {
                return .slash(nestedBlock: ext == "swift")
            }
            let hashExtensions: Set<String> = [
                "py", "rb", "sh", "bash", "zsh", "yml", "yaml", "toml",
                "pl", "pm", "r", "jl", "ex", "exs", "erl", "tf", "ini",
                "cfg", "conf", "gitignore", "dockerignore",
            ]
            if hashExtensions.contains(ext)
                || ["makefile", "dockerfile", ".gitignore"].contains(name) {
                return .hash
            }
            if ["html", "htm", "xml", "svg"].contains(ext) {
                return .html
            }
            // md/txt 与未知扩展名按正文扫（已排除含 NUL 的二进制）。
            return .plain
        }
    }

    /// 注释区域（UTF-16 区间，含注释符号本身）。字符串字面量
    /// 整体跳过，里面的 // 或 # 不会被当成注释起点。
    private static func commentRegions(
        in content: String, syntax: CommentSyntax
    ) -> [NSRange] {
        let units = Array(content.utf16)
        switch syntax {
        case .plain:
            return units.isEmpty
                ? [] : [NSRange(location: 0, length: units.count)]
        case .html:
            return htmlCommentRegions(units)
        case .hash:
            return hashCommentRegions(units)
        case .slash(let nestedBlock):
            return slashCommentRegions(units, nestedBlock: nestedBlock)
        }
    }

    private static func slashCommentRegions(
        _ units: [UInt16], nestedBlock: Bool
    ) -> [NSRange] {
        var regions: [NSRange] = []
        var i = 0
        while i < units.count {
            if units[i] == 0x2F, i + 1 < units.count { // /
                if units[i + 1] == 0x2F { // //
                    var j = i
                    while j < units.count, units[j] != 0x0A { j += 1 }
                    regions.append(NSRange(location: i, length: j - i))
                    i = j
                    continue
                }
                if units[i + 1] == 0x2A { // /*
                    var depth = 1
                    var j = i + 2
                    while j < units.count, depth > 0 {
                        if nestedBlock, units[j] == 0x2F,
                           j + 1 < units.count, units[j + 1] == 0x2A {
                            depth += 1
                            j += 2
                        } else if units[j] == 0x2A,
                                  j + 1 < units.count, units[j + 1] == 0x2F {
                            depth -= 1
                            j += 2
                        } else {
                            j += 1
                        }
                    }
                    regions.append(NSRange(location: i, length: j - i))
                    i = j
                    continue
                }
            }
            if let stringEnd = stringLiteralEnd(units, at: i) {
                i = stringEnd
                continue
            }
            i += 1
        }
        return regions
    }

    private static func hashCommentRegions(
        _ units: [UInt16]
    ) -> [NSRange] {
        var regions: [NSRange] = []
        var i = 0
        // shebang 不是注释标记来源，整行跳过。
        if units.count >= 2, units[0] == 0x23, units[1] == 0x21 {
            while i < units.count, units[i] != 0x0A { i += 1 }
        }
        while i < units.count {
            if units[i] == 0x23 { // #
                var j = i
                while j < units.count, units[j] != 0x0A { j += 1 }
                regions.append(NSRange(location: i, length: j - i))
                i = j
                continue
            }
            if let stringEnd = stringLiteralEnd(units, at: i) {
                i = stringEnd
                continue
            }
            i += 1
        }
        return regions
    }

    private static func htmlCommentRegions(
        _ units: [UInt16]
    ) -> [NSRange] {
        var regions: [NSRange] = []
        var i = 0
        while i + 3 < units.count {
            // <!--
            if units[i] == 0x3C, units[i + 1] == 0x21,
               units[i + 2] == 0x2D, units[i + 3] == 0x2D {
                var j = i + 4
                while j + 2 < units.count,
                      !(units[j] == 0x2D && units[j + 1] == 0x2D
                        && units[j + 2] == 0x3E) {
                    j += 1
                }
                let end = min(j + 3, units.count)
                regions.append(NSRange(location: i, length: end - i))
                i = end
                continue
            }
            i += 1
        }
        return regions
    }

    /// 若 i 处是字符串字面量起点（"..."、"""..."""、#"..."#、
    /// '...'），返回其结束偏移（不含之后字符）；否则 nil。
    /// 与 SwiftSourceMask 同一口径的轻量版：转义跳一字符，
    /// 单行字符串未闭合到行尾为止。
    private static func stringLiteralEnd(
        _ units: [UInt16], at i: Int
    ) -> Int? {
        var hashCount = 0
        var quoteIndex = i
        if units[i] == 0x23 { // # 原始字符串前缀
            var j = i
            while j < units.count, units[j] == 0x23 { j += 1 }
            guard j < units.count, units[j] == 0x22 else { return nil }
            hashCount = j - i
            quoteIndex = j
        }
        let quote = units[quoteIndex]
        guard quote == 0x22 || quote == 0x27 else { return nil } // " 或 '
        let isMultiline = quote == 0x22
            && quoteIndex + 2 < units.count
            && units[quoteIndex + 1] == 0x22
            && units[quoteIndex + 2] == 0x22
        var j = quoteIndex + (isMultiline ? 3 : 1)
        while j < units.count {
            if units[j] == 0x5C { // 反斜杠转义/插值
                j += 2
                continue
            }
            if units[j] == 0x0A, !isMultiline {
                return j // 未闭合，到行尾为止
            }
            if units[j] == quote {
                if isMultiline {
                    if j + 2 < units.count,
                       units[j + 1] == 0x22, units[j + 2] == 0x22,
                       hashesFollow(units, after: j + 3, count: hashCount) {
                        return j + 3 + hashCount
                    }
                } else if hashesFollow(
                    units, after: j + 1, count: hashCount
                ) {
                    return j + 1 + hashCount
                }
            }
            j += 1
        }
        return units.count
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
}
