import Foundation

// MARK: - 网络检查器提示（纯逻辑，UI 在 NetworkInspectorView）
//
// 这是**静态**网络检查，不是 Xcode 的运行时 Network 报告 /
// Instruments Network 模板：MiniXcode 没有真机调试后端，抓不到
// 运行中 App 的请求瀑布、字节数、耗时与响应体。这里从项目
// 源码（编辑缓冲，未保存也算）扫描网络形态——URLSession /
// URLRequest / 任务 / 端点字面量 / 请求头 / 可达性 / 认证
// delegate——先给一份「网络形态清单」，再对经典网络问题提示：
//
// - 明文 http/ws 端点（ATS 会拦）、Info.plist 里 NSAllows-
//   ArbitraryLoads / 例外明文放行、硬编码凭据（Bearer/api_key/
//   token 字面量，报告里一律脱敏，只留形态不留值）、
//   URL(string:)! 强解包、未编码的 URL 字面量、查询串拼接；
// - 同步网络读（Data/String(contentsOf: 远程 URL)、
//   sendSynchronousRequest）、任务建了不 resume、完成回调 /
//   async 解构丢掉 response 或 error、拿到 response 却全文件
//   不看 statusCode、POST/PUT/PATCH 带 body 却没设
//   Content-Type、超时设得过大；
// - 证书信任绕过（URLCredential(trust:) 且全文件没有
//   SecTrust 评估、allowsAnyHTTPSCertificate）、带 delegate
//   的 session 全项目从不 invalidate（session 强持有 delegate，
//   泄漏温床）、后台 session 标识为空。
//
// 诚实边界：本地正则 + 字面量提取，无类型推断与语义分析。
// 端点只展示 scheme://host（路径与查询串可能带 token，不进
// 报告）；变量拼出来的 URL、封装层里的状态码检查、别处
// resume 的任务都可能让提示不成立，所以这类标「有可能」。
// 运行时真实流量须在 Mac 上用 Xcode Network 报告 /
// Instruments / 抓包代理复核。注释先遮罩（代码形态走
// SwiftSourceMask 全遮罩，字面量走只遮注释的版本），注释里
// 的假 URL / 假 token 不误报。

/// 网络形态清单里的一类形态。
public enum MXNetworkSiteKind: String, Equatable, Sendable {
    case session
    case request
    case task
    case endpoint
    case header
    case reachability
    case authDelegate

    public func title(chinese: Bool) -> String {
        switch self {
        case .session: return "URLSession"
        case .request: return "URLRequest"
        case .task: return chinese ? "网络任务" : "Task"
        case .endpoint: return chinese ? "端点" : "Endpoint"
        case .header: return chinese ? "请求头" : "Header"
        case .reachability:
            return chinese ? "可达性" : "Reachability"
        case .authDelegate:
            return chinese ? "认证 delegate" : "Auth delegate"
        }
    }

    public var systemImage: String {
        switch self {
        case .session: return "network"
        case .request: return "paperplane"
        case .task: return "arrow.up.arrow.down"
        case .endpoint: return "link"
        case .header: return "list.bullet.rectangle"
        case .reachability: return "wifi"
        case .authDelegate: return "lock.shield"
        }
    }
}

/// 清单里的一处网络形态（点按跳源码）。端点的 subject 只含
/// scheme://host，路径/查询串不进清单（可能带 token）。
public struct MXNetworkSite: Identifiable, Equatable, Sendable {
    public var kind: MXNetworkSiteKind
    public var subject: String
    public var filePath: String
    public var line: Int
    public var nameRange: NSRange

    public var id: String {
        "\(kind.rawValue):\(filePath):\(nameRange.location):\(subject)"
    }

    public var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line)"
    }
}

public enum MXNetworkSeverity: String, Equatable, Sendable {
    case warning
    case info

    public var sortOrder: Int { self == .warning ? 0 : 1 }

    public func title(chinese: Bool) -> String {
        switch self {
        case .warning: return chinese ? "警告" : "Warning"
        case .info: return chinese ? "提示" : "Info"
        }
    }
}

/// 静态判断把握：likely 形态完整命中，possible 有一环靠推断
/// （封装层可能已处理、任务可能别处 resume、变量名猜测）。
public enum MXNetworkConfidence: String, Equatable, Sendable {
    case likely
    case possible

    public func title(chinese: Bool) -> String {
        switch self {
        case .likely: return chinese ? "很可能" : "Likely"
        case .possible: return chinese ? "有可能" : "Possible"
        }
    }
}

/// 网络提示种类。
public enum MXNetworkFindingKind: String, Equatable, Sendable {
    case cleartextEndpoint
    case atsArbitraryLoads
    case hardcodedSecret
    case insecureTrust
    case forceUnwrappedURL
    case unencodedURL
    case queryConcatenation
    case synchronousNetwork
    case missingResume
    case ignoredStatus
    case missingStatusCheck
    case ignoredError
    case missingContentType
    case excessiveTimeout
    case delegateNotInvalidated
    case emptyBackgroundIdentifier

    public var systemImage: String {
        switch self {
        case .cleartextEndpoint, .atsArbitraryLoads:
            return "lock.open"
        case .hardcodedSecret:
            return "key"
        case .insecureTrust:
            return "exclamationmark.shield"
        case .forceUnwrappedURL, .unencodedURL:
            return "link.badge.plus"
        case .queryConcatenation:
            return "text.badge.plus"
        case .synchronousNetwork:
            return "hourglass"
        case .missingResume:
            return "play.slash"
        case .ignoredStatus, .missingStatusCheck:
            return "number.circle"
        case .ignoredError:
            return "exclamationmark.triangle"
        case .missingContentType:
            return "doc.badge.gearshape"
        case .excessiveTimeout:
            return "timer"
        case .delegateNotInvalidated:
            return "arrow.triangle.2.circlepath"
        case .emptyBackgroundIdentifier:
            return "tag.slash"
        }
    }
}

/// 一条网络提示。subject 是涉事形态摘要：端点只到 host，
/// 凭据只写形态（如 "Bearer •••"），绝不带真实值。
public struct MXNetworkFinding: Identifiable, Equatable, Sendable {
    public var kind: MXNetworkFindingKind
    public var severity: MXNetworkSeverity
    public var confidence: MXNetworkConfidence
    public var subject: String
    public var filePath: String
    public var line: Int
    public var nameRange: NSRange

    public var id: String {
        "\(kind.rawValue):\(filePath):\(nameRange.location):\(subject)"
    }

    public var locationText: String {
        "\((filePath as NSString).lastPathComponent):\(line)"
    }

