import Combine
import Foundation
import SwiftUI
import UIKit

// MARK: - 主题颜色

/// 主题里的一个颜色：RGBA 分量（0–1，写入即钳制），
/// 以十六进制字符串为对外表示（#RRGGBB / #RRGGBBAA）。
/// 纯值类型，可 Codable 落盘、可单测，不依赖动态色——
/// 浅/深各选一个主题（与 Xcode 的主题模型一致），
/// 不再靠 UIColor 动态色在一套配色里硬撑两种外观。
public struct MXThemeColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    private enum CodingKeys: String, CodingKey {
        case red, green, blue, alpha
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            red: try container.decode(Double.self, forKey: .red),
            green: try container.decode(Double.self, forKey: .green),
            blue: try container.decode(Double.self, forKey: .blue),
            alpha: try container.decodeIfPresent(
                Double.self, forKey: .alpha
            ) ?? 1
        )
    }

    /// 解析 #RGB / #RRGGBB / #RRGGBBAA（# 可省，不分大小写）；
    /// 其它形态返回 nil，不猜。
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        let digits = Array(text)
        func byte(_ pair: [Character]) -> Double? {
            Int(String(pair), radix: 16).map { Double($0) / 255 }
        }
        switch digits.count {
        case 3:
            guard let r = byte([digits[0], digits[0]]),
                  let g = byte([digits[1], digits[1]]),
                  let b = byte([digits[2], digits[2]])
            else { return nil }
            self.init(red: r, green: g, blue: b)
        case 6, 8:
            var components: [Double] = []
            for index in stride(from: 0, to: digits.count, by: 2) {
                guard let value = byte(Array(digits[index...index + 1]))
                else { return nil }
                components.append(value)
            }
            self.init(
                red: components[0], green: components[1],
                blue: components[2],
                alpha: components.count == 4 ? components[3] : 1
            )
        default:
            return nil
        }
    }

    /// #RRGGBB；alpha < 1 时带上 AA，避免透明度在往返中丢失。
    public var hexString: String {
        func part(_ value: Double) -> String {
            String(format: "%02X", Int((value * 255).rounded()))
        }
        let rgb = "#\(part(red))\(part(green))\(part(blue))"
        return alpha < 1 ? rgb + part(alpha) : rgb
    }

    public var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    public var swiftUIColor: Color { Color(uiColor) }

    /// 向另一个颜色混合（fraction 0 = 本色，1 = 对方）。
    public func mixed(with other: MXThemeColor, fraction: Double)
        -> MXThemeColor
    {
        let t = Self.clamp(fraction)
        return MXThemeColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        )
    }

    /// WCAG 相对亮度（0 黑 – 1 白），对比度检查用。
    public var relativeLuminance: Double {
        func linearized(_ value: Double) -> Double {
            value <= 0.03928
                ? value / 12.92
                : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearized(red)
            + 0.7152 * linearized(green)
            + 0.0722 * linearized(blue)
    }

    /// 与另一个颜色的 WCAG 对比度（1 – 21）。
    public func contrastRatio(with other: MXThemeColor) -> Double {
        let mine = relativeLuminance
        let theirs = other.relativeLuminance
        let lighter = max(mine, theirs)
        let darker = min(mine, theirs)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}

// MARK: - 语法角色

/// 主题可编辑的颜色角色：编辑器底色、当前行与七类语法色。
/// 顺序即主题编辑器里的展示顺序。
public enum MXSyntaxRole: String, Codable, CaseIterable, Equatable, Sendable {
    case background
    case plain
    case keyword
    case string
    case comment
    case number
    case type
    case attribute
    case currentLine

    public func title(chinese: Bool) -> String {
        switch self {
        case .background: return chinese ? "编辑器背景" : "Editor Background"
        case .plain: return chinese ? "普通文本" : "Plain Text"
        case .keyword: return chinese ? "关键字" : "Keywords"
        case .string: return chinese ? "字符串" : "Strings"
        case .comment: return chinese ? "注释" : "Comments"
        case .number: return chinese ? "数字" : "Numbers"
        case .type: return chinese ? "类型" : "Types"
        case .attribute: return chinese ? "属性 / 宏" : "Attributes / Macros"
        case .currentLine: return chinese ? "当前行高亮" : "Current Line"
        }
    }

    /// Xcode .xccolortheme 里对应的键；背景/当前行在顶层，
    /// 其余在 DVTSourceTextSyntaxColors 字典里。
    public var xcodeKey: String {
        switch self {
        case .background: return "DVTSourceTextBackground"
        case .currentLine: return "DVTSourceTextCurrentLineHighlightColor"
        case .plain: return "xcode.syntax.plain"
        case .keyword: return "xcode.syntax.keyword"
        case .string: return "xcode.syntax.string"
        case .comment: return "xcode.syntax.comment"
        case .number: return "xcode.syntax.number"
        case .type: return "xcode.syntax.identifier.type"
        case .attribute: return "xcode.syntax.attribute"
        }
    }

    /// 对比度下限：正文按 WCAG AA 4.5，语法色放宽到 3.0；
    /// 背景与当前行是底色本身，不参与检查（nil）。
    public var minimumContrast: Double? {
        switch self {
        case .background, .currentLine: return nil
        case .plain: return 4.5
        default: return 3.0
        }
    }
}

// MARK: - 编辑器主题

/// 一套编辑器主题：一套配色 + 属于浅色还是深色。
/// 浅/深外观各选一个（见 MXEditorThemeStore 的两个槽位），
/// 跟随系统时按系统外观在两槽之间切换，与 Xcode 一致。
public struct MXEditorTheme: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var isDark: Bool
    /// 内置预置不可直接改/删，要改先复制一份为自定义。
    public var isBuiltIn: Bool
    public var background: MXThemeColor
    public var plain: MXThemeColor
    public var keyword: MXThemeColor
    public var string: MXThemeColor
    public var comment: MXThemeColor
    public var number: MXThemeColor
    public var type: MXThemeColor
    public var attribute: MXThemeColor
    public var currentLine: MXThemeColor

    public init(
        id: String, name: String, isDark: Bool, isBuiltIn: Bool,
        background: MXThemeColor, plain: MXThemeColor,
        keyword: MXThemeColor, string: MXThemeColor,
        comment: MXThemeColor, number: MXThemeColor,
        type: MXThemeColor, attribute: MXThemeColor,
        currentLine: MXThemeColor
    ) {
        self.id = id
        self.name = name
        self.isDark = isDark
        self.isBuiltIn = isBuiltIn
        self.background = background
        self.plain = plain
        self.keyword = keyword
        self.string = string
        self.comment = comment
        self.number = number
        self.type = type
        self.attribute = attribute
        self.currentLine = currentLine
    }

    public func color(for role: MXSyntaxRole) -> MXThemeColor {
        switch role {
        case .background: return background
        case .plain: return plain
        case .keyword: return keyword
        case .string: return string
        case .comment: return comment
        case .number: return number
        case .type: return type
        case .attribute: return attribute
        case .currentLine: return currentLine
        }
    }

    public func setting(
        _ color: MXThemeColor, for role: MXSyntaxRole
    ) -> MXEditorTheme {
        var copy = self
        switch role {
        case .background: copy.background = color
        case .plain: copy.plain = color
        case .keyword: copy.keyword = color
        case .string: copy.string = color
        case .comment: copy.comment = color
        case .number: copy.number = color
        case .type: copy.type = color
        case .attribute: copy.attribute = color
        case .currentLine: copy.currentLine = color
        }
        return copy
    }

    /// 行号槽底色：由背景向正文色轻微混合派生，不单独占一个角色，
    /// 改背景时槽位自动跟上，不会出现槽与编辑区两张皮。
    public var gutterColor: MXThemeColor {
        background.mixed(with: plain, fraction: 0.06)
    }

    /// 行号文字色：正文色向背景退一半，弱于正文但仍可读。
    public var gutterTextColor: MXThemeColor {
        plain.mixed(with: background, fraction: 0.45)
    }

    /// 对比度不达标的角色（正文 < 4.5、语法色 < 3.0）。
    /// 只警告不拦截保存：用户有权用低对比配色，但要明说。
    public var contrastWarnings: [MXThemeContrastWarning] {
        MXSyntaxRole.allCases.compactMap { role in
            guard let minimum = role.minimumContrast else { return nil }
            let ratio = color(for: role).contrastRatio(with: background)
            guard ratio < minimum else { return nil }
            return MXThemeContrastWarning(
                role: role, ratio: ratio, minimum: minimum
            )
        }
    }
}

