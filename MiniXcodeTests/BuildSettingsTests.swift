import XCTest
@testable import MiniXcode

/// Necessary functional tests: .xcconfig parse/serialize round-trip
/// with comment preservation, conditional assignments and context
/// matching, variable expansion preview ($(inherited), external,
/// unresolved, cyclic), build-setting catalog validation, and the
/// pure project-file interface (find/save plan/include resolution/
/// merged includes). No UI or backend wiring is claimed here: the
/// single-target backend does not consume xcconfig yet, and the
/// catalog metadata must keep saying so.
final class BuildSettingsTests: XCTestCase {

    // MARK: - 解析 / 序列化 / 注释保留

    func testParseAssignmentsCommentsAndIncludes() {
        let document = XCConfigDocument.parse("""
        // 头注释
        #include "Config/Base.xcconfig"
        #include? "Config/Local.xcconfig"

        PRODUCT_BUNDLE_IDENTIFIER = com.example.app // 行尾注释
        SWIFT_OPTIMIZATION_LEVEL[config=Release] = -O
        OTHER_SWIFT_FLAGS[sdk=iphoneos*][arch=arm64] = -D DEVICE
        """)
        XCTAssertEqual(document.assignments.count, 3)
        XCTAssertEqual(document.includes.count, 2)
        XCTAssertEqual(document.includes[0].path, "Config/Base.xcconfig")
        XCTAssertFalse(document.includes[0].optional)
        XCTAssertTrue(document.includes[1].optional)
        let bundle = document.assignments[0]
        XCTAssertEqual(bundle.value, "com.example.app")
        XCTAssertEqual(bundle.trailingComment, "行尾注释")
        XCTAssertEqual(bundle.lineNumber, 5)
        XCTAssertEqual(
            document.assignments[2].conditions,
            [XCConfigCondition(key: "sdk", value: "iphoneos*"),
             XCConfigCondition(key: "arch", value: "arm64")]
        )
        XCTAssertTrue(document.parseDiagnostics.isEmpty)
    }

    func testSerializeRoundTripsUntouchedTextExactly() {
        let text = """
        // comment

        FOO=bar
        BAR  =   baz qux // note
        #include? "Local.xcconfig"
        not a valid line
        """
        let document = XCConfigDocument.parse(text + "\n")
        XCTAssertEqual(document.serialized(), text + "\n")
        XCTAssertEqual(
            XCConfigDocument.parse(document.serialized()), document)
    }

    func testCRLFNormalizedAndNoTrailingNewlineKept() {
        let document = XCConfigDocument.parse("FOO = 1\r\nBAR = 2")
        XCTAssertEqual(document.serialized(), "FOO = 1\nBAR = 2")
        XCTAssertEqual(document.unconditionalValue(forKey: "BAR"), "2")
    }

    func testUnparsedLineKeptWithErrorDiagnostic() {
        let document = XCConfigDocument.parse("FOO = 1\n???\n")
        XCTAssertEqual(document.serialized(), "FOO = 1\n???\n")
        let diagnostic = document.parseDiagnostics.first
        XCTAssertEqual(diagnostic?.code, "unparsed-line")
        XCTAssertEqual(diagnostic?.severity, .error)
        XCTAssertEqual(diagnostic?.line, 2)
        XCTAssertTrue(document.hasErrors)
    }

    func testEditingValueRegeneratesOnlyThatLine() {
        var document = XCConfigDocument.parse("""
        // keep me
        FOO=old // keep this comment too
        BAR   =   untouched
        """)
        document.setValue("new", forKey: "FOO")
        XCTAssertEqual(document.serialized(), """
        // keep me
        FOO = new // keep this comment too
        BAR   =   untouched
        """)
    }

    func testSetValueAppendsAndRemoveAssignments() {
        var document = XCConfigDocument.parse("FOO = 1\n")
        document.setValue("-O", forKey: "SWIFT_OPTIMIZATION_LEVEL",
                          conditions: [XCConfigCondition(
                            key: "config", value: "Release")])
        XCTAssertTrue(document.serialized().contains(
            "SWIFT_OPTIMIZATION_LEVEL[config=Release] = -O\n"))
        XCTAssertEqual(document.removeAssignments(forKey: "FOO"), 1)
        XCTAssertNil(document.unconditionalValue(forKey: "FOO"))
        XCTAssertTrue(document.removeLine(atLineNumber: 1))
        XCTAssertFalse(document.removeLine(atLineNumber: 99))
    }

