import Combine
import Foundation

// MARK: - 模型

/// 崩溃线程的一帧。符号化到什么程度取决于日志本身：
/// .ips 里有 symbol 就显示，没有就只显示镜像 + 偏移，不编造函数名。
public struct CrashFrame: Identifiable, Codable, Equatable, Sendable {
    public var index: Int
    public var imageName: String
    /// 帧地址（旧 .crash）或镜像内偏移（.ips），十六进制文本。
    public var address: String
    public var symbol: String?
    /// 符号偏移，如 "+ 123" 或 "symbolLocation" 数值文本。
    public var symbolOffset: String?
    /// 是否属于崩溃 App 自身的镜像（界面高亮，先看这些帧）。
    public var isAppFrame: Bool

    public var id: Int { index }

    public init(
        index: Int,
        imageName: String,
        address: String,
        symbol: String? = nil,
        symbolOffset: String? = nil,
        isAppFrame: Bool = false
    ) {
        self.index = index
        self.imageName = imageName
        self.address = address
        self.symbol = symbol
        self.symbolOffset = symbolOffset
        self.isAppFrame = isAppFrame
    }

    public var displayText: String {
        var text = "\(index)  \(imageName)  \(address)"
        if let symbol {
            text += "  \(symbol)"
            if let symbolOffset { text += " + \(symbolOffset)" }
        }
        return text
    }
}

/// 一份解析好的崩溃报告。字段解析不到就是 nil，界面显示「未知」，
/// 不拿文件名之类冒充。
public struct CrashReport: Identifiable, Codable, Equatable, Sendable {
    /// 沙盒内文件名（唯一），也是 id。
    public var fileName: String
    public var processName: String
    public var bundleIdentifier: String?
    public var appVersion: String?
    public var osVersion: String?
    public var deviceModel: String?
    public var crashedAt: Date?
    public var exceptionType: String?
    public var exceptionCodes: String?
    public var terminationReason: String?
    public var crashedThreadName: String?
    /// 崩溃线程的帧（按日志顺序）。
    public var frames: [CrashFrame]
    /// 原始日志全文（详情页可看/可复制/可分享原文件）。
    public var rawText: String
    public var importedAt: Date

    public var id: String { fileName }

    public init(
        fileName: String,
        processName: String,
        bundleIdentifier: String? = nil,
        appVersion: String? = nil,
        osVersion: String? = nil,
        deviceModel: String? = nil,
        crashedAt: Date? = nil,
        exceptionType: String? = nil,
        exceptionCodes: String? = nil,
        terminationReason: String? = nil,
        crashedThreadName: String? = nil,
        frames: [CrashFrame] = [],
        rawText: String,
        importedAt: Date = Date()
    ) {
        self.fileName = fileName
        self.processName = processName
        self.bundleIdentifier = bundleIdentifier
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.deviceModel = deviceModel
        self.crashedAt = crashedAt
        self.exceptionType = exceptionType
        self.exceptionCodes = exceptionCodes
        self.terminationReason = terminationReason
        self.crashedThreadName = crashedThreadName
        self.frames = frames
        self.rawText = rawText
        self.importedAt = importedAt
    }

    public var appFrames: [CrashFrame] { frames.filter(\.isAppFrame) }

    /// 一句话摘要：进程 + 异常 + 第一帧 App 代码。
    public var summaryText: String {
        var parts = [processName]
        if let exceptionType { parts.append(exceptionType) }
        if let first = appFrames.first, let symbol = first.symbol {
            parts.append(symbol)
        }
        return parts.joined(separator: " · ")
    }