    public func title(chinese: Bool) -> String {
        switch kind {
        case .cleartextEndpoint:
            return chinese ? "明文端点（http/ws）"
                : "Cleartext Endpoint (http/ws)"
        case .atsArbitraryLoads:
            return chinese ? "ATS 明文放行"
                : "ATS Cleartext Allowed"
        case .hardcodedSecret:
            return chinese ? "硬编码凭据" : "Hardcoded Credential"
        case .insecureTrust:
            return chinese ? "证书信任绕过"
                : "Certificate Trust Bypass"
        case .forceUnwrappedURL:
            return chinese ? "URL 强解包" : "Force-Unwrapped URL"
        case .unencodedURL:
            return chinese ? "URL 未编码" : "Unencoded URL"
        case .queryConcatenation:
            return chinese ? "查询串拼接"
                : "Query String Concatenation"
        case .synchronousNetwork:
            return chinese ? "同步网络读" : "Synchronous Network Read"
        case .missingResume:
            return chinese ? "任务未 resume" : "Task Never Resumed"
        case .ignoredStatus:
            return chinese ? "丢弃 HTTP 状态码"
                : "HTTP Status Discarded"
        case .missingStatusCheck:
            return chinese ? "未检查 HTTP 状态码"
                : "HTTP Status Not Checked"
        case .ignoredError:
            return chinese ? "丢弃网络错误" : "Network Error Discarded"
        case .missingContentType:
            return chinese ? "带 body 未设 Content-Type"
                : "Body Without Content-Type"
        case .excessiveTimeout:
            return chinese ? "超时过大" : "Excessive Timeout"
        case .delegateNotInvalidated:
            return chinese ? "session delegate 未失效"
                : "Session Delegate Never Invalidated"
        case .emptyBackgroundIdentifier:
            return chinese ? "后台 session 标识为空"
                : "Empty Background Session Identifier"
        }
    }

    public func detail(chinese: Bool) -> String {
        switch kind {
        case .cleartextEndpoint:
            return chinese
                ? "\(subject) 是明文传输：ATS 默认会直接拦下，"
                    + "就算放行，内容与凭据在路上也能被看光、被改。"
                : "\(subject) is cleartext: ATS blocks it by "
                    + "default, and even if allowed, content and "
                    + "credentials travel readable and tamperable."
        case .atsArbitraryLoads:
            return chinese
                ? "\(subject) 把 ATS 的明文拦截关掉了（或给某个域"
                    + "开了例外）：审核要说明理由，且所有明文请求"
                    + "都失去系统兜底。"
                : "\(subject) disables ATS cleartext blocking "
                    + "(or excepts a domain): App Review wants a "
                    + "justification, and cleartext requests lose "
                    + "the system safety net."
        case .hardcodedSecret:
            return chinese
                ? "\(subject) 写死在源码里：进仓库、进 IPA 都能被"
                    + "扒出来，泄露后只能轮换。报告已脱敏，不含真值。"
                : "\(subject) is baked into source: it ships in "
                    + "the repo and the IPA for anyone to extract, "
                    + "and rotation is the only fix. Redacted here."
        case .insecureTrust:
            return chinese
                ? "\(subject) 接受服务器证书却没看到 SecTrust "
                    + "评估：中间人拿任意证书也能冒充服务器，"
                    + "TLS 等于没开。"
                : "\(subject) accepts the server certificate with "
                    + "no SecTrust evaluation in sight: any MITM "
                    + "certificate impersonates the server; TLS is "
                    + "effectively off."
        case .forceUnwrappedURL:
            return chinese
                ? "\(subject) 强解包：字符串只要有一处非法字符或"
                    + "拼错，URL(string:) 返回 nil 就直接崩溃。"
                : "\(subject) force-unwraps: one illegal character "
                    + "or typo makes URL(string:) return nil and "
                    + "the app crash."
        case .unencodedURL:
            return chinese
                ? "\(subject) 含空格或非 ASCII 字符：URL(string:) "
                    + "对这种字符串返回 nil，请求根本发不出去。"
                : "\(subject) contains spaces or non-ASCII: "
                    + "URL(string:) returns nil for it, so the "
                    + "request never leaves."
        case .queryConcatenation:
            return chinese
                ? "\(subject) 把参数直接拼进查询串：值里有 &、=、"
                    + "空格或中文就会串参或整串非法，且容易漏编码。"
                : "\(subject) splices values into the query string: "
                    + "&, =, spaces or non-ASCII in a value corrupt "
                    + "parameters or the whole URL."
        case .synchronousNetwork:
            return chinese
                ? "\(subject) 同步等网络返回：堵住当前线程，"
                    + "在主线程就是界面冻结、看门狗杀进程；"
                    + "也没有取消与状态码处理。"
                : "\(subject) blocks waiting on the network: on "
                    + "the main thread that is a frozen UI and the "
                    + "watchdog, with no cancellation or status "
                    + "handling either."
        case .missingResume:
            return chinese
                ? "\(subject) 建出来却没看到 resume()：URLSession"
                    + " 任务默认挂起，不 resume 就永远不发请求，"
                    + "回调也永远不来。"
                : "\(subject) is created but never resumed: "
                    + "URLSession tasks start suspended, so without "
                    + "resume() no request is sent and no callback "
                    + "ever arrives."
        case .ignoredStatus:
            return chinese
                ? "\(subject) 把 response 丢掉了：404/500 的错误页"
                    + "会被当成正常数据往下解，报错位置离病因很远。"
                : "\(subject) discards the response: a 404/500 "
                    + "error page gets decoded as if it were data, "
                    + "and the failure surfaces far from the cause."
        case .missingStatusCheck:
            return chinese
                ? "\(subject) 拿到了 response，但全文件没看到 "
                    + "statusCode 检查（封装层若已查可忽略）："
                    + "HTTP 错误会被当成功数据。"
                : "\(subject) receives the response but the file "
                    + "never checks statusCode (ignore if a wrapper "
                    + "does): HTTP errors pass as success data."
        case .ignoredError:
            return chinese
                ? "\(subject) 把错误丢掉了：断网、超时、取消与"
                    + "「服务器返回空数据」分不开，界面只能干等或"
                    + "显示空白。"
                : "\(subject) discards the error: offline, timeout "
                    + "and cancellation become indistinguishable "
                    + "from an empty response."
        case .missingContentType:
            return chinese
                ? "\(subject) 带了 httpBody 却没看到 Content-Type："
                    + "不少服务端会按默认类型解析失败或直接 415。"
                : "\(subject) sets httpBody with no Content-Type "
                    + "in sight: many servers mis-parse it or "
                    + "answer 415."
        case .excessiveTimeout:
            return chinese
                ? "\(subject) 超过 5 分钟：弱网下界面会长时间"
                    + "转圈，用户以为卡死；长任务应走后台 session。"
                : "\(subject) exceeds 5 minutes: on a weak network "
                    + "the UI spins forever; long transfers belong "
                    + "in a background session."
        case .delegateNotInvalidated:
            return chinese
                ? "\(subject) 带 delegate 却全项目从不 "
                    + "invalidate：session 强持有 delegate 直到失效，"
                    + "delegate（常是 self）就一直泄漏着。"
                : "\(subject) has a delegate but nothing ever "
                    + "invalidates it: the session retains its "
                    + "delegate until invalidation, leaking it "
                    + "(often self)."
        case .emptyBackgroundIdentifier:
            return chinese
                ? "\(subject) 标识为空串：后台 session 靠标识在"
                    + "App 重启后重连任务，空标识会直接抛异常或"
                    + "丢任务。"
                : "\(subject) has an empty identifier: background "
                    + "sessions reconnect by identifier after "
                    + "relaunch; an empty one throws or loses tasks."
        }
    }

