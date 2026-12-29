import XCTest
@testable import MiniXcode

/// 证书/描述文件导入、GitHub 仓库导入、编辑器查找替换/跳转行的功能测试。
/// 不真连网（GitHub 用假传输层），不碰真证书（合成 DER/plist）。
final class ImportAndSearchTests: XCTestCase {

    // MARK: - 描述文件解析

    private func makeProfileData() throws -> Data {
        let dict: [String: Any] = [
            "Name": "iOS Team Provisioning Profile: com.example.app",
            "UUID": "12345678-1234-1234-1234-1234567890AB",
            "TeamIdentifier": ["ABCDE12345"],
            "TeamName": "Mike Team",
            "CreationDate": Date(timeIntervalSince1970: 1_700_000_000),
            "ExpirationDate": Date(timeIntervalSince1970: 1_700_604_800),
            "Entitlements": [
                "application-identifier": "ABCDE12345.com.example.app"
            ],
        ]
        let plist = try PropertyListSerialization.data(
            fromPropertyList: dict, format: .xml, options: 0
        )
        // 模拟 CMS 包裹：plist 前后有二进制垃圾。
        var wrapped = Data([0x30, 0x82, 0x10, 0x00, 0x06, 0x09, 0x2A])
        wrapped.append(plist)
        wrapped.append(Data([0x31, 0x82, 0x01, 0x00, 0xFF]))
        return wrapped
    }

    func testParseProvisioningProfile() throws {
        let profile = try SigningMaterialParser.parseProvisioningProfile(
            data: makeProfileData()
        )
        XCTAssertEqual(profile.teamID, "ABCDE12345")
        XCTAssertEqual(profile.bundleIdentifier, "com.example.app")
        XCTAssertEqual(profile.uuid, "12345678-1234-1234-1234-1234567890AB")
        XCTAssertEqual(
            profile.expiresAt, Date(timeIntervalSince1970: 1_700_604_800)
        )
        XCTAssertTrue(profile.name.contains("com.example.app"))
    }

    func testImportProfileIntoSigningManager() throws {
        let manager = SigningManager()
        let result = manager.importMaterial(
            data: try makeProfileData(),
            fileName: "profile.mobileprovision",
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )
        guard case .success(let outcome) = result else {
            return XCTFail("profile import should succeed: \(result)")
        }
        XCTAssertEqual(outcome.slot.kind, .provisioningProfile)
        XCTAssertTrue(outcome.slot.isInstalled)
        XCTAssertEqual(outcome.slot.bundleIdentifier, "com.example.app")
        XCTAssertEqual(
            manager.slot(for: .provisioningProfile).teamID, "ABCDE12345"
        )
    }

    func testImportBadProfileFails() {
        let manager = SigningManager()
        let result = manager.importMaterial(
            data: Data("not a profile".utf8),
            fileName: "bad.mobileprovision"
        )
        guard case .failure(.unparseableProfile) = result else {
            return XCTFail("expected unparseableProfile, got \(result)")
        }
        XCTAssertFalse(manager.slot(for: .provisioningProfile).isInstalled)
    }

    // MARK: - 证书解析（合成 DER）

