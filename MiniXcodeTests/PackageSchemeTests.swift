import XCTest
@testable import MiniXcode

/// Necessary functional tests: SPM package dependency validation,
/// Package.swift parsing/snippet generation, scheme CRUD and
/// persistence (including legacy projects.json without the new
/// fields), and scheme plumbing into build arguments.
final class PackageSchemeTests: XCTestCase {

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

    private func makeStore() throws -> (ProjectStore, URL) {
        let directory = try temporaryDirectory()
        let store = ProjectStore(
            storageURL: directory.appendingPathComponent("projects.json")
        )
        return (store, directory)
    }

    private func dependency(
        _ url: String = "https://github.com/apple/swift-collections",
        requirement: PackageRequirement = .upToNextMajor(from: "1.1.0"),
        products: [String] = ["Collections"]
    ) -> SPMPackageDependency {
        SPMPackageDependency(
            url: url, requirement: requirement, products: products
        )
    }

    // MARK: - 包依赖校验

    func testPackageNameAndIdentityNormalization() {
        XCTAssertEqual(
            SPMPackageDependency.packageName(
                fromURL: "https://github.com/apple/swift-collections.git"
            ),
            "swift-collections"
        )
        XCTAssertEqual(
            SPMPackageDependency.packageName(
                fromURL: "git@github.com:apple/swift-collections.git"
            ),
            "swift-collections"
        )
        // https 与 git@、大小写、.git 后缀视为同一个包。
        XCTAssertEqual(
            dependency("https://github.com/Apple/Swift-Collections.git")
                .identity,
            dependency("git@github.com:apple/swift-collections").identity
        )
        XCTAssertEqual(
            dependency("ssh://git@github.com/apple/swift-collections")
                .identity,
            "github.com/apple/swift-collections"
        )
    }

    func testPackageURLValidation() {
        XCTAssertNil(SPMPackageDependency.urlValidationIssue(
            "https://github.com/apple/swift-collections"
        ))
        XCTAssertNil(SPMPackageDependency.urlValidationIssue(
            "git@github.com:apple/swift-collections.git"
        ))
        XCTAssertNotNil(SPMPackageDependency.urlValidationIssue(""))
        XCTAssertNotNil(SPMPackageDependency.urlValidationIssue(
            "github.com/apple/swift-collections"
        ))
        XCTAssertNotNil(SPMPackageDependency.urlValidationIssue(
            "https://github.com"
        ))
        XCTAssertNotNil(SPMPackageDependency.urlValidationIssue(
            "../LocalPackage"
        ))
        XCTAssertNotNil(SPMPackageDependency.urlValidationIssue(
            "https://github.com/apple/swift collections"
        ))
    }

    func testRequirementValidationAndDisplay() {
        XCTAssertTrue(PackageRequirement
            .upToNextMajor(from: "1.2.3").validationIssues().isEmpty)
        XCTAssertEqual(
            PackageRequirement.upToNextMajor(from: "1.2.3").displayText,
            "1.2.3 起（< 2.0.0）"
        )
        XCTAssertEqual(
            PackageRequirement(kind: .upToNextMinor, version: "1.2.3")
                .displayText,
            "1.2.3 起（< 1.3.0）"
        )
        XCTAssertFalse(PackageRequirement
            .upToNextMajor(from: "1.x").validationIssues().isEmpty)
        XCTAssertFalse(PackageRequirement(
            kind: .range, version: "2.0.0", upperVersion: "1.0.0"
        ).validationIssues().isEmpty)
        XCTAssertTrue(PackageRequirement(
            kind: .range, version: "1.0.0", upperVersion: "2.0.0"
        ).validationIssues().isEmpty)
        XCTAssertFalse(PackageRequirement(kind: .branch, branch: " ")
            .validationIssues().isEmpty)
        XCTAssertFalse(PackageRequirement(kind: .branch, branch: "my branch")
            .validationIssues().isEmpty)
        XCTAssertTrue(PackageRequirement(kind: .revision, revision: "abc123")
            .validationIssues().isEmpty)
        XCTAssertTrue(PackageRequirement.isValidVersion("1.0.0-beta.1"))
        XCTAssertFalse(PackageRequirement.isValidVersion("v1.0.0"))
    }