    /// 复制用的纯文本摘要（关键字段 + App 帧）。
    public var plainTextSummary: String {
        var lines = ["崩溃报告：\(fileName)"]
        lines.append("进程：\(processName)")
        if let bundleIdentifier { lines.append("Bundle ID：\(bundleIdentifier)") }
        if let appVersion { lines.append("版本：\(appVersion)") }
        if let osVersion { lines.append("系统：\(osVersion)") }
        if let deviceModel { lines.append("设备：\(deviceModel)") }
        if let crashedAt {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            lines.append("时间：\(formatter.string(from: crashedAt))")
        }
        if let exceptionType { lines.append("异常：\(exceptionType)") }
        if let exceptionCodes { lines.append("异常码：\(exceptionCodes)") }
        if let terminationReason { lines.append("终止原因：\(terminationReason)") }
        if let crashedThreadName { lines.append("崩溃线程：\(crashedThreadName)") }
        if !appFrames.isEmpty {
            lines.append("App 帧：")
            lines.append(contentsOf: appFrames.map { "  " + $0.displayText })
        }
        return lines.joined(separator: "\n")
    }
}

public enum CrashLogError: Error, Equatable, LocalizedError {
    case unrecognizedFormat(String)
    case unreadableFile(String)

    public var errorDescription: String? {
        switch self {
        case .unrecognizedFormat(let name):
            return "「\(name)」不是可识别的崩溃日志（支持 .ips 与旧版 .crash 文本）。"
        case .unreadableFile(let name):
            return "读不到「\(name)」的内容。"
        }
    }
}

// MARK: - 解析器

/// 解析 iOS 崩溃日志两种真格式：
/// - `.ips`：第一行 JSON 头 + JSON 正文（iOS 15+ 分析数据导出格式）；
/// - 旧版 `.crash` 纯文本（Xcode Organizer 导出）。
/// 两者都认不出（无进程名/异常/帧）返回 nil，调用方如实报错。
public enum CrashLogParser {

    public static func parse(text: String, fileName: String) -> CrashReport? {
        if let report = parseIPS(text: text, fileName: fileName) {
            return report
        }
        return parseLegacy(text: text, fileName: fileName)
    }

    // MARK: .ips（JSON）