    func testAddIncludeWritesOptionalMarker() {
        var document = XCConfigDocument.parse("FOO = 1\n")
        document.addInclude(path: "Local.xcconfig", optional: true)
        XCTAssertTrue(document.serialized().contains(
            "#include? \"Local.xcconfig\"\n"))
        XCTAssertEqual(document.includes.first?.optional, true)
    }

    // MARK: - 条件匹配

    func testMostSpecificAssignmentWinsRegardlessOfOrder() {
        let conditionalFirst = XCConfigDocument.parse("""
        LEVEL[config=Release] = -O
        LEVEL = -Onone
        """)
        XCTAssertEqual(
            conditionalFirst.rawValue(
                forKey: "LEVEL", context: .releaseDevice), "-O")
        XCTAssertEqual(
            conditionalFirst.rawValue(
                forKey: "LEVEL", context: .debugDevice), "-Onone")

        let tieBreak = XCConfigDocument.parse("""
        LEVEL = first
        LEVEL = second
        """)
        XCTAssertEqual(
            tieBreak.rawValue(forKey: "LEVEL"), "second")
    }

    func testWildcardAndCaseRules() {
        let document = XCConfigDocument.parse("""
        FLAGS[sdk=iphoneos*] = device
        FLAGS[sdk=iphonesimulator*] = simulator
        MODE[config=Debug] = debug-mode
        """)
        XCTAssertEqual(
            document.rawValue(forKey: "FLAGS",
                              context: .debugDevice), "device")
        XCTAssertEqual(
            document.rawValue(forKey: "FLAGS",
                              context: .debugSimulator), "simulator")
        // config 区分大小写：debug 不是 Debug。
        XCTAssertNil(document.rawValue(
            forKey: "MODE",
            context: XCConfigContext(config: "debug")))
        XCTAssertTrue(XCConfigCondition.globMatch(
            pattern: "iphone*", text: "iPhoneOS"))
        XCTAssertFalse(XCConfigCondition.globMatch(
            pattern: "iphoneos", text: "iphonesimulator"))
    }

    func testConditionParseList() {
        XCTAssertEqual(
            XCConfigCondition.parseList("sdk=iphoneos*, config=Debug"),
            [XCConfigCondition(key: "sdk", value: "iphoneos*"),
             XCConfigCondition(key: "config", value: "Debug")])
        XCTAssertEqual(
            XCConfigCondition.parseList("[sdk=iphoneos*][arch=arm64]"),
            [XCConfigCondition(key: "sdk", value: "iphoneos*"),
             XCConfigCondition(key: "arch", value: "arm64")])
        XCTAssertEqual(XCConfigCondition.parseList(""), [])
        XCTAssertNil(XCConfigCondition.parseList("sdk"))
        XCTAssertNil(XCConfigCondition.parseList("=iphoneos"))
    }

    // MARK: - 变量展开预览

    func testExpansionNestedExternalAndInherited() {
        let document = XCConfigDocument.parse("""
        BASE_DIR = $(SRCROOT)/Config
        INFO_PATH = $(BASE_DIR)/Info.plist
        OTHER_SWIFT_FLAGS = $(inherited) -D APP
        BRACED = ${BASE_DIR}/x
        """)
        XCTAssertEqual(
            document.expandedValue(
                forKey: "INFO_PATH", external: ["SRCROOT": "."])?.text,
            "./Config/Info.plist")
        XCTAssertEqual(
            document.expandedValue(
                forKey: "OTHER_SWIFT_FLAGS",
                inherited: ["OTHER_SWIFT_FLAGS": "-D BASE"])?.text,
            "-D BASE -D APP")
        // 没有下层级时 $(inherited) 展开为空（Xcode 口径）。
        XCTAssertEqual(
            document.expandedValue(forKey: "OTHER_SWIFT_FLAGS")?.text,
            " -D APP")
        XCTAssertEqual(
            document.expandedValue(
                forKey: "BRACED", external: ["SRCROOT": "."])?.text,
            "./Config/x")
    }