    func testProductsParsing() {
        XCTAssertEqual(
            SPMPackageDependency.parseProducts(
                "Collections, OrderedCollections Collections"
            ),
            ["Collections", "OrderedCollections"]
        )
        XCTAssertEqual(SPMPackageDependency.parseProducts(""), [])
        XCTAssertFalse(dependency(products: ["bad name!"]).isValid)
    }

    // MARK: - Package.swift 解析与生成

    func testManifestParserAllRequirementForms() {
        let source = """
        // swift-tools-version: 5.9
        import PackageDescription

        let package = Package(
            name: "Demo",
            dependencies: [
                .package(url: "https://github.com/apple/swift-collections", from: "1.1.0"),
                .package(url: "https://github.com/apple/swift-argument-parser", .upToNextMinor(from: "1.2.0")),
                .package(url: "https://github.com/onevcat/Kingfisher", exact: "7.10.0"),
                .package(url: "https://github.com/Alamofire/Alamofire", "5.0.0"..<"6.0.0"),
                .package(url: "https://github.com/ReactiveX/RxSwift", branch: "main"),
                .package(url: "https://github.com/pointfreeco/swift-composable-architecture", revision: "abc1234"),
                .package(path: "../LocalKit"),
                // .package(url: "https://github.com/commented/out", from: "1.0.0"),
                .package(url: "https://github.com/no/rule"),
            ],
            targets: [
                .target(name: "Demo", dependencies: [
                    .product(name: "Collections", package: "swift-collections"),
                    .product(name: "ArgumentParser", package: "swift-argument-parser"),
                ])
            ]
        )
        """
        let result = PackageManifestParser.parse(source)
        XCTAssertEqual(result.dependencies.count, 6)
        XCTAssertEqual(result.localPathCount, 1)
        XCTAssertEqual(result.unparsedCount, 1)

        let byName = Dictionary(
            uniqueKeysWithValues: result.dependencies.map { ($0.name, $0) }
        )
        XCTAssertEqual(
            byName["swift-collections"]?.requirement,
            .upToNextMajor(from: "1.1.0")
        )
        XCTAssertEqual(
            byName["swift-collections"]?.products, ["Collections"]
        )
        XCTAssertEqual(
            byName["swift-argument-parser"]?.requirement.kind,
            .upToNextMinor
        )
        XCTAssertEqual(
            byName["swift-argument-parser"]?.products, ["ArgumentParser"]
        )
        XCTAssertEqual(byName["Kingfisher"]?.requirement.kind, .exact)
        XCTAssertEqual(
            byName["Alamofire"]?.requirement,
            PackageRequirement(
                kind: .range, version: "5.0.0", upperVersion: "6.0.0"
            )
        )
        XCTAssertEqual(byName["RxSwift"]?.requirement.branch, "main")
        XCTAssertEqual(
            byName["swift-composable-architecture"]?.requirement.revision,
            "abc1234"
        )
        // 注释里的假依赖不算。
        XCTAssertNil(byName["out"])
    }

    func testManifestSnippetGeneration() {
        let snippet = PackageManifestParser.manifestSnippet(for: [
            dependency(),
            dependency(
                "https://github.com/onevcat/Kingfisher",
                requirement: PackageRequirement(
                    kind: .exact, version: "7.10.0"
                ),
                products: []
            ),
        ])
        XCTAssertTrue(snippet.contains(
            ".package(url: \"https://github.com/apple/swift-collections\", "
                + "from: \"1.1.0\")"
        ))
        XCTAssertTrue(snippet.contains("exact: \"7.10.0\""))
        XCTAssertTrue(snippet.contains(
            ".product(name: \"Collections\", "
                + "package: \"swift-collections\")"
        ))
        // 没指定 product 的包不编造 .product 行，只提醒。
        XCTAssertFalse(snippet.contains("package: \"Kingfisher\")"))
        XCTAssertTrue(snippet.contains("Kingfisher：尚未指定"))
        XCTAssertEqual(
            PackageManifestParser.manifestSnippet(for: []),
            "// 还没有包依赖"
        )
    }