    private static func parseIPS(text: String, fileName: String) -> CrashReport? {
        let lines = text.components(separatedBy: "\n")
        let header: [String: Any]
        let body: [String: Any]
        if lines.count >= 2, let parsedHeader = jsonObject(lines[0]),
           let bodyData = lines.dropFirst().joined(separator: "\n")
               .data(using: .utf8),
           let parsedBody = (try? JSONSerialization.jsonObject(with: bodyData))
               as? [String: Any],
           parsedBody["procName"] != nil || parsedHeader["app_name"] != nil {
            // 标准 .ips：第一行 JSON 头 + JSON 正文。
            header = parsedHeader
            body = parsedBody
        } else if let whole = jsonObject(text), whole["procName"] != nil {
            // 无头行的纯 JSON 正文。
            header = [:]
            body = whole
        } else {
            return nil
        }

        let processName = (body["procName"] as? String)
            ?? (header["app_name"] as? String)
            ?? (header["name"] as? String)
        guard let processName, !processName.isEmpty else { return nil }

        let bundleInfo = body["bundleInfo"] as? [String: Any]
        let osVersionObject = body["osVersion"] as? [String: Any]
        let osVersion: String? = {
            if let train = osVersionObject?["train"] as? String {
                if let build = osVersionObject?["build"] as? String {
                    return "\(train) (\(build))"
                }
                return train
            }
            return header["os_version"] as? String
        }()
        let exception = body["exception"] as? [String: Any]
        let exceptionType: String? = {
            guard let type = exception?["type"] as? String else { return nil }
            if let signal = exception?["signal"] as? String {
                return "\(type) (\(signal))"
            }
            return type
        }()
        let termination = body["termination"] as? [String: Any]
        let terminationReason: String? = {
            guard let termination else { return nil }
            var parts: [String] = []
            if let namespace = termination["namespace"] as? String {
                parts.append(namespace)
            }
            if let code = termination["code"] as? NSNumber {
                parts.append("code \(code.intValue)")
            }
            if let indicator = termination["indicator"] as? String {
                parts.append(indicator)
            }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }()

        // 崩溃线程帧：faultingThread 指向 threads 数组下标。
        let usedImages = body["usedImages"] as? [[String: Any]] ?? []
        let threads = body["threads"] as? [[String: Any]] ?? []
        let faultingIndex = (body["faultingThread"] as? NSNumber)?.intValue
        var crashedThreadName: String?
        var frames: [CrashFrame] = []
        if let faultingIndex, threads.indices.contains(faultingIndex) {
            let thread = threads[faultingIndex]
            crashedThreadName = (thread["name"] as? String)
                ?? "Thread \(faultingIndex)"
            let rawFrames = thread["frames"] as? [[String: Any]] ?? []
            frames = rawFrames.enumerated().map { index, frame in
                let imageIndex = (frame["imageIndex"] as? NSNumber)?.intValue
                let image = imageIndex.flatMap {
                    usedImages.indices.contains($0) ? usedImages[$0] : nil
                }
                let imageName = (image?["name"] as? String) ?? "未知镜像"
                let imagePath = image?["path"] as? String ?? ""
                let offset = (frame["imageOffset"] as? NSNumber)?.int64Value ?? 0
                let symbolLocation = (frame["symbolLocation"] as? NSNumber)?
                    .int64Value
                return CrashFrame(
                    index: index,
                    imageName: imageName,
                    address: String(format: "0x%llx", offset),
                    symbol: frame["symbol"] as? String,
                    symbolOffset: symbolLocation.map { "\($0)" },
                    isAppFrame: imageName == processName
                        || imagePath.contains(".app/\(processName)")
                )
            }
        }

        guard exceptionType != nil || !frames.isEmpty else { return nil }

        return CrashReport(
            fileName: fileName,
            processName: processName,
            bundleIdentifier: (bundleInfo?["CFBundleIdentifier"] as? String)
                ?? (header["bundleID"] as? String),
            appVersion: {
                let short = bundleInfo?["CFBundleShortVersionString"] as? String
                let build = bundleInfo?["CFBundleVersion"] as? String
                if let short, let build { return "\(short) (\(build))" }
                return short ?? (header["app_version"] as? String)
            }(),
            osVersion: osVersion,
            deviceModel: body["modelCode"] as? String,
            crashedAt: parseDate(body["captureTime"] as? String)
                ?? parseDate(header["timestamp"] as? String),
            exceptionType: exceptionType,
            exceptionCodes: exception?["codes"] as? String,
            terminationReason: terminationReason,
            crashedThreadName: crashedThreadName,
            frames: frames,
            rawText: text
        )
    }