/// 一条对比度警告：哪个角色、实际多少、至少该多少。
public struct MXThemeContrastWarning: Equatable, Sendable {
    public let role: MXSyntaxRole
    public let ratio: Double
    public let minimum: Double

    public init(role: MXSyntaxRole, ratio: Double, minimum: Double) {
        self.role = role
        self.ratio = ratio
        self.minimum = minimum
    }
}

// MARK: - 内置预置

extension MXEditorTheme {
    private static func hex(_ text: String) -> MXThemeColor {
        // 预置色写死在源码里，解析失败是编程错误而非用户输入。
        MXThemeColor(hex: text)!
    }

    /// 默认浅色：与此前写死的 Xcode Default 浅色语法色逐色一致，
    /// 老用户升级后观感不变。
    public static let defaultLight = MXEditorTheme(
        id: "builtin.default-light", name: "Xcode Default Light",
        isDark: false, isBuiltIn: true,
        background: hex("#FFFFFF"), plain: hex("#000000"),
        keyword: hex("#9E0073"), string: hex("#C41A17"),
        comment: hex("#5C805C"), number: hex("#1C21D9"),
        type: hex("#26738C"), attribute: hex("#7340B3"),
        currentLine: hex("#FFF5CC")
    )

    /// 默认深色：与此前写死的 Xcode Default 深色语法色逐色一致。
    public static let defaultDark = MXEditorTheme(
        id: "builtin.default-dark", name: "Xcode Default Dark",
        isDark: true, isBuiltIn: true,
        background: hex("#000000"), plain: hex("#FFFFFF"),
        keyword: hex("#FD5C9E"), string: hex("#FD7370"),
        comment: hex("#738C78"), number: hex("#D9BF6B"),
        type: hex("#5CD9C7"), attribute: hex("#B38CF2"),
        currentLine: hex("#4D451F8C")
    )

