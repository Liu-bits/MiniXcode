import XCTest
@testable import MiniXcode

/// 网络检查器提示测试：明文端点/ATS、硬编码凭据脱敏、证书
/// 信任绕过、URL 强解包/未编码/查询拼接、同步网络读、任务
/// 未 resume、丢/未查状态码、丢错误、Content-Type、超时、
/// delegate 未失效、后台空标识、注释字符串不误报、形态清单
/// 计数，以及命令面板与帮助登记。全部走 MXNetworkInspector
/// 纯逻辑。
final class NetworkInspectorTests: XCTestCase {

    private func analyze(
        _ source: String, path: String = "A.swift"
    ) -> MXNetworkInspectorReport {
        MXNetworkInspector.analyze(files: [
            ProjectFileSnapshot(path: path, content: source)
        ])
    }

    private func findings(
        _ report: MXNetworkInspectorReport, _ kind: MXNetworkFindingKind
    ) -> [MXNetworkFinding] {
        report.findings.filter { $0.kind == kind }
    }

    // MARK: - 明文端点 / ATS

    func testCleartextEndpointLocalhostAndHTTPSExempt() {
        let report = analyze("""
        let a = "http://api.example.com/v1?token=secretpath123"
        let b = "ws://socket.example.com/live"
        let c = "https://api.example.com/v1"
        let d = "http://localhost:8080/debug"
        """)
        let cleartext = findings(report, .cleartextEndpoint)
        XCTAssertEqual(cleartext.count, 2)
        XCTAssertEqual(cleartext.first?.severity, .warning)
        XCTAssertEqual(cleartext.first?.confidence, .likely)
        XCTAssertEqual(cleartext.first?.subject, "http://api.example.com")
        // 端点只到 host：路径/查询串（含 token）不进报告。
        let text = report.textReport(chinese: true)
        XCTAssertFalse(text.contains("secretpath123"))
        XCTAssertFalse(text.contains("/v1"))
        XCTAssertEqual(report.siteCount(.endpoint), 4)
    }

