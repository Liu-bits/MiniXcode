import SwiftUI
import XCTest
@testable import MiniXcode

/// Necessary functional tests: settings persistence, diagnostic summary,
/// and the build coordinator wired to CompilerPipeline (honest failure
/// without a backend, real IPA with a fake backend, diagnostics kept
/// on compile failure, export without overwriting).
final class BuildAndSettingsTests: XCTestCase {

    // MARK: - Helpers

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiniXcodeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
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
                ProjectFile(relativePath: "DemoApp.swift", content: "import SwiftUI\n"),
                ProjectFile(relativePath: "Views/ContentView.swift", content: "struct ContentView {}\n"),
                ProjectFile(relativePath: "Assets/logo.png", content: "not-a-real-png"),
                ProjectFile(relativePath: "README.md", content: "# Demo\n"),
            ]
        )
    }

    // MARK: - Settings

    func testSettingsPersistAndClamp() throws {
        let suiteName = "MiniXcodeTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.appearance, .system)
        XCTAssertEqual(settings.language, .system)
        XCTAssertEqual(settings.editorFontSize, AppSettings.defaultEditorFontSize)

        settings.appearance = .dark
        settings.language = .english
        settings.editorFontSize = 99
        XCTAssertEqual(settings.editorFontSize, AppSettings.editorFontSizeRange.upperBound)
        settings.editorFontSize = 1
        XCTAssertEqual(settings.editorFontSize, AppSettings.editorFontSizeRange.lowerBound)
        settings.editorFontSize = 15

        // 新实例从同一 defaults 恢复
        let restored = AppSettings(defaults: defaults)
        XCTAssertEqual(restored.appearance, .dark)
        XCTAssertEqual(restored.language, .english)
        XCTAssertEqual(restored.editorFontSize, 15)
        XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages"), ["en"])

        restored.resetToDefaults()
        XCTAssertEqual(restored.appearance, .system)
        XCTAssertEqual(restored.language, .system)
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?["AppleLanguages"])
    }

    func testSettingsLanguageAndAppearanceMapping() {
        XCTAssertNil(MXAppearance.system.colorScheme)
        XCTAssertEqual(MXAppearance.light.colorScheme, .light)
        XCTAssertEqual(MXAppearance.dark.colorScheme, .dark)

        XCTAssertEqual(MXLanguage.simplifiedChinese.resolvedIdentifier, "zh-Hans")
        XCTAssertTrue(MXLanguage.simplifiedChinese.isChinese)
        XCTAssertFalse(MXLanguage.english.isChinese)
        XCTAssertEqual(MXStrings(.english).t("构建", "Build"), "Build")
        XCTAssertEqual(MXStrings(.simplifiedChinese).t("构建", "Build"), "构建")

        // 13pt → 19 行高，与原固定行高一致
        let defaults = UserDefaults(suiteName: "MiniXcodeTests-\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.editorLineHeight, 19)
        settings.editorFontSize = 20
        XCTAssertEqual(settings.editorLineHeight, 29)
    }

    func testDynamicTypeScalesEditorFont() {
        // 默认档位不改变用户设置字号。
        XCTAssertEqual(
            MXTheme.scaledEditorFontSize(base: 13, dynamicTypeSize: .large),
            13, accuracy: 0.001
        )
        // 小档位缩小、辅助功能档位放大。
        XCTAssertLessThan(
            MXTheme.scaledEditorFontSize(base: 13, dynamicTypeSize: .xSmall),
            13
        )
        XCTAssertGreaterThan(
            MXTheme.scaledEditorFontSize(
                base: 13, dynamicTypeSize: .accessibility1
            ),
            13
        )
        // 系数封顶 2.2，AX5 不再继续放大（行号槽可用性）。
        XCTAssertEqual(
            MXTheme.scaledEditorFontSize(
                base: 13, dynamicTypeSize: .accessibility5
            ),
            13 * 2.2, accuracy: 0.001
        )
        // 系数随档位单调不减。
        let sizes: [DynamicTypeSize] = [
            .xSmall, .small, .medium, .large, .xLarge, .xxLarge,
            .xxxLarge, .accessibility1, .accessibility2,
            .accessibility3, .accessibility4, .accessibility5,
        ]
        let scales = sizes.map { MXTheme.dynamicTypeScale(for: $0) }
        XCTAssertEqual(scales, scales.sorted())
    }

    // MARK: - Diagnostics

    func testDiagnosticSummaryCountsAndSorting() {
        let diagnostics = [
            CompilerDiagnostic(severity: .warning, message: "w", filePath: "/x/B.swift", line: 3),
            CompilerDiagnostic(severity: .error, message: "e2", filePath: "/x/B.swift", line: 9),
            CompilerDiagnostic(severity: .note, message: "n"),
            CompilerDiagnostic(severity: .error, message: "e1", filePath: "/x/A.swift", line: 1),
        ]
        let summary = DiagnosticSummary(diagnostics: diagnostics)
        XCTAssertEqual(summary.errorCount, 2)
        XCTAssertEqual(summary.warningCount, 1)
        XCTAssertEqual(summary.noteCount, 1)
        XCTAssertEqual(
            DiagnosticSummary.sorted(diagnostics).map(\.message),
            ["e1", "e2", "w", "n"]
        )
    }

    func testDiagnosticsGroupByFileWithCountsAndOrder() {
        let diagnostics = [
            CompilerDiagnostic(severity: .warning, message: "w1", filePath: "/x/B.swift", line: 7),
            CompilerDiagnostic(severity: .error, message: "e1", filePath: "/x/A.swift", line: 9),
            CompilerDiagnostic(severity: .note, message: "n1"),
            CompilerDiagnostic(severity: .error, message: "e2", filePath: "/x/B.swift", line: 3),
        ]
        let groups = DiagnosticFileGroup.groupedByFile(diagnostics)
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].filePath, "/x/B.swift")
        XCTAssertEqual(groups[0].fileName, "B.swift")
        XCTAssertEqual(groups[0].counts.errorCount, 1)
        XCTAssertEqual(groups[0].counts.warningCount, 1)
        XCTAssertEqual(groups[0].diagnostics.map(\.message), ["e2", "w1"])
        XCTAssertEqual(groups[1].filePath, "/x/A.swift")
        XCTAssertNil(groups[2].filePath)
        XCTAssertEqual(groups[2].diagnostics.map(\.message), ["n1"])
    }

    func testLogFilterByLevelAndSearch() {
        let entries = [
            BuildLogEntry(stage: "编译中", level: .info, message: "swiftc -Onone"),
            BuildLogEntry(stage: "编译中", level: .warning, message: "unused variable x"),
            BuildLogEntry(stage: "链接中", level: .error, message: "Undefined symbols: Foo"),
        ]
        XCTAssertEqual(
            BuildCoordinator.filteredLogEntries(entries, filter: .errors).map(\.message),
            ["Undefined symbols: Foo"]
        )
        XCTAssertEqual(
            BuildCoordinator.filteredLogEntries(entries, filter: .warnings).map(\.message),
            ["unused variable x"]
        )
        XCTAssertEqual(
            BuildCoordinator.filteredLogEntries(entries, searchText: "SWIFTC").map(\.message),
            ["swiftc -Onone"]
        )
        XCTAssertEqual(
            BuildCoordinator.filteredLogEntries(entries, searchText: "undefined foo").map(\.message),
            ["Undefined symbols: Foo"]
        )
        XCTAssertEqual(
            BuildCoordinator.filteredLogEntries(entries, searchText: "链接").map(\.message),
            ["Undefined symbols: Foo"]
        )
        XCTAssertTrue(
            BuildCoordinator.filteredLogEntries(entries, filter: .errors, searchText: "unused").isEmpty
        )
    }

    // MARK: - Build coordinator

    func testBuildWithoutBackendFailsHonestlyAndPersistsRecord() async throws {
        let root = try temporaryDirectory()
        let coordinator = BuildCoordinator(buildsRoot: root)
        await coordinator.build(BuildInput(
            project: sampleProject(),
            slots: readySlots(),
            slotRootURL: root,
            signingIdentity: SigningIdentity(teamIdentifier: "TEAM123456")
        ))

        XCTAssertFalse(coordinator.isBuilding)
        XCTAssertTrue(coordinator.artifacts.isEmpty, "后端未接入不能有假 IPA")
        XCTAssertNil(coordinator.lastIPAURL)
        let record = try XCTUnwrap(coordinator.lastRecord)
        XCTAssertFalse(record.succeeded)
        XCTAssertTrue(
            record.failureMessage?.contains("暂不支持本机编译") == true,
            "失败原因应说明暂不支持本机编译：\(record.failureMessage ?? "nil")"
        )
        XCTAssertTrue(coordinator.logEntries.contains { $0.stage == "编译中" })
        XCTAssertTrue(coordinator.plainTextLog.contains("swiftc"))

        // 记录落盘，新协调器能恢复诊断/日志
        let restored = BuildCoordinator(buildsRoot: root)
        XCTAssertEqual(restored.lastRecord?.id, record.id)
        XCTAssertEqual(restored.logEntries.count, coordinator.logEntries.count)
    }

    func testBuildWithMissingSlotsFailsAtValidation() async throws {
        let root = try temporaryDirectory()
        let coordinator = BuildCoordinator(buildsRoot: root)
        await coordinator.build(BuildInput(
            project: sampleProject(),
            slots: ArchiveSlotCatalog.defaultSlots(),
            slotRootURL: root,
            allowUnsignedIPA: true
        ))
        let record = try XCTUnwrap(coordinator.lastRecord)
        XCTAssertFalse(record.succeeded)
        XCTAssertTrue(
            record.failureMessage?.contains("工具链未就绪") == true,
            "应报工具链未就绪：\(record.failureMessage ?? "nil")"
        )
        XCTAssertTrue(coordinator.artifacts.isEmpty)
    }

    func testBuildWithFakeBackendProducesRealIPAAndExport() async throws {
        let root = try temporaryDirectory()
        let coordinator = BuildCoordinator(
            backend: FakeCompilerBackend(mode: .success),
            buildsRoot: root
        )
        await coordinator.build(BuildInput(
            project: sampleProject(),
            slots: readySlots(),
            slotRootURL: root,
            signingIdentity: SigningIdentity(teamIdentifier: "TEAM123456")
        ))

        let record = try XCTUnwrap(coordinator.lastRecord)
        XCTAssertTrue(record.succeeded, "失败原因：\(record.failureMessage ?? "无")")
        XCTAssertTrue(record.isSigned)
        // 假后端给的警告诊断要进诊断列表
        XCTAssertEqual(coordinator.diagnosticSummary.warningCount, 1)
        XCTAssertEqual(coordinator.diagnosticSummary.errorCount, 0)

        let ipaURL = try XCTUnwrap(coordinator.lastIPAURL)
        let ipaData = try Data(contentsOf: ipaURL)
        XCTAssertTrue(
            String(decoding: ipaData, as: UTF8.self)
                .contains("Payload/Demo.app/Info.plist"),
            "IPA 应是含 Payload/Demo.app 的真实 ZIP"
        )
        XCTAssertEqual(coordinator.artifacts.count, 1)

        // 导出到目录，同名不覆盖
        let exportDirectory = try temporaryDirectory()
        let artifact = try XCTUnwrap(coordinator.artifacts.first)
        let first = try coordinator.exportIPA(artifact, to: exportDirectory)
        let second = try coordinator.exportIPA(artifact, to: exportDirectory)
        XCTAssertEqual(first.lastPathComponent, "Demo.ipa")
        XCTAssertEqual(second.lastPathComponent, "Demo-2.ipa")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))

        // 删除产物后扫描为空（导出副本在构建根目录之外，不被扫描）
        try coordinator.deleteArtifact(artifact)
        XCTAssertTrue(coordinator.artifacts.isEmpty)
    }

    func testCompileErrorDiagnosticsSurviveFailure() async throws {
        let root = try temporaryDirectory()
        let coordinator = BuildCoordinator(
            backend: FakeCompilerBackend(mode: .compileError),
            buildsRoot: root
        )
        await coordinator.build(BuildInput(
            project: sampleProject(),
            slots: readySlots(),
            slotRootURL: root,
            allowUnsignedIPA: true
        ))

        let record = try XCTUnwrap(coordinator.lastRecord)
        XCTAssertFalse(record.succeeded)
        XCTAssertEqual(coordinator.diagnosticSummary.errorCount, 1)
        let diagnostic = try XCTUnwrap(coordinator.diagnostics.first)
        XCTAssertEqual(diagnostic.line, 2)
        XCTAssertTrue(diagnostic.filePath?.hasSuffix("ContentView.swift") == true)
        XCTAssertTrue(coordinator.artifacts.isEmpty)
    }

    func testMaterializeSplitsSourcesResourcesAndIgnored() throws {
        let root = try temporaryDirectory()
        let directory = root.appendingPathComponent("Sources", isDirectory: true)
        let result = try BuildCoordinator.materialize(
            project: sampleProject(), into: directory
        )
        XCTAssertEqual(result.sources.count, 2)
        XCTAssertEqual(result.resources.count, 1)
        XCTAssertEqual(result.ignoredCount, 1, "README.md 不参与构建")
        for source in result.sources {
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.url.path))
        }
        XCTAssertEqual(BuildCoordinator.directoryName(for: "My App!"), "My_App")
        XCTAssertEqual(BuildCoordinator.directoryName(for: "!!!"), "App")
    }
}

// MARK: - 假后端（只在测试里，产出真实文件走完整流水线）

private struct FakeCompilerBackend: CompilerBackend {
    enum Mode { case success, compileError }
    let mode: Mode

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
        progress(CompilerProgress(stageDescription: "编译中", fraction: 0.5))
        switch mode {
        case .success:
            let objectURL = objectOutputDirectory.appendingPathComponent("Demo.o")
            try Data("fake-object".utf8).write(to: objectURL)
            return CompileOutput(
                objectFiles: [objectURL],
                diagnostics: [CompilerDiagnostic(
                    severity: .warning,
                    message: "unused variable",
                    filePath: request.sources.first?.url.path,
                    line: 1, column: 5
                )],
                log: "fake swiftc ok"
            )
        case .compileError:
            let source = request.sources.first {
                $0.relativePath.hasSuffix("ContentView.swift")
            }
            return CompileOutput(
                objectFiles: [],
                diagnostics: [CompilerDiagnostic(
                    severity: .error,
                    message: "cannot find 'x' in scope",
                    filePath: source?.url.path,
                    line: 2, column: 9
                )],
                log: ""
            )
        }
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