    // MARK: - ProjectStore 包依赖 CRUD

    func testPackageDependencyCRUDAndPersistence() throws {
        let (store, directory) = try makeStore()
        let project = try store.createProject(name: "Demo")
        // 新项目自动带同名默认 Scheme。
        XCTAssertEqual(project.schemes.count, 1)
        XCTAssertEqual(project.selectedScheme?.name, "Demo")

        let added = try store.addPackageDependency(
            projectID: project.id, dependency: dependency()
        )
        XCTAssertEqual(
            store.project(id: project.id)?.packageDependencies.count, 1
        )

        // 同一包换 git@ 写法重复添加要报错。
        XCTAssertThrowsError(try store.addPackageDependency(
            projectID: project.id,
            dependency: dependency(
                "git@github.com:apple/swift-collections.git"
            )
        )) { error in
            XCTAssertEqual(
                error as? PackageDependencyError,
                .duplicate(name: "swift-collections")
            )
        }
        // 不合法的版本规则不落盘。
        XCTAssertThrowsError(try store.addPackageDependency(
            projectID: project.id,
            dependency: dependency(
                "https://github.com/a/b",
                requirement: .upToNextMajor(from: "nope")
            )
        ))

        var edited = added
        edited.requirement = PackageRequirement(
            kind: .exact, version: "1.1.4"
        )
        edited.products = ["Collections", "OrderedCollections"]
        try store.updatePackageDependency(
            projectID: project.id, dependency: edited
        )

        // 批量导入：已有的跳过，新的进来。
        let imported = try store.importPackageDependencies(
            projectID: project.id,
            dependencies: [
                dependency(),
                dependency("https://github.com/onevcat/Kingfisher"),
            ]
        )
        XCTAssertEqual(imported, 1)
        XCTAssertEqual(
            store.project(id: project.id)?.packageDependencies.count, 2
        )

        // 重启（新 store 读同一文件）后还在。
        let restored = ProjectStore(
            storageURL: directory.appendingPathComponent("projects.json")
        )
        let restoredProject = try XCTUnwrap(
            restored.project(id: project.id)
        )
        XCTAssertEqual(restoredProject.packageDependencies.count, 2)
        XCTAssertEqual(
            restoredProject.packageDependencies.first?.requirement,
            PackageRequirement(kind: .exact, version: "1.1.4")
        )

        try store.removePackageDependency(
            projectID: project.id, dependencyID: added.id
        )
        XCTAssertEqual(
            store.project(id: project.id)?.packageDependencies.count, 1
        )
        XCTAssertThrowsError(try store.removePackageDependency(
            projectID: project.id, dependencyID: added.id
        ))
    }

    // MARK: - Scheme CRUD

    func testSchemeCRUDRules() throws {
        let (store, _) = try makeStore()
        let project = try store.createProject(name: "Demo")
        let defaultScheme = try XCTUnwrap(project.selectedScheme)

        // 最后一个 Scheme 不能删。
        XCTAssertThrowsError(try store.deleteScheme(
            projectID: project.id, schemeID: defaultScheme.id
        )) { error in
            XCTAssertEqual(
                error as? SchemeError, .cannotDeleteLast
            )
        }
        // 同名（不分大小写）不能建。
        XCTAssertThrowsError(try store.addScheme(
            projectID: project.id,
            scheme: MiniXcodeScheme(name: "demo")
        ))

        let release = try store.addScheme(
            projectID: project.id,
            scheme: MiniXcodeScheme(
                name: "Demo Release",
                runConfiguration: .release,
                optimization: .speed,
                destination: "我的 iPad",
                launchArguments: [
                    SchemeLaunchArgument(value: "-DebugMode"),
                    SchemeLaunchArgument(value: "-Off", isEnabled: false),
                ],
                environmentVariables: [
                    SchemeEnvironmentVariable(name: "API_ENV", value: "prod"),
                    SchemeEnvironmentVariable(
                        name: "OFF", value: "1", isEnabled: false
                    ),
                ]
            )
        )
        // 新建即选中。
        XCTAssertEqual(
            store.project(id: project.id)?.selectedScheme?.id, release.id
        )
        XCTAssertEqual(release.enabledLaunchArguments, ["-DebugMode"])
        XCTAssertEqual(
            release.enabledEnvironmentVariables.map(\.name), ["API_ENV"]
        )

        // 环境变量名不合法 / 重名不能保存。
        var invalid = release
        invalid.environmentVariables.append(
            SchemeEnvironmentVariable(name: "1BAD", value: "x")
        )
        XCTAssertThrowsError(try store.updateScheme(
            projectID: project.id, scheme: invalid
        ))
        invalid.environmentVariables = [
            SchemeEnvironmentVariable(name: "A", value: "1"),
            SchemeEnvironmentVariable(name: "A", value: "2"),
        ]
        XCTAssertThrowsError(try store.updateScheme(
            projectID: project.id, scheme: invalid
        ))

        // 删掉选中项后改选剩下的。
        try store.deleteScheme(
            projectID: project.id, schemeID: release.id
        )
        XCTAssertEqual(
            store.project(id: project.id)?.selectedScheme?.id,
            defaultScheme.id
        )
    }

