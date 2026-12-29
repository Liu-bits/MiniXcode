import Foundation

// MARK: - 本地化文案表（Localizable.xcstrings）
//
// 与 Xcode 的 String Catalog 同格式：项目里一份 Localizable.xcstrings
// （JSON），表单按 key × 语言编辑。构建时编译成各语言
// <lang>.lproj/Localizable.strings 进 .app（见 BuildCoordinator），
// 不是只存不用。源码扫描能把 Swift 里写死的
// Text("…") / NSLocalizedString("…") / String(localized:"…") 键找出来
// 补进文案表（与 Xcode 的自动提取同思路，手动触发）。

public struct LocalizationEntry: Identifiable, Equatable, Sendable {
    public var key: String
    public var comment: String
    /// 语言标识 → 译文。
    public var values: [String: String]
    /// 语言标识 → 状态（new / translated / needs_review）。
    public var states: [String: String]

    public init(
        key: String,
        comment: String = "",
        values: [String: String] = [:],
        states: [String: String] = [:]
    ) {
        self.key = key
        self.comment = comment
        self.values = values
        self.states = states
    }

    public var id: String { key }

    public func isTranslated(in language: String) -> Bool {
        !(values[language] ?? "").isEmpty
    }
}

public enum LocalizationError: Error, Equatable, LocalizedError {
    case invalidCatalog(String)
    case duplicateKey(String)
    case keyNotFound(String)
    case emptyKey

    public var errorDescription: String? {
        switch self {
        case .invalidCatalog(let detail):
            return "文案表解析失败：\(detail)"
        case .duplicateKey(let key):
            return "已存在同名键：\(key)"
        case .keyNotFound(let key):
            return "找不到键：\(key)"
        case .emptyKey:
            return "键不能为空"
        }
    }
}

public struct LocalizationCatalog: Equatable, Sendable {
    public var sourceLanguage: String
    /// 按 key 排序存放，序列化结果确定。
    public var entries: [LocalizationEntry]

    public init(sourceLanguage: String = "en", entries: [LocalizationEntry] = []) {
        self.sourceLanguage = sourceLanguage
        self.entries = entries.sorted { $0.key < $1.key }
    }

    /// 全部语言：源语言在前，其余按字母序。
    public var languages: [String] {
        var found = Set<String>([sourceLanguage])
        for entry in entries {
            found.formUnion(entry.values.keys)
            found.formUnion(entry.states.keys)
        }
        return [sourceLanguage] + found.subtracting([sourceLanguage]).sorted()
    }

    public func entry(forKey key: String) -> LocalizationEntry? {
        entries.first { $0.key == key }
    }

    /// 某语言已翻译（非空）条数 / 总数。
    public func translatedCount(in language: String) -> Int {
        entries.filter { $0.isTranslated(in: language) }.count
    }

    // MARK: 解析 / 序列化（.xcstrings）