    private static func jsonObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else { return nil }
        return dictionary
    }

    /// .ips 时间格式："2026-12-28 20:00:00.00 +0800"（毫秒位可变）。
    private static func parseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        for format in [
            "yyyy-MM-dd HH:mm:ss.SSS Z",
            "yyyy-MM-dd HH:mm:ss.SS Z",
            "yyyy-MM-dd HH:mm:ss Z",
            "yyyy-MM-dd HH:mm:ss.SSS",
            "yyyy-MM-dd HH:mm:ss",
        ] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    // MARK: 旧版 .crash（纯文本）

    private static func parseLegacy(text: String, fileName: String) -> CrashReport? {
        var fields: [String: String] = [:]
        var frames: [CrashFrame] = []
        var crashedThreadIndex: Int?
        var inCrashedThread = false
        var processName: String?

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                // 空行结束当前线程段。
                inCrashedThread = false
                continue
            }
            // 头部键值：Process: MyApp [123] / Exception Type: EXC_BAD_ACCESS (SIGSEGV)
            if let colon = line.firstIndex(of: ":"),
               !line.hasPrefix("Thread ") {
                let key = String(line[..<colon])
                let value = String(line[line.index(after: colon)...])
                    .trimmingCharacters(in: .whitespaces)
                let knownKeys = [
                    "Process", "Identifier", "Version", "OS Version",
                    "Date/Time", "Exception Type", "Exception Codes",
                    "Termination Reason", "Crashed Thread", "Hardware Model",
                    "Report Version", "Code Type", "Parent Process",
                ]
                if knownKeys.contains(key) {
                    fields[key] = value
                    if key == "Process" {
                        // "MyApp [123]" → MyApp
                        processName = value
                            .split(separator: " ").first.map(String.init) ?? value
                    }
                    if key == "Crashed Thread" {
                        // "0  Dispatch queue: com.apple.main-thread"
                        crashedThreadIndex = value
                            .split(separator: " ").first.flatMap { Int($0) }
                    }
                    continue
                }
            }
            // 线程段标题：Thread 0 Crashed: / Thread 0 Crashed:: Dispatch queue: ...
            if line.hasPrefix("Thread "), line.contains("Crashed") {
                let numberText = line.dropFirst("Thread ".count)
                    .split(separator: " ").first.map(String.init)
                let isCrashed = crashedThreadIndex == nil
                    || Int(numberText ?? "") == crashedThreadIndex
                inCrashedThread = isCrashed
                continue
            }
            if line.hasPrefix("Thread ") {
                // 有些日志崩溃段只写 "Thread 0:"，靠头部
                // Crashed Thread 编号对上才收帧。
                let numberText = line.dropFirst("Thread ".count)
                    .split(separator: " ").first.map(String.init)
                inCrashedThread = crashedThreadIndex != nil
                    && Int(numberText ?? "") == crashedThreadIndex
                continue
            }
            if inCrashedThread, let frame = parseLegacyFrame(
                line, processName: processName
            ) {
                frames.append(frame)
            }
        }

        guard let processName, !processName.isEmpty,
              fields["Exception Type"] != nil || !frames.isEmpty
        else { return nil }

        let crashedThreadName: String? = {
            guard let value = fields["Crashed Thread"] else { return nil }
            return "Thread \(value)"
        }()

        return CrashReport(
            fileName: fileName,
            processName: processName,
            bundleIdentifier: fields["Identifier"],
            appVersion: fields["Version"],
            osVersion: fields["OS Version"],
            deviceModel: fields["Hardware Model"],
            crashedAt: parseLegacyDate(fields["Date/Time"]),
            exceptionType: fields["Exception Type"],
            exceptionCodes: fields["Exception Codes"],
            terminationReason: fields["Termination Reason"],
            crashedThreadName: crashedThreadName,
            frames: frames,
            rawText: text
        )
    }

    /// 旧格式帧行：
    /// `0   MyApp   0x0000000102ab3c40 main + 123`
    /// `1   libdyld.dylib   0x00000001a2b3c4d5 start + 1`
    private static func parseLegacyFrame(
        _ line: String, processName: String?
    ) -> CrashFrame? {
        let pattern = #"^(\d+)\s+(\S+)\s+(0x[0-9a-fA-F]+)\s*(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        let nsLine = line as NSString
        guard let match = regex.firstMatch(
            in: line, range: NSRange(location: 0, length: nsLine.length)
        ), match.numberOfRanges >= 5 else { return nil }
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound
                ? nil : nsLine.substring(with: range)
        }
        guard let indexText = group(1), let index = Int(indexText),
              let imageName = group(2), let address = group(3) else { return nil }
        var symbol: String?
        var symbolOffset: String?
        if let rest = group(4)?.trimmingCharacters(in: .whitespaces),
           !rest.isEmpty {
            // "symbolName + 123" 或只有符号名。
            if let plusRange = rest.range(of: " + ", options: .backwards) {
                symbol = String(rest[..<plusRange.lowerBound])
                symbolOffset = String(rest[plusRange.upperBound...])
            } else {
                symbol = rest
            }
        }
        return CrashFrame(
            index: index,
            imageName: imageName,
            address: address,
            symbol: symbol,
            symbolOffset: symbolOffset,
            isAppFrame: processName.map { imageName == $0 } ?? false
        )
    }

    /// 旧格式时间："2026-12-28 20:00:00.123 +0800"。
    private static func parseLegacyDate(_ text: String?) -> Date? {
        parseDate(text)
    }
}