    func testExpansionUnresolvedAndModifierKeptLiteral() {
        let document = XCConfigDocument.parse("""
        PATH = $(NOWHERE)/x
        IDENT = $(PRODUCT_NAME:identifier)
        """)
        let path = document.expandedValue(forKey: "PATH")
        XCTAssertEqual(path?.text, "$(NOWHERE)/x")
        XCTAssertEqual(path?.unresolvedVariables, ["NOWHERE"])
        let ident = document.expandedValue(forKey: "IDENT")
        XCTAssertEqual(ident?.text, "$(PRODUCT_NAME:identifier)")
        XCTAssertEqual(
            ident?.unresolvedVariables, ["PRODUCT_NAME:identifier"])
    }

    func testExpansionCycleTruncatedAndSelfReferenceUsesInherited() {
        let cyclic = XCConfigDocument.parse("A = $(B)\nB = $(A)\n")
        let expansion = cyclic.expandedValue(forKey: "A")
        XCTAssertEqual(expansion?.text, "")
        XCTAssertEqual(expansion?.cyclicVariables, ["A"])

        let selfRef = XCConfigDocument.parse(
            "FLAGS = $(FLAGS) -D MORE\n")
        XCTAssertEqual(
            selfRef.expandedValue(
                forKey: "FLAGS",
                inherited: ["FLAGS": "-D BASE"])?.text,
            "-D BASE -D MORE")
    }

    func testExpansionPreviewRespectsContext() {
        let document = XCConfigDocument.parse("""
        LEVEL[config=Debug] = -Onone
        LEVEL[config=Release] = -O
        SIM_ONLY[sdk=iphonesimulator*] = yes
        """)
        let debugRows = document.expansionPreview(
            context: .debugDevice)
        XCTAssertEqual(debugRows.map(\.key), ["LEVEL"])
        XCTAssertEqual(debugRows.first?.expansion.text, "-Onone")
        XCTAssertEqual(
            debugRows.first?.conditionsText, "[config=Debug]")
        let simRows = document.expansionPreview(
            context: .debugSimulator)
        XCTAssertEqual(simRows.map(\.key), ["LEVEL", "SIM_ONLY"])
    }

    // MARK: - 目录与校验