    public static let builtIns: [MXEditorTheme] = [
        defaultLight,
        MXEditorTheme(
            id: "builtin.paper", name: "Paper",
            isDark: false, isBuiltIn: true,
            background: hex("#F7F3E8"), plain: hex("#3B3428"),
            keyword: hex("#8A3324"), string: hex("#386641"),
            comment: hex("#7A6F5C"), number: hex("#9C6644"),
            type: hex("#1D6F77"), attribute: hex("#6D597A"),
            currentLine: hex("#F0E2B6")
        ),
        MXEditorTheme(
            id: "builtin.ocean-light", name: "Ocean Light",
            isDark: false, isBuiltIn: true,
            background: hex("#F2F7FA"), plain: hex("#173F5F"),
            keyword: hex("#0B6FA4"), string: hex("#B23A48"),
            comment: hex("#5F7D8A"), number: hex("#B45309"),
            type: hex("#0E7C7B"), attribute: hex("#5B5BD6"),
            currentLine: hex("#DCEEF5")
        ),
        defaultDark,
        MXEditorTheme(
            id: "builtin.midnight", name: "Midnight",
            isDark: true, isBuiltIn: true,
            background: hex("#0B1026"), plain: hex("#D6DEEB"),
            keyword: hex("#C792EA"), string: hex("#ECC48D"),
            comment: hex("#7A8AA6"), number: hex("#F78C6C"),
            type: hex("#82AAFF"), attribute: hex("#7FDBCA"),
            currentLine: hex("#1D2A4A")
        ),
        MXEditorTheme(
            id: "builtin.forest", name: "Forest",
            isDark: true, isBuiltIn: true,
            background: hex("#12211A"), plain: hex("#DCE8DC"),
            keyword: hex("#E0B458"), string: hex("#A8C686"),
            comment: hex("#8FAE8F"), number: hex("#E8A87C"),
            type: hex("#7FB5A8"), attribute: hex("#C39BD3"),
            currentLine: hex("#1E3A2A")
        ),
    ]

