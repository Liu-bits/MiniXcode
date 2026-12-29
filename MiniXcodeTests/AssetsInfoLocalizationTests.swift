import XCTest
@testable import MiniXcode

/// Necessary functional tests: asset catalog (Contents.json parse/generate,
/// colors, icon slots), Info.plist form model (round-trip, unknown keys
/// kept, validation), localization catalog (xcstrings round-trip, editing,
/// .strings compilation, source scan), template contents, and build
/// integration (Info.plist overrides + xcstrings compiled to .lproj,
/// xcassets honestly skipped, assembler merge + nested resources).
final class AssetsInfoLocalizationTests: XCTestCase {

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiniXcodeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: - 资源目录

    func testDefaultCatalogFilesParseBack() {
        let files = AssetCatalogService.defaultCatalogFiles().map {
            ProjectFile(relativePath: $0.path, content: $0.content)
        }
        XCTAssertEqual(
            AssetCatalogService.catalogPaths(in: files), ["Assets.xcassets"]
        )
        let sets = AssetCatalogService.sets(in: files)
        XCTAssertEqual(sets.map { $0.name }, ["AppIcon", "AccentColor"])
        XCTAssertEqual(sets.map { $0.kind }, [.appIcon, .colorSet])
        XCTAssertTrue(sets.allSatisfy { $0.parseError == nil })

        let appIcon = sets[0]
        XCTAssertEqual(appIcon.imageSlots.count, 18)
        XCTAssertEqual(appIcon.filledSlotCount, 0)
        let marketing = appIcon.imageSlots.first { $0.idiom == "ios-marketing" }
        XCTAssertEqual(marketing?.pixelSize, 1024)
        let iphone60 = appIcon.imageSlots.first {
            $0.idiom == "iphone" && $0.size == "60x60" && $0.scale == "3x"
        }
        XCTAssertEqual(iphone60?.pixelSize, 180)

        let accent = sets[1]
        XCTAssertEqual(accent.lightColor?.hexString, "#007AFF")
        XCTAssertNil(accent.darkColor)
    }

    func testColorSetRoundTripWithDarkAppearance() {
        let light = AssetColorComponents(hex: "#FF3B30")!
        let dark = AssetColorComponents(hex: "#FF453A")!
        let json = AssetCatalogService.contentsJSON(light: light, dark: dark)
        let set = AssetCatalogService.parseSet(
            name: "Danger", kind: .colorSet,
            catalogPath: "Assets.xcassets", contentsJSON: json
        )
        XCTAssertNil(set.parseError)
        XCTAssertEqual(set.lightColor?.hexString, "#FF3B30")
        XCTAssertEqual(set.darkColor?.hexString, "#FF453A")
    }

    func testHexParsingAndValidation() {
        XCTAssertEqual(
            AssetColorComponents(hex: "007aff")?.hexString, "#007AFF"
        )
        XCTAssertEqual(
            AssetColorComponents(hex: "#FF000080")?.alpha ?? 0,
            128.0 / 255.0, accuracy: 0.001
        )
        XCTAssertNil(AssetColorComponents(hex: "#12345"))
        XCTAssertNil(AssetColorComponents(hex: "not-a-color"))

        XCTAssertTrue(AssetCatalogService.isValidSetName("AccentColor"))
        XCTAssertTrue(AssetCatalogService.isValidSetName("My Color"))
        XCTAssertFalse(AssetCatalogService.isValidSetName(""))
        XCTAssertFalse(AssetCatalogService.isValidSetName("a/b"))
        XCTAssertFalse(AssetCatalogService.isValidSetName(" padded "))

        let existing = [
            AssetSet(name: "Color", kind: .colorSet, catalogPath: "Assets.xcassets"),
            AssetSet(name: "Color 2", kind: .colorSet, catalogPath: "Assets.xcassets"),
        ]
        XCTAssertEqual(
            AssetCatalogService.uniqueSetName(
                base: "Color", kind: .colorSet, existing: existing
            ),
            "Color 3"
        )
    }

