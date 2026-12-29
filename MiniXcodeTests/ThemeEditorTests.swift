import UIKit
import XCTest
@testable import MiniXcode

/// Necessary functional tests: theme color parsing/contrast, presets,
/// store CRUD + light/dark slots + persistence, .xccolortheme / JSON
/// interop, and the editor highlighter actually applying the theme.
final class ThemeEditorTests: XCTestCase {

    private func temporaryStoreURL() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "MiniXcodeThemeTests-\(UUID().uuidString)",
                isDirectory: true
            )
            .appendingPathComponent("editor-themes.json")
        addTeardownBlock {
            try? FileManager.default.removeItem(
                at: url.deletingLastPathComponent()
            )
        }
        return url
    }

    private func components(
        _ color: UIColor
    ) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        _ = color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (red, green, blue, alpha)
    }

    // MARK: - 颜色解析与对比度

    func testHexParsingVariantsAndInvalid() throws {
        let full = try XCTUnwrap(MXThemeColor(hex: "#FD5C9E"))
        XCTAssertEqual(full.red, 253.0 / 255, accuracy: 0.001)
        XCTAssertEqual(full.green, 92.0 / 255, accuracy: 0.001)
        XCTAssertEqual(full.blue, 158.0 / 255, accuracy: 0.001)
        XCTAssertEqual(full.alpha, 1)
        XCTAssertEqual(full.hexString, "#FD5C9E")

        // # 可省、不分大小写、3 位缩写、8 位带透明度
        XCTAssertEqual(MXThemeColor(hex: "fd5c9e"), full)
        XCTAssertEqual(
            MXThemeColor(hex: "#F0A")?.hexString, "#FF00AA"
        )
        let translucent = try XCTUnwrap(MXThemeColor(hex: "#4D451F8C"))
        XCTAssertEqual(translucent.alpha, 140.0 / 255, accuracy: 0.001)
        XCTAssertEqual(translucent.hexString, "#4D451F8C")

        XCTAssertNil(MXThemeColor(hex: ""))
        XCTAssertNil(MXThemeColor(hex: "#12345"))
        XCTAssertNil(MXThemeColor(hex: "#GGGGGG"))
        XCTAssertNil(MXThemeColor(hex: "red"))
    }

    func testColorClampingAndMixing() {
        let clamped = MXThemeColor(red: 2, green: -1, blue: 0.5, alpha: 9)
        XCTAssertEqual(clamped.red, 1)
        XCTAssertEqual(clamped.green, 0)
        XCTAssertEqual(clamped.alpha, 1)

        let black = MXThemeColor(hex: "#000000")!
        let white = MXThemeColor(hex: "#FFFFFF")!
        XCTAssertEqual(
            black.mixed(with: white, fraction: 0.5).hexString,
            "#808080"
        )
        XCTAssertEqual(black.mixed(with: white, fraction: 0), black)
        XCTAssertEqual(black.mixed(with: white, fraction: 1), white)
    }

    func testContrastRatio() {
        let black = MXThemeColor(hex: "#000000")!
        let white = MXThemeColor(hex: "#FFFFFF")!
        XCTAssertEqual(black.contrastRatio(with: white), 21, accuracy: 0.1)
        XCTAssertEqual(white.contrastRatio(with: white), 1, accuracy: 0.001)
        XCTAssertGreaterThan(
            white.relativeLuminance, black.relativeLuminance
        )
    }

    // MARK: - 预置

    func testBuiltInPresets() {
        let builtIns = MXEditorTheme.builtIns
        XCTAssertEqual(builtIns.count, 6)
        XCTAssertEqual(
            Set(builtIns.map(\.id)).count, builtIns.count, "预置 id 重复"
        )
        XCTAssertEqual(
            Set(builtIns.map { $0.name.lowercased() }).count,
            builtIns.count, "预置名重复"
        )
        XCTAssertEqual(builtIns.filter { !$0.isDark }.count, 3)
        XCTAssertEqual(builtIns.filter(\.isDark).count, 3)
        XCTAssertTrue(builtIns.allSatisfy(\.isBuiltIn))
        // 每套预置都过对比度线，不给用户带警告的默认选项
        for theme in builtIns {
            XCTAssertTrue(
                theme.contrastWarnings.isEmpty,
                "\(theme.name) 有对比度警告：\(theme.contrastWarnings)"
            )
        }
    }

    func testDefaultPresetsMatchLegacyHardCodedColors() {
        // 升级前写死的 Xcode Default 色，逐色钉住防回归
        let light = MXEditorTheme.defaultLight
        XCTAssertEqual(light.keyword.hexString, "#9E0073")
        XCTAssertEqual(light.string.hexString, "#C41A17")
        XCTAssertEqual(light.comment.hexString, "#5C805C")
        XCTAssertEqual(light.number.hexString, "#1C21D9")
        XCTAssertEqual(light.type.hexString, "#26738C")
        XCTAssertEqual(light.attribute.hexString, "#7340B3")
        XCTAssertEqual(light.currentLine.hexString, "#FFF5CC")

        let dark = MXEditorTheme.defaultDark
        XCTAssertEqual(dark.keyword.hexString, "#FD5C9E")
        XCTAssertEqual(dark.string.hexString, "#FD7370")
        XCTAssertEqual(dark.comment.hexString, "#738C78")
        XCTAssertEqual(dark.number.hexString, "#D9BF6B")
        XCTAssertEqual(dark.type.hexString, "#5CD9C7")
        XCTAssertEqual(dark.attribute.hexString, "#B38CF2")
    }

    func testRoleAccessorsAndDerivedGutter() {
        var theme = MXEditorTheme.defaultDark
        for role in MXSyntaxRole.allCases {
            let color = MXThemeColor(hex: "#123456")!
            theme = theme.setting(color, for: role)
            XCTAssertEqual(theme.color(for: role), color)
        }
        // 行号槽底色介于背景与正文之间
        let base = MXEditorTheme.defaultDark
        XCTAssertGreaterThan(
            base.gutterColor.relativeLuminance,
            base.background.relativeLuminance
        )
        XCTAssertLessThan(
            base.gutterColor.relativeLuminance,
            base.plain.relativeLuminance
        )
    }

    func testContrastWarningsFlagUnreadableTheme() {
        var theme = MXEditorTheme.defaultLight
        theme.plain = MXThemeColor(hex: "#EEEEEE")!
        theme.keyword = MXThemeColor(hex: "#DDDDDD")!
        let warnings = theme.contrastWarnings
        XCTAssertTrue(warnings.contains { $0.role == .plain })
        XCTAssertTrue(warnings.contains { $0.role == .keyword })
        // 背景与当前行是底色，不参与检查
        XCTAssertFalse(warnings.contains { $0.role == .background })
        XCTAssertFalse(warnings.contains { $0.role == .currentLine })
    }

    // MARK: - 名字校验

    func testNameValidation() throws {
        let existing = MXEditorTheme.builtIns
        XCTAssertThrowsError(
            try MXEditorThemeValidator.validateName(
                "  ", existing: existing
            )
        ) { XCTAssertEqual($0 as? MXEditorThemeError, .emptyName) }
        XCTAssertThrowsError(
            try MXEditorThemeValidator.validateName(
                String(repeating: "a", count: 41), existing: existing
            )
        )
        // 与预置重名（不分大小写）拒绝
        XCTAssertThrowsError(
            try MXEditorThemeValidator.validateName(
                "midnight", existing: existing
            )
        )
        // 编辑自身时排除自己
        let own = try MXEditorThemeValidator.validateName(
            "Midnight", existing: existing,
            excludingID: "builtin.midnight"
        )
        XCTAssertEqual(own, "Midnight")
        // 去空白
        XCTAssertEqual(
            try MXEditorThemeValidator.validateName(
                "  我的主题 ", existing: existing
            ),
            "我的主题"
        )
    }

    // MARK: - 存储：选择槽位

    func testSelectionSlotsAreIndependent() {
        let store = MXEditorThemeStore(storageURL: temporaryStoreURL())
        XCTAssertEqual(
            store.resolvedTheme(isDark: false).id,
            MXEditorTheme.defaultLight.id
        )
        XCTAssertEqual(
            store.resolvedTheme(isDark: true).id,
            MXEditorTheme.defaultDark.id
        )

        XCTAssertTrue(store.select(id: "builtin.paper"))
        XCTAssertEqual(store.resolvedTheme(isDark: false).name, "Paper")
        // 深色槽不受影响
        XCTAssertEqual(
            store.resolvedTheme(isDark: true).id,
            MXEditorTheme.defaultDark.id
        )
        XCTAssertTrue(store.select(id: "builtin.midnight"))
        XCTAssertEqual(store.resolvedTheme(isDark: true).name, "Midnight")
        XCTAssertEqual(store.resolvedTheme(isDark: false).name, "Paper")

        XCTAssertFalse(store.select(id: "no-such-theme"))
        XCTAssertTrue(
            store.isSelected(
                MXEditorTheme.builtIn(id: "builtin.paper")!
            )
        )
    }

    func testDuplicateEditDeleteCustomTheme() throws {
        let store = MXEditorThemeStore(storageURL: temporaryStoreURL())
        let copy = try store.duplicate(
            id: "builtin.midnight", name: "我的午夜"
        )
        XCTAssertFalse(copy.isBuiltIn)
        XCTAssertEqual(copy.name, "我的午夜")
        XCTAssertEqual(copy.keyword, MXEditorTheme.builtIn(
            id: "builtin.midnight")!.keyword)

        // 再复制同名自动加序号
        let again = try store.duplicate(
            id: "builtin.midnight", name: "我的午夜"
        )
        XCTAssertEqual(again.name, "我的午夜 2")

        // 改色 + 改名保存
        var edited = copy
        edited.name = "深海"
        edited.keyword = MXThemeColor(hex: "#00FF00")!
        let saved = try store.update(edited)
        XCTAssertEqual(saved.name, "深海")
        XCTAssertEqual(
            store.theme(id: copy.id)?.keyword.hexString, "#00FF00"
        )

        // 改名撞预置名拒绝
        var clash = saved
        clash.name = "Paper"
        XCTAssertThrowsError(try store.update(clash))

        // 内置不可改、不可删
        XCTAssertThrowsError(
            try store.update(MXEditorTheme.defaultDark)
        ) {
            XCTAssertEqual(
                $0 as? MXEditorThemeError, .builtInReadOnly
            )
        }
        XCTAssertFalse(store.delete(id: "builtin.midnight"))

        // 选中后删除：深色槽退回默认
        XCTAssertTrue(store.select(id: copy.id))
        XCTAssertEqual(store.resolvedTheme(isDark: true).name, "深海")
        XCTAssertTrue(store.delete(id: copy.id))
        XCTAssertEqual(
            store.resolvedTheme(isDark: true).id,
            MXEditorTheme.defaultDark.id
        )
        XCTAssertNil(store.theme(id: copy.id))
    }

    func testFlippingAppearanceMovesSelection() throws {
        let store = MXEditorThemeStore(storageURL: temporaryStoreURL())
        let theme = try store.create(name: "翻转测试", isDark: false)
        XCTAssertTrue(store.select(id: theme.id))
        var flipped = theme
        flipped.isDark = true
        _ = try store.update(flipped)
        // 浅色槽退回默认，深色槽选中它
        XCTAssertEqual(
            store.resolvedTheme(isDark: false).id,
            MXEditorTheme.defaultLight.id
        )
        XCTAssertEqual(store.resolvedTheme(isDark: true).id, theme.id)
    }

    func testPersistenceAcrossInstances() throws {
        let url = temporaryStoreURL()
        let store = MXEditorThemeStore(storageURL: url)
        let theme = try store.create(name: "持久化主题", isDark: true)
        var edited = theme
        edited.string = MXThemeColor(hex: "#ABCDEF")!
        _ = try store.update(edited)
        XCTAssertTrue(store.select(id: theme.id))
        XCTAssertTrue(store.select(id: "builtin.ocean-light"))
        XCTAssertNil(store.lastPersistenceError)

        let restored = MXEditorThemeStore(storageURL: url)
        XCTAssertEqual(restored.customThemes.count, 1)
        XCTAssertEqual(
            restored.resolvedTheme(isDark: true).string.hexString,
            "#ABCDEF"
        )
        XCTAssertEqual(
            restored.resolvedTheme(isDark: false).name, "Ocean Light"
        )

        // 恢复默认只取消选中，自定义主题保留
        restored.resetSelection()
        XCTAssertEqual(
            restored.resolvedTheme(isDark: true).id,
            MXEditorTheme.defaultDark.id
        )
        XCTAssertEqual(restored.customThemes.count, 1)
    }

    func testResolvedThemeFallsBackOnCorruptSelection() throws {
        // 落盘选择指向不存在的主题（手动写坏文件模拟）
        let url = temporaryStoreURL()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let corrupt = """
            {"version":1,"customThemes":[],\
            "lightThemeID":"ghost","darkThemeID":"builtin.paper"}
            """
        try Data(corrupt.utf8).write(to: url)
        let store = MXEditorThemeStore(storageURL: url)
        // 不存在的 id 退回默认；深色槽里塞了浅色主题也退回默认
        XCTAssertEqual(
            store.resolvedTheme(isDark: false).id,
            MXEditorTheme.defaultLight.id
        )
        XCTAssertEqual(
            store.resolvedTheme(isDark: true).id,
            MXEditorTheme.defaultDark.id
        )
    }

    // MARK: - Xcode 互通

    func testXcodeThemeExportImportRoundTrip() throws {
        let source = MXEditorTheme.builtIn(id: "builtin.midnight")!
        let data = try MXEditorThemeCodec.exportXcodeThemeData(source)

        // 导出的确实是 plist 且带 Xcode 的键
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
            ) as? [String: Any]
        )
        XCTAssertNotNil(plist["DVTSourceTextBackground"])
        let syntax = try XCTUnwrap(
            plist["DVTSourceTextSyntaxColors"] as? [String: String]
        )
        XCTAssertNotNil(syntax["xcode.syntax.keyword"])
        XCTAssertNotNil(syntax["xcode.syntax.identifier.type"])

        let imported = try MXEditorThemeCodec.importXcodeThemeData(
            data, fileName: "Midnight.xccolortheme"
        )
        XCTAssertEqual(imported.name, "Midnight")
        XCTAssertTrue(imported.isDark)
        XCTAssertFalse(imported.isBuiltIn)
        for role in MXSyntaxRole.allCases {
            let expected = source.color(for: role)
            let actual = imported.color(for: role)
            XCTAssertEqual(actual.red, expected.red, accuracy: 0.001,
                           "\(role) red")
            XCTAssertEqual(actual.green, expected.green, accuracy: 0.001,
                           "\(role) green")
            XCTAssertEqual(actual.blue, expected.blue, accuracy: 0.001,
                           "\(role) blue")
            XCTAssertEqual(actual.alpha, expected.alpha, accuracy: 0.001,
                           "\(role) alpha")
        }
    }

    func testXcodeThemeImportFillsMissingColors() throws {
        // 只有背景与关键字、类型色只写了 class 键的残缺 Xcode 主题
        let plist: [String: Any] = [
            "DVTSourceTextBackground": "1 1 1 1",
            "DVTSourceTextSyntaxColors": [
                "xcode.syntax.keyword": "1 0 0 1",
                "xcode.syntax.identifier.class": "0 0.5 0 1",
            ],
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0
        )
        let imported = try MXEditorThemeCodec.importXcodeThemeData(
            data, fileName: "残缺.xccolortheme"
        )
        XCTAssertFalse(imported.isDark)
        XCTAssertEqual(imported.keyword.hexString, "#FF0000")
        XCTAssertEqual(imported.type.hexString, "#008000")
        // 缺失角色用同明暗默认补齐
        XCTAssertEqual(
            imported.string, MXEditorTheme.defaultLight.string
        )
        XCTAssertEqual(
            imported.currentLine, MXEditorTheme.defaultLight.currentLine
        )
    }

    func testImportRejectsNonThemeFiles() {
        XCTAssertThrowsError(
            try MXEditorThemeCodec.importData(
                Data("hello".utf8), fileName: "x.txt"
            )
        )
        XCTAssertThrowsError(
            try MXEditorThemeCodec.importData(
                Data("{\"not\":\"a theme\"}".utf8), fileName: "x.json"
            )
        )
        // 是 plist 但不是主题
        let plist = try! PropertyListSerialization.data(
            fromPropertyList: ["foo": "bar"], format: .xml, options: 0
        )
        XCTAssertThrowsError(
            try MXEditorThemeCodec.importXcodeThemeData(
                plist, fileName: "foo.xccolortheme"
            )
        )
    }

    func testJSONRoundTripAndStoreImportSelects() throws {
        let store = MXEditorThemeStore(storageURL: temporaryStoreURL())
        let source = MXEditorTheme.builtIn(id: "builtin.paper")!
        let data = try MXEditorThemeCodec.exportJSONData(source)

        let imported = try store.importTheme(
            data: data, fileName: "Paper.json"
        )
        // 名字与预置重了自动加序号，且导入即选中到浅色槽
        XCTAssertEqual(imported.name, "Paper 2")
        XCTAssertFalse(imported.isBuiltIn)
        XCTAssertEqual(store.resolvedTheme(isDark: false).id, imported.id)
        for role in MXSyntaxRole.allCases {
            XCTAssertEqual(
                imported.color(for: role), source.color(for: role),
                "\(role) 应无损往返"
            )
        }
    }

    // MARK: - 编辑器真生效

    func testHighlighterAppliesThemeColors() throws {
        let source = "let name = \"Mini\" // 注释\nlet count = 42"
        var theme = MXEditorTheme.defaultDark
        theme.keyword = MXThemeColor(hex: "#00FF00")!
        theme.string = MXThemeColor(hex: "#0000FF")!
        theme.currentLine = MXThemeColor(hex: "#FF0000")!

        let highlighted = SwiftHighlighter.highlight(
            source, currentLine: 1, theme: theme
        )
        // "let" 是关键字色
        let keywordColor = try XCTUnwrap(
            highlighted.attribute(
                .foregroundColor, at: 0, effectiveRange: nil
            ) as? UIColor
        )
        XCTAssertEqual(components(keywordColor).green, 1, accuracy: 0.01)
        XCTAssertEqual(components(keywordColor).red, 0, accuracy: 0.01)

        // 字符串色
        let stringRange = (source as NSString).range(of: "\"Mini\"")
        let stringColor = try XCTUnwrap(
            highlighted.attribute(
                .foregroundColor, at: stringRange.location,
                effectiveRange: nil
            ) as? UIColor
        )
        XCTAssertEqual(components(stringColor).blue, 1, accuracy: 0.01)

        // 当前行底色
        let lineBackground = try XCTUnwrap(
            highlighted.attribute(
                .backgroundColor, at: 0, effectiveRange: nil
            ) as? UIColor
        )
        XCTAssertEqual(components(lineBackground).red, 1, accuracy: 0.01)

        // 换主题颜色真的变（不是写死）
        let other = SwiftHighlighter.highlight(
            source, currentLine: 1, theme: .defaultLight
        )
        let otherKeyword = try XCTUnwrap(
            other.attribute(
                .foregroundColor, at: 0, effectiveRange: nil
            ) as? UIColor
        )
        XCTAssertNotEqual(
            components(otherKeyword).green,
            components(keywordColor).green
        )
    }

    // MARK: - 入口登记

    func testCommandAndHelpRegistered() {
        XCTAssertNotNil(
            MXCommandRegistry.command(for: .openThemeEditor)
        )
        XCTAssertFalse(
            MXCommandID.openThemeEditor.isEditorCommand,
            "主题编辑器由宿主窗口打开，不是编辑器命令"
        )
        XCTAssertNotNil(MXHelpGuide.topic(id: "editor-themes"))
    }
}
