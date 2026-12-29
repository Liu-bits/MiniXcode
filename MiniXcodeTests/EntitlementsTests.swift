import XCTest
@testable import MiniXcode

/// Necessary functional tests: Entitlements editor model (parse/
/// serialize round-trip, unknown keys kept, capability catalog
/// toggles/lists/choices, validation, warnings, custom keys),
/// build integration (materialize parses + validates, never ships
/// as a resource, shallowest file wins, broken file fails), the
/// pipeline handing entitlements to the signing backend, and the
/// workspace create/save flow.
final class EntitlementsTests: XCTestCase {

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "MiniXcodeTests-\(UUID().uuidString)", isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true
        )
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: - 解析 / 序列化

    func testTemplateIsEmptyDictAndRoundTrips() throws {
        let document = EntitlementsDocument.template()
        XCTAssertTrue(document.values.isEmpty)
        XCTAssertEqual(document.enabledCapabilityCount, 0)
        XCTAssertTrue(document.validationIssues().isEmpty)
        let reparsed = try EntitlementsDocument.parse(
            document.serialized()
        )
        XCTAssertEqual(reparsed, document)
        XCTAssertEqual(document.serialized(), reparsed.serialized())
    }

    func testParseRealisticFileAndKeepUnknownKeys() throws {
        var document = try EntitlementsDocument.parse("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>aps-environment</key>
            <string>development</string>
            <key>com.apple.developer.healthkit</key>
            <true/>
            <key>com.apple.security.application-groups</key>
            <array>
                <string>group.com.example.shared</string>
            </array>
            <key>com.example.custom-thing</key>
            <dict>
                <key>nested</key>
                <string>a &amp; b</string>
            </dict>
            <key>application-identifier</key>
            <string>TEAM123456.com.example.demo</string>
        </dict>
        </plist>
        """)
        XCTAssertEqual(
            document.stringValue(forKey: "aps-environment"),
            "development"
        )
        XCTAssertTrue(document.boolValue(
            forKey: "com.apple.developer.healthkit"
        ))
        XCTAssertEqual(
            document.stringList(
                forKey: "com.apple.security.application-groups"
            ),
            ["group.com.example.shared"]
        )
        XCTAssertEqual(document.otherKeys, ["com.example.custom-thing"])
        XCTAssertEqual(
            document.presentManagedKeys, ["application-identifier"]
        )
        XCTAssertTrue(document.validationIssues(
            bundleIdentifier: "com.example.demo"
        ).isEmpty)

        // 表单改动后未知键原样保留。
        document.setString("production", forKey: "aps-environment")
        let reparsed = try EntitlementsDocument.parse(
            document.serialized()
        )
        XCTAssertEqual(
            reparsed.values["com.example.custom-thing"],
            .dictionary(["nested": .string("a & b")])
        )
        XCTAssertEqual(
            reparsed.stringValue(forKey: "aps-environment"),
            "production"
        )
    }

    func testParseFailureThrows() {
        XCTAssertThrowsError(try EntitlementsDocument.parse("not a plist"))
        XCTAssertThrowsError(try EntitlementsDocument.parse(""))
        XCTAssertThrowsError(try EntitlementsDocument.parse("""
        <plist version="1.0"><array><string>x</string></array></plist>
        """))
    }

    func testDefaultFileName() {
        XCTAssertEqual(
            EntitlementsDocument.defaultFileName(projectName: "Demo"),
            "Demo.entitlements"
        )
        XCTAssertEqual(
            EntitlementsDocument.defaultFileName(projectName: "My App"),
            "My App.entitlements"
        )
        XCTAssertEqual(
            EntitlementsDocument.defaultFileName(projectName: "a/b:c"),
            "a-b-c.entitlements"
        )
        XCTAssertEqual(
            EntitlementsDocument.defaultFileName(projectName: "  "),
            "App.entitlements"
        )
    }

    // MARK: - 能力目录编辑

    func testCapabilityTogglesListsAndChoices() {
        var document = EntitlementsDocument()
        let health = EntitlementsCatalog.capability(
            forKey: "com.apple.developer.healthkit"
        )!
        XCTAssertFalse(document.isEnabled(health))
        document.setEnabled(true, capability: health)
        XCTAssertTrue(document.isEnabled(health))
        XCTAssertEqual(
            document.values["com.apple.developer.healthkit"],
            .bool(true)
        )
        document.setEnabled(false, capability: health)
        XCTAssertNil(document.values["com.apple.developer.healthkit"])

        // 固定数组开关：Sign in with Apple / iCloud 服务。
        let signIn = EntitlementsCatalog.capability(
            forKey: "com.apple.developer.applesignin"
        )!
        document.setEnabled(true, capability: signIn)
        XCTAssertEqual(
            document.values["com.apple.developer.applesignin"],
            .array([.string("Default")])
        )
        XCTAssertTrue(document.isEnabled(signIn))

        // 列表：去空白、去重保序、空列表删键。
        document.setStringList(
            [" group.com.example.a ", "group.com.example.a", "", "group.com.example.b"],
            forKey: "com.apple.security.application-groups"
        )
        XCTAssertEqual(
            document.stringList(
                forKey: "com.apple.security.application-groups"
            ),
            ["group.com.example.a", "group.com.example.b"]
        )
        document.setStringList(
            [], forKey: "com.apple.security.application-groups"
        )
        XCTAssertNil(
            document.values["com.apple.security.application-groups"]
        )

        // 枚举与字符串：空值删键。
        document.setString("development", forKey: "aps-environment")
        XCTAssertEqual(document.enabledCapabilityCount, 2)
        document.setString("", forKey: "aps-environment")
        XCTAssertNil(document.values["aps-environment"])
        XCTAssertTrue(document.validationIssues().isEmpty)
    }

    func testCatalogKeysAreUniqueAndGrouped() {
        let keys = EntitlementsCatalog.capabilities.map { $0.key }
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertFalse(EntitlementsCatalog.groups.isEmpty)
        for group in EntitlementsCatalog.groups {
            XCTAssertFalse(
                EntitlementsCatalog.capabilities(inGroup: group).isEmpty
            )
        }
        // 目录键与签名生成键不重叠。
        XCTAssertTrue(
            EntitlementsCatalog.catalogKeys
                .isDisjoint(with: EntitlementsCatalog.managedKeys)
        )
    }

    func testCustomKeyAddAndRejects() {
        var document = EntitlementsDocument()
        XCTAssertNil(document.addCustomKey(
            "com.example.my-capability", value: .bool(true)
        ))
        XCTAssertEqual(document.otherKeys, ["com.example.my-capability"])
        // 重复 / 目录键 / 签名生成键 / 不合法键名都被拒。
        XCTAssertNotNil(document.addCustomKey(
            "com.example.my-capability", value: .bool(false)
        ))
        XCTAssertNotNil(document.addCustomKey(
            "aps-environment", value: .string("development")
        ))
        XCTAssertNotNil(document.addCustomKey(
            "application-identifier", value: .string("TEAM.com.example.x")
        ))
        XCTAssertNotNil(document.addCustomKey(
            "not a key!", value: .bool(true)
        ))
        XCTAssertNotNil(document.addCustomKey("", value: .bool(true)))
        XCTAssertTrue(EntitlementsDocument.isValidEntitlementKey(
            "com.apple.developer.healthkit"
        ))
        XCTAssertFalse(EntitlementsDocument.isValidEntitlementKey(".a.b"))
        XCTAssertFalse(EntitlementsDocument.isValidEntitlementKey("a..b"))
    }

    // MARK: - 校验与提醒

    func testValidationCatchesBadFormatsAndTypes() {
        var document = EntitlementsDocument(values: [
            "aps-environment": .string("staging"),
            "com.apple.developer.healthkit": .string("yes"),
            "com.apple.security.application-groups": .array([
                .string("com.example.shared"),
            ]),
            "com.apple.developer.icloud-container-identifiers": .array([
                .string("com.example.app"),
            ]),
            "com.apple.developer.in-app-payments": .array([
                .string("com.example.app"),
            ]),
            "com.apple.developer.associated-domains": .array([
                .string("https://example.com/path"),
                .string("applinks:example.com"),
                .string("applinks:*.example.com?mode=developer"),
            ]),
            "com.apple.developer.applesignin": .array([
                .string("SomethingElse"),
            ]),
        ])
        let issues = document.validationIssues()
        XCTAssertTrue(issues.contains { $0.contains("aps-environment")
            || $0.contains("推送") }, "\(issues)")
        XCTAssertTrue(issues.contains { $0.contains("布尔") }, "\(issues)")
        XCTAssertTrue(issues.contains { $0.contains("group.") }, "\(issues)")
        XCTAssertTrue(issues.contains { $0.contains("iCloud.") }, "\(issues)")
        XCTAssertTrue(issues.contains { $0.contains("merchant.") }, "\(issues)")
        XCTAssertTrue(issues.contains { $0.contains("applinks:") }, "\(issues)")
        XCTAssertTrue(issues.contains { $0.contains("Default") }, "\(issues)")

        // 修好后通过；重复项单独报。
        document.setString("production", forKey: "aps-environment")
        document.setBool(true, forKey: "com.apple.developer.healthkit")
        document.setStringList(
            ["group.com.example.shared"],
            forKey: "com.apple.security.application-groups"
        )
        document.setStringList(
            ["iCloud.com.example.app"],
            forKey: "com.apple.developer.icloud-container-identifiers"
        )
        document.setStringList(
            ["merchant.com.example.app"],
            forKey: "com.apple.developer.in-app-payments"
        )
        document.setStringList(
            ["applinks:example.com", "webcredentials:example.com"],
            forKey: "com.apple.developer.associated-domains"
        )
        document.setStringList(
            ["Default"], forKey: "com.apple.developer.applesignin"
        )
        XCTAssertTrue(document.validationIssues().isEmpty)

        document.values["com.apple.security.application-groups"] = .array([
            .string("group.com.example.a"),
            .string("group.com.example.a"),
        ])
        XCTAssertTrue(document.validationIssues().contains {
            $0.contains("重复")
        })
    }

    func testWarningsAreHonestNotBlocking() {
        var document = EntitlementsDocument()
        XCTAssertTrue(document.warnings().isEmpty)

        document.setBool(true, forKey: "get-task-allow")
        document.setStringList(
            ["CloudKit"], forKey: "com.apple.developer.icloud-services"
        )
        let warnings = document.warnings()
        XCTAssertTrue(warnings.contains { $0.contains("get-task-allow") })
        XCTAssertTrue(warnings.contains { $0.contains("容器") })
        XCTAssertTrue(warnings.contains { $0.contains("描述文件") })
        // 提醒不拦校验。
        XCTAssertTrue(document.validationIssues().isEmpty)

        document.setStringList(
            ["iCloud.com.example.app"],
            forKey: "com.apple.developer.icloud-container-identifiers"
        )
        XCTAssertFalse(document.warnings().contains {
            $0.contains("还没填")
        })

        // application-identifier 与 Bundle ID 对不上是硬问题。
        document.values["application-identifier"] =
            .string("TEAM123456.com.other.app")
        XCTAssertTrue(document.validationIssues(
            bundleIdentifier: "com.example.demo"
        ).contains { $0.contains("application-identifier") })
        XCTAssertTrue(document.warnings().contains {
            $0.contains("会被覆盖")
        })
    }

    func testAssociatedDomainValidation() {
        XCTAssertTrue(EntitlementsDocument.isValidAssociatedDomain(
            "applinks:example.com"
        ))
        XCTAssertTrue(EntitlementsDocument.isValidAssociatedDomain(
            "webcredentials:sub.example.co.uk"
        ))
        XCTAssertTrue(EntitlementsDocument.isValidAssociatedDomain(
            "applinks:*.example.com?mode=developer"
        ))
        XCTAssertFalse(EntitlementsDocument.isValidAssociatedDomain(
            "example.com"
        ))
        XCTAssertFalse(EntitlementsDocument.isValidAssociatedDomain(
            "applinks:https://example.com"
        ))
        XCTAssertFalse(EntitlementsDocument.isValidAssociatedDomain(
            "applinks:localhost"
        ))
        XCTAssertFalse(EntitlementsDocument.isValidAssociatedDomain(
            "applinks:exam ple.com"
        ))
    }

    // MARK: - 构建集成

    private func projectWithEntitlements(
        _ files: [ProjectFile]
    ) -> MiniXcodeProject {
        MiniXcodeProject(
            name: "Demo",
            bundleIdentifier: "com.example.demo",
            template: .blank,
            files: [
                ProjectFile(
                    relativePath: "DemoApp.swift",
                    content: "import SwiftUI\n"
                ),
            ] + files
        )
    }

    func testMaterializeParsesEntitlementsNotAsResource() throws {
        var document = EntitlementsDocument()
        document.setString("development", forKey: "aps-environment")
        document.setBool(true, forKey: "com.apple.developer.healthkit")
        let project = projectWithEntitlements([
            ProjectFile(
                relativePath: "Demo.entitlements",
                content: document.serialized()
            ),
            ProjectFile(relativePath: "README.md", content: "# Demo\n"),
        ])
        let directory = try temporaryDirectory()
            .appendingPathComponent("Sources", isDirectory: true)
        let result = try BuildCoordinator.materialize(
            project: project, into: directory
        )
        XCTAssertEqual(
            result.entitlements["aps-environment"],
            .string("development")
        )
        XCTAssertEqual(
            result.entitlements["com.apple.developer.healthkit"],
            .bool(true)
        )
        // 不当资源进 .app，也不算被忽略文件。
        XCTAssertFalse(result.resources.contains {
            $0.lastPathComponent.hasSuffix(".entitlements")
        })
        XCTAssertEqual(result.ignoredCount, 1, "只有 README 被忽略")
        XCTAssertTrue(result.notes.contains {
            $0.contains("Demo.entitlements") && $0.contains("签名时嵌入")
        }, "\(result.notes)")
    }

    func testMaterializePicksShallowestAndNotesExtras() throws {
        var root = EntitlementsDocument()
        root.setBool(true, forKey: "com.apple.developer.healthkit")
        var nested = EntitlementsDocument()
        nested.setBool(true, forKey: "com.apple.developer.homekit")
        let project = projectWithEntitlements([
            ProjectFile(
                relativePath: "App/App.entitlements",
                content: nested.serialized()
            ),
            ProjectFile(
                relativePath: "Demo.entitlements",
                content: root.serialized()
            ),
        ])
        let directory = try temporaryDirectory()
            .appendingPathComponent("Sources", isDirectory: true)
        let result = try BuildCoordinator.materialize(
            project: project, into: directory
        )
        XCTAssertNotNil(
            result.entitlements["com.apple.developer.healthkit"]
        )
        XCTAssertNil(result.entitlements["com.apple.developer.homekit"])
        XCTAssertTrue(result.notes.contains {
            $0.contains("App/App.entitlements") && $0.contains("未使用")
        }, "\(result.notes)")
    }

    func testMaterializeRejectsBrokenOrInvalidEntitlements() throws {
        let broken = projectWithEntitlements([
            ProjectFile(
                relativePath: "Demo.entitlements", content: "broken"
            ),
        ])
        let directory = try temporaryDirectory()
            .appendingPathComponent("Sources", isDirectory: true)
        XCTAssertThrowsError(
            try BuildCoordinator.materialize(
                project: broken, into: directory
            )
        )

        var invalid = EntitlementsDocument()
        invalid.setStringList(
            ["not-a-group"],
            forKey: "com.apple.security.application-groups"
        )
        let badFormat = projectWithEntitlements([
            ProjectFile(
                relativePath: "Demo.entitlements",
                content: invalid.serialized()
            ),
        ])
        XCTAssertThrowsError(
            try BuildCoordinator.materialize(
                project: badFormat, into: directory
            )
        ) { error in
            XCTAssertTrue(
                error.localizedDescription.contains("group."),
                error.localizedDescription
            )
        }
    }

    func testPipelineHandsEntitlementsToSigningBackend() async throws {
        let root = try temporaryDirectory()
        let sourceURL = root.appendingPathComponent("DemoApp.swift")
        try Data("import SwiftUI\n".utf8).write(to: sourceURL)
        let capture = EntitlementsCapture()
        let pipeline = CompilerPipeline(
            backend: CapturingBackend(capture: capture)
        )
        let request = CompileRequest(
            projectName: "Demo",
            bundleIdentifier: "com.example.demo",
            sources: [CompilerSourceFile(
                relativePath: "DemoApp.swift", url: sourceURL
            )],
            slots: ArchiveSlotKind.allCases.map { kind in
                ArchiveSlot(
                    kind: kind, state: .ready,
                    installedRelativePath: "iPhoneOS.sdk"
                )
            },
            slotRootURL: root,
            signingIdentity: SigningIdentity(
                teamIdentifier: "TEAM123456"
            ),
            outputDirectoryURL: root.appendingPathComponent(
                "Output", isDirectory: true
            ),
            entitlements: [
                "aps-environment": .string("development"),
            ]
        )
        let result = try await pipeline.run(request)
        XCTAssertTrue(result.isSigned)
        XCTAssertEqual(
            capture.entitlements["aps-environment"],
            .string("development")
        )
        // entitlements 不作为文件进 .app。
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: result.appBundleURL
                .appendingPathComponent("Demo.entitlements").path
        ))
    }

    func testRequestValidationRejectsInvalidEntitlements() throws {
        let root = try temporaryDirectory()
        let sourceURL = root.appendingPathComponent("DemoApp.swift")
        try Data("import SwiftUI\n".utf8).write(to: sourceURL)
        let request = CompileRequest(
            projectName: "Demo",
            bundleIdentifier: "com.example.demo",
            sources: [CompilerSourceFile(
                relativePath: "DemoApp.swift", url: sourceURL
            )],
            slots: ArchiveSlotKind.allCases.map { kind in
                ArchiveSlot(
                    kind: kind, state: .ready,
                    installedRelativePath: "iPhoneOS.sdk"
                )
            },
            slotRootURL: root,
            allowUnsignedIPA: true,
            outputDirectoryURL: root,
            entitlements: ["aps-environment": .string("staging")]
        )
        XCTAssertThrowsError(try request.validate()) { error in
            XCTAssertTrue(
                error.localizedDescription.contains("Entitlements"),
                error.localizedDescription
            )
        }
    }

    // MARK: - 工作区集成

    func testWorkspaceCreateAndSaveEntitlements() throws {
        let directory = try temporaryDirectory()
        let workspace = WorkspaceStore(
            projectStore: ProjectStore(
                storageURL: directory.appendingPathComponent(
                    "projects.json"
                )
            ),
            signingManager: SigningManager(),
            debugger: DebuggerEngine(),
            toolchainRoot: directory.appendingPathComponent(
                "Toolchain", isDirectory: true
            )
        )
        XCTAssertTrue(workspace.createProject(
            name: "Demo", template: .swiftUIApp
        ))
        XCTAssertFalse(workspace.hasEntitlements)

        workspace.createEntitlements()
        XCTAssertTrue(workspace.hasEntitlements)
        XCTAssertEqual(workspace.entitlementsPath, "Demo.entitlements")
        XCTAssertEqual(
            workspace.selectedFile?.relativePath, "Demo.entitlements"
        )

        // 再点一次是打开已有文件，不重复建。
        workspace.createEntitlements()
        XCTAssertEqual(
            workspace.allFiles.filter {
                $0.fileExtension == "entitlements"
            }.count,
            1
        )

        var document = EntitlementsDocument()
        document.setBool(true, forKey: "com.apple.developer.healthkit")
        XCTAssertTrue(workspace.saveEntitlements(
            document, path: "Demo.entitlements"
        ))
        let saved = try XCTUnwrap(workspace.currentProject?.file(
            atPath: "Demo.entitlements"
        ))
        let reparsed = try EntitlementsDocument.parse(saved.content)
        XCTAssertTrue(reparsed.boolValue(
            forKey: "com.apple.developer.healthkit"
        ))

        // 校验不过不保存，文件保持原样。
        var invalid = EntitlementsDocument()
        invalid.setString("staging", forKey: "aps-environment")
        XCTAssertFalse(workspace.saveEntitlements(
            invalid, path: "Demo.entitlements"
        ))
        XCTAssertNotNil(workspace.lastError)
        let after = try XCTUnwrap(workspace.currentProject?.file(
            atPath: "Demo.entitlements"
        ))
        XCTAssertEqual(after.content, saved.content)
    }
}

// MARK: - 假后端（记录签名时收到的 entitlements）

private final class EntitlementsCapture: @unchecked Sendable {
    var entitlements: [String: PlistValue] = [:]
}

private struct CapturingBackend: CompilerBackend {
    let capture: EntitlementsCapture

    var name: String { "CapturingBackend" }
    var capabilities: CompilerCapabilities {
        CompilerCapabilities(
            canCompileSwift: true, canLink: true, canSign: true,
            detail: "测试假后端"
        )
    }

    func compile(
        _ request: CompileRequest,
        objectOutputDirectory: URL,
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws -> CompileOutput {
        let objectURL = objectOutputDirectory
            .appendingPathComponent("Demo.o")
        try Data("fake-object".utf8).write(to: objectURL)
        return CompileOutput(objectFiles: [objectURL], log: "ok")
    }

    func link(
        _ request: CompileRequest,
        objectFiles: [URL],
        executableOutputURL: URL,
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws -> LinkOutput {
        try Data("fake-mach-o".utf8).write(to: executableOutputURL)
        return LinkOutput(executableURL: executableOutputURL, log: "ok")
    }

    func sign(
        appBundleURL: URL,
        identity: SigningIdentity,
        entitlements: [String: PlistValue],
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws {
        capture.entitlements = entitlements
        let signatureDirectory = appBundleURL
            .appendingPathComponent("_CodeSignature", isDirectory: true)
        try FileManager.default.createDirectory(
            at: signatureDirectory, withIntermediateDirectories: true
        )
        try Data("fake-signature".utf8).write(
            to: signatureDirectory.appendingPathComponent("CodeResources")
        )
    }
}