    public static func builtIn(id: String) -> MXEditorTheme? {
        builtIns.first { $0.id == id }
    }

    public static func defaultTheme(isDark: Bool) -> MXEditorTheme {
        isDark ? defaultDark : defaultLight
    }
}

// MARK: - 校验错误

public enum MXEditorThemeError: Error, Equatable {
    case emptyName
    case nameTooLong(limit: Int)
    case duplicateName(String)
    case builtInReadOnly
    case notFound
    case invalidFile(String)

    public func message(chinese: Bool) -> String {
        switch self {
        case .emptyName:
            return chinese ? "主题名不能为空。" : "Theme name can't be empty."
        case .nameTooLong(let limit):
            return chinese
                ? "主题名太长（最多 \(limit) 个字符）。"
                : "Theme name is too long (max \(limit) characters)."
        case .duplicateName(let name):
            return chinese
                ? "已有一个叫「\(name)」的主题，换个名字。"
                : "A theme named \"\(name)\" already exists."
        case .builtInReadOnly:
            return chinese
                ? "内置主题不能直接改或删，先复制一份为我的主题。"
                : "Built-in themes can't be edited or deleted; duplicate one first."
        case .notFound:
            return chinese ? "这个主题已不存在。" : "That theme no longer exists."
        case .invalidFile(let detail):
            return chinese
                ? "导入失败：\(detail)"
                : "Import failed: \(detail)"
        }
    }
}

public enum MXEditorThemeValidator {
    public static let maxNameLength = 40

    /// 校验名字（去空白、长度、与现有主题重名不分大小写）。
    /// `excludingID` 是编辑自身时排除自己。
    public static func validateName(
        _ rawName: String, existing: [MXEditorTheme],
        excludingID: String? = nil
    ) throws -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw MXEditorThemeError.emptyName }
        guard name.count <= maxNameLength else {
            throw MXEditorThemeError.nameTooLong(limit: maxNameLength)
        }
        let clash = existing.contains {
            $0.id != excludingID
                && $0.name.lowercased() == name.lowercased()
        }
        guard !clash else {
            throw MXEditorThemeError.duplicateName(name)
        }
        return name
    }
}

// MARK: - Xcode .xccolortheme 互通

/// 与 Mac Xcode 的主题文件互通：导出真 .xccolortheme（plist，
/// 放进 ~/Library/Developer/Xcode/UserData/FontAndColorThemes/
/// 就能在 Xcode 里选），Xcode 导出的主题也能导入。
/// 诚实边界：MiniXcode 只认九个角色，Xcode 主题里其余键
/// （字体、控制台、标记等）导入时忽略、导出时不生成；
/// 缺失的角色用同明暗的默认主题补齐，不留空色。
public enum MXEditorThemeCodec {

    /// Xcode 颜色字符串："r g b a"（0–1 空格分隔）。
    static func xcodeColorString(_ color: MXThemeColor) -> String {
        [color.red, color.green, color.blue, color.alpha]
            .map { String(format: "%.4f", $0) }
            .joined(separator: " ")
    }

    static func parseXcodeColor(_ text: String) -> MXThemeColor? {
        let parts = text
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .compactMap { Double($0) }
        guard parts.count == 3 || parts.count == 4 else { return nil }
        return MXThemeColor(
            red: parts[0], green: parts[1], blue: parts[2],
            alpha: parts.count == 4 ? parts[3] : 1
        )
    }