    func testSchemeDuplicateGetsFreshIDs() {
        let scheme = MiniXcodeScheme(
            name: "Demo",
            launchArguments: [SchemeLaunchArgument(value: "-x")],
            environmentVariables: [
                SchemeEnvironmentVariable(name: "A", value: "1")
            ]
        )
        let copy = scheme.duplicated(name: "Demo 副本")
        XCTAssertNotEqual(copy.id, scheme.id)
        XCTAssertNotEqual(
            copy.launchArguments.first?.id,
            scheme.launchArguments.first?.id
        )
        XCTAssertEqual(copy.enabledLaunchArguments, ["-x"])
    }

    // MARK: - 老数据兼容

    func testLegacyProjectsJSONWithoutNewFieldsLoads() throws {
        let directory = try temporaryDirectory()
        let storageURL = directory.appendingPathComponent("projects.json")
        // 旧版格式：没有 packageDependencies / schemes 字段。
        let legacy = """
        {
          "version": 1,
          "projects": [{
            "id": "\(UUID().uuidString)",
            "name": "Legacy",
            "bundleIdentifier": "com.example.legacy",
            "template": "swiftUIApp",
            "minimumOSVersion": "16.0",
            "createdAt": "2026-12-28T00:00:00Z",
            "modifiedAt": "2026-12-28T00:00:00Z",
            "files": [{
              "id": "\(UUID().uuidString)",
              "relativePath": "ContentView.swift",
              "content": "import SwiftUI",
              "modifiedAt": "2026-12-28T00:00:00Z"
            }]
          }]
        }
        """
        try Data(legacy.utf8).write(to: storageURL)

        let store = ProjectStore(storageURL: storageURL)
        let project = try XCTUnwrap(store.projects.first)
        XCTAssertEqual(project.name, "Legacy")
        XCTAssertTrue(project.packageDependencies.isEmpty)
        XCTAssertTrue(project.schemes.isEmpty)

        // 打开时补默认 Scheme 并持久化。
        let scheme = try store.ensureDefaultScheme(projectID: project.id)
        XCTAssertEqual(scheme.name, "Legacy")
        let restored = ProjectStore(storageURL: storageURL)
        XCTAssertEqual(
            restored.project(id: project.id)?.selectedScheme?.name,
            "Legacy"
        )
    }

    // MARK: - Scheme 进构建参数 / 导出