    public static func parse(_ text: String) throws -> LocalizationCatalog {
        guard let data = text.data(using: .utf8), !data.isEmpty else {
            throw LocalizationError.invalidCatalog("文件为空")
        }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw LocalizationError.invalidCatalog(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else {
            throw LocalizationError.invalidCatalog("根节点必须是 JSON 对象")
        }
        let sourceLanguage = root["sourceLanguage"] as? String ?? "en"
        let strings = root["strings"] as? [String: Any] ?? [:]
        var entries: [LocalizationEntry] = []
        for (key, raw) in strings {
            let dict = raw as? [String: Any] ?? [:]
            var values: [String: String] = [:]
            var states: [String: String] = [:]
            let localizations = dict["localizations"] as? [String: Any] ?? [:]
            for (language, rawLocalization) in localizations {
                let localization = rawLocalization as? [String: Any] ?? [:]
                let unit = localization["stringUnit"] as? [String: Any] ?? [:]
                if let value = unit["value"] as? String {
                    values[language] = value
                }
                if let state = unit["state"] as? String {
                    states[language] = state
                }
            }
            entries.append(LocalizationEntry(
                key: key,
                comment: dict["comment"] as? String ?? "",
                values: values,
                states: states
            ))
        }
        return LocalizationCatalog(
            sourceLanguage: sourceLanguage, entries: entries
        )
    }

    public func serialized() -> String {
        var strings: [String: Any] = [:]
        for entry in entries {
            var dict: [String: Any] = ["extractionState": "manual"]
            if !entry.comment.isEmpty {
                dict["comment"] = entry.comment
            }
            var localizations: [String: Any] = [:]
            for language in Set(entry.values.keys).union(entry.states.keys) {
                localizations[language] = [
                    "stringUnit": [
                        "state": entry.states[language]
                            ?? ((entry.values[language] ?? "").isEmpty
                                ? "new" : "translated"),
                        "value": entry.values[language] ?? "",
                    ],
                ]
            }
            if !localizations.isEmpty {
                dict["localizations"] = localizations
            }
            strings[entry.key] = dict
        }
        let root: [String: Any] = [
            "sourceLanguage": sourceLanguage,
            "strings": strings,
            "version": "1.0",
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys]
        ), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text + "\n"
    }

    /// 新建文案表模板：en 源语言 + zh-Hans，一条示例键。
    public static func template() -> LocalizationCatalog {
        LocalizationCatalog(
            sourceLanguage: "en",
            entries: [LocalizationEntry(
                key: "hello_world",
                comment: "首页问候语",
                values: ["en": "Hello, world!", "zh-Hans": "你好，世界！"],
                states: ["en": "translated", "zh-Hans": "translated"]
            )]
        )
    }

    // MARK: 编辑