    public static func exportXcodeThemeData(
        _ theme: MXEditorTheme
    ) throws -> Data {
        var syntax: [String: String] = [:]
        for role in MXSyntaxRole.allCases
        where role != .background && role != .currentLine {
            syntax[role.xcodeKey] = xcodeColorString(theme.color(for: role))
        }
        let plist: [String: Any] = [
            "DVTSourceTextBackground":
                xcodeColorString(theme.background),
            "DVTSourceTextCurrentLineHighlightColor":
                xcodeColorString(theme.currentLine),
            "DVTSourceTextSelectionColor":
                xcodeColorString(
                    theme.background.mixed(with: theme.plain, fraction: 0.18)
                ),
            "DVTSourceTextSyntaxColors": syntax,
        ]
        return try PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0
        )
    }

    /// 解析 .xccolortheme。明暗按背景亮度判定；名字取文件名
    /// （去扩展名）。认不出背景与语法色时如实报错，不造假主题。
    public static func importXcodeThemeData(
        _ data: Data, fileName: String
    ) throws -> MXEditorTheme {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
            )
        } catch {
            throw MXEditorThemeError.invalidFile(
                "不是有效的 .xccolortheme（plist 解析失败）"
            )
        }
        guard let plist = object as? [String: Any] else {
            throw MXEditorThemeError.invalidFile(
                "不是有效的 .xccolortheme（顶层不是字典）"
            )
        }
        let syntax = plist["DVTSourceTextSyntaxColors"] as? [String: Any]
        let background = (plist[MXSyntaxRole.background.xcodeKey] as? String)
            .flatMap(parseXcodeColor)
        guard background != nil || syntax != nil else {
            throw MXEditorThemeError.invalidFile(
                "文件里没有 DVTSourceTextBackground 或语法颜色，不是 Xcode 主题"
            )
        }
        let isDark = (background?.relativeLuminance ?? 1) < 0.5
        var theme = MXEditorTheme.defaultTheme(isDark: isDark)
        theme.id = UUID().uuidString
        theme.isBuiltIn = false
        theme.isDark = isDark
        theme.name = (fileName as NSString).deletingPathExtension
        if let background { theme.background = background }
        if let text = plist[MXSyntaxRole.currentLine.xcodeKey] as? String,
           let color = parseXcodeColor(text) {
            theme.currentLine = color
        }
        for role in MXSyntaxRole.allCases
        where role != .background && role != .currentLine {
            if let text = syntax?[role.xcodeKey] as? String,
               let color = parseXcodeColor(text) {
                theme = theme.setting(color, for: role)
            }
        }
        // 类型色缺失时退到 class 键（不少 Xcode 主题只写 class）。
        if syntax?[MXSyntaxRole.type.xcodeKey] == nil,
           let text = syntax?["xcode.syntax.identifier.class"] as? String,
           let color = parseXcodeColor(text) {
            theme.type = color
        }
        return theme
    }

    /// MiniXcode 自己的 JSON 导出（九个角色无损往返）。
    public static func exportJSONData(
        _ theme: MXEditorTheme
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(theme)
    }

    /// 按内容嗅探导入：{ 开头走 JSON，其余走 .xccolortheme plist。
    public static func importData(
        _ data: Data, fileName: String
    ) throws -> MXEditorTheme {
        let head = data.prefix(64)
        let isJSON = head.contains(UInt8(ascii: "{"))
            && !head.contains(UInt8(ascii: "<"))
        if isJSON {
            do {
                var theme = try JSONDecoder().decode(
                    MXEditorTheme.self, from: data
                )
                theme.id = UUID().uuidString
                theme.isBuiltIn = false
                if theme.name
                    .trimmingCharacters(in: .whitespaces).isEmpty {
                    theme.name = (fileName as NSString)
                        .deletingPathExtension
                }
                return theme
            } catch {
                throw MXEditorThemeError.invalidFile(
                    "JSON 主题解析失败（\(error.localizedDescription)）"
                )
            }
        }
        return try importXcodeThemeData(data, fileName: fileName)
    }
}