    func testDebugConfigurationAddsDefineToSwiftcArguments() throws {
        let directory = try temporaryDirectory()
        let sourceURL = directory.appendingPathComponent("main.swift")
        try Data("import Foundation\n".utf8).write(to: sourceURL)
        func request(
            _ configuration: BuildConfiguration
        ) -> CompileRequest {
            CompileRequest(
                projectName: "Demo",
                bundleIdentifier: "com.example.demo",
                sources: [CompilerSourceFile(
                    relativePath: "main.swift", url: sourceURL
                )],
                buildConfiguration: configuration,
                slots: [],
                slotRootURL: directory,
                outputDirectoryURL: directory
            )
        }
        let debugArguments = request(.debug).swiftcArguments(
            objectOutputDirectory: directory
        )
        XCTAssertTrue(debugArguments.contains("-DDEBUG"))
        let releaseArguments = request(.release).swiftcArguments(
            objectOutputDirectory: directory
        )
        XCTAssertFalse(releaseArguments.contains("-DDEBUG"))
    }

    func testXcschemeExportEscapesAndIncludesFields() {
        let scheme = MiniXcodeScheme(
            name: "Demo",
            runConfiguration: .debug,
            archiveConfiguration: .release,
            launchArguments: [
                SchemeLaunchArgument(value: "-flag<value>"),
                SchemeLaunchArgument(value: "-off", isEnabled: false),
            ],
            environmentVariables: [
                SchemeEnvironmentVariable(name: "API_ENV", value: "a&b")
            ]
        )
        let xml = SchemeExporter.xcschemeXML(
            scheme: scheme, projectName: "Demo"
        )
        XCTAssertTrue(xml.contains("<Scheme"))
        XCTAssertTrue(xml.contains("buildConfiguration = \"Debug\""))
        XCTAssertTrue(xml.contains("buildConfiguration = \"Release\""))
        XCTAssertTrue(xml.contains("argument = \"-flag&lt;value&gt;\""))
        XCTAssertTrue(xml.contains("isEnabled = \"NO\""))
        XCTAssertTrue(xml.contains("key = \"API_ENV\""))
        XCTAssertTrue(xml.contains("value = \"a&amp;b\""))
        XCTAssertTrue(xml.contains("BlueprintName = \"Demo\""))
    }

    // MARK: - 工作区集成

    func testWorkspaceSchemeAndPackageFlow() throws {
        let directory = try temporaryDirectory()
        let workspace = WorkspaceStore(
            projectStore: ProjectStore(
                storageURL: directory.appendingPathComponent("projects.json")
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
        XCTAssertEqual(workspace.scheme, "Demo")
        XCTAssertEqual(workspace.destination, "我的 iPhone")

        // 工具栏改目标设备写回 Scheme。
        workspace.destination = "我的 iPad"
        XCTAssertEqual(workspace.selectedScheme?.destination, "我的 iPad")

        // 添加包依赖 + 重复添加报错文案。
        XCTAssertNil(workspace.addPackageDependency(dependency()))
        XCTAssertNotNil(workspace.addPackageDependency(dependency()))
        XCTAssertEqual(workspace.packageDependencies.count, 1)

        // 从 Package.swift 导入：已有跳过、本地包计数说明。
        workspace.addFile(path: "Package.swift")
        let manifest = try XCTUnwrap(
            workspace.allFiles.first {
                $0.relativePath == "Package.swift"
            }
        )
        manifest.content = """
        let package = Package(name: "Demo", dependencies: [
            .package(url: "https://github.com/apple/swift-collections", from: "1.1.0"),
            .package(url: "https://github.com/onevcat/Kingfisher", exact: "7.10.0"),
            .package(path: "../LocalKit"),
        ])
        """
        workspace.save(manifest)
        let message = workspace.importPackageDependenciesFromManifest()
        XCTAssertTrue(message.contains("新增 1 个"), message)
        XCTAssertTrue(message.contains("本地 path 包"), message)
        XCTAssertEqual(workspace.packageDependencies.count, 2)

        // 新建/复制/切换 Scheme，工具栏名同步。
        XCTAssertNil(workspace.addScheme(name: "Demo Release"))
        XCTAssertEqual(workspace.scheme, "Demo Release")
        XCTAssertNil(workspace.duplicateSelectedScheme())
        XCTAssertEqual(workspace.scheme, "Demo Release 副本")
        let first = try XCTUnwrap(
            workspace.currentProject?.schemes.first
        )
        workspace.selectScheme(id: first.id)
        XCTAssertEqual(workspace.scheme, "Demo")
    }
}
