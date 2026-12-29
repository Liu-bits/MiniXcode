import XCTest
@testable import MiniXcode

/// Necessary functional tests: Info.plist capabilities editor
/// (URL types / document types / background modes / required
/// device capabilities): parse/generate round-trips, unknown and
/// malformed keys preserved, scheme/UTI/extension validation,
/// duplicates, reserved schemes, background-mode usage-string
/// checks, capability conflicts, fragment import/export, presets
/// and toggle helpers.
final class InfoPlistCapabilitiesTests: XCTestCase {

    private func codes(
        _ capabilities: MXInfoPlistCapabilities,
        in document: InfoPlistDocument? = nil
    ) -> [String] {
        capabilities.validationIssues(in: document).map { $0.code }
    }

    private func realisticDocument() throws -> InfoPlistDocument {
        try InfoPlistDocument.parse("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" \
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleDisplayName</key>
            <string>Demo</string>
            <key>CFBundleIdentifier</key>
            <string>com.example.demo</string>
            <key>CFBundleURLTypes</key>
            <array>
                <dict>
                    <key>CFBundleURLName</key>
                    <string>com.example.demo</string>
                    <key>CFBundleTypeRole</key>
                    <string>Editor</string>
                    <key>CFBundleURLSchemes</key>
                    <array>
                        <string>demo</string>
                        <string>demo-dev</string>
                    </array>
                    <key>CFBundleURLIconFile</key>
                    <string>url-icon</string>
                </dict>
            </array>
            <key>CFBundleDocumentTypes</key>
            <array>
                <dict>
                    <key>CFBundleTypeName</key>
                    <string>Demo Format</string>
                    <key>CFBundleTypeRole</key>
                    <string>Editor</string>
                    <key>LSHandlerRank</key>
                    <string>Owner</string>
                    <key>LSItemContentTypes</key>
                    <array>
                        <string>com.example.demo-format</string>
                    </array>
                    <key>CFBundleTypeExtensions</key>
                    <array>
                        <string>demo</string>
                    </array>
                    <key>LSTypeIsPackage</key>
                    <true/>
                </dict>
            </array>
            <key>UIBackgroundModes</key>
            <array>
                <string>fetch</string>
                <string>audio</string>
            </array>
            <key>UIRequiredDeviceCapabilities</key>
            <array>
                <string>arm64</string>
                <string>metal</string>
            </array>
        </dict>
        </plist>
        """)
    }

    // MARK: - 解析 / 生成往返

    func testParseRealisticDocument() throws {
        let capabilities = MXInfoPlistCapabilities(
            from: try realisticDocument()
        )
        XCTAssertEqual(capabilities.urlTypes.count, 1)
        XCTAssertEqual(capabilities.urlTypes[0].name,
                       "com.example.demo")
        XCTAssertEqual(capabilities.urlTypes[0].schemes,
                       ["demo", "demo-dev"])
        // 条目里不认识的键原样保留。
        XCTAssertEqual(
            capabilities.urlTypes[0].extra["CFBundleURLIconFile"],
            .string("url-icon")
        )
        XCTAssertEqual(capabilities.documentTypes.count, 1)
        XCTAssertEqual(capabilities.documentTypes[0].contentTypes,
                       ["com.example.demo-format"])
        XCTAssertTrue(capabilities.documentTypes[0].isPackage)
        XCTAssertEqual(capabilities.backgroundModes, ["fetch", "audio"])
        XCTAssertEqual(
            capabilities.requiredCapabilities.map { $0.value },
            ["arm64", "metal"]
        )
        XCTAssertFalse(capabilities.capabilitiesAsDictionary)
        XCTAssertTrue(capabilities.unparsedValues.isEmpty)
    }

    func testRoundTripThroughPlistValuesAndDocument() throws {
        var document = try realisticDocument()
        let capabilities = MXInfoPlistCapabilities(from: document)
        capabilities.applying(to: &document)
        // 非四键不动。
        XCTAssertEqual(document.displayName, "Demo")
        XCTAssertEqual(document.bundleIdentifier, "com.example.demo")
        let reparsed = MXInfoPlistCapabilities(from: document)
        // 后台模式生成时按目录重排，内容相等但顺序不同，
        // 故比较生成结果而非原始数组顺序。
        XCTAssertEqual(reparsed.plistValues(),
                       capabilities.plistValues())
        XCTAssertEqual(reparsed.backgroundModes.sorted(),
                       capabilities.backgroundModes.sorted())
        XCTAssertEqual(reparsed.urlTypes, capabilities.urlTypes)
        XCTAssertEqual(reparsed.documentTypes,
                       capabilities.documentTypes)
        // 生成结果确定：再生成一遍完全一致。
        XCTAssertEqual(reparsed.plistValues(),
                       capabilities.plistValues())
        // 后台模式按目录顺序（audio 在 fetch 前）。
        XCTAssertEqual(
            document.values["UIBackgroundModes"],
            .array([.string("audio"), .string("fetch")])
        )
        // 序列化再解析仍相等。
        let roundTripped = try InfoPlistDocument.parse(
            document.serialized()
        )
        XCTAssertEqual(
            MXInfoPlistCapabilities(from: roundTripped)
                .plistValues(),
            capabilities.plistValues()
        )
    }

    func testEmptyCapabilitiesRemoveKeysOnApply() throws {
        var document = try realisticDocument()
        MXInfoPlistCapabilities().applying(to: &document)
        for key in MXInfoPlistCapabilities.managedKeys {
            XCTAssertNil(document.values[key], key)
        }
        XCTAssertEqual(document.displayName, "Demo")
    }

    func testMalformedKeysPreservedUntilCleared() {
        var document = InfoPlistDocument(values: [
            "CFBundleURLTypes": .string("oops"),
            "UIBackgroundModes": .array([.integer(3)]),
            "UIRequiredDeviceCapabilities": .dictionary([
                "arm64": .string("yes"),
            ]),
        ])
        var capabilities = MXInfoPlistCapabilities(from: document)
        XCTAssertEqual(capabilities.unparsedValues.count, 3)
        XCTAssertTrue(codes(capabilities)
            .contains("structure.unparsed"))
        // 没动过：applying 原样写回，不丢。
        capabilities.applying(to: &document)
        XCTAssertEqual(document.values["CFBundleURLTypes"],
                       .string("oops"))
        // 明确编辑该区后以编辑器内容为准。
        capabilities.clearUnparsed(
            forKey: MXInfoPlistCapabilities.urlTypesKey
        )
        capabilities.urlTypes = [
            MXURLTypeEntry(name: "com.example.demo",
                           schemes: ["demo"]),
        ]
        capabilities.applying(to: &document)
        XCTAssertNotEqual(document.values["CFBundleURLTypes"],
                          .string("oops"))
        // 其余未解析键仍保留。
        XCTAssertEqual(document.values["UIBackgroundModes"],
                       .array([.integer(3)]))
    }

    func testGenerationCleansListsAndOmitsEmptyFields() {
        let capabilities = MXInfoPlistCapabilities(
            urlTypes: [MXURLTypeEntry(
                name: "  com.example.demo ", role: "",
                schemes: [" demo ", "", "demo", "demo-dev"]
            )],
            documentTypes: [MXDocumentTypeEntry(
                name: "Text", role: "Viewer",
                handlerRank: "Alternate",
                contentTypes: ["public.plain-text"],
                extensions: ["txt", "txt"]
            )]
        )
        let values = capabilities.plistValues()
        guard case .array(let urlItems)? =
                values["CFBundleURLTypes"],
              case .dictionary(let urlDict) = urlItems[0] else {
            return XCTFail("URL types shape")
        }
        XCTAssertEqual(urlDict["CFBundleURLName"],
                       .string("com.example.demo"))
        XCTAssertNil(urlDict["CFBundleTypeRole"])
        XCTAssertEqual(
            urlDict["CFBundleURLSchemes"],
            .array([.string("demo"), .string("demo-dev")])
        )
        guard case .array(let docItems)? =
                values["CFBundleDocumentTypes"],
              case .dictionary(let docDict) = docItems[0] else {
            return XCTFail("document types shape")
        }
        XCTAssertEqual(docDict["CFBundleTypeExtensions"],
                       .array([.string("txt")]))
        XCTAssertNil(docDict["LSTypeIsPackage"])
        XCTAssertNil(docDict["CFBundleTypeMIMETypes"])
    }

    // MARK: - URL scheme 校验

    func testSchemeFormatTable() {
        for valid in ["myapp", "my-app", "my.app", "a1", "x+y"] {
            XCTAssertTrue(
                MXInfoPlistCapabilities.isValidScheme(valid), valid
            )
        }
        for invalid in ["", "1app", "-app", "my app", "my://app",
                        "my_app", "应用", "my/app"] {
            XCTAssertFalse(
                MXInfoPlistCapabilities.isValidScheme(invalid), invalid
            )
        }
    }

    func testURLValidationIssues() {
        let capabilities = MXInfoPlistCapabilities(urlTypes: [
            MXURLTypeEntry(name: "not-reverse", role: "Owner",
                           schemes: ["Demo", "https", "x"]),
            MXURLTypeEntry(name: "", schemes: []),
            MXURLTypeEntry(name: "com.example.other",
                           schemes: ["demo"]),
        ])
        let found = codes(capabilities)
        XCTAssertTrue(found.contains("url.role.invalid"))
        XCTAssertTrue(found.contains("url.name.notReverseDNS"))
        XCTAssertTrue(found.contains("url.scheme.uppercase"))
        XCTAssertTrue(found.contains("url.scheme.reserved"))
        XCTAssertTrue(found.contains("url.scheme.tooShort"))
        XCTAssertTrue(found.contains("url.schemes.empty"))
        XCTAssertTrue(found.contains("url.name.empty"))
        // Demo 与 demo 大小写重复也要抓。
        XCTAssertTrue(found.contains("url.scheme.duplicate"))
        XCTAssertTrue(capabilities.hasErrors())
    }

    func testValidURLTypeHasNoIssues() {
        let capabilities = MXInfoPlistCapabilities(urlTypes: [
            MXURLTypeEntry(name: "com.example.demo",
                           schemes: ["demo", "demo-dev"]),
        ])
        XCTAssertTrue(capabilities.validationIssues().isEmpty)
    }

    func testSuggestedScheme() {
        XCTAssertEqual(
            MXInfoPlistCapabilities.suggestedScheme(
                bundleIdentifier: "com.example.MyApp"
            ), "myapp"
        )
        XCTAssertEqual(
            MXInfoPlistCapabilities.suggestedScheme(
                bundleIdentifier: "com.example.123app"
            ), ""
        )
        XCTAssertEqual(
            MXInfoPlistCapabilities.suggestedScheme(
                bundleIdentifier: ""
            ), ""
        )
    }

    // MARK: - 文档类型校验

    func testUTIAndExtensionFormatTables() {
        for valid in ["public.plain-text", "com.example.my-format",
                      "dyn.ah62d4rv4ge81g7a"] {
            XCTAssertTrue(
                MXInfoPlistCapabilities.isValidUTI(valid), valid
            )
        }
        for invalid in ["", "plain-text", ".public.text",
                        "public..text", "public.plain text",
                        "public.plain_text"] {
            XCTAssertFalse(
                MXInfoPlistCapabilities.isValidUTI(invalid), invalid
            )
        }
        XCTAssertTrue(MXInfoPlistCapabilities.isSystemUTI("public.json"))
        XCTAssertFalse(
            MXInfoPlistCapabilities.isSystemUTI("com.example.fmt")
        )
        XCTAssertTrue(
            MXInfoPlistCapabilities.isValidExtension("md")
        )
        XCTAssertFalse(
            MXInfoPlistCapabilities.isValidExtension(".md")
        )
        XCTAssertEqual(
            MXInfoPlistCapabilities.normalizedExtension(" .MD "),
            "md"
        )
    }

    func testDocumentValidationIssues() {
        let capabilities = MXInfoPlistCapabilities(documentTypes: [
            MXDocumentTypeEntry(
                name: "", role: "Boss", handlerRank: "King",
                contentTypes: ["bad uti", "COM.EXAMPLE.FMT"],
                extensions: [".demo", "de mo", "demo", "DEMO"],
                mimeTypes: ["notmime"]
            ),
            MXDocumentTypeEntry(name: "Empty"),
            MXDocumentTypeEntry(
                name: "OwnerExtOnly", handlerRank: "Owner",
                extensions: ["own"]
            ),
            MXDocumentTypeEntry(
                name: "Dup", contentTypes: ["com.example.fmt"]
            ),
        ])
        let found = codes(capabilities)
        for expected in [
            "doc.name.empty", "doc.role.invalid", "doc.rank.invalid",
            "doc.uti.invalid", "doc.uti.uppercase",
            "doc.uti.needsDeclaration", "doc.extension.dot",
            "doc.extension.invalid", "doc.extension.duplicate",
            "doc.mime.invalid", "doc.match.empty",
            "doc.owner.noUTI", "doc.uti.duplicate",
        ] {
            XCTAssertTrue(found.contains(expected), expected)
        }
    }

    func testDocumentPresetsAreValid() {
        for preset in MXInfoPlistCapabilities.documentTypePresets {
            let capabilities = MXInfoPlistCapabilities(
                documentTypes: [preset]
            )
            let errors = capabilities.validationIssues()
                .filter { $0.severity == .error }
            XCTAssertTrue(errors.isEmpty,
                          "\(preset.name): \(errors)")
        }
    }

    // MARK: - 后台模式校验

    func testBackgroundModeValidation() {
        var document = InfoPlistDocument()
        let capabilities = MXInfoPlistCapabilities(
            backgroundModes: [
                "location", "location", "bogus-mode",
                "newsstand-content", "processing",
                "remote-notification",
            ]
        )
        let found = codes(capabilities, in: document)
        XCTAssertTrue(found.contains("bg.duplicate"))
        XCTAssertTrue(found.contains("bg.unknown"))
        XCTAssertTrue(found.contains("bg.deprecated"))
        // location 缺始终定位说明。
        XCTAssertTrue(found.contains("bg.usage.missing"))
        XCTAssertTrue(found.contains("bg.processing.noIdentifiers"))
        XCTAssertTrue(found.contains("bg.push.entitlement"))

        // 补齐说明与任务标识后对应警告消失。
        document.setUsageDescription(
            "后台记录轨迹",
            forKey: "NSLocationAlwaysAndWhenInUseUsageDescription"
        )
        document.values["BGTaskSchedulerPermittedIdentifiers"] =
            .array([.string("com.example.refresh")])
        let fixed = MXInfoPlistCapabilities(
            backgroundModes: ["location", "processing"]
        )
        XCTAssertTrue(codes(fixed, in: document).isEmpty)
        // 不传 document 时不误报权限类问题。
        XCTAssertFalse(codes(fixed).contains("bg.usage.missing"))
    }

    func testBackgroundCatalogCoversKnownValues() {
        let values = MXBackgroundModeCatalog.all.map { $0.value }
        for expected in ["audio", "location", "voip", "fetch",
                         "processing", "remote-notification",
                         "external-accessory", "bluetooth-central",
                         "bluetooth-peripheral"] {
            XCTAssertTrue(values.contains(expected), expected)
        }
        XCTAssertEqual(values.count, Set(values).count)
    }

    // MARK: - 必需能力校验

    func testCapabilityDictionaryFormRoundTrip() {
        var document = InfoPlistDocument(values: [
            "UIRequiredDeviceCapabilities": .dictionary([
                "arm64": .bool(true),
                "telephony": .bool(false),
            ]),
        ])
        var capabilities = MXInfoPlistCapabilities(from: document)
        XCTAssertTrue(capabilities.capabilitiesAsDictionary)
        XCTAssertTrue(capabilities.isCapabilityRequired("arm64"))
        XCTAssertFalse(capabilities.isCapabilityRequired("telephony"))
        capabilities.applying(to: &document)
        XCTAssertEqual(
            document.values["UIRequiredDeviceCapabilities"],
            .dictionary([
                "arm64": .bool(true), "telephony": .bool(false),
            ])
        )
        // 字典形态关掉 = 写 false；数组形态关掉 = 删除。
        capabilities.toggleRequiredCapability("arm64", enabled: false)
        XCTAssertEqual(
            capabilities.requiredCapabilities
                .first { $0.value == "arm64" }?.required, false
        )
        var arrayForm = MXInfoPlistCapabilities(
            requiredCapabilities: [.init(value: "arm64")]
        )
        arrayForm.toggleRequiredCapability("arm64", enabled: false)
        XCTAssertTrue(arrayForm.requiredCapabilities.isEmpty)
        // 数组形态里出现 false 自动切字典形态生成。
        let mixed = MXInfoPlistCapabilities(
            requiredCapabilities: [
                .init(value: "arm64"),
                .init(value: "sms", required: false),
            ]
        )
        guard case .dictionary? =
                mixed.plistValues()["UIRequiredDeviceCapabilities"]
        else { return XCTFail("expected dictionary form") }
    }

    func testCapabilityValidation() {
        var document = InfoPlistDocument()
        document.deviceFamilies = [1, 2]
        let capabilities = MXInfoPlistCapabilities(
            requiredCapabilities: [
                .init(value: "armv7"), .init(value: "arm64"),
                .init(value: "arm64"), .init(value: "bogus-cap"),
                .init(value: "telephony"), .init(value: ""),
            ]
        )
        let found = codes(capabilities, in: document)
        XCTAssertTrue(found.contains("cap.duplicate"))
        XCTAssertTrue(found.contains("cap.unknown"))
        XCTAssertTrue(found.contains("cap.empty"))
        XCTAssertTrue(found.contains("cap.arch.conflict"))
        XCTAssertTrue(found.contains("cap.ipad.conflict"))
        XCTAssertTrue(found.contains("cap.installGate"))

        let armv7Only = MXInfoPlistCapabilities(
            requiredCapabilities: [.init(value: "armv7")]
        )
        XCTAssertTrue(codes(armv7Only).contains("cap.arch.obsolete"))
        // 只要求 arm64：除安装门槛提醒外无问题。
        let modern = MXInfoPlistCapabilities(
            requiredCapabilities: [.init(value: "arm64")]
        )
        XCTAssertEqual(codes(modern), ["cap.installGate"])
    }

    // MARK: - 片段导入 / 导出

    func testExportFragmentAndReimport() throws {
        let capabilities = MXInfoPlistCapabilities(
            from: try realisticDocument()
        )
        let fragment = capabilities.exportedFragment()
        XCTAssertTrue(fragment.contains("<key>CFBundleURLTypes</key>"))
        XCTAssertTrue(fragment.contains("<key>UIBackgroundModes</key>"))
        XCTAssertFalse(fragment.contains("CFBundleDisplayName"))
        XCTAssertFalse(fragment.contains("<plist"))
        let imported = try MXInfoPlistCapabilities
            .importFragment(fragment)
        XCTAssertTrue(imported.ignoredKeys.isEmpty)
        XCTAssertEqual(imported.capabilities.plistValues(),
                       capabilities.plistValues())
        // 完整 plist 导出同样可导入。
        let full = try MXInfoPlistCapabilities
            .importFragment(capabilities.exportedPlist())
        XCTAssertEqual(full.capabilities.plistValues(),
                       capabilities.plistValues())
    }

    func testImportFullPlistReportsIgnoredKeys() throws {
        let document = try realisticDocument()
        let imported = try MXInfoPlistCapabilities
            .importFragment(document.serialized())
        XCTAssertEqual(
            imported.ignoredKeys,
            ["CFBundleDisplayName", "CFBundleIdentifier"]
        )
        XCTAssertEqual(imported.capabilities.urlTypes.count, 1)
    }

    func testImportRejectsGarbageAndEmpty() {
        XCTAssertThrowsError(
            try MXInfoPlistCapabilities.importFragment("   ")
        )
        XCTAssertThrowsError(
            try MXInfoPlistCapabilities.importFragment(
                "<key>UIBackgroundModes</key><array><string>audio"
            )
        )
    }

    func testExportEmptyIsEmptyFragment() {
        XCTAssertEqual(
            MXInfoPlistCapabilities().exportedFragment(), ""
        )
    }

    // MARK: - 编辑辅助

    func testToggleHelpers() {
        var capabilities = MXInfoPlistCapabilities()
        capabilities.toggleBackgroundMode("audio", enabled: true)
        capabilities.toggleBackgroundMode("audio", enabled: true)
        XCTAssertEqual(capabilities.backgroundModes, ["audio"])
        XCTAssertTrue(capabilities.isBackgroundModeEnabled("audio"))
        capabilities.toggleBackgroundMode("audio", enabled: false)
        XCTAssertTrue(capabilities.backgroundModes.isEmpty)

        capabilities.toggleRequiredCapability("metal", enabled: true)
        XCTAssertTrue(capabilities.isCapabilityRequired("metal"))
        capabilities.toggleRequiredCapability("metal", enabled: true)
        XCTAssertEqual(capabilities.requiredCapabilities.count, 1)
    }

    func testIssueMessagesBilingual() {
        let capabilities = MXInfoPlistCapabilities(
            backgroundModes: ["bogus-mode"]
        )
        let issue = capabilities.validationIssues()[0]
        XCTAssertEqual(issue.severity, .error)
        XCTAssertTrue(issue.message(chinese: true)
            .contains("bogus-mode"))
        XCTAssertTrue(issue.message(chinese: false)
            .contains("bogus-mode"))
        XCTAssertNotEqual(issue.message(chinese: true),
                          issue.message(chinese: false))
    }
}