// MARK: - 主题存储

/// 主题库：内置预置 + 用户自定义，浅/深两槽选择，
/// 全部持久化到 Application Support 的 JSON，重启不丢。
/// 编辑器经 `resolvedTheme(isDark:)` 取当前外观该用的那套。
public final class MXEditorThemeStore: ObservableObject {
    public static let shared = MXEditorThemeStore()

    @Published public private(set) var customThemes: [MXEditorTheme] = []
    @Published public private(set) var lightThemeID: String =
        MXEditorTheme.defaultLight.id
    @Published public private(set) var darkThemeID: String =
        MXEditorTheme.defaultDark.id
    @Published public private(set) var lastPersistenceError: String?

    public let storageURL: URL

    private struct Persisted: Codable {
        var version: Int
        var customThemes: [MXEditorTheme]
        var lightThemeID: String
        var darkThemeID: String
    }

    public init(
        storageURL: URL = MXEditorThemeStore.defaultStorageURL(),
        loadImmediately: Bool = true
    ) {
        self.storageURL = storageURL
        if loadImmediately {
            load()
        }
    }

    public static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("editor-themes.json")
    }

    /// 全部主题：自定义在前（用户自己的排前面），内置保持预置顺序。
    public var allThemes: [MXEditorTheme] {
        customThemes + MXEditorTheme.builtIns
    }

    public func theme(id: String) -> MXEditorTheme? {
        allThemes.first { $0.id == id }
    }

    public func themes(isDark: Bool) -> [MXEditorTheme] {
        allThemes.filter { $0.isDark == isDark }
    }

    /// 当前外观实际生效的主题：槽位指向的主题不存在或明暗
    /// 对不上时退回同明暗默认主题，编辑器永远有色可用。
    public func resolvedTheme(isDark: Bool) -> MXEditorTheme {
        let id = isDark ? darkThemeID : lightThemeID
        if let theme = theme(id: id), theme.isDark == isDark {
            return theme
        }
        return MXEditorTheme.defaultTheme(isDark: isDark)
    }

    public func isSelected(_ theme: MXEditorTheme) -> Bool {
        theme.isDark
            ? darkThemeID == theme.id
            : lightThemeID == theme.id
    }

    /// 选中一个主题：按它的明暗落进对应槽位，另一槽不动。
    /// 主题不存在返回 false，不假装选中了。
    @discardableResult
    public func select(id: String) -> Bool {
        guard let theme = theme(id: id) else { return false }
        if theme.isDark {
            darkThemeID = theme.id
        } else {
            lightThemeID = theme.id
        }
        save()
        return true
    }

    /// 复制一份为自定义主题（内置改色的入口，也是自定义的克隆）。
    /// 名字重了自动加序号，不让用户卡在起名上。
    @discardableResult
    public func duplicate(
        id: String, name: String? = nil
    ) throws -> MXEditorTheme {
        guard let source = theme(id: id) else {
            throw MXEditorThemeError.notFound
        }
        var copy = source
        copy.id = UUID().uuidString
        copy.isBuiltIn = false
        copy.name = uniqueName(
            basedOn: name ?? "\(source.name) Copy"
        )
        customThemes.append(copy)
        save()
        return copy
    }

    /// 新建自定义主题（从同明暗默认配色起步，名字校验后入库）。
    @discardableResult
    public func create(
        name: String, isDark: Bool
    ) throws -> MXEditorTheme {
        let validName = try MXEditorThemeValidator.validateName(
            name, existing: allThemes
        )
        var theme = MXEditorTheme.defaultTheme(isDark: isDark)
        theme.id = UUID().uuidString
        theme.isBuiltIn = false
        theme.name = validName
        customThemes.append(theme)
        save()
        return theme
    }

    /// 保存对自定义主题的修改（改名/改色/翻明暗都走这里）。
    /// 内置主题返回 builtInReadOnly；明暗翻转后若正被选中，
    /// 旧槽位退回默认、新槽位选中它，所见即所得。
    @discardableResult
    public func update(_ edited: MXEditorTheme) throws -> MXEditorTheme {
        guard let index = customThemes.firstIndex(where: {
            $0.id == edited.id
        }) else {
            if MXEditorTheme.builtIn(id: edited.id) != nil {
                throw MXEditorThemeError.builtInReadOnly
            }
            throw MXEditorThemeError.notFound
        }
        var theme = edited
        theme.isBuiltIn = false
        theme.name = try MXEditorThemeValidator.validateName(
            edited.name, existing: allThemes, excludingID: edited.id
        )
        let wasLightSelected = lightThemeID == theme.id
        let wasDarkSelected = darkThemeID == theme.id
        customThemes[index] = theme
        if wasLightSelected && theme.isDark {
            lightThemeID = MXEditorTheme.defaultLight.id
            darkThemeID = theme.id
        } else if wasDarkSelected && !theme.isDark {
            darkThemeID = MXEditorTheme.defaultDark.id
            lightThemeID = theme.id
        }
        save()
        return theme
    }

    /// 删除自定义主题；正被选中的槽位退回同明暗默认主题。
    /// 内置主题删不掉（返回 false 并说明在调用方）。
    @discardableResult
    public func delete(id: String) -> Bool {
        guard let index = customThemes.firstIndex(where: {
            $0.id == id
        }) else { return false }
        customThemes.remove(at: index)
        if lightThemeID == id {
            lightThemeID = MXEditorTheme.defaultLight.id
        }
        if darkThemeID == id {
            darkThemeID = MXEditorTheme.defaultDark.id
        }
        save()
        return true
    }

    /// 导入主题文件（.xccolortheme / JSON）：解析、名字去重后入库，
    /// 并直接选中它（导入即用，不让用户再去列表里找）。
    @discardableResult
    public func importTheme(
        data: Data, fileName: String
    ) throws -> MXEditorTheme {
        var theme = try MXEditorThemeCodec.importData(
            data, fileName: fileName
        )
        theme.name = uniqueName(basedOn: theme.name)
        customThemes.append(theme)
        if theme.isDark {
            darkThemeID = theme.id
        } else {
            lightThemeID = theme.id
        }
        save()
        return theme
    }

    /// 两槽选择退回默认（自定义主题保留，恢复默认设置时调用）。
    public func resetSelection() {
        lightThemeID = MXEditorTheme.defaultLight.id
        darkThemeID = MXEditorTheme.defaultDark.id
        save()
    }

    /// 名字去重：重了加 " 2"、" 3"…；空名先给个兜底名。
    public func uniqueName(basedOn rawName: String) -> String {
        var base = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = "Imported Theme" }
        if base.count > MXEditorThemeValidator.maxNameLength {
            base = String(
                base.prefix(MXEditorThemeValidator.maxNameLength)
            )
        }
        let taken = Set(allThemes.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var suffix = 2
        while taken.contains("\(base) \(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(base) \(suffix)"
    }

    // MARK: 持久化

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let persisted = try? JSONDecoder().decode(
                  Persisted.self, from: data
              )
        else { return }
        // 落盘数据也过一遍：内置 id 冒充的自定义丢弃，
        // 选择指向不存在的主题时 resolvedTheme 会兜底。
        customThemes = persisted.customThemes.filter { !$0.isBuiltIn }
        lightThemeID = persisted.lightThemeID
        darkThemeID = persisted.darkThemeID
    }

    private func save() {
        let persisted = Persisted(
            version: 1,
            customThemes: customThemes,
            lightThemeID: lightThemeID,
            darkThemeID: darkThemeID
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(persisted)
            try FileManager.default.createDirectory(
                at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: storageURL, options: .atomic)
            lastPersistenceError = nil
        } catch {
            lastPersistenceError = error.localizedDescription
        }
    }
}
