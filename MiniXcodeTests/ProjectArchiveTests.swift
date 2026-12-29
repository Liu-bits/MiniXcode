import XCTest
@testable import MiniXcode

/// 项目 ZIP 导出/导入功能测试：往返还原、外部 ZIP 形态
/// （GitHub 源码包 / data descriptor / ZIP64 / 注释）、
/// 路径穿越与 zip 炸弹防护、损坏整体报错、Workspace 集成、
/// 命令面板登记。夹具 ZIP 按 ZIP 规范逐字节手搭，不依赖
/// 被测写入器自证。
final class ProjectArchiveTests: XCTestCase {

    // MARK: - 夹具 ZIP 搭建

    private struct FixtureEntry {
        var name: String
        var data: Data
        var method: UInt16 = 0
        var flags: UInt16 = 0x0800
        var crcOverride: UInt32?
        var externalAttributes: UInt32 = 0o100644 << 16
        var dataDescriptor = false
        var zip64 = false
    }

    private func makeZip(
        _ entries: [FixtureEntry],
        comment: String = "",
        zip64End: Bool = false
    ) -> Data {
        var output = Data()
        var central = Data()
        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            let payload: Data
            if entry.method == 8 {
                payload = ZipDeflate.compress(entry.data) ?? entry.data
            } else {
                payload = entry.data
            }
            let crc = entry.crcOverride ?? CRC32.checksum(of: entry.data)
            var flags = entry.flags
            if entry.dataDescriptor { flags |= 0x0008 }
            let localOffset = output.count

            var local = Data()
            local.appendFixtureUInt32(0x0403_4B50)
            local.appendFixtureUInt16(entry.zip64 ? 45 : 20)
            local.appendFixtureUInt16(flags)
            local.appendFixtureUInt16(entry.method)
            local.appendFixtureUInt16(0)
            local.appendFixtureUInt16(0x21)
            if entry.dataDescriptor {
                local.appendFixtureUInt32(0)
                local.appendFixtureUInt32(0)
                local.appendFixtureUInt32(0)
            } else if entry.zip64 {
                local.appendFixtureUInt32(crc)
                local.appendFixtureUInt32(0xFFFF_FFFF)
                local.appendFixtureUInt32(0xFFFF_FFFF)
            } else {
                local.appendFixtureUInt32(crc)
                local.appendFixtureUInt32(UInt32(payload.count))
                local.appendFixtureUInt32(UInt32(entry.data.count))
            }
            local.appendFixtureUInt16(UInt16(nameBytes.count))
            local.appendFixtureUInt16(0)
            local.append(nameBytes)
            output.append(local)
            output.append(payload)
            if entry.dataDescriptor {
                var descriptor = Data()
                descriptor.appendFixtureUInt32(0x0807_4B50)
                descriptor.appendFixtureUInt32(crc)
                descriptor.appendFixtureUInt32(UInt32(payload.count))
                descriptor.appendFixtureUInt32(UInt32(entry.data.count))
                output.append(descriptor)
            }

            var extra = Data()
            if entry.zip64 {
                extra.appendFixtureUInt16(0x0001)
                extra.appendFixtureUInt16(24)
                extra.appendFixtureUInt64(UInt64(entry.data.count))
                extra.appendFixtureUInt64(UInt64(payload.count))
                extra.appendFixtureUInt64(UInt64(localOffset))
            }
            var record = Data()
            record.appendFixtureUInt32(0x0201_4B50)
            record.appendFixtureUInt16(entry.zip64 ? 45 : 20)
            record.appendFixtureUInt16(entry.zip64 ? 45 : 20)
            record.appendFixtureUInt16(flags)
            record.appendFixtureUInt16(entry.method)
            record.appendFixtureUInt16(0)
            record.appendFixtureUInt16(0x21)
            record.appendFixtureUInt32(crc)
            record.appendFixtureUInt32(
                entry.zip64 ? 0xFFFF_FFFF : UInt32(payload.count)
            )
            record.appendFixtureUInt32(
                entry.zip64 ? 0xFFFF_FFFF : UInt32(entry.data.count)
            )
            record.appendFixtureUInt16(UInt16(nameBytes.count))
            record.appendFixtureUInt16(UInt16(extra.count))
            record.appendFixtureUInt16(0)
            record.appendFixtureUInt16(0)
            record.appendFixtureUInt16(0)
            record.appendFixtureUInt32(entry.externalAttributes)
            record.appendFixtureUInt32(
                entry.zip64 ? 0xFFFF_FFFF : UInt32(localOffset)
            )
            record.append(nameBytes)
            record.append(extra)
            central.append(record)
        }
        let centralOffset = output.count
        output.append(central)
        if zip64End {
            let recordOffset = output.count
            var record = Data()
            record.appendFixtureUInt32(0x0606_4B50)
            record.appendFixtureUInt64(44)
            record.appendFixtureUInt16(45)
            record.appendFixtureUInt16(45)
            record.appendFixtureUInt32(0)
            record.appendFixtureUInt32(0)
            record.appendFixtureUInt64(UInt64(entries.count))
            record.appendFixtureUInt64(UInt64(entries.count))
            record.appendFixtureUInt64(UInt64(central.count))
            record.appendFixtureUInt64(UInt64(centralOffset))
            output.append(record)
            var locator = Data()
            locator.appendFixtureUInt32(0x0706_4B50)
            locator.appendFixtureUInt32(0)
            locator.appendFixtureUInt64(UInt64(recordOffset))
            locator.appendFixtureUInt32(1)
            output.append(locator)
        }
        var end = Data()
        end.appendFixtureUInt32(0x0605_4B50)
        end.appendFixtureUInt16(0)
        end.appendFixtureUInt16(0)
        if zip64End {
            end.appendFixtureUInt16(0xFFFF)
            end.appendFixtureUInt16(0xFFFF)
            end.appendFixtureUInt32(0xFFFF_FFFF)
            end.appendFixtureUInt32(0xFFFF_FFFF)
        } else {
            end.appendFixtureUInt16(UInt16(entries.count))
            end.appendFixtureUInt16(UInt16(entries.count))
            end.appendFixtureUInt32(UInt32(central.count))
            end.appendFixtureUInt32(UInt32(centralOffset))
        }
        let commentBytes = Data(comment.utf8)
        end.appendFixtureUInt16(UInt16(commentBytes.count))
        end.append(commentBytes)
        output.append(end)
        return output
    }

    private func entry(
        _ name: String,
        _ text: String,
        method: UInt16 = 0
    ) -> FixtureEntry {
        FixtureEntry(name: name, data: Data(text.utf8), method: method)
    }

    // MARK: - CRC 与文件名

    func testCRC32KnownVector() {
        // CRC-32/IEEE 标准校验向量。
        XCTAssertEqual(
            CRC32.checksum(of: Data("123456789".utf8)), 0xCBF4_3926
        )
    }

    func testSuggestedFileNameSanitization() {
        XCTAssertEqual(
            ProjectArchiver.suggestedFileName(forProjectName: "My App"),
            "My App.zip"
        )
        XCTAssertEqual(
            ProjectArchiver.suggestedFileName(forProjectName: "a/b:c\\d"),
            "a-b-c-d.zip"
        )
        XCTAssertEqual(
            ProjectArchiver.suggestedFileName(forProjectName: "  "),
            "MiniXcodeProject.zip"
        )
        XCTAssertEqual(
            ProjectArchiver.suggestedFileName(forProjectName: ".hidden"),
            "hidden.zip"
        )
    }

    // MARK: - 导出 / 导入往返

    private func makeRoundTripProject() -> MiniXcodeProject {
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let mainScheme = MiniXcodeScheme(name: "我的 App")
        let releaseScheme = MiniXcodeScheme(
            name: "Release",
            runConfiguration: .release,
            archiveConfiguration: .release,
            launchArguments: [SchemeLaunchArgument(value: "--verbose")],
            environmentVariables: [
                SchemeEnvironmentVariable(name: "API_ENV", value: "prod")
            ]
        )
        return MiniXcodeProject(
            name: "我的 App",
            bundleIdentifier: "com.example.myapp",
            template: .swiftUIApp,
            minimumOSVersion: "17.0",
            createdAt: modified,
            modifiedAt: modified,
            files: [
                ProjectFile(
                    relativePath: "ContentView.swift",
                    content: String(
                        repeating: "import SwiftUI\n", count: 100
                    ),
                    modifiedAt: modified
                ),
                ProjectFile(
                    relativePath: "Views/Home.swift",
                    content: "struct Home {}\n",
                    modifiedAt: modified
                ),
                ProjectFile(
                    relativePath: "Localizable.xcstrings",
                    content: "{\"sourceLanguage\":\"en\",\"strings\":{}}",
                    modifiedAt: modified
                ),
                ProjectFile(
                    relativePath: "Assets.xcassets/Contents.json",
                    content: "{\"info\":{\"author\":\"xcode\",\"version\":1}}",
                    modifiedAt: modified
                ),
                ProjectFile(
                    relativePath: "Empty.txt",
                    content: "",
                    modifiedAt: modified
                ),
                ProjectFile(
                    relativePath: "README.md",
                    content: "# 我的 App\n你好，ZIP。\n",
                    modifiedAt: modified
                ),
            ],
            packageDependencies: [
                SPMPackageDependency(
                    url: "https://github.com/apple/swift-collections",
                    requirement: .upToNextMajor(from: "1.0.0"),
                    products: ["Collections"]
                )
            ],
            schemes: [mainScheme, releaseScheme],
            selectedSchemeID: releaseScheme.id
        )
    }

    func testExportImportRoundTrip() throws {
        let project = makeRoundTripProject()
        let exported = try ProjectArchiver.export(
            project: project,
            now: Date(timeIntervalSince1970: 1_700_100_000)
        )
        XCTAssertEqual(exported.fileName, "我的 App.zip")
        XCTAssertEqual(exported.fileCount, project.files.count)
        XCTAssertEqual(exported.skippedCount, 0)

        let imported = try ProjectArchiver.importProject(
            data: exported.data, fileName: exported.fileName
        )
        XCTAssertEqual(imported.name, "我的 App")
        XCTAssertEqual(imported.bundleIdentifier, "com.example.myapp")
        XCTAssertEqual(imported.minimumOSVersion, "17.0")
        XCTAssertEqual(imported.template, .swiftUIApp)
        XCTAssertTrue(imported.manifestUsed)
        XCTAssertFalse(imported.manifestIgnored)
        XCTAssertEqual(imported.strippedRootFolder, "我的 App")
        XCTAssertEqual(imported.skipped.total, 0)
        // 元数据文件本身不进项目文件。
        XCTAssertFalse(imported.files.contains {
            $0.relativePath == ProjectArchiver.manifestRelativePath
        })
        let originalByPath = Dictionary(
            uniqueKeysWithValues: project.files.map {
                ($0.relativePath, $0.content)
            }
        )
        let importedByPath = Dictionary(
            uniqueKeysWithValues: imported.files.map {
                ($0.relativePath, $0.content)
            }
        )
        XCTAssertEqual(importedByPath, originalByPath)
        // 文件修改时间经 DOS 时间戳往返（2 秒精度，UTC）。
        XCTAssertEqual(
            imported.files.first {
                $0.relativePath == "ContentView.swift"
            }?.modifiedAt,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        // 依赖与 Scheme 还原，id 换新不串台。
        XCTAssertEqual(imported.packageDependencies.count, 1)
        XCTAssertEqual(
            imported.packageDependencies.first?.products, ["Collections"]
        )
        XCTAssertNotEqual(
            imported.packageDependencies.first?.id,
            project.packageDependencies.first?.id
        )
        XCTAssertEqual(
            imported.schemes.map(\.name), ["我的 App", "Release"]
        )
        XCTAssertEqual(
            imported.schemes.last?.environmentVariables.first?.value,
            "prod"
        )
        XCTAssertEqual(
            imported.schemes.last?.launchArguments.first?.value,
            "--verbose"
        )
        let selected = imported.schemes.first {
            $0.id == imported.selectedSchemeID
        }
        XCTAssertEqual(selected?.name, "Release")
        XCTAssertNotEqual(selected?.id, project.selectedSchemeID)
        XCTAssertTrue(imported.summary.contains("6 个文件"))
    }

    func testExportStructureCompressionAndDeterminism() throws {
        let project = makeRoundTripProject()
        let now = Date(timeIntervalSince1970: 1_700_100_000)
        let first = try ProjectArchiver.export(project: project, now: now)
        let second = try ProjectArchiver.export(project: project, now: now)
        XCTAssertEqual(first.data, second.data)

        let entries = try ZipReader.readCentralDirectory(
            data: first.data, maxEntries: 5000
        )
        let byName = Dictionary(
            uniqueKeysWithValues: entries.map { ($0.name, $0) }
        )
        XCTAssertNotNil(byName["我的 App/"])
        XCTAssertNotNil(byName["我的 App/Views/"])
        XCTAssertNotNil(
            byName["我的 App/\(ProjectArchiver.manifestRelativePath)"]
        )
        // 重复内容走 DEFLATE 且真压小；空文件 stored。
        let contentView = try XCTUnwrap(
            byName["我的 App/ContentView.swift"]
        )
        XCTAssertEqual(contentView.method, 8)
        XCTAssertLessThan(
            contentView.compressedSize, contentView.uncompressedSize
        )
        XCTAssertEqual(byName["我的 App/Empty.txt"]?.method, 0)
        // 每个条目都能提取且 CRC 通过。
        for entry in entries where !entry.isDirectory {
            _ = try ZipReader.extract(entry: entry, from: first.data)
        }
    }

    func testExportSkipsUnsafeAndManifestCollision() throws {
        let project = MiniXcodeProject(
            name: "App",
            bundleIdentifier: "com.example.app",
            template: .blank,
            files: [
                ProjectFile(relativePath: "main.swift", content: "print(1)"),
                ProjectFile(
                    relativePath: "../evil.swift", content: "evil"
                ),
                ProjectFile(
                    relativePath: ProjectArchiver.manifestRelativePath,
                    content: "{}"
                ),
            ]
        )
        let exported = try ProjectArchiver.export(project: project)
        XCTAssertEqual(exported.fileCount, 1)
        XCTAssertEqual(exported.skippedCount, 2)
        let imported = try ProjectArchiver.importProject(
            data: exported.data, fileName: exported.fileName
        )
        XCTAssertEqual(imported.files.map(\.relativePath), ["main.swift"])
        XCTAssertTrue(imported.manifestUsed)
        XCTAssertEqual(imported.name, "App")
    }

    func testExportEmptyProjectFails() {
        let project = MiniXcodeProject(
            name: "Empty",
            bundleIdentifier: "com.example.empty",
            template: .blank,
            files: []
        )
        XCTAssertThrowsError(
            try ProjectArchiver.export(project: project)
        ) { error in
            guard case ProjectArchiveError.exportFailed = error else {
                return XCTFail("expected exportFailed, got \(error)")
            }
        }
    }

    // MARK: - 外部 ZIP 形态

    func testImportGitHubStyleZip() throws {
        let data = makeZip([
            entry(
                "PocketCommit-main/README.md",
                String(repeating: "hello zip\n", count: 50),
                method: 8
            ),
            entry(
                "PocketCommit-main/Sources/App.swift",
                "import SwiftUI\nstruct App {}\n",
                method: 8
            ),
            entry(
                "PocketCommit-main/Localizable.xcstrings",
                "{\"sourceLanguage\":\"en\",\"strings\":{}}"
            ),
            entry("PocketCommit-main/.gitignore", ".build/\n"),
            entry("PocketCommit-main/.git/config", "[core]\n"),
            entry("PocketCommit-main/.DS_Store", "junk"),
            entry("__MACOSX/._README.md", "junk"),
            FixtureEntry(
                name: "PocketCommit-main/icon.png",
                data: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0, 0])
            ),
        ], comment: "created by test")
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "PocketCommit-main.zip"
        )
        XCTAssertEqual(imported.name, "PocketCommit-main")
        XCTAssertEqual(imported.strippedRootFolder, "PocketCommit-main")
        XCTAssertFalse(imported.manifestUsed)
        XCTAssertEqual(
            Set(imported.files.map(\.relativePath)),
            ["README.md", "Sources/App.swift",
             "Localizable.xcstrings", ".gitignore"]
        )
        XCTAssertEqual(imported.skipped.ignored, 3)
        XCTAssertEqual(imported.skipped.binary, 1)
        XCTAssertEqual(
            imported.bundleIdentifier, "com.minixcode.pocketcommitmain"
        )
        XCTAssertTrue(imported.summary.contains("跳过 4 个"))
    }

    func testImportNoRootFolderUsesFileName() throws {
        let data = makeZip([
            entry("ContentView.swift", "struct ContentView {}"),
            entry("README.md", "# Hi"),
        ])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "MyCoolApp.zip"
        )
        XCTAssertEqual(imported.name, "MyCoolApp")
        XCTAssertNil(imported.strippedRootFolder)
        XCTAssertEqual(imported.files.count, 2)
    }

    func testImportInfoPlistMetadata() throws {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>CFBundleDisplayName</key><string>PlistApp</string>
        <key>CFBundleIdentifier</key><string>com.example.plist</string>
        <key>MinimumOSVersion</key><string>17.0</string>
        </dict></plist>
        """
        let data = makeZip([
            entry("Info.plist", plist),
            entry("ContentView.swift", "struct ContentView {}"),
        ])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "archive.zip"
        )
        XCTAssertEqual(imported.name, "PlistApp")
        XCTAssertEqual(imported.bundleIdentifier, "com.example.plist")
        XCTAssertEqual(imported.minimumOSVersion, "17.0")
    }

    func testImportInfoPlistVariableBundleIDIgnored() throws {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key>
        <string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
        </dict></plist>
        """
        let data = makeZip([
            entry("Info.plist", plist),
            entry("main.swift", "print(1)"),
        ])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "VarApp.zip"
        )
        XCTAssertEqual(imported.bundleIdentifier, "com.minixcode.varapp")
        XCTAssertEqual(imported.minimumOSVersion, "16.0")
    }

    func testImportDataDescriptorZip() throws {
        var descriptorEntry = entry(
            "App/main.swift",
            String(repeating: "print(\"hi\")\n", count: 30),
            method: 8
        )
        descriptorEntry.dataDescriptor = true
        let data = makeZip([descriptorEntry])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "App.zip"
        )
        XCTAssertEqual(imported.files.map(\.relativePath), ["main.swift"])
        XCTAssertTrue(
            imported.files.first?.content.hasPrefix("print") == true
        )
    }

    func testImportZip64() throws {
        var zip64Entry = entry("App/main.swift", "print(64)")
        zip64Entry.zip64 = true
        let data = makeZip([zip64Entry], zip64End: true)
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "App.zip"
        )
        XCTAssertEqual(imported.files.first?.content, "print(64)")
    }

    // MARK: - 安全与损坏

    func testImportPathTraversalSkipped() throws {
        let data = makeZip([
            entry("../evil.swift", "evil"),
            entry("/abs.swift", "evil"),
            entry("App/../../evil2.swift", "evil"),
            entry("..\\evil3.swift", "evil"),
            entry("C:\\evil4.swift", "evil"),
            entry("App/good.swift", "good"),
        ])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "App.zip"
        )
        XCTAssertEqual(imported.files.map(\.relativePath), ["good.swift"])
        XCTAssertEqual(imported.skipped.unsafePath, 5)
    }

    func testImportDuplicatesSkipped() throws {
        let data = makeZip([
            entry("App/A.swift", "first"),
            entry("App/a.swift", "second"),
            entry("App/A.swift", "third"),
        ])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "App.zip"
        )
        XCTAssertEqual(imported.files.count, 1)
        XCTAssertEqual(imported.files.first?.content, "first")
        XCTAssertEqual(imported.skipped.duplicate, 2)
    }

    func testImportBinaryAndUTF16Strings() throws {
        let stringsData = try XCTUnwrap(
            "\"hello\" = \"你好\";".data(using: .utf16)
        )
        let data = makeZip([
            FixtureEntry(
                name: "App/icon.png",
                data: Data([0x89, 0x50, 0x4E, 0x47, 0, 1, 2])
            ),
            FixtureEntry(
                name: "App/bad.txt",
                data: Data([0xC3, 0x28, 0xC3, 0x28])
            ),
            FixtureEntry(
                name: "App/zh-Hans.lproj/Localizable.strings",
                data: stringsData
            ),
            entry("App/main.swift", "print(1)"),
        ])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "App.zip"
        )
        XCTAssertEqual(imported.skipped.binary, 2)
        let strings = try XCTUnwrap(imported.files.first {
            $0.relativePath.hasSuffix("Localizable.strings")
        })
        XCTAssertTrue(strings.content.contains("你好"))
        XCTAssertFalse(strings.content.contains("\0"))
    }

    func testImportUnsupportedEncryptedSymlinkSkipped() throws {
        var unsupported = entry("App/archive.bz2.txt", "data")
        unsupported.method = 12
        var encrypted = entry("App/secret.swift", "secret")
        encrypted.flags = 0x0801
        var symlink = entry("App/link.swift", "main.swift")
        symlink.externalAttributes = 0o120777 << 16
        let data = makeZip([
            unsupported, encrypted, symlink,
            entry("App/main.swift", "print(1)"),
        ])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "App.zip"
        )
        XCTAssertEqual(imported.files.map(\.relativePath), ["main.swift"])
        XCTAssertEqual(imported.skipped.unsupportedMethod, 1)
        XCTAssertEqual(imported.skipped.encrypted, 1)
        XCTAssertEqual(imported.skipped.symlink, 1)
    }

    func testImportOnlyUnsupportedFails() {
        var unsupported = entry("App/data.txt", "data")
        unsupported.method = 12
        let data = makeZip([unsupported])
        XCTAssertThrowsError(
            try ProjectArchiver.importProject(
                data: data, fileName: "App.zip"
            )
        ) { error in
            XCTAssertEqual(
                error as? ProjectArchiveError,
                .noTextFiles(skipped: 1)
            )
        }
    }

    func testImportCorruptCRCFailsWholeImport() {
        var bad = entry("App/bad.swift", "bad")
        bad.crcOverride = 0xDEAD_BEEF
        let data = makeZip([entry("App/good.swift", "good"), bad])
        XCTAssertThrowsError(
            try ProjectArchiver.importProject(
                data: data, fileName: "App.zip"
            )
        ) { error in
            guard case ProjectArchiveError.corrupt = error else {
                return XCTFail("expected corrupt, got \(error)")
            }
        }
    }

    func testImportNotAZipEmptyAndTruncated() throws {
        XCTAssertThrowsError(
            try ProjectArchiver.importProject(
                data: Data("hello world, not a zip at all".utf8),
                fileName: "x.zip"
            )
        ) { error in
            XCTAssertEqual(error as? ProjectArchiveError, .notAZip)
        }
        XCTAssertThrowsError(
            try ProjectArchiver.importProject(
                data: makeZip([]), fileName: "empty.zip"
            )
        ) { error in
            XCTAssertEqual(error as? ProjectArchiveError, .emptyArchive)
        }
        let valid = makeZip([entry("App/main.swift", "print(1)")])
        XCTAssertThrowsError(
            try ProjectArchiver.importProject(
                data: valid.dropLast(10), fileName: "App.zip"
            )
        ) { error in
            XCTAssertTrue(error is ProjectArchiveError, "\(error)")
        }
    }

    func testImportLimits() throws {
        let data = makeZip([
            entry("a.txt", String(repeating: "a", count: 100)),
            entry("b.txt", String(repeating: "b", count: 100)),
            entry("c.txt", String(repeating: "c", count: 10)),
        ])
        var fileLimit = ProjectArchiveLimits()
        fileLimit.maxFileBytes = 50
        let byFile = try ProjectArchiver.importProject(
            data: data, fileName: "x.zip", limits: fileLimit
        )
        XCTAssertEqual(byFile.files.map(\.relativePath), ["c.txt"])
        XCTAssertEqual(byFile.skipped.overLimit, 2)

        var totalLimit = ProjectArchiveLimits()
        totalLimit.maxTotalBytes = 150
        let byTotal = try ProjectArchiver.importProject(
            data: data, fileName: "x.zip", limits: totalLimit
        )
        XCTAssertEqual(
            byTotal.files.map(\.relativePath), ["a.txt", "c.txt"]
        )
        XCTAssertEqual(byTotal.skipped.overLimit, 1)

        var countLimit = ProjectArchiveLimits()
        countLimit.maxFileCount = 1
        let byCount = try ProjectArchiver.importProject(
            data: data, fileName: "x.zip", limits: countLimit
        )
        XCTAssertEqual(byCount.files.map(\.relativePath), ["a.txt"])
        XCTAssertEqual(byCount.skipped.overLimit, 2)

        var entryLimit = ProjectArchiveLimits()
        entryLimit.maxEntries = 2
        XCTAssertThrowsError(
            try ProjectArchiver.importProject(
                data: data, fileName: "x.zip", limits: entryLimit
            )
        ) { error in
            guard case ProjectArchiveError.tooLarge = error else {
                return XCTFail("expected tooLarge, got \(error)")
            }
        }

        var archiveLimit = ProjectArchiveLimits()
        archiveLimit.maxArchiveBytes = 10
        XCTAssertThrowsError(
            try ProjectArchiver.importProject(
                data: data, fileName: "x.zip", limits: archiveLimit
            )
        ) { error in
            guard case ProjectArchiveError.tooLarge = error else {
                return XCTFail("expected tooLarge, got \(error)")
            }
        }
    }

    // MARK: - 元数据容错

    func testImportCorruptManifestIgnored() throws {
        let data = makeZip([
            entry("App/\(ProjectArchiver.manifestRelativePath)", "not json"),
            entry("App/main.swift", "print(1)"),
        ])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "whatever.zip"
        )
        XCTAssertFalse(imported.manifestUsed)
        XCTAssertTrue(imported.manifestIgnored)
        XCTAssertEqual(imported.name, "App")
        XCTAssertEqual(imported.files.map(\.relativePath), ["main.swift"])
        XCTAssertTrue(imported.summary.contains("按普通 ZIP 导入"))
    }

    func testImportManifestFiltersInvalidDepsAndSchemes() throws {
        let manifest = ProjectArchiveManifest(
            name: "MetaApp",
            bundleIdentifier: "com.example.meta",
            packageDependencies: [
                SPMPackageDependency(
                    url: "",
                    requirement: .upToNextMajor(from: "1.0.0")
                ),
                SPMPackageDependency(
                    url: "https://github.com/apple/swift-collections",
                    requirement: .upToNextMajor(from: "1.0.0"),
                    products: ["Collections"]
                ),
                SPMPackageDependency(
                    url: "git@github.com:apple/swift-collections.git",
                    requirement: .upToNextMajor(from: "1.1.0"),
                    products: ["Collections"]
                ),
            ],
            schemes: [
                MiniXcodeScheme(name: ""),
                MiniXcodeScheme(name: "Main"),
                MiniXcodeScheme(name: "main"),
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        let data = makeZip([
            FixtureEntry(
                name: "MetaApp/\(ProjectArchiver.manifestRelativePath)",
                data: manifestData
            ),
            entry("MetaApp/main.swift", "print(1)"),
        ])
        let imported = try ProjectArchiver.importProject(
            data: data, fileName: "MetaApp.zip"
        )
        XCTAssertTrue(imported.manifestUsed)
        XCTAssertEqual(imported.packageDependencies.count, 1)
        XCTAssertEqual(imported.schemes.map(\.name), ["Main"])
        XCTAssertEqual(
            imported.selectedSchemeID, imported.schemes.first?.id
        )
    }

    // MARK: - Workspace 集成

    private func makeWorkspace() -> (WorkspaceStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "MiniXcodeTests-\(UUID().uuidString)", isDirectory: true
            )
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
        return (workspace, directory)
    }

    func testWorkspaceExportIncludesUnsavedEditsAndImportSelects()
        throws {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertTrue(workspace.createProject(
            name: "Alpha", template: .swiftUIApp
        ))
        let alphaID = try XCTUnwrap(workspace.currentProject?.id)
        let node = try XCTUnwrap(workspace.allFiles.first {
            $0.relativePath == "ContentView.swift"
        })
        node.content += "\n// unsaved edit marker\n"
        XCTAssertTrue(node.isDirty)

        let exported = try XCTUnwrap(
            workspace.makeProjectZip(projectID: alphaID)
        )
        XCTAssertEqual(exported.fileName, "Alpha.zip")
        XCTAssertFalse(node.isDirty)

        XCTAssertTrue(workspace.importProjectZip(
            data: exported.data, fileName: exported.fileName
        ))
        // 同名避让 + 自动选中新项目 + 未保存编辑在包里。
        XCTAssertEqual(workspace.currentProject?.name, "Alpha (2)")
        XCTAssertNotEqual(workspace.currentProject?.id, alphaID)
        let importedContent = try XCTUnwrap(
            workspace.currentProject?.file(
                atPath: "ContentView.swift"
            )?.content
        )
        XCTAssertTrue(importedContent.contains("unsaved edit marker"))
        XCTAssertEqual(workspace.zipImportState, .idle)

        // 再导入一次继续加序号，文件 id 不与已有项目串台。
        let firstImportFileIDs = Set(
            workspace.currentProject?.files.map(\.id) ?? []
        )
        XCTAssertTrue(workspace.importProjectZip(
            data: exported.data, fileName: exported.fileName
        ))
        XCTAssertEqual(workspace.currentProject?.name, "Alpha (3)")
        let secondImportFileIDs = Set(
            workspace.currentProject?.files.map(\.id) ?? []
        )
        XCTAssertTrue(
            firstImportFileIDs.isDisjoint(with: secondImportFileIDs)
        )
        XCTAssertEqual(workspace.projectStore.projects.count, 3)
    }

    func testWorkspaceImportInvalidZipLeavesProjectsUnchanged() throws {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertTrue(workspace.createProject(
            name: "Alpha", template: .blank
        ))
        let countBefore = workspace.projectStore.projects.count
        XCTAssertFalse(workspace.importProjectZip(
            data: Data("not a zip, definitely not".utf8),
            fileName: "bad.zip"
        ))
        XCTAssertEqual(workspace.projectStore.projects.count, countBefore)
        XCTAssertEqual(workspace.currentProject?.name, "Alpha")
        XCTAssertNotNil(workspace.lastError)
        guard case .failed = workspace.zipImportState else {
            return XCTFail(
                "expected failed state, got \(workspace.zipImportState)"
            )
        }
    }

    func testWorkspaceExportMissingProjectFails() throws {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(workspace.makeProjectZip(projectID: UUID()))
        XCTAssertNotNil(workspace.lastError)
    }

    // MARK: - 命令面板

    func testZipCommandsRegisteredAndAvailability() {
        var workspaceContext = MXCommandContext()
        workspaceContext.isWorkspace = true
        workspaceContext.hasProject = true
        for id in [MXCommandID.exportProjectZip, .importProjectZip] {
            let command = MXCommandRegistry.command(for: id)
            XCTAssertNotNil(command, "\(id) 未登记")
            XCTAssertEqual(
                command?.isAvailable(in: workspaceContext), true,
                "\(id) 在工作区应可用"
            )
            // 单文件窗口上下文（非工作区）：置灰并说明原因。
            let fileWindowContext = MXCommandContext()
            XCTAssertEqual(
                command?.isAvailable(in: fileWindowContext), false
            )
            XCTAssertEqual(
                command?.unmetRequirement(in: fileWindowContext),
                .workspace
            )
        }
        // 没项目时导出置灰（原因：还没有项目），导入仍可用。
        var noProject = MXCommandContext()
        noProject.isWorkspace = true
        XCTAssertEqual(
            MXCommandRegistry.command(for: .exportProjectZip)?
                .unmetRequirement(in: noProject),
            .project
        )
        XCTAssertEqual(
            MXCommandRegistry.command(for: .importProjectZip)?
                .isAvailable(in: noProject),
            true
        )
        let found = MXCommandRegistry.search(
            query: "zip", context: workspaceContext
        ).map(\.id)
        XCTAssertTrue(found.contains(.exportProjectZip))
        XCTAssertTrue(found.contains(.importProjectZip))
    }
}

// MARK: - 夹具小端追加

private extension Data {
    mutating func appendFixtureUInt16(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    mutating func appendFixtureUInt32(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 24))
    }

    mutating func appendFixtureUInt64(_ value: UInt64) {
        for shift in stride(from: 0, to: 64, by: 8) {
            append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }
}
