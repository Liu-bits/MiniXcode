import XCTest
@testable import MiniXcode

/// Necessary functional tests: run-destination classification and
/// honest simulator/device guidance, Archive (.xcarchive) assembly
/// and export (IPA/ZIP/ExportOptions), archive build purpose
/// plumbing through BuildCoordinator, and legacy build-record
/// decoding. No fake simulator/archive success is asserted anywhere:
/// unsupported destinations must fail with the reason.
final class DestinationArchiveTests: XCTestCase {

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

    private func readySlots() -> [ArchiveSlot] {
        ArchiveSlotKind.allCases.map { kind in
            ArchiveSlot(
                kind: kind,
                state: .ready,
                installedRelativePath: "iPhoneOS.sdk"
            )
        }
    }

    private func sampleProject() -> MiniXcodeProject {
        MiniXcodeProject(
            name: "Demo",
            bundleIdentifier: "com.example.demo",
            template: .swiftUIApp,
            files: [
                ProjectFile(
                    relativePath: "DemoApp.swift",
                    content: "import SwiftUI\n"
                ),
                ProjectFile(
                    relativePath: "ContentView.swift",
                    content: "struct ContentView {}\n"
                ),
            ]
        )
    }

    /// A real .app directory on disk, as the pipeline assembles it.
    private func makeAppBundle(in root: URL) throws -> URL {
        let appURL = root.appendingPathComponent(
            "Demo.app", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: appURL, withIntermediateDirectories: true
        )
        try Data("fake-mach-o".utf8).write(
            to: appURL.appendingPathComponent("Demo")
        )
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.example.demo",
            "CFBundleExecutable": "Demo",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "2.3",
            "CFBundleVersion": "45",
        ]
        try PropertyListSerialization.data(
            fromPropertyList: info, format: .xml, options: 0
        ).write(to: appURL.appendingPathComponent("Info.plist"))
        return appURL
    }

    // MARK: - 运行目标分类

    func testDestinationParsingAndCatalog() {
        XCTAssertEqual(
            RunDestination(storageValue: "我的 iPhone").kind, .myIPhone
        )
        XCTAssertEqual(
            RunDestination(storageValue: "我的 iPad").kind, .myIPad
        )
        XCTAssertEqual(
            RunDestination(storageValue: "My iPhone").kind, .myIPhone
        )
        XCTAssertEqual(
            RunDestination(storageValue: "模拟器").kind, .simulator
        )
        XCTAssertEqual(
            RunDestination(storageValue: "iPhone 16 模拟器").kind,
            .simulator
        )
        XCTAssertEqual(
            RunDestination(storageValue: "Simulator").kind, .simulator
        )
        let unknown = RunDestination(storageValue: "某台设备")
        XCTAssertEqual(unknown.kind, .unknown)
        XCTAssertEqual(unknown.displayName(chinese: true), "某台设备")

        // 可选目标只有真机两项，模拟器在目录里但不可选。
        XCTAssertEqual(
            RunDestination.selectableTargets.map(\.kind),
            [.myIPhone, .myIPad]
        )
        XCTAssertEqual(RunDestination.catalog.count, 3)
        XCTAssertFalse(
            RunDestinationKind.simulator.canSelectAsBuildTarget
        )
    }

    func testDestinationSDKAndTriple() {
        XCTAssertEqual(RunDestinationKind.myIPhone.sdkName, "iphoneos")
        XCTAssertEqual(
            RunDestinationKind.simulator.sdkName, "iphonesimulator"
        )
        XCTAssertNil(RunDestinationKind.unknown.sdkName)
        XCTAssertEqual(
            RunDestinationKind.myIPad.targetTriple(
                deploymentTarget: "16.0"
            ),
            "arm64-apple-ios16.0"
        )
        XCTAssertEqual(
            RunDestinationKind.simulator.targetTriple(
                deploymentTarget: "16.0"
            ),
            "arm64-apple-ios16.0-simulator"
        )
        XCTAssertNil(
            RunDestinationKind.unknown.targetTriple(
                deploymentTarget: "16.0"
            )
        )
    }

    func testDestinationBlockersAreHonest() {
        XCTAssertNil(
            RunDestination(storageValue: "我的 iPhone").buildBlocker()
        )
        let simulator = RunDestination(storageValue: "模拟器")
            .buildBlocker()
        XCTAssertTrue(simulator?.contains("CoreSimulator") == true)
        XCTAssertTrue(simulator?.contains("iPhoneOS.sdk") == true)
        XCTAssertTrue(simulator?.contains("预览") == true)
        let unknown = RunDestination(storageValue: "手表")
            .buildBlocker()
        XCTAssertTrue(unknown?.contains("手表") == true)
        XCTAssertTrue(unknown?.contains("模拟器暂不支持") == true)
    }

    func testDestinationGuideSections() {
        let simulator = RunDestinationGuide.simulatorSections
        let physical = RunDestinationGuide.physicalDeviceSections
        XCTAssertEqual(simulator.count, 3)
        XCTAssertEqual(physical.count, 3)
        for section in simulator + physical {
            XCTAssertFalse(section.titleZH.isEmpty)
            XCTAssertFalse(section.titleEN.isEmpty)
            XCTAssertFalse(section.bodyZH.isEmpty)
            XCTAssertFalse(section.bodyEN.isEmpty)
        }
        // 占位页必须说清：起不了模拟器、只有真机 SDK、替代路径。
        let simulatorText = simulator.map(\.bodyZH).joined()
        XCTAssertTrue(simulatorText.contains("CoreSimulator"))
        XCTAssertTrue(simulatorText.contains("iPhoneOS.sdk"))
        XCTAssertTrue(simulatorText.contains("SwiftUI 预览"))
        XCTAssertTrue(simulatorText.contains("侧载"))
        // 真机说明必须说清：标签非配对、iPhone/iPad 只影响记录、IPA 侧载。
        let physicalText = physical.map(\.bodyZH).joined()
        XCTAssertTrue(physicalText.contains("不是已配对"))
        XCTAssertTrue(physicalText.contains("UIDeviceFamily"))
        XCTAssertTrue(physicalText.contains("IPA"))
        XCTAssertTrue(physicalText.contains("不能直接"))
    }

    func testSchemeValidationRejectsSimulatorDestination() {
        var scheme = MiniXcodeScheme(name: "Demo")
        XCTAssertTrue(scheme.isValid)
        scheme.destination = "模拟器"
        XCTAssertFalse(scheme.isValid)
        XCTAssertTrue(
            scheme.validationIssues().contains {
                $0.contains("模拟器目标暂不支持")
            }
        )
        scheme.destination = "我的 iPad"
        XCTAssertTrue(scheme.isValid)
    }

    // MARK: - Archive 用途与导出选项

    func testBuildPurposeConfigurationAndOptimization() {
        var scheme = MiniXcodeScheme(name: "Demo")
        scheme.runConfiguration = .debug
        scheme.archiveConfiguration = .release
        scheme.optimization = .none
        XCTAssertEqual(BuildPurpose.run.configuration(in: scheme), .debug)
        XCTAssertEqual(
            BuildPurpose.archive.configuration(in: scheme), .release
        )
        XCTAssertEqual(BuildPurpose.run.optimization(in: scheme), .none)
        // Archive 不借用 Run 的 -Onone，用 Release 默认 -O。
        XCTAssertEqual(
            BuildPurpose.archive.optimization(in: scheme), .speed
        )
        scheme.archiveConfiguration = .debug
        XCTAssertEqual(
            BuildPurpose.archive.optimization(in: scheme), .none
        )
        XCTAssertEqual(
            BuildPurpose.archive.configuration(in: nil), .release
        )
    }

    func testExportOptionsPlist() throws {
        let automatic = ArchiveExportOptions(
            method: .development,
            teamIdentifier: nil,
            bundleIdentifier: "com.example.demo"
        )
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(
                from: automatic.plistData(), format: nil
            ) as? [String: Any]
        )
        XCTAssertEqual(plist["method"] as? String, "development")
        XCTAssertEqual(plist["signingStyle"] as? String, "automatic")
        // 没团队 ID 就不写，不编造。
        XCTAssertNil(plist["teamID"])
        XCTAssertNil(plist["provisioningProfiles"])

        let manual = ArchiveExportOptions(
            method: .appStoreConnect,
            teamIdentifier: "TEAM123456",
            bundleIdentifier: "com.example.demo",
            provisioningProfileName: "Demo Distribution"
        )
        let manualPlist = try XCTUnwrap(
            PropertyListSerialization.propertyList(
                from: manual.plistData(), format: nil
            ) as? [String: Any]
        )
        XCTAssertEqual(
            manualPlist["method"] as? String, "app-store-connect"
        )
        XCTAssertEqual(manualPlist["teamID"] as? String, "TEAM123456")
        XCTAssertEqual(
            manualPlist["signingStyle"] as? String, "manual"
        )
        XCTAssertEqual(
            (manualPlist["provisioningProfiles"] as? [String: String])?[
                "com.example.demo"
            ],
            "Demo Distribution"
        )
        XCTAssertTrue(try manual.plistText().contains("app-store-connect"))
    }

    // MARK: - .xcarchive 组装与导出

    func testCreateArchiveStructureAndScan() throws {
        let root = try temporaryDirectory()
        let appURL = try makeAppBundle(in: root)
        let archivesRoot = root.appendingPathComponent(
            "Archives", isDirectory: true
        )
        let date = Date(timeIntervalSince1970: 1_767_225_600)
        let archive = try ProductArchiveExporter.createArchive(
            appBundleURL: appURL,
            projectName: "Demo",
            schemeName: "Demo",
            configuration: .release,
            optimization: .speed,
            destination: "我的 iPhone",
            isSigned: false,
            teamIdentifier: nil,
            backendName: "FakeBackend",
            into: archivesRoot,
            date: date
        )
        XCTAssertTrue(archive.fileName.hasSuffix(".xcarchive"))
        XCTAssertEqual(archive.appName, "Demo.app")
        XCTAssertEqual(archive.bundleIdentifier, "com.example.demo")
        XCTAssertEqual(archive.versionText, "2.3 (45)")
        XCTAssertEqual(archive.isSigned, false)
        XCTAssertGreaterThan(archive.byteCount, 0)
        XCTAssertNotNil(archive.appBundleURL)

        // 官方布局：Info.plist + Products/Applications/<App>.app，
        // 且没有假 dSYM。
        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(
            atPath: archive.url.appendingPathComponent("Info.plist").path
        ))
        XCTAssertTrue(fm.fileExists(atPath: archive.url
            .appendingPathComponent(
                "Products/Applications/Demo.app/Demo"
            ).path))
        XCTAssertFalse(fm.fileExists(
            atPath: archive.url.appendingPathComponent("dSYMs").path
        ))

        let infoData = try Data(
            contentsOf: archive.url.appendingPathComponent("Info.plist")
        )
        let info = try XCTUnwrap(
            PropertyListSerialization.propertyList(
                from: infoData, format: nil
            ) as? [String: Any]
        )
        XCTAssertEqual(info["ArchiveVersion"] as? Int, 2)
        XCTAssertEqual(info["Name"] as? String, "Demo")
        XCTAssertEqual(info["SchemeName"] as? String, "Demo")
        let properties = try XCTUnwrap(
            info["ApplicationProperties"] as? [String: Any]
        )
        XCTAssertEqual(
            properties["ApplicationPath"] as? String,
            "Products/Applications/Demo.app"
        )
        XCTAssertEqual(
            properties["CFBundleIdentifier"] as? String,
            "com.example.demo"
        )
        XCTAssertEqual(
            properties["CFBundleShortVersionString"] as? String, "2.3"
        )
        // 未签名不写 Team，不冒充已签名归档。
        XCTAssertNil(properties["Team"])

        // manifest 如实记录来源与无 dSYM。
        let manifestData = try Data(contentsOf: archive.url
            .appendingPathComponent(
                ProductArchiveExporter.manifestFileName
            ))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(
            ProductArchiveManifest.self, from: manifestData
        )
        XCTAssertEqual(manifest.configuration, "Release")
        XCTAssertEqual(manifest.optimizationFlag, "-O")
        XCTAssertEqual(manifest.destination, "我的 iPhone")
        XCTAssertFalse(manifest.isSigned)
        XCTAssertTrue(manifest.notes.contains { $0.contains("无 dSYM") })

        // 同分钟再归档不覆盖旧的；扫描能列出两份。
        let second = try ProductArchiveExporter.createArchive(
            appBundleURL: appURL,
            projectName: "Demo",
            schemeName: "Demo",
            configuration: .release,
            optimization: .speed,
            destination: "我的 iPhone",
            isSigned: true,
            teamIdentifier: "TEAM123456",
            backendName: "FakeBackend",
            into: archivesRoot,
            date: date
        )
        XCTAssertNotEqual(second.url.path, archive.url.path)
        XCTAssertTrue(second.fileName.contains("-2.xcarchive"))
        XCTAssertEqual(
            ProductArchiveExporter.scanArchives(in: archivesRoot).count,
            2
        )

        try ProductArchiveExporter.deleteArchive(second)
        XCTAssertEqual(
            ProductArchiveExporter.scanArchives(in: archivesRoot).count,
            1
        )
    }

    func testArchiveExportsIPAAndZipAndOptions() throws {
        let root = try temporaryDirectory()
        let appURL = try makeAppBundle(in: root)
        let archive = try ProductArchiveExporter.createArchive(
            appBundleURL: appURL,
            projectName: "Demo",
            schemeName: "Demo",
            configuration: .release,
            optimization: .speed,
            destination: "我的 iPad",
            isSigned: true,
            teamIdentifier: "TEAM123456",
            backendName: "FakeBackend",
            into: root.appendingPathComponent("Archives", isDirectory: true)
        )
        let exportDirectory = try temporaryDirectory()

        let ipaURL = try ProductArchiveExporter.exportIPA(
            from: archive, to: exportDirectory
        )
        XCTAssertEqual(ipaURL.lastPathComponent, "Demo.ipa")
        let ipaText = String(
            decoding: try Data(contentsOf: ipaURL), as: UTF8.self
        )
        XCTAssertTrue(ipaText.contains("Payload/Demo.app/Info.plist"))
        XCTAssertTrue(ipaText.contains("Payload/Demo.app/Demo"))

        let zipURL = try ProductArchiveExporter.exportArchiveZip(
            archive, to: exportDirectory
        )
        XCTAssertTrue(zipURL.lastPathComponent.hasSuffix(".xcarchive.zip"))
        let zipText = String(
            decoding: try Data(contentsOf: zipURL), as: UTF8.self
        )
        XCTAssertTrue(zipText.contains(
            "\(archive.fileName)/Info.plist"
        ))
        XCTAssertTrue(zipText.contains(
            "\(archive.fileName)/Products/Applications/Demo.app/Demo"
        ))

        let optionsURL = try ProductArchiveExporter.exportOptionsPlist(
            ArchiveExportOptions(
                method: .adHoc,
                teamIdentifier: "TEAM123456",
                bundleIdentifier: "com.example.demo"
            ),
            to: exportDirectory
        )
        XCTAssertEqual(optionsURL.lastPathComponent, "ExportOptions.plist")
        XCTAssertTrue(
            try String(contentsOf: optionsURL, encoding: .utf8)
                .contains("ad-hoc")
        )
        // 同名导出避让，不覆盖。
        let secondOptions = try ProductArchiveExporter
            .exportOptionsPlist(
                ArchiveExportOptions(
                    bundleIdentifier: "com.example.demo"
                ),
                to: exportDirectory
            )
        XCTAssertEqual(
            secondOptions.lastPathComponent, "ExportOptions-2.plist"
        )
    }

    func testArchiveExportFailuresAreHonest() throws {
        let root = try temporaryDirectory()
        XCTAssertThrowsError(
            try ProductArchiveExporter.createArchive(
                appBundleURL: root.appendingPathComponent("Nope.app"),
                projectName: "Demo",
                schemeName: "Demo",
                configuration: .release,
                optimization: .speed,
                destination: "我的 iPhone",
                isSigned: false,
                teamIdentifier: nil,
                backendName: "FakeBackend",
                into: root
            )
        ) { error in
            XCTAssertTrue(
                (error as? ProductArchiveError)?.errorDescription?
                    .contains("不生成空归档") == true
            )
        }

        // 空 .xcarchive（无 .app）导出 IPA 必须报错，不产空包。
        let emptyArchiveURL = root.appendingPathComponent(
            "Empty.xcarchive", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: emptyArchiveURL, withIntermediateDirectories: true
        )
        let empty = ProductArchiveExporter.artifact(at: emptyArchiveURL)
        XCTAssertNil(empty.appName)
        XCTAssertNil(empty.isSigned)
        XCTAssertThrowsError(
            try ProductArchiveExporter.exportIPA(
                from: empty, to: root
            )
        )
    }

    // MARK: - BuildCoordinator Archive 流水线

    func testArchiveBuildWithFakeBackendProducesXcarchive() async throws {
        let root = try temporaryDirectory()
        let coordinator = BuildCoordinator(
            backend: ArchiveFakeBackend(),
            buildsRoot: root
        )
        var scheme = MiniXcodeScheme(name: "Demo")
        scheme.runConfiguration = .debug
        scheme.archiveConfiguration = .release
        scheme.optimization = .none
        await coordinator.build(BuildInput(
            project: sampleProject(),
            slots: readySlots(),
            slotRootURL: root,
            signingIdentity: SigningIdentity(
                teamIdentifier: "TEAM123456"
            ),
            optimization: BuildPurpose.archive.optimization(in: scheme),
            scheme: scheme,
            purpose: .archive
        ))

        let record = try XCTUnwrap(coordinator.lastRecord)
        XCTAssertTrue(
            record.succeeded,
            "失败原因：\(record.failureMessage ?? "无")"
        )
        XCTAssertEqual(record.purpose, .archive)
        XCTAssertNotNil(record.archiveRelativePath)
        XCTAssertNotNil(coordinator.lastArchiveURL)
        XCTAssertEqual(coordinator.archives.count, 1)
        XCTAssertEqual(
            coordinator.archives.first?.bundleIdentifier,
            "com.example.demo"
        )
        XCTAssertEqual(coordinator.archives.first?.isSigned, true)
        // Archive 配置 Release：swiftc 参数带 -O、不带 -DDEBUG。
        XCTAssertTrue(coordinator.plainTextLog.contains("-O"))
        XCTAssertFalse(coordinator.plainTextLog.contains("-DDEBUG"))
        XCTAssertTrue(
            coordinator.logEntries.contains { $0.stage == "Archive" }
        )

        // 从协调器导出归档 IPA。
        let archive = try XCTUnwrap(coordinator.archives.first)
        let exportDirectory = try temporaryDirectory()
        let ipaURL = try coordinator.exportArchiveIPA(
            archive, to: exportDirectory
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: ipaURL.path))
        try coordinator.deleteArchive(archive)
        XCTAssertTrue(coordinator.archives.isEmpty)
    }

    func testSimulatorDestinationBuildFailsHonestly() async throws {
        let root = try temporaryDirectory()
        let coordinator = BuildCoordinator(
            backend: ArchiveFakeBackend(),
            buildsRoot: root
        )
        var scheme = MiniXcodeScheme(name: "Demo")
        scheme.destination = "模拟器"
        await coordinator.build(BuildInput(
            project: sampleProject(),
            slots: readySlots(),
            slotRootURL: root,
            allowUnsignedIPA: true,
            scheme: scheme,
            purpose: .archive
        ))
        let record = try XCTUnwrap(coordinator.lastRecord)
        XCTAssertFalse(record.succeeded)
        XCTAssertTrue(
            record.failureMessage?.contains("模拟器目标暂不支持") == true,
            "失败原因应明说模拟器暂不支持：\(record.failureMessage ?? "nil")"
        )
        XCTAssertTrue(coordinator.artifacts.isEmpty)
        XCTAssertTrue(coordinator.archives.isEmpty)
        XCTAssertNil(coordinator.lastArchiveURL)
    }

    func testArchiveWithoutBackendFailsHonestly() async throws {
        let root = try temporaryDirectory()
        let coordinator = BuildCoordinator(buildsRoot: root)
        let scheme = MiniXcodeScheme(name: "Demo")
        await coordinator.build(BuildInput(
            project: sampleProject(),
            slots: readySlots(),
            slotRootURL: root,
            signingIdentity: SigningIdentity(
                teamIdentifier: "TEAM123456"
            ),
            optimization: BuildPurpose.archive.optimization(in: scheme),
            scheme: scheme,
            purpose: .archive
        ))
        let record = try XCTUnwrap(coordinator.lastRecord)
        XCTAssertFalse(record.succeeded)
        XCTAssertEqual(record.purpose, .archive)
        XCTAssertNil(record.archiveRelativePath)
        XCTAssertTrue(coordinator.archives.isEmpty, "后端未接入不能有假归档")
    }

    func testLegacyBuildRecordDecodesWithoutPurpose() throws {
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "projectName": "Demo",
          "backendName": "FakeBackend",
          "startedAt": "2026-12-28T00:00:00Z",
          "succeeded": true,
          "diagnostics": [],
          "logEntries": [],
          "ipaRelativePath": "Demo/Output/Demo.ipa",
          "isSigned": false
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(
            BuildRecord.self, from: Data(json.utf8)
        )
        XCTAssertEqual(record.purpose, .run)
        XCTAssertNil(record.archiveRelativePath)
        XCTAssertEqual(record.ipaRelativePath, "Demo/Output/Demo.ipa")
    }

    // MARK: - 命令面板登记

    func testDestinationAndArchiveCommandsRegistered() {
        var context = MXCommandContext()
        context.isWorkspace = true
        context.hasProject = true
        context.isBuildIdle = true

        let destination = MXCommandRegistry.command(for: .openDestination)
        XCTAssertNotNil(destination)
        XCTAssertTrue(destination?.isAvailable(in: context) == true)
        XCTAssertTrue(
            MXCommandRegistry.search(query: "模拟器", context: context)
                .contains { $0.id == .openDestination }
        )

        let archive = MXCommandRegistry.command(for: .archive)
        XCTAssertNotNil(archive)
        XCTAssertTrue(archive?.isAvailable(in: context) == true)
        XCTAssertTrue(
            MXCommandRegistry.search(query: "归档", context: context)
                .contains { $0.id == .archive }
        )
        // 没项目时 Archive 置灰并说明原因，不点了没反应。
        context.hasProject = false
        XCTAssertEqual(
            archive?.unmetRequirement(in: context), .project
        )
    }
}

// MARK: - 假后端（只在测试里，产出真实文件走完整流水线）

private struct ArchiveFakeBackend: CompilerBackend {
    var name: String { "FakeBackend" }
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
        return CompileOutput(
            objectFiles: [objectURL], diagnostics: [],
            log: "fake swiftc ok"
        )
    }

    func link(
        _ request: CompileRequest,
        objectFiles: [URL],
        executableOutputURL: URL,
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws -> LinkOutput {
        try Data("fake-mach-o".utf8).write(to: executableOutputURL)
        return LinkOutput(executableURL: executableOutputURL, log: "fake ld ok")
    }

    func sign(
        appBundleURL: URL,
        identity: SigningIdentity,
        entitlements: [String: PlistValue],
        progress: @escaping @Sendable (CompilerProgress) -> Void
    ) async throws {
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