    public func suggestion(chinese: Bool) -> String {
        switch kind {
        case .cleartextEndpoint:
            return chinese
                ? "换 https/wss；本地调试端点用 localhost 并只在"
                    + " Debug 配置放行，不要带进发布版。"
                : "Switch to https/wss; keep localhost debug "
                    + "endpoints in Debug builds only."
        case .atsArbitraryLoads:
            return chinese
                ? "删掉全局放行，逐域加 NSExceptionDomains 并写清"
                    + "理由；能 https 的域直接改 https。"
                : "Drop the global allowance; except domains one "
                    + "by one with a reason, and move the rest to "
                    + "https."
        case .hardcodedSecret:
            return chinese
                ? "凭据放服务端或钥匙串，客户端只拿短期 token；"
                    + "已进仓库的先轮换再删。"
                : "Keep secrets server-side or in the Keychain; "
                    + "the client holds short-lived tokens only. "
                    + "Rotate anything already committed."
        case .insecureTrust:
            return chinese
                ? "走系统默认评估，或 SecTrustEvaluateWithError "
                    + "校验后再用凭据；要固定证书就比对公钥哈希。"
                : "Use default evaluation, or verify with "
                    + "SecTrustEvaluateWithError first; pin by "
                    + "public-key hash if needed."
        case .forceUnwrappedURL:
            return chinese
                ? "guard let 解包并处理 nil，或用 URLComponents "
                    + "逐段组装；常量端点也给失败兜底。"
                : "guard let with a nil path, or build with "
                    + "URLComponents; even constant endpoints need "
                    + "a fallback."
        case .unencodedURL:
            return chinese
                ? "用 URLComponents + URLQueryItem 组装，或先"
                    + "百分号编码再 URL(string:)。"
                : "Build with URLComponents + URLQueryItem, or "
                    + "percent-encode before URL(string:)."
        case .queryConcatenation:
            return chinese
                ? "改 URLComponents.queryItems 逐项赋值，编码由"
                    + "系统做，不要手拼 & 与 =。"
                : "Assign URLComponents.queryItems item by item "
                    + "and let the system encode; stop hand-joining "
                    + "& and =."
        case .synchronousNetwork:
            return chinese
                ? "改 URLSession async/await 或 dataTask 回调，"
                    + "结果切回主线程更新界面。"
                : "Use URLSession async/await or a dataTask "
                    + "callback, hopping back to main for UI."
        case .missingResume:
            return chinese
                ? "建完立刻 resume()（或链式 .resume()）；"
                    + "存起来稍后发的写清由谁 resume。"
                : "Call resume() right away (or chain it); if "
                    + "stored for later, make the resumer explicit."
        case .ignoredStatus, .missingStatusCheck:
            return chinese
                ? "先 guard (response as? HTTPURLResponse)?."
                    + "statusCode 在 200..<300，再解数据；错误码"
                    + "单独报错。"
                : "Guard the HTTPURLResponse statusCode in "
                    + "200..<300 before decoding; surface error "
                    + "codes separately."
        case .ignoredError:
            return chinese
                ? "接住 error 并区分取消/断网/超时，给界面可重试"
                    + "的提示；try? 至少配日志。"
                : "Handle the error — cancellation vs offline vs "
                    + "timeout — with a retryable message; log at "
                    + "minimum instead of try?."
        case .missingContentType:
            return chinese
                ? "setValue(\"application/json\", "
                    + "forHTTPHeaderField: \"Content-Type\")，"
                    + "与 body 实际格式一致。"
                : "setValue(\"application/json\", "
                    + "forHTTPHeaderField: \"Content-Type\"), "
                    + "matching the actual body format."
        case .excessiveTimeout:
            return chinese
                ? "请求超时压到 30–60 秒并给取消入口；大文件走"
                    + "后台 session + 进度回调。"
                : "Cap request timeout at 30–60s with a cancel "
                    + "path; large files go to a background session "
                    + "with progress."
        case .delegateNotInvalidated:
            return chinese
                ? "用完 finishTasksAndInvalidate()，或改用 "
                    + "URLSession.shared / async 接口免 delegate。"
                : "Call finishTasksAndInvalidate() when done, or "
                    + "use URLSession.shared / async APIs with no "
                    + "delegate."
        case .emptyBackgroundIdentifier:
            return chinese
                ? "给稳定唯一的标识（如 Bundle ID + 用途），"
                    + "重启后用同一标识重连。"
                : "Use a stable unique identifier (bundle ID + "
                    + "purpose) and reconnect with it after relaunch."
        }
    }
}

/// 一次扫描的完整结果：形态清单、提示与计数。
public struct MXNetworkInspectorReport: Equatable, Sendable {
    public var sites: [MXNetworkSite] = []
    public var findings: [MXNetworkFinding] = []
    /// 参与扫描的 Swift 文件数。
    public var scannedFileCount: Int = 0
    /// 参与 ATS 检查的 plist 文件数。
    public var scannedPlistCount: Int = 0

    public init() {}

    public var warningCount: Int {
        findings.filter { $0.severity == .warning }.count
    }

    public func siteCount(_ kind: MXNetworkSiteKind) -> Int {
        sites.filter { $0.kind == kind }.count
    }