    func testCatalogCoversRequiredSettingsWithBilingualText() {
        let required = [
            "IPHONEOS_DEPLOYMENT_TARGET", "SWIFT_VERSION",
            "SWIFT_OPTIMIZATION_LEVEL", "CODE_SIGN_STYLE",
            "DEVELOPMENT_TEAM", "INFOPLIST_FILE",
            "CODE_SIGN_ENTITLEMENTS",
            "ASSETCATALOG_COMPILER_APPICON_NAME",
            "PRODUCT_BUNDLE_IDENTIFIER", "MARKETING_VERSION",
        ]
        for key in required {
            let definition = BuildSettingsCatalog.definition(
                forKey: key)
            XCTAssertNotNil(definition, key)
            XCTAssertFalse(definition?.titleZH.isEmpty ?? true, key)
            XCTAssertFalse(definition?.titleEN.isEmpty ?? true, key)
            XCTAssertFalse(definition?.detailZH.isEmpty ?? true, key)
            XCTAssertFalse(definition?.detailEN.isEmpty ?? true, key)
        }
        let keys = BuildSettingsCatalog.all.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count, "目录键名不得重复")
        // 诚实边界：没有任何一项声称已接线到编译器。
        for definition in BuildSettingsCatalog.all {
            let note = definition.backendSupport.note(chinese: false)
            XCTAssertTrue(
                note.contains("not wired") || note.contains("stored"),
                "\(definition.key): \(note)")
        }
    }

    func testCatalogValidationErrorsAndWarnings() {
        let document = XCConfigDocument.parse("""
        SWIFT_OPTIMIZATION_LEVEL = -O3
        ENABLE_TESTABILITY = maybe
        GENERATE_INFOPLIST_FILE = true
        IPHONEOS_DEPLOYMENT_TARGET = 15.0
        PRODUCT_BUNDLE_IDENTIFIER = not a bundle id
        CODE_SIGN_ENTITLEMENTS = App/Info.plist
        INFOPLIST_FILE = /abs/Info.plist
        DEVELOPMENT_TEAM = SHORT
        TARGETED_DEVICE_FAMILY = 1,9
        CUSTOM_SETTING = anything goes
        """)
        let codes = document.validationDiagnostics().map(\.code)
        XCTAssertTrue(codes.contains("invalid-enum-value"))
        XCTAssertTrue(codes.contains("invalid-boolean"))
        XCTAssertTrue(codes.contains("noncanonical-boolean"))
        XCTAssertTrue(codes.contains("deployment-below-minimum"))
        XCTAssertTrue(codes.contains("invalid-bundle-identifier"))
        XCTAssertTrue(codes.contains("path-extension-mismatch"))
        XCTAssertTrue(codes.contains("absolute-path"))
        XCTAssertTrue(codes.contains("suspicious-team-id"))
        XCTAssertTrue(codes.contains("unknown-device-family"))
        // 自定义键不报错。
        XCTAssertFalse(document.validationDiagnostics().contains {
            $0.messageEN.contains("CUSTOM_SETTING")
        })
    }

    func testVariableValuesSkipLiteralValidation() {
        let document = XCConfigDocument.parse("""
        PRODUCT_BUNDLE_IDENTIFIER = com.example.$(SUFFIX)
        IPHONEOS_DEPLOYMENT_TARGET = $(BASE_TARGET)
        """)
        XCTAssertTrue(document.validationDiagnostics().isEmpty)
    }

    func testDuplicateAndUnknownConditionWarnings() {
        let document = XCConfigDocument.parse("""
        FOO = 1
        FOO = 2
        BAR[platform=ios] = 3
        """)
        let codes = document.validationDiagnostics().map(\.code)
        XCTAssertTrue(codes.contains("duplicate-assignment"))
        XCTAssertTrue(codes.contains("unknown-condition-key"))
    }

    func testInfoPlistKeyPrefixDefinitionAndSearch() {
        let definition = BuildSettingsCatalog.definition(
            forKey: "INFOPLIST_KEY_UIApplicationSceneManifest_Generation")
        XCTAssertEqual(definition?.category, .infoPlist)
        XCTAssertNil(BuildSettingsCatalog.definition(
            forKey: "MY_CUSTOM_KEY"))
        XCTAssertTrue(BuildSettingsCatalog.search("部署")
            .contains { $0.key == "IPHONEOS_DEPLOYMENT_TARGET" })
        XCTAssertTrue(BuildSettingsCatalog.search("signing team")
            .contains { $0.key == "DEVELOPMENT_TEAM" })
        XCTAssertEqual(
            BuildSettingsCatalog.search("").count,
            BuildSettingsCatalog.all.count)
    }

    func testTemplateParsesAndValidatesClean() {
        let document = XCConfigDocument.template(
            projectName: "Demo",
            bundleIdentifier: "com.example.demo")
        XCTAssertEqual(
            document.unconditionalValue(
                forKey: "PRODUCT_BUNDLE_IDENTIFIER"),
            "com.example.demo")
        XCTAssertEqual(
            document.rawValue(
                forKey: "SWIFT_OPTIMIZATION_LEVEL",
                context: .releaseDevice), "-O")
        XCTAssertTrue(
            document.validationDiagnostics().isEmpty,
            "\(document.validationDiagnostics())")
        // 模板注释必须明说未接线，不假装生效。
        XCTAssertTrue(document.serialized().contains("尚未把本文件传给编译器"))
    }

    // MARK: - 导入导出与项目文件接口

    func testExportFileNameSanitization() {
        XCTAssertEqual(
            XCConfigTextIO.exportFileName(suggested: "My App"),
            "My-App.xcconfig")
        XCTAssertEqual(
            XCConfigTextIO.exportFileName(
                suggested: "Config/Debug.xcconfig"),
            "Debug.xcconfig")
        XCTAssertEqual(
            XCConfigTextIO.exportFileName(suggested: "///"),
            "BuildSettings.xcconfig")
        XCTAssertTrue(XCConfigTextIO.isXCConfigPath("a/B.XCCONFIG"))
        XCTAssertFalse(XCConfigTextIO.isXCConfigPath("a/B.txt"))
    }

    func testProjectFileDiscoveryAndSavePlan() {
        let files = [
            ProjectFile(relativePath: "App.swift", content: ""),
            ProjectFile(relativePath: "Config/Debug.xcconfig",
                        content: "FOO = 1\n"),
            ProjectFile(relativePath: "Base.xcconfig",
                        content: "BAR = 2\n"),
        ]
        XCTAssertEqual(
            BuildSettingsProjectFiles.xcconfigFiles(in: files)
                .map(\.relativePath),
            ["Base.xcconfig", "Config/Debug.xcconfig"])
        XCTAssertEqual(
            BuildSettingsProjectFiles.document(
                in: files, path: "Base.xcconfig")?
                .unconditionalValue(forKey: "BAR"),
            "2")
        XCTAssertEqual(
            BuildSettingsProjectFiles.defaultPath(
                projectName: "My App"),
            "My-App.xcconfig")

        let document = XCConfigDocument.parse("FOO = 1\n")
        XCTAssertEqual(
            BuildSettingsProjectFiles.savePlan(
                document: document, path: "Config/Debug.xcconfig"),
            BuildSettingsSavePlan(
                path: "Config/Debug.xcconfig", content: "FOO = 1\n"))
        XCTAssertNil(BuildSettingsProjectFiles.savePlan(
            document: document, path: "../evil.xcconfig"))
        XCTAssertNil(BuildSettingsProjectFiles.savePlan(
            document: document, path: "/abs.xcconfig"))
        XCTAssertNil(BuildSettingsProjectFiles.savePlan(
            document: document, path: "not-xcconfig.txt"))
    }

    func testIncludeResolutionRelativePaths() {
        XCTAssertEqual(
            BuildSettingsProjectFiles.resolveIncludePath(
                "Base.xcconfig",
                relativeToFile: "Config/Debug.xcconfig"),
            "Config/Base.xcconfig")
        XCTAssertEqual(
            BuildSettingsProjectFiles.resolveIncludePath(
                "../Shared/Base.xcconfig",
                relativeToFile: "Config/Debug.xcconfig"),
            "Shared/Base.xcconfig")
        XCTAssertNil(BuildSettingsProjectFiles.resolveIncludePath(
            "../../etc/passwd",
            relativeToFile: "Config/Debug.xcconfig"))
        XCTAssertNil(BuildSettingsProjectFiles.resolveIncludePath(
            "/etc/passwd", relativeToFile: "Debug.xcconfig"))
    }

    func testMergedIncludesOrderMissingAndCycle() {
        let files = [
            ProjectFile(
                relativePath: "Debug.xcconfig",
                content: """
                #include "Base.xcconfig"
                LEVEL = -Onone
                #include? "Local.xcconfig"
                """),
            ProjectFile(
                relativePath: "Base.xcconfig",
                content: "LEVEL = -O\nBASE_ONLY = yes\n"),
        ]
        let merged = BuildSettingsProjectFiles.mergedDocument(
            rootPath: "Debug.xcconfig", files: files)
        XCTAssertEqual(
            merged.document?.unconditionalValue(forKey: "LEVEL"),
            "-Onone", "include 之后写的赋值覆盖被包含文件的")
        XCTAssertEqual(
            merged.document?.unconditionalValue(
                forKey: "BASE_ONLY"), "yes")
        XCTAssertTrue(merged.diagnostics.contains {
            $0.code == "optional-include-missing"
                && $0.severity == .info
        })

        let missing = BuildSettingsProjectFiles.mergedDocument(
            rootPath: "Debug.xcconfig",
            files: [ProjectFile(
                relativePath: "Debug.xcconfig",
                content: "#include \"Nope.xcconfig\"\n")])
        XCTAssertTrue(missing.diagnostics.contains {
            $0.code == "include-not-found" && $0.severity == .error
        })

        let cyclic = BuildSettingsProjectFiles.mergedDocument(
            rootPath: "A.xcconfig",
            files: [
                ProjectFile(relativePath: "A.xcconfig",
                            content: "#include \"B.xcconfig\"\n"),
                ProjectFile(relativePath: "B.xcconfig",
                            content: "#include \"A.xcconfig\"\n"),
            ])
        XCTAssertTrue(cyclic.diagnostics.contains {
            $0.code == "include-cycle"
        })
        XCTAssertNotNil(cyclic.document)

        let noRoot = BuildSettingsProjectFiles.mergedDocument(
            rootPath: "Ghost.xcconfig", files: files)
        XCTAssertNil(noRoot.document)
        XCTAssertEqual(noRoot.diagnostics.first?.code, "root-not-found")
    }
}