    public mutating func addKey(_ key: String, comment: String = "") throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocalizationError.emptyKey }
        guard entry(forKey: trimmed) == nil else {
            throw LocalizationError.duplicateKey(trimmed)
        }
        // 新键在所有已有语言下留空位，统计与表格列保持一致。
        var values: [String: String] = [:]
        var states: [String: String] = [:]
        for language in languages {
            values[language] = language == sourceLanguage ? trimmed : ""
            states[language] = language == sourceLanguage
                ? "translated" : "new"
        }
        entries.append(LocalizationEntry(
            key: trimmed, comment: comment, values: values, states: states
        ))
        entries.sort { $0.key < $1.key }
    }

    public mutating func removeKey(_ key: String) throws {
        guard entry(forKey: key) != nil else {
            throw LocalizationError.keyNotFound(key)
        }
        entries.removeAll { $0.key == key }
    }

    public mutating func renameKey(_ key: String, to newKey: String) throws {
        let trimmed = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocalizationError.emptyKey }
        guard let index = entries.firstIndex(where: { $0.key == key }) else {
            throw LocalizationError.keyNotFound(key)
        }
        if trimmed != key, entry(forKey: trimmed) != nil {
            throw LocalizationError.duplicateKey(trimmed)
        }
        entries[index].key = trimmed
        entries.sort { $0.key < $1.key }
    }

    public mutating func setValue(
        _ value: String, forKey key: String, language: String
    ) throws {
        guard let index = entries.firstIndex(where: { $0.key == key }) else {
            throw LocalizationError.keyNotFound(key)
        }
        entries[index].values[language] = value
        entries[index].states[language] = value.isEmpty ? "new" : "translated"
    }

    public mutating func setComment(_ comment: String, forKey key: String) throws {
        guard let index = entries.firstIndex(where: { $0.key == key }) else {
            throw LocalizationError.keyNotFound(key)
        }
        entries[index].comment = comment
    }

    /// 添加一种语言：全部键留空位待翻译。已存在则什么都不做。
    public mutating func addLanguage(_ language: String) {
        let trimmed = language.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !languages.contains(trimmed) else { return }
        for index in entries.indices {
            if entries[index].values[trimmed] == nil {
                entries[index].values[trimmed] = ""
                entries[index].states[trimmed] = "new"
            }
        }
    }

    /// 删除一种语言（源语言不能删）。
    public mutating func removeLanguage(_ language: String) {
        guard language != sourceLanguage else { return }
        for index in entries.indices {
            entries[index].values.removeValue(forKey: language)
            entries[index].states.removeValue(forKey: language)
        }
    }

    // MARK: 编译成 .strings

    /// 某语言的 Localizable.strings 内容。空译文回退到源语言，
    /// 源语言也空则用 key 本身——运行时不会显示空白。
    public func compiledStrings(language: String) -> String {
        var lines: [String] = []
        for entry in entries {
            if !entry.comment.isEmpty {
                lines.append("/* \(entry.comment) */")
            }
            var value = entry.values[language] ?? ""
            if value.isEmpty { value = entry.values[sourceLanguage] ?? "" }
            if value.isEmpty { value = entry.key }
            lines.append(
                "\"\(Self.escapeStrings(entry.key))\" = "
                    + "\"\(Self.escapeStrings(value))\";"
            )
        }
        return lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
    }

    static func escapeStrings(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }

    // MARK: 源码扫描

    /// 从 Swift 源码里提取本地化键：
    /// NSLocalizedString("…")、String(localized: "…")、
    /// LocalizedStringKey("…")、Text("…")（SwiftUI 字面量即本地化键）。
    /// 含插值 \(...) 的跳过（不是静态键）。结果去重排序。
    public static func extractKeys(fromSwiftSources sources: [String]) -> [String] {
        let patterns = [
            #"NSLocalizedString\(\s*"((?:[^"\\]|\\.)*)""#,
            #"String\(\s*localized:\s*"((?:[^"\\]|\\.)*)""#,
            #"LocalizedStringKey\(\s*"((?:[^"\\]|\\.)*)""#,
            #"\bText\(\s*"((?:[^"\\]|\\.)*)""#,
        ]
        var keys = Set<String>()
        for source in sources {
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern)
                else { continue }
                let range = NSRange(source.startIndex..., in: source)
                for match in regex.matches(in: source, range: range) {
                    guard match.numberOfRanges > 1,
                          let keyRange = Range(match.range(at: 1), in: source)
                    else { continue }
                    let raw = String(source[keyRange])
                    if raw.contains("\\(") { continue }
                    let key = raw
                        .replacingOccurrences(of: "\\\"", with: "\"")
                        .replacingOccurrences(of: "\\\\", with: "\\")
                    if !key.isEmpty { keys.insert(key) }
                }
            }
        }
        return keys.sorted()
    }

    /// 源码里有、文案表里还没有的键。
    public func missingKeys(inSwiftSources sources: [String]) -> [String] {
        let existing = Set(entries.map { $0.key })
        return Self.extractKeys(fromSwiftSources: sources)
            .filter { !existing.contains($0) }
    }
}

/// 表单「添加语言」常用列表（标识 → 中文名）。
public enum LocalizationLanguageCatalog {
    public struct Language: Identifiable, Equatable, Sendable {
        public var identifier: String
        public var label: String
        public var id: String { identifier }
    }

    public static let common: [Language] = [
        Language(identifier: "en", label: "English"),
        Language(identifier: "zh-Hans", label: "简体中文"),
        Language(identifier: "zh-Hant", label: "繁體中文"),
        Language(identifier: "ja", label: "日本語"),
        Language(identifier: "ko", label: "한국어"),
        Language(identifier: "fr", label: "Français"),
        Language(identifier: "de", label: "Deutsch"),
        Language(identifier: "es", label: "Español"),
        Language(identifier: "pt-BR", label: "Português (Brasil)"),
        Language(identifier: "ru", label: "Русский"),
        Language(identifier: "ar", label: "العربية"),
        Language(identifier: "hi", label: "हिन्दी"),
    ]

    public static func label(for identifier: String) -> String {
        common.first { $0.identifier == identifier }?.label ?? identifier
    }
}