// MARK: - 存储

/// 崩溃日志库：导入的原文件复制进沙盒 CrashLogs/，
/// 启动时逐个真解析。iOS 沙盒读不到系统崩溃目录，
/// 日志需用户从「设置 → 隐私与安全性 → 分析与改进 →
/// 分析数据」导出 .ips 后导入，或粘贴文本导入——界面明说。
public final class CrashLogStore: ObservableObject {
    @Published public private(set) var reports: [CrashReport] = []
    /// 目录里存在但解析不了的文件数（不假装它们不存在）。
    @Published public private(set) var unparseableFileCount = 0

    public let directoryURL: URL

    public init(directoryURL: URL = CrashLogStore.defaultDirectoryURL()) {
        self.directoryURL = directoryURL
        reload()
    }

    public static func defaultDirectoryURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("CrashLogs", isDirectory: true)
    }

    public func reload() {
        let fileManager = FileManager.default
        let urls = (try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var parsed: [CrashReport] = []
        var unparseable = 0
        for url in urls {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  var report = CrashLogParser.parse(
                      text: text, fileName: url.lastPathComponent
                  ) else {
                unparseable += 1
                continue
            }
            let modified = (try? url.resourceValues(
                forKeys: [.contentModificationDateKey]
            ))?.contentModificationDate
            report.importedAt = modified ?? report.importedAt
            parsed.append(report)
        }
        reports = parsed.sorted {
            ($0.crashedAt ?? $0.importedAt) > ($1.crashedAt ?? $1.importedAt)
        }
        unparseableFileCount = unparseable
    }

    /// 从文件导入（fileImporter 给的安全作用域 URL）：
    /// 先解析验证，认不出直接报错、不落盘；认得出复制进沙盒。
    @discardableResult
    public func importReport(from url: URL) throws -> CrashReport {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw CrashLogError.unreadableFile(url.lastPathComponent)
        }
        return try importReport(text: text, preferredFileName: url.lastPathComponent)
    }

    /// 从粘贴文本导入。
    @discardableResult
    public func importReport(
        text: String, preferredFileName: String
    ) throws -> CrashReport {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: directoryURL, withIntermediateDirectories: true
        )
        let fileName = uniqueFileName(preferred: preferredFileName)
        guard var report = CrashLogParser.parse(text: text, fileName: fileName) else {
            throw CrashLogError.unrecognizedFormat(preferredFileName)
        }
        try text.write(
            to: directoryURL.appendingPathComponent(fileName),
            atomically: true,
            encoding: .utf8
        )
        report.importedAt = Date()
        reload()
        return reports.first { $0.fileName == fileName } ?? report
    }

    public func delete(_ report: CrashReport) throws {
        try FileManager.default.removeItem(
            at: directoryURL.appendingPathComponent(report.fileName)
        )
        reload()
    }

    public func fileURL(for report: CrashReport) -> URL {
        directoryURL.appendingPathComponent(report.fileName)
    }

    /// 同名自动加 -2、-3，不覆盖已导入的日志。
    private func uniqueFileName(preferred: String) -> String {
        let sanitized = preferred
            .components(separatedBy: CharacterSet(charactersIn: "/:"))
            .joined(separator: "_")
        let base = sanitized.isEmpty ? "crash.ips" : sanitized
        let fileManager = FileManager.default
        var candidate = base
        var suffix = 2
        while fileManager.fileExists(
            atPath: directoryURL.appendingPathComponent(candidate).path
        ) {
            let nsBase = base as NSString
            let ext = nsBase.pathExtension
            let stem = nsBase.deletingPathExtension
            candidate = ext.isEmpty
                ? "\(stem)-\(suffix)"
                : "\(stem)-\(suffix).\(ext)"
            suffix += 1
        }
        return candidate
    }
}