    func testATSPlistArbitraryLoads() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>NSAppTransportSecurity</key><dict>
        <key>NSAllowsArbitraryLoads</key><true/>
        <key>NSExceptionAllowsInsecureHTTPLoads</key><true/>
        <key>NSAllowsLocalNetworking</key><true/>
        </dict></dict></plist>
        """
        let report = MXNetworkInspector.analyze(files: [
            ProjectFileSnapshot(path: "Info.plist", content: plist),
            ProjectFileSnapshot(path: "A.swift", content: "let x = 1"),
        ])
        XCTAssertEqual(report.scannedFileCount, 1)
        XCTAssertEqual(report.scannedPlistCount, 1)
        // 本地网络放行是正当配置，不报。
        XCTAssertEqual(findings(report, .atsArbitraryLoads).count, 2)
    }

    // MARK: - 硬编码凭据（脱敏）

    func testHardcodedSecretsRedactedPlaceholderExempt() {
        let report = analyze("""
        let header = "Bearer abcdef1234567890"
        let apiKey = "sk-live-abcdef123456"
        func load(request: inout URLRequest) {
            request.setValue("sk-live-123456789",
                             forHTTPHeaderField: "Authorization")
        }
        let sample = "your-api-key-here"
        let placeholderKey = "your-key-12345678"
        """)
        let secrets = findings(report, .hardcodedSecret)
        XCTAssertEqual(secrets.count, 3)
        XCTAssertTrue(secrets.allSatisfy { $0.severity == .warning })
        let text = report.textReport(chinese: true)
            + report.textReport(chinese: false)
        XCTAssertFalse(text.contains("abcdef1234567890"))
        XCTAssertFalse(text.contains("sk-live"))
        XCTAssertTrue(text.contains("•••"))
    }

    // MARK: - URL 形态

    func testForceUnwrapUnencodedAndQueryConcatenation() {
        let report = analyze("""
        let a = URL(string: "https://api.example.com")!
        let b = "https://api.example.com/搜索 词"
        let c = "https://api.example.com/search?q=\\(query)"
        let d = "https://api.example.com/list?page=" + page
        let e = URL(string: path)
        """)
        XCTAssertEqual(findings(report, .forceUnwrappedURL).count, 1)
        XCTAssertEqual(findings(report, .unencodedURL).count, 1)
        XCTAssertEqual(findings(report, .queryConcatenation).count, 2)
    }

    // MARK: - 同步网络读

    func testSynchronousNetworkRemoteOnly() {
        let report = analyze("""
        func load(remoteURL: URL, fileURL: URL) {
            let data = try? Data(contentsOf: remoteURL)
            let text = try? String(contentsOf: fileURL,
                                   encoding: .utf8)
            _ = NSURLConnection.sendSynchronousRequest(
                URLRequest(url: remoteURL), returning: nil)
            _ = (data, text)
        }
        """)
        let sync = findings(report, .synchronousNetwork)
        XCTAssertEqual(sync.count, 2)
        XCTAssertTrue(sync.contains { $0.confidence == .possible })
        XCTAssertTrue(sync.contains { $0.confidence == .likely })
    }

    // MARK: - 任务未 resume

    func testMissingResumeBareAndUnusedLocal() {
        let report = analyze("""
        func load(url: URL) {
            URLSession.shared.dataTask(with: url) { data, _, _ in
                print(data as Any)
            }
            let task = URLSession.shared.downloadTask(with: url)
            _ = task
        }
        """)
        // 裸调用未链式 resume（likely）+ 局部变量建了只被
        // _ = 读过、从不 resume（possible）。
        let missing = findings(report, .missingResume)
        XCTAssertEqual(missing.count, 2)
        XCTAssertEqual(missing.first?.confidence, .likely)
        XCTAssertEqual(missing.last?.confidence, .possible)
    }

    func testResumedStoredAndReturnedTasksSilent() {
        let report = analyze("""
        class Loader {
            var task: URLSessionDataTask?
            func load(url: URL) {
                URLSession.shared.dataTask(with: url) { _, _, _ in
                }.resume()
                let local = URLSession.shared.dataTask(with: url)
                local.resume()
                self.task = URLSession.shared.dataTask(with: url)
            }
            func make(url: URL) -> URLSessionDataTask {
                return URLSession.shared.dataTask(with: url)
            }
        }
        """)
        XCTAssertTrue(findings(report, .missingResume).isEmpty)
    }

    // MARK: - 状态码 / 错误

    func testIgnoredStatusAsyncAndCompletion() {
        let report = analyze("""
        func load(url: URL) async throws {
            let (data, _) = try await URLSession.shared.data(from: url)
            URLSession.shared.dataTask(with: url) { data, _, error in
                print(data as Any, error as Any)
            }.resume()
            _ = data
        }
        """)
        XCTAssertEqual(findings(report, .ignoredStatus).count, 2)
        XCTAssertTrue(findings(report, .missingStatusCheck).isEmpty)
    }

    func testMissingStatusCheckAndCheckedSilent() {
        let unchecked = analyze("""
        func load(url: URL) async throws {
            let (data, response) = try await URLSession.shared
                .data(from: url)
            print(data, response)
        }
        """)
        let missing = findings(unchecked, .missingStatusCheck)
        XCTAssertEqual(missing.count, 1)
        XCTAssertEqual(missing.first?.confidence, .possible)

        let checked = analyze("""
        func load(url: URL) async throws {
            let (data, response) = try await URLSession.shared
                .data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200
            else { return }
            print(data)
        }
        """)
        XCTAssertTrue(findings(checked, .missingStatusCheck).isEmpty)
        XCTAssertTrue(findings(checked, .ignoredStatus).isEmpty)
    }

    func testIgnoredErrorTryQuestionAndCompletion() {
        let report = analyze("""
        func load(url: URL) async {
            let result = try? await URLSession.shared.data(from: url)
            URLSession.shared.dataTask(with: url) { data, response, _ in
                print((response as? HTTPURLResponse)?.statusCode as Any)
                print(data as Any)
            }.resume()
            _ = result
        }
        """)
        XCTAssertEqual(findings(report, .ignoredError).count, 2)
        XCTAssertTrue(findings(report, .ignoredStatus).isEmpty)
    }

    // MARK: - 证书信任

    func testInsecureTrustAndEvaluatedSilent() {
        let bypass = analyze("""
        class Loader: NSObject, URLSessionDelegate {
            func urlSession(_ session: URLSession,
                            didReceive challenge: URLAuthenticationChallenge,
                            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
                let trust = challenge.protectionSpace.serverTrust!
                completionHandler(.useCredential,
                                  URLCredential(trust: trust))
            }
        }
        """)
        XCTAssertEqual(findings(bypass, .insecureTrust).count, 1)

        let evaluated = analyze("""
        func accept(trust: SecTrust) -> URLCredential? {
            var error: CFError?
            guard SecTrustEvaluateWithError(trust, &error) else {
                return nil
            }
            return URLCredential(trust: trust)
        }
        """)
        XCTAssertTrue(findings(evaluated, .insecureTrust).isEmpty)

        let anyCert = analyze(
            "let flag = request.allowsAnyHTTPSCertificate"
        )
        XCTAssertEqual(findings(anyCert, .insecureTrust).count, 1)
        XCTAssertEqual(
            findings(anyCert, .insecureTrust).first?.confidence, .likely
        )
    }

    // MARK: - delegate / 超时 / Content-Type / 后台标识

    func testDelegateNotInvalidated() {
        let leaking = analyze("""
        class Loader: NSObject {
            lazy var session = URLSession(
                configuration: .default, delegate: self,
                delegateQueue: nil)
        }
        """)
        XCTAssertEqual(
            findings(leaking, .delegateNotInvalidated).count, 1
        )

        let invalidated = analyze("""
        class Loader: NSObject {
            lazy var session = URLSession(
                configuration: .default, delegate: self,
                delegateQueue: nil)
            func done() { session.finishTasksAndInvalidate() }
        }
        """)
        XCTAssertTrue(
            findings(invalidated, .delegateNotInvalidated).isEmpty
        )

        let noDelegate = analyze("""
        let session = URLSession(
            configuration: .ephemeral, delegate: nil,
            delegateQueue: nil)
        """)
        XCTAssertTrue(
            findings(noDelegate, .delegateNotInvalidated).isEmpty
        )
    }

    func testExcessiveTimeoutAndEmptyBackgroundIdentifier() {
        let report = analyze("""
        func configure() {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 600
            config.timeoutIntervalForResource = 60
            let background = URLSessionConfiguration
                .background(withIdentifier: "")
            _ = background
        }
        """)
        XCTAssertEqual(findings(report, .excessiveTimeout).count, 1)
        XCTAssertEqual(
            findings(report, .emptyBackgroundIdentifier).count, 1
        )
    }

    func testMissingContentType() {
        let missing = analyze("""
        func send(url: URL, body: Data) {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpBody = body
            URLSession.shared.dataTask(with: request).resume()
        }
        """)
        XCTAssertEqual(findings(missing, .missingContentType).count, 1)

        let present = analyze("""
        func send(url: URL, body: Data) {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json",
                             forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            URLSession.shared.dataTask(with: request).resume()
        }
        """)
        XCTAssertTrue(findings(present, .missingContentType).isEmpty)
    }

    // MARK: - 形态清单 / 注释不误报

    func testSiteInventoryCounts() {
        let report = analyze("""
        class Loader: NSObject, URLSessionDataDelegate {
            let monitor = NWPathMonitor()
            func load(url: URL, path: String) async throws {
                let config = URLSessionConfiguration.ephemeral
                var request = URLRequest(url: url)
                request.setValue("application/json",
                                 forHTTPHeaderField: "Content-Type")
                URLSession.shared.dataTask(with: request).resume()
                let (data, response) = try await URLSession.shared
                    .data(from: url)
                print((response as? HTTPURLResponse)?.statusCode as Any)
                print(data, config)
                let endpoint = "https://api.example.com/v1"
                var components = URLComponents()
                components.scheme = "https"
                let dynamic = URL(string: path)
                print(endpoint, components, dynamic as Any)
            }
            func urlSession(_ session: URLSession,
                            didReceive challenge: URLAuthenticationChallenge,
                            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
                completionHandler(.performDefaultHandling, nil)
            }
        }
        """)
        XCTAssertEqual(report.siteCount(.session), 3)
        XCTAssertEqual(report.siteCount(.request), 1)
        XCTAssertEqual(report.siteCount(.task), 2)
        XCTAssertEqual(report.siteCount(.endpoint), 3)
        XCTAssertEqual(report.siteCount(.header), 1)
        XCTAssertEqual(report.siteCount(.reachability), 1)
        XCTAssertEqual(report.siteCount(.authDelegate), 2)
    }

    func testCommentsAndStringsDoNotReport() {
        let report = analyze("""
        // let a = "http://evil.example.com" Bearer abcdef123456
        /* let apiKey = "sk-live-abcdef123456"
           URLSession.shared.dataTask(with: url) */
        let note = "URLSession.shared.dataTask 未 resume"
        """)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertTrue(report.sites.isEmpty)
    }

    func testNonSwiftSkippedAndEmptyReport() {
        let report = MXNetworkInspector.analyze(files: [
            ProjectFileSnapshot(
                path: "README.md",
                content: "http://api.example.com"
            )
        ])
        XCTAssertEqual(report.scannedFileCount, 0)
        XCTAssertEqual(report.scannedPlistCount, 0)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertTrue(report.sites.isEmpty)
        XCTAssertTrue(
            report.textReport(chinese: true).contains("非运行时抓包")
        )
    }

    // MARK: - 报告 / 跳转位置 / 登记

    func testTextReportBilingual() {
        let report = analyze("""
        let a = "http://api.example.com/v1"
        """)
        let chinese = report.textReport(chinese: true)
        XCTAssertTrue(chinese.contains("网络检查器提示"))
        XCTAssertTrue(chinese.contains("明文端点"))
        XCTAssertTrue(chinese.contains("网络形态清单"))
        let english = report.textReport(chinese: false)
        XCTAssertTrue(english.contains("Network Inspector Hints"))
        XCTAssertTrue(english.contains("Cleartext Endpoint"))
    }

    func testFindingLocationForJump() {
        let report = MXNetworkInspector.analyze(files: [
            ProjectFileSnapshot(
                path: "Sources/A.swift",
                content: "let x = 1\n"
                    + "let a = \"http://api.example.com\""
            )
        ])
        let cleartext = findings(report, .cleartextEndpoint).first
        XCTAssertEqual(cleartext?.filePath, "Sources/A.swift")
        XCTAssertEqual(cleartext?.line, 2)
        XCTAssertEqual(cleartext?.locationText, "A.swift:2")
    }

    func testCommandAndHelpRegistration() {
        var context = MXCommandContext()
        context.isWorkspace = true
        context.hasProject = true
        let results = MXCommandRegistry.search(
            query: "网络检查器", context: context
        )
        XCTAssertTrue(results.contains { $0.id == .openNetworkInspector })
        let english = MXCommandRegistry.search(
            query: "network inspector", context: context
        )
        XCTAssertTrue(english.contains { $0.id == .openNetworkInspector })

        var noProject = context
        noProject.hasProject = false
        let command = MXCommandRegistry.command(
            for: .openNetworkInspector
        )
        XCTAssertEqual(
            command?.unmetRequirement(in: noProject), .project
        )

        let topics = MXHelpGuide.search("网络检查器")
        XCTAssertTrue(topics.contains { $0.id == "diagnostics" })
    }
}