    private func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        var length: [UInt8]
        if content.count < 0x80 {
            length = [UInt8(content.count)]
        } else if content.count <= 0xFF {
            length = [0x81, UInt8(content.count)]
        } else {
            length = [0x82, UInt8(content.count >> 8), UInt8(content.count & 0xFF)]
        }
        return [tag] + length + content
    }

    private func name(_ attributes: [(oid: [UInt8], value: String)]) -> [UInt8] {
        var rdns: [UInt8] = []
        for attribute in attributes {
            let pair = tlv(0x30, tlv(0x06, attribute.oid)
                + tlv(0x0C, [UInt8](attribute.value.utf8)))
            rdns += tlv(0x31, pair)
        }
        return tlv(0x30, rdns)
    }

    private func makeCertificateDER() -> Data {
        let version = tlv(0xA0, tlv(0x02, [0x02]))
        let serial = tlv(0x02, [0x01, 0x02, 0x03])
        let signature = tlv(0x30, tlv(0x06, [0x2A, 0x86, 0x48]))
        let issuer = name([(oid: [0x55, 0x04, 0x03], value: "Apple WWDR")])
        let validity = tlv(0x30,
            tlv(0x17, [UInt8]("260101000000Z".utf8))
                + tlv(0x18, [UInt8]("20280102030405Z".utf8)))
        let subject = name([
            (oid: [0x55, 0x04, 0x0B], value: "ABCDE12345"),
            (oid: [0x55, 0x04, 0x03], value: "Apple Development: Mike"),
        ])
        let tbs = tlv(0x30, version + serial + signature + issuer
            + validity + subject)
        let cert = tlv(0x30, tbs + signature + tlv(0x03, [0x00, 0xFF]))
        return Data(cert)
    }

    func testParseCertificateDER() throws {
        let cert = try SigningMaterialParser.parseCertificate(
            data: makeCertificateDER()
        )
        XCTAssertEqual(cert.commonName, "Apple Development: Mike")
        XCTAssertEqual(cert.organizationalUnit, "ABCDE12345")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(
            cert.notBefore,
            calendar.date(from: DateComponents(
                year: 2026, month: 1, day: 1
            ))
        )
        XCTAssertEqual(
            cert.notAfter,
            calendar.date(from: DateComponents(
                year: 2028, month: 1, day: 2, hour: 3, minute: 4, second: 5
            ))
        )
    }

    func testParseCertificatePEMAndImport() throws {
        let der = makeCertificateDER()
        let pem = "-----BEGIN CERTIFICATE-----\n"
            + der.base64EncodedString()
            + "\n-----END CERTIFICATE-----\n"
        let manager = SigningManager()
        let result = manager.importMaterial(
            data: Data(pem.utf8), fileName: "dev.cer",
            now: Date(timeIntervalSince1970: 1_800_000_000)
        )
        guard case .success(let outcome) = result else {
            return XCTFail("cert import should succeed: \(result)")
        }
        XCTAssertEqual(outcome.slot.displayName, "Apple Development: Mike")
        XCTAssertEqual(outcome.slot.teamID, "ABCDE12345")
        XCTAssertNotNil(outcome.slot.expiresAt)
    }

    func testImportP12RegistersMetadataOnly() {
        let manager = SigningManager()
        let result = manager.importMaterial(
            data: Data([0x30, 0x82, 0x01, 0x00]), fileName: "cert.p12"
        )
        guard case .success(let outcome) = result else {
            return XCTFail("p12 import should register: \(result)")
        }
        XCTAssertEqual(outcome.slot.displayName, "cert")
        XCTAssertNil(outcome.slot.expiresAt)
        XCTAssertTrue(outcome.message.contains("加密包"))
        XCTAssertTrue(outcome.message.contains("到期时间未知"))
    }

    func testImportUnsupportedFileFails() {
        let manager = SigningManager()
        let result = manager.importMaterial(
            data: Data("hello".utf8), fileName: "notes.txt"
        )
        guard case .failure(.unsupportedFile) = result else {
            return XCTFail("expected unsupportedFile, got \(result)")
        }
    }

    func testDetectKindByContent() throws {
        XCTAssertEqual(
            SigningMaterialParser.detectKind(
                fileName: "unknown", data: try makeProfileData()
            ),
            .provisioningProfile
        )
        XCTAssertEqual(
            SigningMaterialParser.detectKind(
                fileName: "unknown", data: makeCertificateDER()
            ),
            .certificate
        )
    }

    // MARK: - GitHub 仓库引用解析

    func testGitHubRepoRefParse() {
        XCTAssertEqual(
            GitHubRepoRef.parse("Liu-bits/PocketCommit"),
            GitHubRepoRef(owner: "Liu-bits", repo: "PocketCommit")
        )
        XCTAssertEqual(
            GitHubRepoRef.parse("https://github.com/Liu-bits/PocketCommit.git"),
            GitHubRepoRef(owner: "Liu-bits", repo: "PocketCommit")
        )
        XCTAssertEqual(
            GitHubRepoRef.parse("git@github.com:Liu-bits/mini-xcode.git"),
            GitHubRepoRef(owner: "Liu-bits", repo: "mini-xcode")
        )
        XCTAssertNil(GitHubRepoRef.parse("just-a-name"))
        XCTAssertNil(GitHubRepoRef.parse("a/b/c"))
        XCTAssertNil(GitHubRepoRef.parse("-bad/repo"))
        XCTAssertNil(GitHubRepoRef.parse(""))
        XCTAssertNil(GitHubRepoRef.parse("owner/repo name"))
    }

    // MARK: - GitHub 导入（假传输层）

    private final class FakeTransport: GitHubTransport {
        var handler: (URL) -> (Data, Int)
        private(set) var requested: [String] = []

        init(handler: @escaping (URL) -> (Data, Int)) {
            self.handler = handler
        }

        func get(_ url: URL) async throws -> (data: Data, statusCode: Int) {
            requested.append(url.absoluteString)
            return handler(url)
        }
    }

    private func jsonData(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    func testGitHubImportFetchesTreeAndTextFiles() async throws {
        let transport = FakeTransport { [self] url in
            let path = url.absoluteString
            if path == "https://api.github.com/repos/Liu-bits/PocketCommit" {
                return (jsonData(["default_branch": "main"]), 200)
            }
            if path.contains("/git/trees/main") {
                return (jsonData([
                    "truncated": false,
                    "tree": [
                        ["path": "README.md", "type": "blob", "size": 5],
                        ["path": "Sources/App.swift", "type": "blob", "size": 10],
                        ["path": "Assets/icon.png", "type": "blob", "size": 100],
                        ["path": "big.swift", "type": "blob", "size": 999_999],
                        ["path": "Sources", "type": "tree", "size": 0],
                    ],
                ]), 200)
            }
            if path.hasSuffix("/README.md") {
                return (Data("# Hi\n".utf8), 200)
            }
            if path.hasSuffix("/Sources/App.swift") {
                return (Data("import SwiftUI\n".utf8), 200)
            }
            return (Data(), 404)
        }
        let importer = GitHubImporter(transport: transport)
        let imported = try await importer.fetchProject(
            ref: GitHubRepoRef(owner: "Liu-bits", repo: "PocketCommit")
        )
        XCTAssertEqual(imported.branch, "main")
        XCTAssertEqual(
            imported.files.map(\.relativePath),
            ["README.md", "Sources/App.swift"]
        )
        XCTAssertEqual(imported.files.first?.content, "# Hi\n")
        XCTAssertEqual(imported.skippedCount, 2) // png + 超大 swift
        XCTAssertFalse(imported.treeTruncated)
    }

    func testGitHubImportRepoNotFoundAndRateLimit() async {
        let notFound = GitHubImporter(transport: FakeTransport { _ in
            (Data(), 404)
        })
        do {
            _ = try await notFound.fetchProject(
                ref: GitHubRepoRef(owner: "no", repo: "such")
            )
            XCTFail("should throw repoNotFound")
        } catch let error as GitHubImportError {
            XCTAssertEqual(error, .repoNotFound("no/such"))
        } catch {
            XCTFail("unexpected error \(error)")
        }

        let limited = GitHubImporter(transport: FakeTransport { _ in
            (Data(), 403)
        })
        do {
            _ = try await limited.fetchProject(
                ref: GitHubRepoRef(owner: "a", repo: "b")
            )
            XCTFail("should throw rateLimited")
        } catch let error as GitHubImportError {
            XCTAssertEqual(error, .rateLimited)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testGitHubImportExplicitBranchSkipsRepoQuery() async throws {
        let transport = FakeTransport { [self] url in
            if url.absoluteString.contains("/git/trees/dev") {
                return (jsonData([
                    "truncated": true,
                    "tree": [["path": "a.swift", "type": "blob", "size": 3]],
                ]), 200)
            }
            return (Data("let x = 1".utf8), 200)
        }
        let imported = try await GitHubImporter(transport: transport)
            .fetchProject(
                ref: GitHubRepoRef(owner: "a", repo: "b"), branch: "dev"
            )
        XCTAssertEqual(imported.branch, "dev")
        XCTAssertTrue(imported.treeTruncated)
        XCTAssertFalse(
            transport.requested.contains {
                $0 == "https://api.github.com/repos/a/b"
            }
        )
    }

    func testProjectStoreInsertImportedProjectPersists() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = directory.appendingPathComponent("projects.json")
        let store = ProjectStore(storageURL: url, loadImmediately: false)
        let project = MiniXcodeProject(
            name: "PocketCommit",
            bundleIdentifier: "com.minixcode.pocketcommit",
            template: .blank,
            files: [ProjectFile(relativePath: "README.md", content: "# Hi")]
        )
        try store.insertProject(project)
        XCTAssertEqual(store.selectedProjectID, project.id)

        let reloaded = ProjectStore(storageURL: url)
        XCTAssertEqual(reloaded.projects.first?.name, "PocketCommit")
        XCTAssertEqual(reloaded.projects.first?.files.count, 1)
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - 编辑器查找/替换/跳转

    func testEditorSearchMatchesCaseAndWholeWord() {
        let text = "let count = Count + counter + count"
        XCTAssertEqual(
            EditorSearch.matches(
                of: "count", in: text, caseSensitive: true, wholeWord: false
            ).count, 3
        )
        XCTAssertEqual(
            EditorSearch.matches(
                of: "count", in: text, caseSensitive: false, wholeWord: false
            ).count, 4
        )
        XCTAssertEqual(
            EditorSearch.matches(
                of: "count", in: text, caseSensitive: false, wholeWord: true
            ).count, 3
        )
        XCTAssertTrue(EditorSearch.matches(
            of: "", in: text, caseSensitive: false, wholeWord: false
        ).isEmpty)
    }

    func testEditorSearchNextMatchWraps() {
        let matches = EditorSearch.matches(
            of: "x", in: "x x x", caseSensitive: true, wholeWord: false
        )
        XCTAssertEqual(matches.map(\.location), [0, 2, 4])
        XCTAssertEqual(
            EditorSearch.nextMatchIndex(in: matches, afterOffset: 0), 0
        )
        XCTAssertEqual(
            EditorSearch.nextMatchIndex(in: matches, afterOffset: 1), 1
        )
        XCTAssertEqual(
            EditorSearch.nextMatchIndex(in: matches, afterOffset: 5), 0
        )
        XCTAssertEqual(
            EditorSearch.nextMatchIndex(
                in: matches, afterOffset: 4, forward: false
            ), 1
        )
        XCTAssertEqual(
            EditorSearch.nextMatchIndex(
                in: matches, afterOffset: 0, forward: false
            ), 2
        )
    }

    func testEditorReplaceAllAndCurrent() {
        let all = EditorSearch.replaceAll(
            in: "foo bar foo", query: "foo", replacement: "baz",
            caseSensitive: true, wholeWord: false
        )
        XCTAssertEqual(all.text, "baz bar baz")
        XCTAssertEqual(all.count, 2)

        let none = EditorSearch.replaceAll(
            in: "abc", query: "z", replacement: "y",
            caseSensitive: true, wholeWord: false
        )
        XCTAssertEqual(none.text, "abc")
        XCTAssertEqual(none.count, 0)

        let current = EditorSearch.replaceMatch(
            in: "foo bar foo",
            range: NSRange(location: 8, length: 3),
            query: "foo", replacement: "quux", caseSensitive: true
        )
        XCTAssertEqual(current?.text, "foo bar quux")
        XCTAssertEqual(current?.cursorOffset, 12)

        // 位置对不上 query 时拒绝替换，防误改。
        XCTAssertNil(EditorSearch.replaceMatch(
            in: "foo bar",
            range: NSRange(location: 4, length: 3),
            query: "foo", replacement: "x", caseSensitive: true
        ))
    }

    func testEditorGoToLineOffsets() {
        let text = "one\ntwo\nthree"
        XCTAssertEqual(EditorSearch.lineCount(in: text), 3)
        XCTAssertEqual(EditorSearch.offsetForLine(1, in: text), 0)
        XCTAssertEqual(EditorSearch.offsetForLine(2, in: text), 4)
        XCTAssertEqual(EditorSearch.offsetForLine(3, in: text), 8)
        XCTAssertEqual(EditorSearch.offsetForLine(99, in: text), 8)
        XCTAssertEqual(EditorSearch.offsetForLine(0, in: text), 0)
        XCTAssertEqual(EditorSearch.lineNumber(forOffset: 0, in: text), 1)
        XCTAssertEqual(EditorSearch.lineNumber(forOffset: 5, in: text), 2)
        XCTAssertEqual(EditorSearch.lineNumber(forOffset: 13, in: text), 3)
    }

    /// 行号槽窗口化：只物化可见行 ± 缓冲，滚动/回弹/滚过文末
    /// 都钳在全文范围内。行高 19、顶部留白 8（EditorMetrics）。
    func testVisibleGutterLinesWindow() {
        // 顶部：视口 190 高可见约 1...10 行，下扩 10 行缓冲。
        XCTAssertEqual(
            EditorMetrics.visibleGutterLines(
                lineCount: 1000, scrollOffsetY: 0,
                viewportHeight: 190, lineHeight: 19
            ),
            1...20
        )
        // 滚到第 101 行行首（偏移 8 + 100*19）：窗口随之平移，
        // 可见行 101...110 上下各扩 10。
        XCTAssertEqual(
            EditorMetrics.visibleGutterLines(
                lineCount: 1000, scrollOffsetY: 8 + 100 * 19,
                viewportHeight: 190, lineHeight: 19
            ),
            91...120
        )
        // 下拉回弹（负偏移）与滚过文末都不越界。
        XCTAssertEqual(
            EditorMetrics.visibleGutterLines(
                lineCount: 50, scrollOffsetY: -100,
                viewportHeight: 190, lineHeight: 19
            ).lowerBound,
            1
        )
        XCTAssertEqual(
            EditorMetrics.visibleGutterLines(
                lineCount: 50, scrollOffsetY: 100_000,
                viewportHeight: 190, lineHeight: 19
            ).upperBound,
            50
        )
        // 短文件整段都在窗口内；空文件至少一行。
        XCTAssertEqual(
            EditorMetrics.visibleGutterLines(
                lineCount: 3, scrollOffsetY: 0,
                viewportHeight: 190, lineHeight: 19
            ),
            1...3
        )
        XCTAssertEqual(
            EditorMetrics.visibleGutterLines(
                lineCount: 1, scrollOffsetY: 0,
                viewportHeight: 0, lineHeight: 19
            ),
            1...1
        )
    }
}
