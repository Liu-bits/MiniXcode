import Foundation

// MARK: - 资源目录（Assets.xcassets）
//
// 项目文件是文本，所以资源目录以真实的 Contents.json 文件存在于项目里：
//   Assets.xcassets/Contents.json
//   Assets.xcassets/AppIcon.appiconset/Contents.json
//   Assets.xcassets/AccentColor.colorset/Contents.json
//   Assets.xcassets/Logo.imageset/Contents.json
// 本文件负责解析/生成这些 JSON、增删改集合（set）。
//
// 诚实边界：
// - 图标/图片的二进制（PNG）暂不能存进项目（文件模型是文本），槽位与
//   filename 真管理，图片实体未接入前槽位显示「未设置图片」。
// - 颜色是纯数据，真可用：浅色/深色两套 RGBA 写回 Contents.json。
// - 构建时 actool 未接入，.xcassets 不会编译成 Assets.car（见
//   BuildCoordinator 的构建日志说明），不假装图标已进包。

public enum AssetSetKind: String, Codable, CaseIterable, Equatable, Sendable {
    case appIcon = "appiconset"
    case imageSet = "imageset"
    case colorSet = "colorset"

    public var folderExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .appIcon: return "App 图标"
        case .imageSet: return "图片"
        case .colorSet: return "颜色"
        }
    }

    public var symbolName: String {
        switch self {
        case .appIcon: return "app.fill"
        case .imageSet: return "photo"
        case .colorSet: return "paintpalette"
        }
    }

    public static func fromFolderName(_ name: String) -> AssetSetKind? {
        let ext = (name as NSString).pathExtension.lowercased()
        return AssetSetKind(rawValue: ext)
    }
}

/// RGBA 颜色分量，0...1。Contents.json 里以字符串形式存储。
public struct AssetColorComponents: Equatable, Sendable {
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