    func testBrokenContentsJSONReportsParseError() {
        let set = AssetCatalogService.parseSet(
            name: "Broken", kind: .imageSet,
            catalogPath: "Assets.xcassets", contentsJSON: "{not json"
        )
        XCTAssertNotNil(set.parseError)
    }

    // MARK: - Info.plist

    func testInfoPlistTemplateRoundTrip() throws {
        let document = InfoPlistDocument.template(
            projectName: "Demo", bundleIdentifier: "com.example.demo"
        )
        let reparsed = try InfoPlistDocument.parse(document.serialized())
        XCTAssertEqual(reparsed, document)
        XCTAssertEqual(reparsed.displayName, "Demo")
        XCTAssertEqual(reparsed.bundleIdentifier, "com.example.demo")
        XCTAssertEqual(reparsed.shortVersion, "1.0")
        XCTAssertEqual(reparsed.deviceFamilies, [1, 2])
        XCTAssertEqual(reparsed.orientations.count, 4)
        XCTAssertTrue(reparsed.validationIssues().isEmpty)
        // 序列化确定性：同一文档两次输出一致。
        XCTAssertEqual(document.serialized(), reparsed.serialized())
    }

    func testInfoPlistFormEditsKeepUnknownKeys() throws {
        var document = try InfoPlistDocument.parse("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0">
        <dict>
            <key>CFBundleDisplayName</key>
            <string>Old &amp; Name</string>
            <key>CFBundleIdentifier</key>
            <string>com.example.old</string>
            <key>MyCustomKey</key>
            <dict>
                <key>nested</key>
                <true/>
            </dict>
            <key>NSCameraUsageDescription</key>
            <string>Scan codes</string>
        </dict>
        </plist>
        """)
        XCTAssertEqual(document.displayName, "Old & Name")
        XCTAssertEqual(document.otherKeys, ["MyCustomKey"])

        document.displayName = "New <Name>"
        document.setUsageDescription("", forKey: "NSCameraUsageDescription")
        let reparsed = try InfoPlistDocument.parse(document.serialized())
        XCTAssertEqual(reparsed.displayName, "New <Name>")
        XCTAssertEqual(
            reparsed.values["MyCustomKey"],
            .dictionary(["nested": .bool(true)])
        )
        XCTAssertNil(reparsed.values["NSCameraUsageDescription"])
    }

    func testInfoPlistValidation() {
        var document = InfoPlistDocument.template(
            projectName: "Demo", bundleIdentifier: "not a bundle id"
        )
        XCTAssertFalse(document.validationIssues().isEmpty)

        document.bundleIdentifier = "com.example.demo"
        document.shortVersion = "1.x"
        XCTAssertTrue(
            document.validationIssues().contains { $0.contains("版本号") }
        )

        document.shortVersion = "1.2.3"
        document.orientations = []
        XCTAssertTrue(
            document.validationIssues().contains { $0.contains("方向") }
        )

        XCTAssertTrue(InfoPlistDocument.isValidBundleIdentifier("com.example.my-app"))
        XCTAssertFalse(InfoPlistDocument.isValidBundleIdentifier("single"))
        XCTAssertFalse(InfoPlistDocument.isValidBundleIdentifier("com..demo"))
        XCTAssertTrue(InfoPlistDocument.isValidVersion("16.0"))
        XCTAssertFalse(InfoPlistDocument.isValidVersion("16."))
    }

    func testInfoPlistParseFailureThrows() {
        XCTAssertThrowsError(try InfoPlistDocument.parse("not a plist"))
        XCTAssertThrowsError(try InfoPlistDocument.parse(""))
    }

    // MARK: - 本地化文案表

    func testLocalizationTemplateRoundTrip() throws {
        let catalog = LocalizationCatalog.template()
        let reparsed = try LocalizationCatalog.parse(catalog.serialized())
        XCTAssertEqual(reparsed, catalog)
        XCTAssertEqual(reparsed.languages, ["en", "zh-Hans"])
        XCTAssertEqual(reparsed.translatedCount(in: "zh-Hans"), 1)
        XCTAssertEqual(
            reparsed.entry(forKey: "hello_world")?.values["zh-Hans"],
            "你好，世界！"
        )
    }

    func testLocalizationEditing() throws {
        var catalog = LocalizationCatalog.template()
        try catalog.addKey("home_title")
        XCTAssertEqual(
            catalog.entry(forKey: "home_title")?.values["en"], "home_title"
        )
        XCTAssertEqual(catalog.translatedCount(in: "zh-Hans"), 1)
        XCTAssertThrowsError(try catalog.addKey("home_title"))
        XCTAssertThrowsError(try catalog.addKey("  "))

        try catalog.setValue("首页", forKey: "home_title", language: "zh-Hans")
        XCTAssertEqual(catalog.translatedCount(in: "zh-Hans"), 2)

        try catalog.renameKey("home_title", to: "home_heading")
        XCTAssertNotNil(catalog.entry(forKey: "home_heading"))
        XCTAssertThrowsError(try catalog.renameKey("home_heading", to: "hello_world"))

        catalog.addLanguage("ja")
        XCTAssertEqual(catalog.languages, ["en", "ja", "zh-Hans"])
        XCTAssertEqual(catalog.translatedCount(in: "ja"), 0)
        catalog.removeLanguage("en")  // 源语言不能删
        XCTAssertTrue(catalog.languages.contains("en"))
        catalog.removeLanguage("ja")
        XCTAssertEqual(catalog.languages, ["en", "zh-Hans"])

        try catalog.removeKey("home_heading")
        XCTAssertNil(catalog.entry(forKey: "home_heading"))
        XCTAssertThrowsError(try catalog.removeKey("home_heading"))
    }

    func testCompiledStringsFallbackAndEscaping() throws {
        var catalog = LocalizationCatalog.template()
        try catalog.addKey("quote_key")
        try catalog.setValue(
            "Say \"hi\"\nnow", forKey: "quote_key", language: "en"
        )
        // zh-Hans 未译 → 回退源语言；引号/换行正确转义。
        let zh = catalog.compiledStrings(language: "zh-Hans")
        XCTAssertTrue(zh.contains("\"hello_world\" = \"你好，世界！\";"))
        XCTAssertTrue(zh.contains("\"quote_key\" = \"Say \\\"hi\\\"\\nnow\";"))
        XCTAssertTrue(zh.contains("/* 首页问候语 */"))
    }

    func testSourceScanExtractsKeys() {
        let source = """
        import SwiftUI
        struct ContentView: View {
            var body: some View {
                VStack {
                    Text("home_title")
                    Text("Count: \\(count)")
                    Text(verbatim: "not_a_key")
                }
            }
        }
        let a = NSLocalizedString("settings_title", comment: "")
        let b = String(localized: "welcome_message")
        let c = LocalizedStringKey("profile_tab")
        """
        let keys = LocalizationCatalog.extractKeys(fromSwiftSources: [source])
        XCTAssertEqual(
            keys,
            ["home_title", "profile_tab", "settings_title", "welcome_message"]
        )

        var catalog = LocalizationCatalog.template()
        XCTAssertEqual(
            catalog.missingKeys(inSwiftSources: [source]), keys
        )
        try? catalog.addKey("home_title")
        XCTAssertEqual(
            catalog.missingKeys(inSwiftSources: [source]),
            ["profile_tab", "settings_title", "welcome_message"]
        )
    }

    // MARK: - 模板与存储

    func testSwiftUITemplateIncludesAssetsInfoAndLocalization() throws {
        let project = ProjectTemplateFactory.makeProject(name: "Demo")
        let paths = Set(project.files.map { $0.relativePath })
        XCTAssertTrue(paths.contains("Info.plist"))
        XCTAssertTrue(paths.contains("Localizable.xcstrings"))
        XCTAssertTrue(paths.contains("Assets.xcassets/Contents.json"))
        XCTAssertTrue(paths.contains("Assets.xcassets/AppIcon.appiconset/Contents.json"))
        XCTAssertTrue(paths.contains("Assets.xcassets/AccentColor.colorset/Contents.json"))

        let info = try InfoPlistDocument.parse(
            try XCTUnwrap(project.file(atPath: "Info.plist")).content
        )
        XCTAssertEqual(info.bundleIdentifier, project.bundleIdentifier)
        XCTAssertTrue(info.validationIssues().isEmpty)

        let blank = ProjectTemplateFactory.makeProject(
            name: "Demo", template: .blank
        )
        XCTAssertNil(blank.file(atPath: "Info.plist"))
    }

    func testStoreUpsertRenameAndMetadata() throws {
        let root = try temporaryDirectory()
        let store = ProjectStore(
            storageURL: root.appendingPathComponent("projects.json")
        )
        let project = try store.createProject(name: "Demo", template: .blank)

        let created = try store.upsertFile(
            projectID: project.id,
            relativePath: "Assets.xcassets/AccentColor.colorset/Contents.json",
            content: "{}"
        )
        let updated = try store.upsertFile(
            projectID: project.id,
            relativePath: "Assets.xcassets/AccentColor.colorset/Contents.json",
            content: "{\"v\":2}"
        )
        XCTAssertEqual(created.id, updated.id, "upsert 更新保留文件 id")
        XCTAssertEqual(
            store.project(id: project.id)?.files.count,
            project.files.count + 1
        )

        try store.renameFile(
            projectID: project.id,
            fileID: created.id,
            toRelativePath: "Assets.xcassets/Brand.colorset/Contents.json"
        )
        XCTAssertNotNil(store.project(id: project.id)?.file(
            atPath: "Assets.xcassets/Brand.colorset/Contents.json"
        ))

        try store.updateProjectMetadata(
            projectID: project.id,
            bundleIdentifier: "com.example.renamed",
            minimumOSVersion: "17.0"
        )
        XCTAssertEqual(
            store.project(id: project.id)?.bundleIdentifier,
            "com.example.renamed"
        )
        XCTAssertEqual(store.project(id: project.id)?.minimumOSVersion, "17.0")

        try store.removeFiles(
            projectID: project.id,
            relativePaths: ["Assets.xcassets/Brand.colorset/Contents.json"]
        )
        XCTAssertNil(store.project(id: project.id)?.file(
            atPath: "Assets.xcassets/Brand.colorset/Contents.json"
        ))
    }

    // MARK: - 构建接入

    func testMaterializeHandlesInfoLocalizationAndAssets() throws {
        var document = InfoPlistDocument.template(
            projectName: "Demo", bundleIdentifier: "com.example.demo"
        )
        document.displayName = "演示"
        document.setUsageDescription(
            "扫码用", forKey: "NSCameraUsageDescription"
        )
        let project = MiniXcodeProject(
            name: "Demo",
            bundleIdentifier: "com.example.demo",
            template: .swiftUIApp,
            files: [
                ProjectFile(relativePath: "DemoApp.swift", content: "import SwiftUI\n"),
                ProjectFile(relativePath: "Info.plist", content: document.serialized()),
                ProjectFile(
                    relativePath: "Localizable.xcstrings",
                    content: LocalizationCatalog.template().serialized()
                ),
                ProjectFile(
                    relativePath: "Assets.xcassets/AppIcon.appiconset/Contents.json",
                    content: AssetCatalogService.appIconContentsJSON()
                ),
                ProjectFile(
                    relativePath: "zh-Hans.lproj/InfoPlist.strings",
                    content: "\"CFBundleDisplayName\" = \"演示\";\n"
                ),
                ProjectFile(relativePath: "README.md", content: "# Demo\n"),
            ]
        )
        let directory = try temporaryDirectory()
            .appendingPathComponent("Sources", isDirectory: true)
        let result = try BuildCoordinator.materialize(
            project: project, into: directory
        )

        XCTAssertEqual(result.sources.count, 1)
        XCTAssertEqual(result.ignoredCount, 1, "只有 README 被忽略")
        // Info.plist 进覆盖键值，不当资源平铺。
        XCTAssertEqual(
            result.infoPlistOverrides["CFBundleDisplayName"],
            .string("演示")
        )
        XCTAssertEqual(
            result.infoPlistOverrides["NSCameraUsageDescription"],
            .string("扫码用")
        )
        XCTAssertFalse(result.resources.contains {
            $0.lastPathComponent == "Info.plist"
        })
        // xcstrings 编译成两种语言的 .strings，带 lproj 相对路径。
        let relativePaths = Set(result.resourceRelativePaths.values)
        XCTAssertTrue(relativePaths.contains("en.lproj/Localizable.strings"))
        XCTAssertTrue(relativePaths.contains("zh-Hans.lproj/Localizable.strings"))
        XCTAssertTrue(relativePaths.contains("zh-Hans.lproj/InfoPlist.strings"))
        let zhStrings = try String(
            contentsOf: directory
                .appendingPathComponent("zh-Hans.lproj/Localizable.strings"),
            encoding: .utf8
        )
        XCTAssertTrue(zhStrings.contains("你好，世界！"))
        // xcassets 如实跳过并说明，不冒充已编译。
        XCTAssertFalse(result.resources.contains {
            $0.path.contains(".xcassets")
        })
        XCTAssertTrue(result.notes.contains { $0.contains("actool 未接入") })
    }

    func testMaterializeRejectsBrokenInfoPlist() throws {
        let project = MiniXcodeProject(
            name: "Demo",
            bundleIdentifier: "com.example.demo",
            template: .blank,
            files: [
                ProjectFile(relativePath: "DemoApp.swift", content: "import SwiftUI\n"),
                ProjectFile(relativePath: "Info.plist", content: "broken"),
            ]
        )
        let directory = try temporaryDirectory()
            .appendingPathComponent("Sources", isDirectory: true)
        XCTAssertThrowsError(
            try BuildCoordinator.materialize(project: project, into: directory)
        )
    }

    func testAssemblerMergesInfoPlistAndNestedResources() throws {
        let root = try temporaryDirectory()
        let executable = root.appendingPathComponent("Demo")
        try Data("fake-mach-o".utf8).write(to: executable)
        let strings = root.appendingPathComponent("Localizable.strings")
        try Data("\"hello_world\" = \"你好\";\n".utf8).write(to: strings)

        let request = CompileRequest(
            projectName: "Demo",
            bundleIdentifier: "com.example.demo",
            sources: [],
            resources: [strings],
            slots: [],
            slotRootURL: root,
            outputDirectoryURL: root,
            infoPlistOverrides: [
                "CFBundleDisplayName": .string("演示"),
                "NSCameraUsageDescription": .string("扫码用"),
                // 试图改掉可执行文件名：组装器必须强制纠正。
                "CFBundleExecutable": .string("Evil"),
            ],
            resourceRelativePaths: [
                strings.path: "zh-Hans.lproj/Localizable.strings",
            ]
        )
        let appURL = root.appendingPathComponent("Demo.app", isDirectory: true)
        try AppBundleAssembler.assemble(
            request: request, executableURL: executable, into: appURL
        )

        let infoData = try Data(
            contentsOf: appURL.appendingPathComponent("Info.plist")
        )
        let info = try XCTUnwrap(
            PropertyListSerialization.propertyList(
                from: infoData, options: [], format: nil
            ) as? [String: Any]
        )
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "演示")
        XCTAssertEqual(info["NSCameraUsageDescription"] as? String, "扫码用")
        XCTAssertEqual(info["CFBundleExecutable"] as? String, "Demo")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: appURL
                .appendingPathComponent("zh-Hans.lproj/Localizable.strings")
                .path
        ))
        XCTAssertTrue(
            AppBundleAssembler.expectedLayout(request: request)
                .contains("Demo.app/zh-Hans.lproj/Localizable.strings")
        )
    }
}