    /// 可复制的文本报告（与界面同一份数据；端点只到 host，
    /// 凭据已脱敏）。
    public func textReport(chinese: Bool) -> String {
        var lines: [String] = []
        lines.append(chinese
            ? "MiniXcode 网络检查器提示（静态分析，非运行时抓包）"
            : "MiniXcode Network Inspector Hints "
                + "(static analysis, not runtime traffic capture)")
        lines.append(chinese
            ? "扫描 \(scannedFileCount) 个 Swift 文件 · "
                + "\(scannedPlistCount) 个 plist · "
                + "URLSession \(siteCount(.session)) · "
                + "URLRequest \(siteCount(.request)) · "
                + "任务 \(siteCount(.task)) · "
                + "端点 \(siteCount(.endpoint)) · "
                + "请求头 \(siteCount(.header)) · "
                + "可达性 \(siteCount(.reachability)) · "
                + "认证 delegate \(siteCount(.authDelegate))"
            : "Scanned \(scannedFileCount) Swift files · "
                + "\(scannedPlistCount) plists · "
                + "URLSession \(siteCount(.session)) · "
                + "URLRequest \(siteCount(.request)) · "
                + "tasks \(siteCount(.task)) · "
                + "endpoints \(siteCount(.endpoint)) · "
                + "headers \(siteCount(.header)) · "
                + "reachability \(siteCount(.reachability)) · "
                + "auth delegates \(siteCount(.authDelegate))")
        lines.append("")
        lines.append(chinese ? "提示（\(findings.count)）"
                              : "Findings (\(findings.count))")
        if findings.isEmpty {
            lines.append(chinese
                ? "未发现已知网络问题形态（静态扫描看不到运行时"
                    + "流量，须 Xcode Network 报告 / 抓包复核）。"
                : "No known networking shapes found (static scan "
                    + "cannot see runtime traffic; verify with "
                    + "Xcode's Network report or a proxy).")
        }
        for finding in findings {
            lines.append("- [\(finding.severity.title(chinese: chinese))·"
                + "\(finding.confidence.title(chinese: chinese))] "
                + "\(finding.title(chinese: chinese))："
                + "\(finding.subject)"
                + "（\(finding.locationText)）")
            lines.append("  \(finding.detail(chinese: chinese))")
            lines.append("  \(chinese ? "建议" : "Fix")："
                + finding.suggestion(chinese: chinese))
        }
        lines.append("")
        lines.append(chinese ? "网络形态清单" : "Networking Sites")
        if sites.isEmpty {
            lines.append(chinese
                ? "未发现 URLSession/URLRequest/任务/端点等网络形态。"
                : "No URLSession/URLRequest/task/endpoint sites found.")
        }
        for site in sites {
            lines.append("- [\(site.kind.title(chinese: chinese))] "
                + "\(site.subject)（\(site.locationText)）")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 分析器

public enum MXNetworkInspector {

    /// 扫描项目文件快照（未保存编辑也算），返回形态清单与提示。
    /// Swift 文件查网络形态；plist 只查 ATS 放行键。
    public static func analyze(
        files: [ProjectFileSnapshot]
    ) -> MXNetworkInspectorReport {
        var worker = Worker(files: files)
        return worker.run()
    }
}

// MARK: 内部工作结构

private struct NetworkFileScan {
    var path: String
    var original: String
    /// 注释与字符串全遮罩（代码形态用）。
    var masked: String
    /// 只遮注释、保留字符串（字面量提取用）。
    var commentMasked: String
    var lineStarts: [Int]

    init(path: String, content: String) {
        let units = Array(content.utf16)
        var starts = [0]
        for (index, unit) in units.enumerated() where unit == 0x0A {
            starts.append(index + 1)
        }
        self.path = path
        self.original = content
        self.masked = SwiftSourceMask.mask(content)
        self.commentMasked = maskComments(content)
        self.lineStarts = starts
    }

    func line(forOffset offset: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= offset {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low + 1
    }

    func text(
        _ source: String, from start: Int, to end: Int
    ) -> String {
        let ns = source as NSString
        let lo = max(0, min(start, ns.length))
        let hi = max(lo, min(end, ns.length))
        return ns.substring(
            with: NSRange(location: lo, length: hi - lo)
        )
    }
}

/// 只把注释等长遮罩、保留字符串字面量：字面量里的 // 不是
/// 注释，注释里的假 URL / 假 token 不进字面量提取。
private func maskComments(_ source: String) -> String {
    let units = Array(source.utf16)
    var out = units
    let space: UInt16 = 0x20
    let newline: UInt16 = 0x0A
    func blank(_ range: Range<Int>) {
        for index in range
        where index < out.count && out[index] != newline {
            out[index] = space
        }
    }
    var i = 0
    while i < units.count {
        let c = units[i]
        if c == 0x22 { // 字符串整体跳过（不遮）
            let isMultiline = i + 2 < units.count
                && units[i + 1] == 0x22 && units[i + 2] == 0x22
            var j = i + (isMultiline ? 3 : 1)
            while j < units.count {
                if units[j] == 0x5C { j += 2; continue }
                if units[j] == newline, !isMultiline { break }
                if units[j] == 0x22 {
                    if isMultiline {
                        if j + 2 < units.count,
                           units[j + 1] == 0x22,
                           units[j + 2] == 0x22 {
                            j += 3
                            break
                        }
                    } else {
                        j += 1
                        break
                    }
                }
                j += 1
            }
            i = j
            continue
        }
        if c == 0x2F, i + 1 < units.count, units[i + 1] == 0x2F {
            var j = i
            while j < units.count, units[j] != newline { j += 1 }
            blank(i..<j)
            i = j
            continue
        }
        if c == 0x2F, i + 1 < units.count, units[i + 1] == 0x2A {
            var depth = 1
            var j = i + 2
            while j < units.count, depth > 0 {
                if units[j] == 0x2F, j + 1 < units.count,
                   units[j + 1] == 0x2A {
                    depth += 1
                    j += 2
                } else if units[j] == 0x2A, j + 1 < units.count,
                          units[j + 1] == 0x2F {
                    depth -= 1
                    j += 2
                } else {
                    j += 1
                }
            }
            blank(i..<j)
            i = j
            continue
        }
        i += 1
    }
    return String(decoding: out, as: UTF16.self)
}

private struct NetworkRegexHit {
    var range: NSRange
    var groups: [String?]
    var groupRanges: [NSRange]
    var text: String
}

private func networkRegexHits(
    _ pattern: String, in source: String,
    caseInsensitive: Bool = false
) -> [NetworkRegexHit] {
    let options: NSRegularExpression.Options =
        caseInsensitive ? [.caseInsensitive] : []
    guard let regex = try? NSRegularExpression(
        pattern: pattern, options: options
    ) else { return [] }
    let ns = source as NSString
    let full = NSRange(location: 0, length: ns.length)
    return regex.matches(in: source, range: full).map { match in
        var groups: [String?] = []
        var ranges: [NSRange] = []
        for index in 0..<match.numberOfRanges {
            let range = match.range(at: index)
            ranges.append(range)
            groups.append(
                range.location == NSNotFound
                    ? nil : ns.substring(with: range)
            )
        }
        return NetworkRegexHit(
            range: match.range, groups: groups,
            groupRanges: ranges, text: ns.substring(with: match.range)
        )
    }
}

private func networkCollapsed(_ text: String, limit: Int = 80) -> String {
    let joined = text
        .split(whereSeparator: { $0.isWhitespace })
        .joined(separator: " ")
    if joined.count <= limit { return joined }
    return String(joined.prefix(limit)) + "…"
}

/// 字符串字面量（值 + 含引号的区间）。插值 \(...) 里的引号会
/// 让正则提前收尾，这类字面量值截断——查询拼接判定只看
/// 是否含 ? 与 \(，截断不影响结论。
private struct NetworkLiteral {
    var value: String
    var range: NSRange
}

private struct Worker {
    var swiftFiles: [ProjectFileSnapshot]
    var plistFiles: [ProjectFileSnapshot]
    var scans: [NetworkFileScan] = []
    /// 全项目是否出现 session 失效调用（delegate 提示用）。
    var hasInvalidate = false
    /// 全项目是否出现 Content-Type（缺失提示按文件判，
    /// 这里只作封装层豁免：任一文件设过就不再逐文件报）。
    var hasContentType = false

    init(files: [ProjectFileSnapshot]) {
        self.swiftFiles = files.filter {
            SymbolIndex.isSwiftPath($0.path)
        }
        self.plistFiles = files.filter {
            ($0.path as NSString).pathExtension.lowercased() == "plist"
        }
        self.scans = swiftFiles.map {
            NetworkFileScan(path: $0.path, content: $0.content)
        }
        for scan in scans {
            if scan.masked.contains("invalidateAndCancel")
                || scan.masked.contains("finishTasksAndInvalidate")
                || scan.masked.contains(".reset(") {
                hasInvalidate = true
            }
            if scan.commentMasked.contains("Content-Type") {
                hasContentType = true
            }
        }
    }

    mutating func run() -> MXNetworkInspectorReport {
        var report = MXNetworkInspectorReport()
        report.scannedFileCount = swiftFiles.count
        report.scannedPlistCount = plistFiles.count
        for scan in scans {
            let result = scanFile(scan)
            report.sites.append(contentsOf: result.sites)
            report.findings.append(contentsOf: result.findings)
        }
        for plist in plistFiles {
            report.findings.append(contentsOf: atsFindings(plist))
        }
        var seenSites: Set<String> = []
        report.sites = report.sites
            .filter { seenSites.insert($0.id).inserted }
            .sorted {
                ($0.filePath, $0.line, $0.kind.rawValue, $0.subject)
                    < ($1.filePath, $1.line, $1.kind.rawValue, $1.subject)
            }
        var seenFindings: Set<String> = []
        report.findings = report.findings
            .filter { seenFindings.insert($0.id).inserted }
            .sorted {
                ($0.severity.sortOrder, $0.filePath, $0.line,
                 $0.kind.rawValue, $0.subject)
                    < ($1.severity.sortOrder, $1.filePath, $1.line,
                       $1.kind.rawValue, $1.subject)
            }
        return report
    }

    // MARK: 单文件扫描

    private func scanFile(
        _ scan: NetworkFileScan
    ) -> (sites: [MXNetworkSite], findings: [MXNetworkFinding]) {
        var sites: [MXNetworkSite] = []
        var findings: [MXNetworkFinding] = []
        let literals = extractLiterals(scan)

        func addSite(
            _ kind: MXNetworkSiteKind, _ subject: String,
            _ range: NSRange
        ) {
            sites.append(MXNetworkSite(
                kind: kind, subject: subject, filePath: scan.path,
                line: scan.line(forOffset: range.location),
                nameRange: range
            ))
        }
        func addFinding(
            _ kind: MXNetworkFindingKind,
            _ severity: MXNetworkSeverity,
            _ confidence: MXNetworkConfidence,
            _ subject: String, _ range: NSRange
        ) {
            findings.append(MXNetworkFinding(
                kind: kind, severity: severity, confidence: confidence,
                subject: subject, filePath: scan.path,
                line: scan.line(forOffset: range.location),
                nameRange: range
            ))
        }

        collectSites(scan, literals: literals, addSite: addSite)
        collectLiteralFindings(
            scan, literals: literals, addFinding: addFinding
        )
        collectCodeFindings(scan, addFinding: addFinding)
        return (sites, findings)
    }

    private func extractLiterals(
        _ scan: NetworkFileScan
    ) -> [NetworkLiteral] {
        var literals: [NetworkLiteral] = []
        for hit in networkRegexHits(
            "\"\"\"([\\s\\S]*?)\"\"\"", in: scan.commentMasked
        ) {
            literals.append(NetworkLiteral(
                value: hit.groups[1] ?? "", range: hit.range
            ))
        }
        for hit in networkRegexHits(
            "\"((?:\\\\.|[^\"\\\\\\n])*)\"", in: scan.commentMasked
        ) {
            // 三引号字面量内部会被单引号正则再切一遍，跳过落在
            // 已收多行字面量区间内的。
            let insideMultiline = literals.contains {
                hit.range.location >= $0.range.location
                    && hit.range.location
                        < $0.range.location + $0.range.length
            }
            if insideMultiline { continue }
            literals.append(NetworkLiteral(
                value: hit.groups[1] ?? "", range: hit.range
            ))
        }
        return literals.sorted {
            $0.range.location < $1.range.location
        }
    }

    /// scheme://host（host 含端口）；解析不出返回 nil。
    private func endpointSubject(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let hits = networkRegexHits(
            "^(https?|wss?)://([^/\\s\"'?#\\\\]+)", in: trimmed,
            caseInsensitive: true
        )
        guard let hit = hits.first,
              let scheme = hit.groups[1],
              let host = hit.groups[2] else { return nil }
        return "\(scheme.lowercased())://\(host.lowercased())"
    }

    private func isLoopback(_ subject: String) -> Bool {
        subject.contains("://localhost")
            || subject.contains("://127.0.0.1")
            || subject.contains("://[::1]")
            || subject.contains("://0.0.0.0")
    }

    private func isPlaceholder(_ value: String) -> Bool {
        let lower = value.lowercased()
        return lower.contains("<#")
            || lower.contains("your-") || lower.contains("your_")
            || lower.contains("example") || lower.contains("xxx")
            || lower.contains("placeholder") || lower.contains("${")
            || lower.contains("todo") || lower.contains("changeme")
    }

    // MARK: 形态清单

    private func collectSites(
        _ scan: NetworkFileScan, literals: [NetworkLiteral],
        addSite: (MXNetworkSiteKind, String, NSRange) -> Void
    ) {
        for hit in networkRegexHits(
            "\\bURLSession\\.shared\\b", in: scan.masked
        ) {
            addSite(.session, "URLSession.shared", hit.range)
        }
        for hit in networkRegexHits(
            "\\bURLSession\\s*\\(\\s*configuration\\s*:", in: scan.masked
        ) {
            addSite(.session, "URLSession(configuration:…)", hit.range)
        }
        for hit in networkRegexHits(
            "\\bURLSessionConfiguration\\.(default|ephemeral|background)\\b",
            in: scan.masked
        ) {
            addSite(
                .session,
                "URLSessionConfiguration.\(hit.groups[1] ?? "default")",
                hit.range
            )
        }
        for hit in networkRegexHits(
            "\\bURLRequest\\s*\\(", in: scan.masked
        ) {
            addSite(.request, "URLRequest(…)", hit.range)
        }
        for hit in networkRegexHits(
            "\\.(dataTask|downloadTask|uploadTask|webSocketTask|"
                + "streamTask)\\s*\\(",
            in: scan.masked
        ) {
            addSite(.task, "\(hit.groups[1] ?? "dataTask")(…)", hit.range)
        }
        for hit in networkRegexHits(
            "\\.(data|download|bytes)\\s*\\(\\s*(?:from|for)\\s*:",
            in: scan.masked
        ) {
            addSite(
                .task, "\(hit.groups[1] ?? "data")(from:/for:)",
                hit.range
            )
        }
        for literal in literals {
            if let subject = endpointSubject(literal.value) {
                addSite(.endpoint, subject, literal.range)
            }
        }
        for hit in networkRegexHits(
            "\\bURLComponents\\s*\\(", in: scan.masked
        ) {
            addSite(.endpoint, "URLComponents(…)", hit.range)
        }
        for hit in networkRegexHits(
            "\\bURL\\s*\\(\\s*string\\s*:", in: scan.masked
        ) {
            // 紧跟字面量的已由端点字面量登记，不重复计数。
            let after = scan.text(
                scan.commentMasked,
                from: hit.range.location + hit.range.length,
                to: hit.range.location + hit.range.length + 8
            )
            if after.trimmingCharacters(in: .whitespaces)
                .hasPrefix("\"") {
                continue
            }
            addSite(.endpoint, "URL(string:…)", hit.range)
        }
        for hit in networkRegexHits(
            "\\b(?:setValue|addValue)\\s*\\([^;]{0,160}?"
                + "forHTTPHeaderField\\s*:",
            in: scan.masked
        ) {
            addSite(.header, "setValue(…forHTTPHeaderField:)", hit.range)
        }
        for hit in networkRegexHits(
            "\\bhttpAdditionalHeaders\\b", in: scan.masked
        ) {
            addSite(.header, "httpAdditionalHeaders", hit.range)
        }
        for hit in networkRegexHits(
            "\\b(NWPathMonitor|SCNetworkReachability\\w*)\\b",
            in: scan.masked
        ) {
            addSite(.reachability, hit.groups[1] ?? hit.text, hit.range)
        }
        for hit in networkRegexHits(
            "\\bURLSession(?:Data|Download|Task|WebSocket)?Delegate\\b",
            in: scan.masked
        ) {
            addSite(.authDelegate, hit.text, hit.range)
        }
        for hit in networkRegexHits(
            "\\bdidReceive\\s+challenge\\b", in: scan.masked
        ) {
            addSite(.authDelegate, "didReceive challenge", hit.range)
        }
    }

    // MARK: 字面量类提示

    private func collectLiteralFindings(
        _ scan: NetworkFileScan, literals: [NetworkLiteral],
        addFinding: (MXNetworkFindingKind, MXNetworkSeverity,
                     MXNetworkConfidence, String, NSRange) -> Void
    ) {
        var secretRanges: [NSRange] = []
        func addSecret(
            _ subject: String, _ range: NSRange,
            _ confidence: MXNetworkConfidence
        ) {
            let duplicate = secretRanges.contains {
                range.location < $0.location + $0.length
                    && $0.location < range.location + range.length
            }
            guard !duplicate else { return }
            secretRanges.append(range)
            addFinding(
                .hardcodedSecret, .warning, confidence, subject, range
            )
        }

        for literal in literals {
            let value = literal.value
            if let subject = endpointSubject(value) {
                let cleartext = subject.hasPrefix("http://")
                    || subject.hasPrefix("ws://")
                if cleartext, !isLoopback(subject) {
                    addFinding(
                        .cleartextEndpoint, .warning, .likely,
                        subject, literal.range
                    )
                }
                let hasSpace = value.contains(" ")
                let hasNonASCII = value.unicodeScalars.contains {
                    $0.value > 127
                }
                if hasSpace || hasNonASCII {
                    addFinding(
                        .unencodedURL, .info, .likely,
                        subject, literal.range
                    )
                }
            }
            // 查询串拼接：字面量含 ?…= 且带插值，或紧跟 + 拼接。
            if value.contains("?"), value.contains("=") {
                let after = scan.text(
                    scan.commentMasked,
                    from: literal.range.location + literal.range.length,
                    to: literal.range.location + literal.range.length + 16
                )
                let concatenated = after
                    .trimmingCharacters(in: .whitespaces)
                    .hasPrefix("+")
                if value.contains("\\(") || concatenated {
                    let subject = endpointSubject(value)
                        ?? networkCollapsed(
                            String(value.prefix(40)), limit: 40
                        )
                    addFinding(
                        .queryConcatenation, .info, .possible,
                        subject, literal.range
                    )
                }
            }
            if isPlaceholder(value) { continue }
            if networkRegexHits(
                "(?i)\\bbearer\\s+[A-Za-z0-9._\\-]{8,}", in: value
            ).first != nil {
                addSecret("Authorization: Bearer •••", literal.range,
                          .likely)
            } else if networkRegexHits(
                "(?i)(api[_-]?key|access[_-]?token|client[_-]?secret)"
                    + "\\s*[:=]\\s*[^\\s\"'&]{6,}",
                in: value
            ).first != nil {
                addSecret("api_key/token •••", literal.range, .likely)
            }
        }

        // 凭据变量赋值 / Authorization 头字面量（值不进报告）。
        for hit in networkRegexHits(
            "\\b(apiKey|api_key|accessToken|authToken|clientSecret|"
                + "secretKey|password)\\s*(?::[^=\\n]+)?=\\s*"
                + "\"([^\"]{8,})\"",
            in: scan.commentMasked
        ) {
            guard let name = hit.groups[1],
                  let value = hit.groups[2],
                  !isPlaceholder(value) else { continue }
            addSecret("\(name) = \"•••\"", hit.range, .possible)
        }
        for hit in networkRegexHits(
            "\\b(?:setValue|addValue)\\s*\\(\\s*\"([^\"]{8,})\"\\s*,"
                + "\\s*forHTTPHeaderField\\s*:\\s*\"Authorization\"",
            in: scan.commentMasked
        ) {
            guard let value = hit.groups[1],
                  !isPlaceholder(value) else { continue }
            addSecret(
                "Authorization 头字面量 •••", hit.range, .possible
            )
        }
        for hit in networkRegexHits(
            "\\bbackground\\s*\\(\\s*withIdentifier\\s*:\\s*\"\\s*\"",
            in: scan.commentMasked
        ) {
            addFinding(
                .emptyBackgroundIdentifier, .warning, .likely,
                "background(withIdentifier: \"\")", hit.range
            )
        }
    }

    // MARK: 代码形态类提示

    private func collectCodeFindings(
        _ scan: NetworkFileScan,
        addFinding: (MXNetworkFindingKind, MXNetworkSeverity,
                     MXNetworkConfidence, String, NSRange) -> Void
    ) {
        let masked = scan.masked
        let fileHasStatusCheck = masked.contains("statusCode")
        let fileHasTrustEvaluation = masked.contains("SecTrustEvaluate")
            || masked.contains("SecTrustCopy")
            || masked.contains("SecTrustSetAnchorCertificates")

        for hit in networkRegexHits(
            "\\bURL\\s*\\(\\s*string\\s*:[^)]*\\)\\s*!", in: masked
        ) {
            addFinding(
                .forceUnwrappedURL, .warning, .likely,
                "URL(string:…)!", hit.range
            )
        }
        for hit in networkRegexHits(
            "\\bNSURLConnection\\.sendSynchronousRequest\\b", in: masked
        ) {
            addFinding(
                .synchronousNetwork, .warning, .likely,
                "sendSynchronousRequest", hit.range
            )
        }
        for hit in networkRegexHits(
            "\\b(Data|String|NSData)\\s*\\(\\s*contentsOf\\s*:\\s*"
                + "([A-Za-z_][A-Za-z0-9_.]*)",
            in: masked
        ) {
            guard let type = hit.groups[1],
                  let argument = hit.groups[2] else { continue }
            let lower = argument.lowercased()
            // 本地文件读不算网络：fileURL / path / bundle 等放行。
            guard lower.contains("url"),
                  !lower.contains("file"),
                  !lower.contains("path"),
                  !lower.contains("bundle") else { continue }
            addFinding(
                .synchronousNetwork, .warning, .possible,
                "\(type)(contentsOf: \(argument))", hit.range
            )
        }

        // async 解构丢 response / try? 丢 error。
        for hit in networkRegexHits(
            "\\b(?:let|var)\\s*\\(\\s*[A-Za-z_][A-Za-z0-9_]*\\s*,"
                + "\\s*_\\s*\\)\\s*=\\s*try\\s+await\\s+[\\s\\S]{0,120}?"
                + "\\.(?:data|download|bytes)\\s*\\(",
            in: masked
        ) {
            addFinding(
                .ignoredStatus, .info, .likely,
                networkCollapsed(hit.text), hit.range
            )
        }
        for hit in networkRegexHits(
            "\\b(?:let|var)\\s*\\(\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*,"
                + "\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*\\)\\s*=\\s*try"
                + "\\s+await\\s+[\\s\\S]{0,120}?\\.(?:data|download|bytes)\\s*\\(",
            in: masked
        ) where !fileHasStatusCheck {
            addFinding(
                .missingStatusCheck, .info, .possible,
                networkCollapsed(hit.text), hit.range
            )
        }
        for hit in networkRegexHits(
            "\\btry\\?\\s+await\\s+[\\s\\S]{0,120}?"
                + "\\.(?:data|download|bytes)\\s*\\(",
            in: masked
        ) {
            addFinding(
                .ignoredError, .info, .likely,
                networkCollapsed(hit.text), hit.range
            )
        }

        // 完成回调参数丢弃（前文须是任务创建，避免误认普通闭包）。
        for hit in networkRegexHits(
            "\\{\\s*([A-Za-z_][A-Za-z0-9_]*|_)\\s*,\\s*"
                + "([A-Za-z_][A-Za-z0-9_]*|_)\\s*,\\s*"
                + "([A-Za-z_][A-Za-z0-9_]*|_)\\s+in\\b",
            in: masked
        ) {
            let before = scan.text(
                masked,
                from: max(0, hit.range.location - 400),
                to: hit.range.location
            )
            guard before.contains("dataTask")
                || before.contains("downloadTask")
                || before.contains("uploadTask") else { continue }
            let dataParam = hit.groups[1] ?? "_"
            let responseParam = hit.groups[2] ?? "_"
            let errorParam = hit.groups[3] ?? "_"
            if responseParam == "_", dataParam != "_" {
                addFinding(
                    .ignoredStatus, .info, .likely,
                    "{ \(dataParam), _, \(errorParam) in … }",
                    hit.range
                )
            } else if responseParam != "_", !fileHasStatusCheck {
                addFinding(
                    .missingStatusCheck, .info, .possible,
                    "{ \(dataParam), \(responseParam), "
                        + "\(errorParam) in … }",
                    hit.range
                )
            }
            if errorParam == "_", dataParam != "_" {
                addFinding(
                    .ignoredError, .info, .likely,
                    "{ \(dataParam), \(responseParam), _ in … }",
                    hit.range
                )
            }
        }

        collectMissingResume(scan, addFinding: addFinding)

        // 证书信任绕过。
        for hit in networkRegexHits(
            "\\ballowsAnyHTTPSCertificate\\b", in: masked
        ) {
            addFinding(
                .insecureTrust, .warning, .likely,
                "allowsAnyHTTPSCertificate", hit.range
            )
        }
        if !fileHasTrustEvaluation {
            for hit in networkRegexHits(
                "\\bURLCredential\\s*\\(\\s*trust\\s*:", in: masked
            ) {
                addFinding(
                    .insecureTrust, .warning, .possible,
                    "URLCredential(trust:…)", hit.range
                )
            }
            for hit in networkRegexHits(
                "\\bSecTrustSetExceptions\\b", in: masked
            ) {
                addFinding(
                    .insecureTrust, .warning, .possible,
                    "SecTrustSetExceptions", hit.range
                )
            }
        }

        // 带 delegate 的 session 从不失效。
        if !hasInvalidate {
            for hit in networkRegexHits(
                "\\bURLSession\\s*\\(\\s*configuration\\s*:[^;]{0,200}?"
                    + "delegate\\s*:\\s*(self|[A-Za-z_][A-Za-z0-9_.]*)",
                in: masked
            ) {
                guard let delegate = hit.groups[1],
                      delegate != "nil" else { continue }
                addFinding(
                    .delegateNotInvalidated, .info, .possible,
                    "URLSession(delegate: \(delegate))", hit.range
                )
            }
        }

        // 超时过大。
        for hit in networkRegexHits(
            "\\b(timeoutIntervalForRequest|timeoutIntervalForResource|"
                + "timeoutInterval)\\s*(?:=|:)\\s*"
                + "([0-9]+(?:\\.[0-9]+)?)",
            in: masked
        ) {
            guard let name = hit.groups[1],
                  let raw = hit.groups[2],
                  let value = Double(raw), value > 300 else { continue }
            addFinding(
                .excessiveTimeout, .info, .possible,
                "\(name) = \(raw)", hit.range
            )
        }

        // 带 body 未设 Content-Type（全项目设过一处即豁免，
        // 封装层统一加头时不逐文件吵）。
        if !hasContentType, masked.contains("httpBody") {
            for hit in networkRegexHits(
                "\\bhttpMethod\\s*=\\s*\"(POST|PUT|PATCH)\"",
                in: scan.commentMasked
            ) {
                addFinding(
                    .missingContentType, .info, .possible,
                    "httpMethod = \"\(hit.groups[1] ?? "POST")\""
                        + " + httpBody",
                    hit.range
                )
            }
        }
    }

    /// 任务建了不 resume：裸调用看链式 .resume()；局部变量
    /// 看全文件有无 <变量>.resume()，且变量没有被 return /
    /// 存进属性 / 传出去（出现次数 > 声明那一次就放行）。
    private func collectMissingResume(
        _ scan: NetworkFileScan,
        addFinding: (MXNetworkFindingKind, MXNetworkSeverity,
                     MXNetworkConfidence, String, NSRange) -> Void
    ) {
        let masked = scan.masked
        let units = Array(masked.utf16)
        for hit in networkRegexHits(
            "\\.(dataTask|downloadTask|uploadTask|webSocketTask|"
                + "streamTask)\\s*\\(",
            in: masked
        ) {
            let taskName = hit.groups[1] ?? "dataTask"
            // 向前找本条语句的开头（上一个 ; { } 之后）。
            var statementStart = hit.range.location
            while statementStart > 0 {
                let unit = units[statementStart - 1]
                if unit == 0x3B || unit == 0x7B || unit == 0x7D {
                    break
                }
                statementStart -= 1
            }
            let prefix = scan.text(
                masked, from: statementStart, to: hit.range.location
            )
            if let assignment = networkRegexHits(
                "\\b(?:let|var)\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*"
                    + "(?::[^=]+)?=[^=]*$",
                in: prefix
            ).last, let variable = assignment.groups[1] {
                if masked.contains("\(variable).resume(") { continue }
                let occurrences = networkRegexHits(
                    "\\b\(variable)\\b", in: masked
                ).count
                // 声明之外还被用过（return/存储/传递/取消等），
                // 可能别处 resume，只标有可能；只出现一次是
                // 建了就丢，很可能永远不发。
                addFinding(
                    .missingResume, .warning,
                    occurrences <= 1 ? .likely : .possible,
                    "\(variable) = …\(taskName)(…)", hit.range
                )
                continue
            }
            // 存进属性（self.task = / task =）、return 出去或
            // 作为参数传出去的可能别处 resume，不报；只有裸
            // 语句调用（接收者链 + 任务）必须链式 resume。
            if prefix.contains("=") || prefix.contains("(")
                || prefix.contains(",")
                || prefix.contains("return") { continue }
            let openParen = hit.range.location + hit.range.length - 1
            guard let afterCall = indexAfterCall(
                units: units, openParen: openParen
            ) else { continue }
            let tail = scan.text(
                masked, from: afterCall,
                to: min(units.count, afterCall + 24)
            )
            if tail.trimmingCharacters(in: .whitespacesAndNewlines)
                .hasPrefix(".resume(") {
                continue
            }
            addFinding(
                .missingResume, .warning, .likely,
                "\(taskName)(…) 未 resume", hit.range
            )
        }
    }

    /// 从 '(' 起跳过配平的 (...) 与可选尾随闭包 {...}，
    /// 返回其后第一个字符的偏移。遮罩后字符串/注释已空白，
    /// 括号计数可信。
    private func indexAfterCall(units: [UInt16], openParen: Int) -> Int? {
        func skipBalanced(from start: Int, open: UInt16,
                          close: UInt16) -> Int? {
            var depth = 0
            var index = start
            while index < units.count {
                if units[index] == open { depth += 1 }
                if units[index] == close {
                    depth -= 1
                    if depth == 0 { return index + 1 }
                }
                index += 1
            }
            return nil
        }
        guard var index = skipBalanced(
            from: openParen, open: 0x28, close: 0x29
        ) else { return nil }
        while index < units.count,
              units[index] == 0x20 || units[index] == 0x09
                || units[index] == 0x0A || units[index] == 0x0D {
            index += 1
        }
        if index < units.count, units[index] == 0x7B {
            guard let afterClosure = skipBalanced(
                from: index, open: 0x7B, close: 0x7D
            ) else { return nil }
            index = afterClosure
        }
        return index
    }

    // MARK: ATS（plist）

    private func atsFindings(
        _ plist: ProjectFileSnapshot
    ) -> [MXNetworkFinding] {
        var findings: [MXNetworkFinding] = []
        let scan = NetworkFileScan(
            path: plist.path, content: plist.content
        )
        let keys = [
            "NSAllowsArbitraryLoads",
            "NSExceptionAllowsInsecureHTTPLoads",
            "NSAllowsLocalNetworking",
        ]
        for key in keys {
            for hit in networkRegexHits(
                "<key>\(key)</key>\\s*<true\\s*/>", in: plist.content
            ) {
                // NSAllowsLocalNetworking 只放行本地网络，
                // 是正当配置，不报；前两个才是明文放行。
                guard key != "NSAllowsLocalNetworking" else { continue }
                findings.append(MXNetworkFinding(
                    kind: .atsArbitraryLoads, severity: .warning,
                    confidence: .likely, subject: key,
                    filePath: plist.path,
                    line: scan.line(forOffset: hit.range.location),
                    nameRange: hit.range
                ))
            }
        }
        return findings
    }
}