    static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    /// "#RRGGBB" 或 "#RRGGBBAA"；非法返回 nil。
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8,
              let value = UInt64(text, radix: 16) else { return nil }
        if text.count == 6 {
            self.init(
                red: Double((value >> 16) & 0xFF) / 255,
                green: Double((value >> 8) & 0xFF) / 255,
                blue: Double(value & 0xFF) / 255
            )
        } else {
            self.init(
                red: Double((value >> 24) & 0xFF) / 255,
                green: Double((value >> 16) & 0xFF) / 255,
                blue: Double((value >> 8) & 0xFF) / 255,
                alpha: Double(value & 0xFF) / 255
            )
        }
    }

    public var hexString: String {
        String(
            format: "#%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }

    /// Contents.json 的 components 字典（分量为字符串，与 Xcode 一致）。
    var jsonComponents: [String: String] {
        [
            "red": Self.format(red),
            "green": Self.format(green),
            "blue": Self.format(blue),
            "alpha": Self.format(alpha),
        ]
    }

    static func format(_ value: Double) -> String {
        String(format: "%.3f", clamp(value))
    }

    static func parse(_ components: [String: Any]) -> AssetColorComponents? {
        func value(_ key: String) -> Double? {
            if let text = components[key] as? String { return Double(text) }
            if let number = components[key] as? NSNumber { return number.doubleValue }
            return nil
        }
        guard let red = value("red"),
              let green = value("green"),
              let blue = value("blue") else { return nil }
        return AssetColorComponents(
            red: red, green: green, blue: blue, alpha: value("alpha") ?? 1
        )
    }
}

/// colorset 里的一条颜色：appearance 为 nil 表示通用（浅色），
/// "dark" 表示深色外观。
public struct AssetColorEntry: Equatable, Sendable {
    public var idiom: String
    public var appearance: String?
    public var color: AssetColorComponents

    public init(idiom: String = "universal", appearance: String? = nil,
                color: AssetColorComponents) {
        self.idiom = idiom
        self.appearance = appearance
        self.color = color
    }
}

/// appiconset / imageset 里的一个图片槽位。
public struct AssetImageSlot: Equatable, Sendable, Identifiable {
    public var idiom: String
    public var size: String?
    public var scale: String?
    public var filename: String?

    public init(idiom: String, size: String? = nil,
                scale: String? = nil, filename: String? = nil) {
        self.idiom = idiom
        self.size = size
        self.scale = scale
        self.filename = filename
    }

    public var id: String { "\(idiom)|\(size ?? "")|\(scale ?? "")" }

    /// 实际像素边长（pt × scale），size 形如 "60x60"。
    public var pixelSize: Int? {
        guard let size,
              let points = Double(size.split(separator: "x").first ?? ""),
              let scaleValue = Double((scale ?? "1x").dropLast()) else {
            return nil
        }
        return Int((points * scaleValue).rounded())
    }

    public var displayText: String {
        var parts = [idiom]
        if let size { parts.append("\(size)pt") }
        if let scale { parts.append("@\(scale)") }
        if let pixelSize { parts.append("(\(pixelSize)px)") }
        return parts.joined(separator: " ")
    }
}

/// 一个集合（AppIcon / 某张图片 / 某个颜色）。
public struct AssetSet: Identifiable, Equatable, Sendable {
    public var name: String
    public var kind: AssetSetKind
    /// 所属 .xcassets 相对路径，如 "Assets.xcassets"。
    public var catalogPath: String
    public var imageSlots: [AssetImageSlot]
    public var colorEntries: [AssetColorEntry]
    /// Contents.json 解析失败时的原因；nil 表示解析正常。
    public var parseError: String?

    public init(
        name: String,
        kind: AssetSetKind,
        catalogPath: String,
        imageSlots: [AssetImageSlot] = [],
        colorEntries: [AssetColorEntry] = [],
        parseError: String? = nil
    ) {
        self.name = name
        self.kind = kind
        self.catalogPath = catalogPath
        self.imageSlots = imageSlots
        self.colorEntries = colorEntries
        self.parseError = parseError
    }

    public var id: String { folderPath }
    public var folderPath: String {
        "\(catalogPath)/\(name).\(kind.folderExtension)"
    }
    public var contentsPath: String { "\(folderPath)/Contents.json" }

    public var lightColor: AssetColorComponents? {
        colorEntries.first { $0.appearance == nil }?.color
    }
    public var darkColor: AssetColorComponents? {
        colorEntries.first { $0.appearance == "dark" }?.color
    }
    public var filledSlotCount: Int {
        imageSlots.filter { !($0.filename ?? "").isEmpty }.count
    }
}

public enum AssetCatalogService {
    public static let defaultCatalogPath = "Assets.xcassets"

    // MARK: 发现与解析

    /// 项目里所有 .xcassets 目录（按路径排序）。
    public static func catalogPaths(in files: [ProjectFile]) -> [String] {
        var paths = Set<String>()
        for file in files {
            let components = file.relativePath.split(separator: "/").map(String.init)
            for (index, component) in components.enumerated()
            where component.lowercased().hasSuffix(".xcassets") {
                paths.insert(components[...index].joined(separator: "/"))
            }
        }
        return paths.sorted()
    }

    public static func hasCatalog(in files: [ProjectFile]) -> Bool {
        !catalogPaths(in: files).isEmpty
    }

    /// 某个资源目录下的全部集合，按 图标 → 图片 → 颜色、名称排序。
    /// 集合以 Contents.json 为准；没有 Contents.json 的空文件夹不算集合。
    public static func sets(
        in files: [ProjectFile],
        catalogPath: String = defaultCatalogPath
    ) -> [AssetSet] {
        let prefix = catalogPath + "/"
        var result: [AssetSet] = []
        for file in files where file.relativePath.hasPrefix(prefix) {
            let rest = String(file.relativePath.dropFirst(prefix.count))
            let components = rest.split(separator: "/").map(String.init)
            guard components.count == 2, components[1] == "Contents.json",
                  let kind = AssetSetKind.fromFolderName(components[0]) else {
                continue
            }
            let folderName = components[0]
            let name = String(folderName.dropLast(kind.folderExtension.count + 1))
            result.append(parseSet(
                name: name, kind: kind,
                catalogPath: catalogPath, contentsJSON: file.content
            ))
        }
        let order: [AssetSetKind: Int] = [.appIcon: 0, .imageSet: 1, .colorSet: 2]
        return result.sorted {
            if order[$0.kind] != order[$1.kind] {
                return (order[$0.kind] ?? 9) < (order[$1.kind] ?? 9)
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public static func parseSet(
        name: String,
        kind: AssetSetKind,
        catalogPath: String,
        contentsJSON: String
    ) -> AssetSet {
        guard let data = contentsJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else {
            return AssetSet(
                name: name, kind: kind, catalogPath: catalogPath,
                parseError: "Contents.json 不是合法 JSON"
            )
        }
        var slots: [AssetImageSlot] = []
        for entry in root["images"] as? [[String: Any]] ?? [] {
            slots.append(AssetImageSlot(
                idiom: entry["idiom"] as? String ?? "universal",
                size: entry["size"] as? String,
                scale: entry["scale"] as? String,
                filename: entry["filename"] as? String
            ))
        }
        var colors: [AssetColorEntry] = []
        for entry in root["colors"] as? [[String: Any]] ?? [] {
            let appearances = entry["appearances"] as? [[String: Any]] ?? []
            let appearance = appearances.first {
                ($0["appearance"] as? String) == "luminosity"
            }?["value"] as? String
            guard let colorDict = entry["color"] as? [String: Any],
                  let components = colorDict["components"] as? [String: Any],
                  let color = AssetColorComponents.parse(components) else {
                continue
            }
            colors.append(AssetColorEntry(
                idiom: entry["idiom"] as? String ?? "universal",
                appearance: appearance == "dark" ? "dark" : nil,
                color: color
            ))
        }
        return AssetSet(
            name: name, kind: kind, catalogPath: catalogPath,
            imageSlots: slots, colorEntries: colors
        )
    }

    // MARK: 生成 Contents.json

    static func jsonString(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys]
        ), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text + "\n"
    }

    static var infoObject: [String: Any] {
        ["author": "xcode", "version": 1]
    }

    public static func catalogRootContentsJSON() -> String {
        jsonString(["info": infoObject])
    }

    /// Xcode 新建工程的 AppIcon 槽位表（iPhone + iPad + 1024 商店图）。
    public static func appIconSlots() -> [AssetImageSlot] {
        let table: [(String, String, String)] = [
            ("iphone", "20x20", "2x"), ("iphone", "20x20", "3x"),
            ("iphone", "29x29", "2x"), ("iphone", "29x29", "3x"),
            ("iphone", "40x40", "2x"), ("iphone", "40x40", "3x"),
            ("iphone", "60x60", "2x"), ("iphone", "60x60", "3x"),
            ("ipad", "20x20", "1x"), ("ipad", "20x20", "2x"),
            ("ipad", "29x29", "1x"), ("ipad", "29x29", "2x"),
            ("ipad", "40x40", "1x"), ("ipad", "40x40", "2x"),
            ("ipad", "76x76", "1x"), ("ipad", "76x76", "2x"),
            ("ipad", "83.5x83.5", "2x"),
            ("ios-marketing", "1024x1024", "1x"),
        ]
        return table.map { AssetImageSlot(idiom: $0.0, size: $0.1, scale: $0.2) }
    }

    public static func contentsJSON(forImageSlots slots: [AssetImageSlot]) -> String {
        let images: [[String: Any]] = slots.map { slot in
            var entry: [String: Any] = ["idiom": slot.idiom]
            if let size = slot.size { entry["size"] = size }
            if let scale = slot.scale { entry["scale"] = scale }
            if let filename = slot.filename, !filename.isEmpty {
                entry["filename"] = filename
            }
            return entry
        }
        return jsonString(["images": images, "info": infoObject])
    }

    public static func appIconContentsJSON() -> String {
        contentsJSON(forImageSlots: appIconSlots())
    }

    /// 新建图片集：universal 1x/2x/3x 三个槽位（与 Xcode 一致）。
    public static func imageSetContentsJSON() -> String {
        contentsJSON(forImageSlots: ["1x", "2x", "3x"].map {
            AssetImageSlot(idiom: "universal", scale: $0)
        })
    }

    public static func contentsJSON(
        light: AssetColorComponents,
        dark: AssetColorComponents?
    ) -> String {
        var entries: [[String: Any]] = [[
            "color": [
                "color-space": "srgb",
                "components": light.jsonComponents,
            ],
            "idiom": "universal",
        ]]
        if let dark {
            entries.append([
                "appearances": [[
                    "appearance": "luminosity",
                    "value": "dark",
                ]],
                "color": [
                    "color-space": "srgb",
                    "components": dark.jsonComponents,
                ],
                "idiom": "universal",
            ])
        }
        return jsonString(["colors": entries, "info": infoObject])
    }

    /// 默认强调色（系统蓝），新建目录时 AccentColor 用它。
    public static let defaultAccentColor = AssetColorComponents(
        red: 0, green: 0.478, blue: 1
    )

    /// 新建资源目录的全部文件（根 + AppIcon + AccentColor，
    /// 与 Xcode 新建 SwiftUI 工程一致）。
    public static func defaultCatalogFiles(
        catalogPath: String = defaultCatalogPath
    ) -> [(path: String, content: String)] {
        [
            ("\(catalogPath)/Contents.json", catalogRootContentsJSON()),
            ("\(catalogPath)/AppIcon.appiconset/Contents.json",
             appIconContentsJSON()),
            ("\(catalogPath)/AccentColor.colorset/Contents.json",
             contentsJSON(light: defaultAccentColor, dark: nil)),
        ]
    }

    // MARK: 校验与命名

    /// 集合名校验：不能为空、不能含路径分隔符与首尾空格。
    public static func isValidSetName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed == name else { return false }
        return !name.contains("/") && !name.contains("\\")
            && !name.hasPrefix(".")
    }

    /// 在已有集合中生成不重名的默认名，如 "Color"、"Color 2"。
    public static func uniqueSetName(
        base: String,
        kind: AssetSetKind,
        existing: [AssetSet]
    ) -> String {
        let taken = Set(existing.filter { $0.kind == kind }.map { $0.name })
        if !taken.contains(base) { return base }
        var suffix = 2
        while taken.contains("\(base) \(suffix)") { suffix += 1 }
        return "\(base) \(suffix)"
    }
}
