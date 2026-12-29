import Foundation

// MARK: - 崩溃符号化助手
//
// 诚实边界（界面与报告里都要明说）：
// - iOS 沙盒里不能运行 atos / dwarfdump，也读不到系统崩溃目录
//   （设置 → 隐私与安全性 → 分析与改进 → 分析数据里的 .ips
//   需用户自己导出后导入，或粘贴文本）；
// - 本助手只做本地能真做的事：解析 .ips 的 usedImages /
//   旧 .crash 的 Binary Images 段（UUID、架构、加载地址、大小、
//   路径），解析用户在 Mac 上跑 `xcrun dwarfdump --uuid` 得到的
//   dSYM 清单文本，按 UUID + 架构匹配，算帧地址偏移 / slide，
//   生成可在 Mac 终端直接执行的 atos 命令行文本，并列出
//   未匹配清单；atos 的输出文本可再粘贴回来解析对照；
// - 没有 dSYM 就符号化不了，本助手不编造函数名。

/// 崩溃报告里的一个二进制镜像（.ips usedImages / .crash Binary Images）。
public struct MXBinaryImage: Identifiable, Codable, Equatable, Sendable {
    public var index: Int
    public var name: String
    /// 规范化 UUID（大写带连字符）；日志里没有就是 nil，不猜。
    public var uuid: String?
    /// 规范化架构（arm64 / arm64e / x86_64 …）；认不出为 nil。
    public var arch: String?
    /// 加载地址（.ips 的 base / .crash Binary Images 的起始地址）。
    public var loadAddress: UInt64
    /// 镜像大小（字节）；旧 .crash 由起止地址相减得到，可能为 nil。
    public var size: UInt64?
    public var path: String?

    public var id: Int { index }

    public init(
        index: Int,
        name: String,
        uuid: String? = nil,
        arch: String? = nil,
        loadAddress: UInt64,
        size: UInt64? = nil,
        path: String? = nil
    ) {
        self.index = index
        self.name = name
        self.uuid = uuid
        self.arch = arch
        self.loadAddress = loadAddress
        self.size = size
        self.path = path
    }

    /// 结束地址（不含）；大小未知或溢出时 nil。
    public var endAddress: UInt64? {
        guard let size else { return nil }
        let (end, overflow) = loadAddress.addingReportingOverflow(size)
        return overflow ? nil : end
    }

    /// 系统镜像（/usr/lib、/System 下）：通常没有也不需要 dSYM，
    /// 未匹配属预期，不算「缺 dSYM」。路径未知时不冒充系统镜像。
    public var isSystemImage: Bool {
        guard let path else { return false }
        return path.hasPrefix("/usr/lib/")
            || path.hasPrefix("/System/")
            || path.hasPrefix("/Developer/")
    }

    public func contains(address: UInt64) -> Bool {
        guard address >= loadAddress else { return false }
        guard let endAddress else { return true }
        return address < endAddress
    }

    /// 帧地址相对加载地址的偏移；地址在镜像范围外返回 nil，
    /// 不给一个看似合理其实错误的偏移。
    public func offset(of address: UInt64) -> UInt64? {
        guard contains(address: address) else { return nil }
        return address - loadAddress
    }

    /// slide = 加载地址 − 首选基址（preferred base / vmaddr）。
    /// 首选基址崩溃日志里没有，必须由用户提供（如主程序常见
    /// 0x100000000，但不写死冒充）；加载地址更小时返回 nil。
    public func slide(preferredBase: UInt64) -> UInt64? {
        guard loadAddress >= preferredBase else { return nil }
        return loadAddress - preferredBase
    }

    /// 去 slide 后的地址（帧地址 − slide），供对照未滑动的符号表。
    public func unslidAddress(
        frameAddress: UInt64, preferredBase: UInt64
    ) -> UInt64? {
        guard let slide = slide(preferredBase: preferredBase),
              frameAddress >= slide else { return nil }
        return frameAddress - slide
    }
}

/// dSYM 清单里的一条（来自 dwarfdump --uuid 等文本）。
public struct MXDSYMEntry: Identifiable, Codable, Equatable, Sendable {
    public var index: Int
    /// 规范化 UUID。
    public var uuid: String
    public var arch: String?
    /// dwarfdump 输出里的路径（通常指向 .dSYM 内的 DWARF 文件）；
    /// 清单里没写路径时 nil，生成命令时用占位符并明说。
    public var path: String?
    public var rawLine: String

    public var id: Int { index }

    public init(
        index: Int,
        uuid: String,
        arch: String? = nil,
        path: String? = nil,
        rawLine: String
    ) {
        self.index = index
        self.uuid = uuid
        self.arch = arch
        self.path = path
        self.rawLine = rawLine
    }

    /// 从路径推导的显示名：…/MyApp.app.dSYM/Contents/Resources/DWARF/MyApp
    /// → MyApp；…/MyApp.app.dSYM → MyApp.app.dSYM。无路径时 nil。
    public var displayName: String? {
        guard let path, !path.isEmpty else { return nil }
        let last = (path as NSString).lastPathComponent
        return last.isEmpty ? nil : last
    }
}

/// 崩溃线程的一帧引用（只带符号化需要的字段）。
public struct MXCrashFrameRef: Identifiable, Codable, Equatable, Sendable {
    public var frameIndex: Int
    public var imageName: String
    /// 对应 MXBinaryImage.index；对不上镜像时 nil。
    public var imageIndex: Int?
    /// 帧的运行时地址；.ips 由 base + imageOffset 算出。
    public var address: UInt64?
    /// 镜像内偏移（.ips 的 imageOffset / 地址 − 加载地址）。
    public var imageOffset: UInt64?
    /// 日志里已有的符号；没有或只是镜像名/十六进制时视为未符号化。
    public var symbol: String?
    public var symbolOffset: UInt64?

    public var id: Int { frameIndex }

    public init(
        frameIndex: Int,
        imageName: String,
        imageIndex: Int? = nil,
        address: UInt64? = nil,
        imageOffset: UInt64? = nil,
        symbol: String? = nil,
        symbolOffset: UInt64? = nil
    ) {
        self.frameIndex = frameIndex
        self.imageName = imageName
        self.imageIndex = imageIndex
        self.address = address
        self.imageOffset = imageOffset
        self.symbol = symbol
        self.symbolOffset = symbolOffset
    }

    /// 是否已符号化：符号存在、不是镜像名本身、不是十六进制地址。
    public var isSymbolicated: Bool {
        guard let symbol, !symbol.isEmpty, symbol != imageName else {
            return false
        }
        return MXCrashSymbolication.parseHex(symbol) == nil
    }
}

public enum MXSymbolicationMatchStatus: String, Codable, Equatable, Sendable {
    /// UUID 对上，架构也一致（或有一边未知）。
    case matched
    /// UUID 对上但两边架构文本不一致：UUID 是切片身份，
    /// 多半是清单标注问题，仍可用但要提醒核对。
    case matchedArchMismatch
    /// 非系统镜像没找到对应 dSYM：需要补的正是这些。
    case unmatched
    /// 系统镜像没 dSYM：预期内，通常不用管。
    case systemUnmatched
    /// 镜像本身没有 UUID：无从匹配。
    case missingUUID
}

public struct MXImageMatch: Identifiable, Equatable, Sendable {
    public var image: MXBinaryImage
    public var dsym: MXDSYMEntry?
    public var status: MXSymbolicationMatchStatus

    public var id: Int { image.index }

    public init(
        image: MXBinaryImage,
        dsym: MXDSYMEntry?,
        status: MXSymbolicationMatchStatus
    ) {
        self.image = image
        self.dsym = dsym
        self.status = status
    }
}

/// atos 输出的一行解析结果，如
/// `main (in MyApp) (AppDelegate.swift:42)` 或
/// `-[VC viewDidLoad] (in MyApp) + 128`。
public struct MXAtosResultLine: Identifiable, Equatable, Sendable {
    public var index: Int
    public var rawLine: String
    public var symbol: String?
    public var imageName: String?
    /// `文件:行号`（atos 带 -fullPath / 有行号信息时）。
    public var fileLine: String?
    public var symbolOffset: UInt64?

    public var id: Int { index }

    public init(
        index: Int,
        rawLine: String,
        symbol: String? = nil,
        imageName: String? = nil,
        fileLine: String? = nil,
        symbolOffset: UInt64? = nil
    ) {
        self.index = index
        self.rawLine = rawLine
        self.symbol = symbol
        self.imageName = imageName
        self.fileLine = fileLine
        self.symbolOffset = symbolOffset
    }

    /// atos 没解出来时原样回显地址（0x…），那种行不算已解析。
    public var isResolved: Bool {
        guard let symbol, !symbol.isEmpty else { return false }
        return MXCrashSymbolication.parseHex(symbol) == nil
    }
}

public enum MXSymbolicationWarning: Equatable, Sendable {
    case crashTextUnrecognized
    case noBinaryImages
    case dsymListEmpty
    case duplicateDSYMUUID(String)
    case duplicateImageUUID(String)
    case sliceUUIDMismatch(header: String, image: String)
    case frameAddressOutOfImage(frame: Int, image: String)
    case dsymPathMissing(image: String)
    case archUnknown(image: String)

    public func message(chinese: Bool) -> String {
        switch self {
        case .crashTextUnrecognized:
            return chinese
                ? "崩溃文本认不出（不是 .ips JSON，也没有 Binary Images 段）。"
                : "Crash text not recognized (not .ips JSON, no Binary Images section)."
        case .noBinaryImages:
            return chinese
                ? "崩溃日志里没有 binary images，无法匹配 dSYM。"
                : "No binary images in the crash log; cannot match dSYMs."
        case .dsymListEmpty:
            return chinese
                ? "还没有 dSYM 清单：在 Mac 上对 .dSYM 跑 dwarfdump --uuid 后把输出粘贴/导入进来。"
                : "No dSYM list yet: run dwarfdump --uuid on the .dSYM on a Mac and paste/import its output."
        case .duplicateDSYMUUID(let uuid):
            return chinese
                ? "dSYM 清单里 UUID \(uuid) 重复出现，只取第一条。"
                : "UUID \(uuid) appears more than once in the dSYM list; using the first."
        case .duplicateImageUUID(let uuid):
            return chinese
                ? "崩溃日志里 UUID \(uuid) 对应多个镜像，请核对日志是否完整。"
                : "UUID \(uuid) maps to multiple images in the crash log; check the log is complete."
        case .sliceUUIDMismatch(let header, let image):
            return chinese
                ? ".ips 头 slice_uuid（\(header)）与主镜像 UUID（\(image)）不一致，日志可能被改过或混了文件。"
                : ".ips header slice_uuid (\(header)) differs from the main image UUID (\(image)); the log may be edited or mixed up."
        case .frameAddressOutOfImage(let frame, let image):
            return chinese
                ? "第 \(frame) 帧地址不在镜像 \(image) 的加载范围内，偏移不可信。"
                : "Frame \(frame) address is outside image \(image)'s loaded range; its offset is unreliable."
        case .dsymPathMissing(let image):
            return chinese
                ? "\(image) 的 dSYM 清单没带路径，atos 命令里用了占位符，执行前替换成真实 .dSYM 路径。"
                : "The dSYM entry for \(image) has no path; the atos command uses a placeholder to replace before running."
        case .archUnknown(let image):
            return chinese
                ? "\(image) 的架构未知，atos 命令未带 -arch，执行时可能需要手动补。"
                : "Architecture of \(image) is unknown; the atos command omits -arch and may need it added manually."
        }
    }
}

/// 一次符号化分析的完整结果。
public struct MXSymbolicationReport: Equatable, Sendable {
    public var processName: String?
    /// 报告级架构（.ips cpuType / .crash Code Type 规范化后）。
    public var reportArch: String?
    public var images: [MXBinaryImage]
    public var dsyms: [MXDSYMEntry]
    public var matches: [MXImageMatch]
    /// 崩溃线程帧（.ips faultingThread / .crash Crashed Thread）。
    public var frames: [MXCrashFrameRef]
    public var atosResults: [MXAtosResultLine]
    public var warnings: [MXSymbolicationWarning]

    public init(
        processName: String? = nil,
        reportArch: String? = nil,
        images: [MXBinaryImage] = [],
        dsyms: [MXDSYMEntry] = [],
        matches: [MXImageMatch] = [],
        frames: [MXCrashFrameRef] = [],
        atosResults: [MXAtosResultLine] = [],
        warnings: [MXSymbolicationWarning] = []
    ) {
        self.processName = processName
        self.reportArch = reportArch
        self.images = images
        self.dsyms = dsyms
        self.matches = matches
        self.frames = frames
        self.atosResults = atosResults
        self.warnings = warnings
    }

    /// 需要补 dSYM 的镜像（非系统、未匹配或无 UUID）。
    public var unmatchedImages: [MXBinaryImage] {
        matches
            .filter { $0.status == .unmatched || $0.status == .missingUUID }
            .map(\.image)
    }

    public var matchedCount: Int {
        matches.filter {
            $0.status == .matched || $0.status == .matchedArchMismatch
        }.count
    }

    /// 清单里没被任何镜像用上的 dSYM（多半拿错了构建的 dSYM）。
    public var unusedDSYMs: [MXDSYMEntry] {
        let used = Set(matches.compactMap { $0.dsym?.uuid })
        return dsyms.filter { !used.contains($0.uuid) }
    }

    public var unsymbolicatedFrames: [MXCrashFrameRef] {
        frames.filter { !$0.isSymbolicated }
    }

    /// 生成可在 Mac 终端执行的 atos 命令文本（按镜像分组，
    /// 一条命令带该镜像全部待符号化帧地址）。
    /// - includeSymbolicated：连已符号化帧一起重查（默认只查未符号化）。
    /// 没有可查帧的已匹配镜像不生成命令（报告文本里会说明）。
    public func atosCommands(
        includeSymbolicated: Bool = false
    ) -> String {
        var blocks: [String] = []
        for match in matches where match.dsym != nil {
            let image = match.image
            let wanted = frames.filter { frame in
                frame.imageIndex == image.index
                    && frame.address != nil
                    && (includeSymbolicated || !frame.isSymbolicated)
            }
            guard !wanted.isEmpty else { continue }
            let arch = image.arch ?? match.dsym?.arch ?? reportArch
            var comment = "# \(image.name)"
            if let arch { comment += " (\(arch))" }
            if let uuid = image.uuid { comment += " UUID \(uuid)" }
            if match.status == .matchedArchMismatch {
                comment += "  ⚠︎ arch mismatch / 架构标注不一致"
            }
            var parts = ["xcrun", "atos"]
            if let arch { parts += ["-arch", arch] }
            let dsymPath = match.dsym?.path
                ?? "<\(image.name).app.dSYM>"
            parts += ["-o", MXCrashSymbolication.shellQuote(dsymPath)]
            parts += ["-l", MXCrashSymbolication.formatHex(image.loadAddress)]
            parts += wanted.compactMap { frame in
                frame.address.map(MXCrashSymbolication.formatHex)
            }
            blocks.append(comment + "\n" + parts.joined(separator: " "))
        }
        return blocks.joined(separator: "\n\n")
    }

    /// 未匹配清单纯文本（补 dSYM 时照着找）。
    public func unmatchedListText(chinese: Bool) -> String {
        let missing = unmatchedImages
        guard !missing.isEmpty else {
            return chinese
                ? "没有未匹配的非系统镜像。"
                : "No unmatched non-system images."
        }
        var lines = [chinese
            ? "未匹配（需要补对应构建的 dSYM）："
            : "Unmatched (need the dSYM from the matching build):"]
        for image in missing {
            var line = "- \(image.name)"
            if let arch = image.arch { line += " (\(arch))" }
            line += " UUID \(image.uuid ?? (chinese ? "未知" : "unknown"))"
            if let path = image.path { line += "\n  \(path)" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// 双语纯文本报告（复制/分享用），含诚实边界说明。
    public func textReport(chinese: Bool) -> String {
        var lines: [String] = []
        lines.append(chinese ? "崩溃符号化助手报告" : "Crash Symbolication Report")
        if let processName {
            lines.append((chinese ? "进程：" : "Process: ") + processName)
        }
        if let reportArch {
            lines.append((chinese ? "架构：" : "Arch: ") + reportArch)
        }
        lines.append(chinese
            ? "镜像 \(images.count) 个，已匹配 dSYM \(matchedCount) 个，未匹配（非系统）\(unmatchedImages.count) 个。"
            : "\(images.count) images, \(matchedCount) matched with dSYM, \(unmatchedImages.count) unmatched (non-system).")
        lines.append("")
        lines.append(unmatchedListText(chinese: chinese))
        let unused = unusedDSYMs
        if !unused.isEmpty {
            lines.append("")
            lines.append(chinese
                ? "清单里没用上的 dSYM（可能拿错构建）："
                : "Unused dSYMs in the list (possibly from the wrong build):")
            for entry in unused {
                var line = "- \(entry.uuid)"
                if let arch = entry.arch { line += " (\(arch))" }
                if let path = entry.path { line += " \(path)" }
                lines.append(line)
            }
        }
        let commands = atosCommands()
        lines.append("")
        if commands.isEmpty {
            lines.append(chinese
                ? "没有可生成的 atos 命令（无已匹配镜像的未符号化帧）。"
                : "No atos commands to generate (no unsymbolicated frames in matched images).")
        } else {
            lines.append(chinese
                ? "在 Mac 终端执行（iOS 沙盒内不能运行 atos）："
                : "Run on a Mac terminal (atos cannot run inside the iOS sandbox):")
            lines.append(commands)
        }
        if !warnings.isEmpty {
            lines.append("")
            lines.append(chinese ? "提醒：" : "Notes:")
            lines.append(contentsOf: warnings.map {
                "- " + $0.message(chinese: chinese)
            })
        }
        lines.append("")
        lines.append(chinese
            ? "说明：本助手只解析导入的崩溃日志与 dSYM 清单文本并生成命令；不能读系统崩溃目录，不能在 iOS 上运行 atos/dwarfdump，符号化需在 Mac 上执行上面的命令。"
            : "Note: this helper only parses imported crash-log and dSYM-list text and generates commands; it cannot read the system crash directory or run atos/dwarfdump on iOS. Symbolicate by running the commands above on a Mac.")
        return lines.joined(separator: "\n")
    }
}

// MARK: - 解析与匹配

public enum MXCrashSymbolication {

    // MARK: 基础规范化

    /// UUID 规范化：接受带/不带连字符、任意大小写、<> {} 包裹，
    /// 输出大写 8-4-4-4-12；不是 32 位十六进制返回 nil。
    public static func normalizeUUID(_ raw: String) -> String? {
        let hex = raw.filter { $0.isHexDigit }
        // 原文里若混了非十六进制字母（如路径），filter 会凑出假 UUID；
        // 只接受「去掉连字符/括号/空白后全是十六进制」的输入。
        let stripped = raw.filter {
            !$0.isWhitespace && $0 != "-" && $0 != "<" && $0 != ">"
                && $0 != "{" && $0 != "}"
        }
        guard stripped.count == 32, hex.count == 32 else { return nil }
        let upper = hex.uppercased()
        let groups = [8, 4, 4, 4, 12]
        var parts: [String] = []
        var start = upper.startIndex
        for length in groups {
            let end = upper.index(start, offsetBy: length)
            parts.append(String(upper[start..<end]))
            start = end
        }
        return parts.joined(separator: "-")
    }

    /// 架构规范化：arm64/arm64e/x86_64 等原样小写；
    /// .ips cpuType 的 ARM-64 / X86-64 映射到 atos 认的写法；
    /// 认不出的返回 nil（不把任意词当架构）。
    public static func normalizeArch(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let lowered = raw.trimmingCharacters(in: .whitespaces)
            .lowercased()
        switch lowered {
        case "arm64", "arm-64", "aarch64": return "arm64"
        case "arm64e", "arm-64e": return "arm64e"
        case "arm64_32", "arm64-32": return "arm64_32"
        case "x86_64", "x86-64", "amd64": return "x86_64"
        case "i386", "x86": return "i386"
        case "armv7", "armv7s", "armv6", "armv7k", "arm64_32e":
            return lowered
        default: return nil
        }
    }

    /// 解析十六进制地址（带或不带 0x）；非法返回 nil。
    public static func parseHex(_ raw: String) -> UInt64? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("0x") || text.hasPrefix("0X") {
            text = String(text.dropFirst(2))
        }
        guard !text.isEmpty, text.allSatisfy(\.isHexDigit) else {
            return nil
        }
        return UInt64(text, radix: 16)
    }

    public static func formatHex(_ value: UInt64) -> String {
        String(format: "0x%llx", value)
    }

    /// POSIX shell 单引号转义（路径含空格/引号也能直接粘贴执行）。
    public static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 在 Mac 上收集 dSYM 清单的命令模板（界面展示给用户照抄）。
    public static func dwarfdumpHintText(chinese: Bool) -> String {
        let command = "xcrun dwarfdump --uuid <YourApp>.app.dSYM"
        let find = "find ~/Library/Developer/Xcode/Archives -name '*.dSYM' "
            + "-exec xcrun dwarfdump --uuid {} \\;"
        return chinese
            ? "在 Mac 终端对每个 .dSYM 执行，把输出粘贴/导入到 dSYM 清单：\n\(command)\n批量收集归档里的全部 dSYM：\n\(find)"
            : "On a Mac, run this for each .dSYM and paste/import the output as the dSYM list:\n\(command)\nCollect all dSYMs from archives:\n\(find)"
    }
}

// MARK: - 崩溃日志镜像/帧解析

extension MXCrashSymbolication {

    struct CrashParseResult {
        var processName: String?
        var reportArch: String?
        var images: [MXBinaryImage] = []
        var frames: [MXCrashFrameRef] = []
        var headerSliceUUID: String?
        var recognized = false
    }

    /// 解析 .ips（JSON 头 + 正文，或纯 JSON 正文）的 usedImages 与
    /// 崩溃线程帧；认不出返回 nil 交给旧格式解析。
    static func parseIPS(text: String) -> CrashParseResult? {
        let lines = text.components(separatedBy: "\n")
        let header: [String: Any]
        let body: [String: Any]
        if lines.count >= 2, let parsedHeader = jsonObject(lines[0]),
           let bodyData = lines.dropFirst().joined(separator: "\n")
               .data(using: .utf8),
           let parsedBody = (try? JSONSerialization.jsonObject(with: bodyData))
               as? [String: Any],
           parsedBody["procName"] != nil || parsedBody["usedImages"] != nil {
            header = parsedHeader
            body = parsedBody
        } else if let whole = jsonObject(text),
                  whole["procName"] != nil || whole["usedImages"] != nil {
            header = [:]
            body = whole
        } else {
            return nil
        }

        var result = CrashParseResult()
        result.recognized = true
        result.processName = (body["procName"] as? String)
            ?? (header["app_name"] as? String)
            ?? (header["name"] as? String)
        result.reportArch = normalizeArch(body["cpuType"] as? String)
        result.headerSliceUUID = (header["slice_uuid"] as? String)
            .flatMap(normalizeUUID)

        let usedImages = body["usedImages"] as? [[String: Any]] ?? []
        result.images = usedImages.enumerated().map { index, image in
            MXBinaryImage(
                index: index,
                name: (image["name"] as? String) ?? "image-\(index)",
                uuid: (image["uuid"] as? String).flatMap(normalizeUUID),
                // usedImages 一般不带 arch，用报告级 cpuType 兜底；
                // 系统镜像可能是 arm64e，兜底只对主镜像可靠，
                // 匹配以 UUID 为准，架构不一致会单独提醒。
                arch: normalizeArch(image["arch"] as? String)
                    ?? result.reportArch,
                loadAddress: (image["base"] as? NSNumber)?.uint64Value ?? 0,
                size: (image["size"] as? NSNumber)?.uint64Value,
                path: image["path"] as? String
            )
        }

        let threads = body["threads"] as? [[String: Any]] ?? []
        let faulting = (body["faultingThread"] as? NSNumber)?.intValue
        if let faulting, threads.indices.contains(faulting) {
            let rawFrames = threads[faulting]["frames"]
                as? [[String: Any]] ?? []
            result.frames = rawFrames.enumerated().map { index, frame in
                let imageIndex = (frame["imageIndex"] as? NSNumber)?.intValue
                let image = imageIndex.flatMap {
                    result.images.indices.contains($0)
                        ? result.images[$0] : nil
                }
                let offset = (frame["imageOffset"] as? NSNumber)?.uint64Value
                var address: UInt64?
                if let image, let offset {
                    let (sum, overflow) = image.loadAddress
                        .addingReportingOverflow(offset)
                    address = overflow ? nil : sum
                }
                return MXCrashFrameRef(
                    frameIndex: index,
                    imageName: image?.name ?? "unknown",
                    imageIndex: image?.index,
                    address: address,
                    imageOffset: offset,
                    symbol: frame["symbol"] as? String,
                    symbolOffset: (frame["symbolLocation"] as? NSNumber)?
                        .uint64Value
                )
            }
        }
        return result
    }

    private static func jsonObject(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else { return nil }
        return dictionary
    }

    /// 解析旧版 .crash 文本：头部 Process / Code Type /
    /// Crashed Thread，崩溃线程帧，以及 Binary Images 段。
    /// Binary Images 行形如：
    /// `0x100000000 - 0x1000fffff MyApp arm64 <a1b2…> /path/MyApp`
    /// （UUID 无连字符在尖括号里，镜像名可能带空格或 + 前缀）。
    static func parseLegacy(text: String) -> CrashParseResult {
        var result = CrashParseResult()
        var crashedThreadIndex: Int?
        var inCrashedThread = false
        var inBinaryImages = false
        var rawFrames: [(index: Int, image: String, address: UInt64,
                         symbol: String?, offset: UInt64?)] = []

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                inCrashedThread = false
                continue
            }
            if line.hasPrefix("Binary Images:") {
                inBinaryImages = true
                inCrashedThread = false
                continue
            }
            if inBinaryImages {
                if let image = parseBinaryImageLine(
                    line, index: result.images.count
                ) {
                    result.images.append(image)
                    continue
                }
                // 段后出现认不出的行：段结束，继续按普通行处理。
                inBinaryImages = false
            }
            if line.hasPrefix("Process:") {
                let value = String(line.dropFirst("Process:".count))
                    .trimmingCharacters(in: .whitespaces)
                result.processName = value.split(separator: " ")
                    .first.map(String.init) ?? value
                continue
            }
            if line.hasPrefix("Code Type:") {
                // "ARM-64 (Native)" → ARM-64
                let value = String(line.dropFirst("Code Type:".count))
                    .trimmingCharacters(in: .whitespaces)
                result.reportArch = normalizeArch(
                    value.split(separator: " ").first.map(String.init)
                )
                continue
            }
            if line.hasPrefix("Crashed Thread:") {
                let value = String(line.dropFirst("Crashed Thread:".count))
                    .trimmingCharacters(in: .whitespaces)
                crashedThreadIndex = value.split(separator: " ")
                    .first.flatMap { Int($0) }
                continue
            }
            if line.hasPrefix("Thread ") {
                let number = line.dropFirst("Thread ".count)
                    .split(separator: " ").first.flatMap { Int($0) }
                if line.contains("Crashed") {
                    inCrashedThread = crashedThreadIndex == nil
                        || number == crashedThreadIndex
                } else {
                    inCrashedThread = crashedThreadIndex != nil
                        && number == crashedThreadIndex
                }
                continue
            }
            if inCrashedThread, let frame = parseLegacyFrameLine(line) {
                rawFrames.append(frame)
            }
        }

        // 帧对镜像：先按地址落入哪个镜像范围，再按名字兜底。
        result.frames = rawFrames.map { frame in
            let byAddress = result.images.first {
                $0.contains(address: frame.address)
            }
            let image = byAddress
                ?? result.images.first { $0.name == frame.image }
            return MXCrashFrameRef(
                frameIndex: frame.index,
                imageName: frame.image,
                imageIndex: image?.index,
                address: frame.address,
                imageOffset: image?.offset(of: frame.address),
                symbol: frame.symbol,
                symbolOffset: frame.offset
            )
        }
        result.recognized = result.processName != nil
            || !result.images.isEmpty || !result.frames.isEmpty
        return result
    }

    private static func parseBinaryImageLine(
        _ line: String, index: Int
    ) -> MXBinaryImage? {
        // 以 <uuid> 为锚：前面是 起始 - 结束 名字 架构，
        // 后面是路径（名字和路径都可能含空格，不能简单切词）。
        guard let open = line.firstIndex(of: "<"),
              let close = line[open...].firstIndex(of: ">") else {
            return nil
        }
        let uuidText = String(line[line.index(after: open)..<close])
        guard let uuid = normalizeUUID(uuidText) else { return nil }
        let head = String(line[..<open])
            .trimmingCharacters(in: .whitespaces)
        let path = String(line[line.index(after: close)...])
            .trimmingCharacters(in: .whitespaces)
        let tokens = head.split(separator: " ").map(String.init)
        // tokens: [start, "-", end, name..., arch]
        guard tokens.count >= 5, tokens[1] == "-",
              let start = parseHex(tokens[0]),
              let end = parseHex(tokens[2]),
              end >= start else { return nil }
        let arch = normalizeArch(tokens.last)
        let nameTokens = arch == nil
            ? Array(tokens[3...])
            : Array(tokens[3..<tokens.count - 1])
        var name = nameTokens.joined(separator: " ")
        if name.hasPrefix("+") { name = String(name.dropFirst()) }
        guard !name.isEmpty else { return nil }
        return MXBinaryImage(
            index: index,
            name: name,
            uuid: uuid,
            arch: arch,
            loadAddress: start,
            size: end - start + 1,
            path: path.isEmpty ? nil : path
        )
    }

    private static func parseLegacyFrameLine(
        _ line: String
    ) -> (index: Int, image: String, address: UInt64,
          symbol: String?, offset: UInt64?)? {
        let pattern = #"^(\d+)\s+(\S+)\s+(0x[0-9a-fA-F]+)\s*(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern)
        else { return nil }
        let nsLine = line as NSString
        guard let match = regex.firstMatch(
            in: line, range: NSRange(location: 0, length: nsLine.length)
        ), match.numberOfRanges >= 5 else { return nil }
        func group(_ i: Int) -> String? {
            let range = match.range(at: i)
            return range.location == NSNotFound
                ? nil : nsLine.substring(with: range)
        }
        guard let indexText = group(1), let index = Int(indexText),
              let image = group(2),
              let addressText = group(3),
              let address = parseHex(addressText) else { return nil }
        var symbol: String?
        var offset: UInt64?
        if let rest = group(4)?.trimmingCharacters(in: .whitespaces),
           !rest.isEmpty {
            if let plus = rest.range(of: " + ", options: .backwards) {
                symbol = String(rest[..<plus.lowerBound])
                offset = UInt64(
                    String(rest[plus.upperBound...])
                        .trimmingCharacters(in: .whitespaces)
                )
            } else {
                symbol = rest
            }
        }
        return (index, image, address, symbol, offset)
    }
}

// MARK: - dSYM 清单 / atos 输出解析与匹配

extension MXCrashSymbolication {

    /// 解析 dSYM 清单文本。认的形态（可混排，一行一条）：
    /// - dwarfdump 输出：`UUID: A1B2…-… (arm64) /path/MyApp.app.dSYM/…/MyApp`
    /// - 简写：`A1B2…-… arm64 /path/MyApp.app.dSYM`
    /// - 只有 UUID（无架构无路径）也收，命令生成时用占位符并提醒。
    /// 没有合法 UUID 的行跳过，不编造条目。
    public static func parseDSYMList(text: String) -> [MXDSYMEntry] {
        var entries: [MXDSYMEntry] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, let found = findUUID(in: line) else {
                continue
            }
            var rest = line
            rest.removeSubrange(found.range)
            // 去掉行首 "UUID:" 标签残留。
            rest = rest.replacingOccurrences(of: "UUID:", with: " ")
            var arch: String?
            var path: String?
            // (arm64) 括号架构优先。
            if let open = rest.firstIndex(of: "("),
               let close = rest[open...].firstIndex(of: ")") {
                let inside = String(rest[rest.index(after: open)..<close])
                if let parsed = normalizeArch(inside) {
                    arch = parsed
                    rest.removeSubrange(open...close)
                }
            }
            for token in rest.split(separator: " ").map(String.init) {
                if arch == nil, let parsed = normalizeArch(token) {
                    arch = parsed
                } else if token.contains("/") || token.hasSuffix(".dSYM") {
                    // 路径可能含空格被切开：取从第一个含 / 的词起的
                    // 全部剩余文本，比只取一词更接近真实路径。
                    if let start = rest.range(of: token) {
                        path = String(rest[start.lowerBound...])
                            .trimmingCharacters(in: .whitespaces)
                    }
                    break
                }
            }
            entries.append(MXDSYMEntry(
                index: entries.count,
                uuid: found.uuid,
                arch: arch,
                path: path,
                rawLine: line
            ))
        }
        return entries
    }

    /// 在一行文本里找第一个合法 UUID（带连字符或 32 位十六进制）。
    static func findUUID(
        in line: String
    ) -> (uuid: String, range: Range<String.Index>)? {
        let patterns = [
            #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#,
            #"(?<![0-9a-fA-F])[0-9a-fA-F]{32}(?![0-9a-fA-F])"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern)
            else { continue }
            let nsLine = line as NSString
            guard let match = regex.firstMatch(
                in: line,
                range: NSRange(location: 0, length: nsLine.length)
            ), let range = Range(match.range, in: line),
               let uuid = normalizeUUID(String(line[range])) else {
                continue
            }
            return (uuid, range)
        }
        return nil
    }

    /// 解析 atos 输出文本，一行一条：
    /// - `main (in MyApp) (AppDelegate.swift:42)`
    /// - `-[VC viewDidLoad] (in MyApp) + 128`
    /// - `0x0000000100003abc (in MyApp)`（没解出来，isResolved=false）
    public static func parseAtosOutput(text: String) -> [MXAtosResultLine] {
        var results: [MXAtosResultLine] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            var symbol: String?
            var imageName: String?
            var fileLine: String?
            var offset: UInt64?
            if let inRange = line.range(of: " (in ") {
                symbol = String(line[..<inRange.lowerBound])
                let afterIn = line[inRange.upperBound...]
                if let close = afterIn.firstIndex(of: ")") {
                    imageName = String(afterIn[..<close])
                    let tail = String(afterIn[afterIn.index(after: close)...])
                        .trimmingCharacters(in: .whitespaces)
                    if tail.hasPrefix("+") {
                        offset = UInt64(
                            tail.dropFirst()
                                .trimmingCharacters(in: .whitespaces)
                        )
                    } else if tail.hasPrefix("("), tail.hasSuffix(")") {
                        fileLine = String(tail.dropFirst().dropLast())
                    } else if !tail.isEmpty {
                        fileLine = tail
                    }
                }
            } else {
                symbol = line
            }
            results.append(MXAtosResultLine(
                index: results.count,
                rawLine: line,
                symbol: symbol,
                imageName: imageName,
                fileLine: fileLine,
                symbolOffset: offset
            ))
        }
        return results
    }

    /// 主入口：崩溃文本 + dSYM 清单文本 + （可选）atos 输出文本
    /// → 匹配报告。任一输入为空/认不出都如实进 warnings，
    /// 不抛错、不假装成功。
    public static func analyze(
        crashText: String,
        dsymText: String,
        atosText: String = ""
    ) -> MXSymbolicationReport {
        var warnings: [MXSymbolicationWarning] = []
        let crash = parseIPS(text: crashText) ?? parseLegacy(text: crashText)
        if !crash.recognized {
            warnings.append(.crashTextUnrecognized)
        } else if crash.images.isEmpty {
            warnings.append(.noBinaryImages)
        }

        let dsyms = parseDSYMList(text: dsymText)
        if dsyms.isEmpty, !crash.images.isEmpty {
            warnings.append(.dsymListEmpty)
        }
        var dsymByUUID: [String: MXDSYMEntry] = [:]
        for entry in dsyms {
            if dsymByUUID[entry.uuid] == nil {
                dsymByUUID[entry.uuid] = entry
            } else {
                warnings.append(.duplicateDSYMUUID(entry.uuid))
            }
        }
        var seenImageUUIDs: Set<String> = []
        for image in crash.images {
            guard let uuid = image.uuid else { continue }
            if !seenImageUUIDs.insert(uuid).inserted {
                warnings.append(.duplicateImageUUID(uuid))
            }
        }

        // .ips 头 slice_uuid 应等于主镜像 UUID，对不上提醒。
        if let headerUUID = crash.headerSliceUUID,
           let processName = crash.processName,
           let main = crash.images.first(where: { $0.name == processName }),
           let mainUUID = main.uuid, mainUUID != headerUUID {
            warnings.append(.sliceUUIDMismatch(
                header: headerUUID, image: mainUUID
            ))
        }

        let matches: [MXImageMatch] = crash.images.map { image in
            guard let uuid = image.uuid else {
                return MXImageMatch(
                    image: image, dsym: nil, status: .missingUUID
                )
            }
            guard let dsym = dsymByUUID[uuid] else {
                return MXImageMatch(
                    image: image, dsym: nil,
                    status: image.isSystemImage
                        ? .systemUnmatched : .unmatched
                )
            }
            let archMismatch = image.arch != nil && dsym.arch != nil
                && image.arch != dsym.arch
            if dsym.path == nil {
                warnings.append(.dsymPathMissing(image: image.name))
            }
            if image.arch == nil, dsym.arch == nil, crash.reportArch == nil {
                warnings.append(.archUnknown(image: image.name))
            }
            return MXImageMatch(
                image: image, dsym: dsym,
                status: archMismatch ? .matchedArchMismatch : .matched
            )
        }

        for frame in crash.frames {
            guard let address = frame.address,
                  let imageIndex = frame.imageIndex,
                  crash.images.indices.contains(imageIndex) else { continue }
            let image = crash.images[imageIndex]
            if !image.contains(address: address) {
                warnings.append(.frameAddressOutOfImage(
                    frame: frame.frameIndex, image: image.name
                ))
            }
        }

        return MXSymbolicationReport(
            processName: crash.processName,
            reportArch: crash.reportArch,
            images: crash.images,
            dsyms: dsyms,
            matches: matches,
            frames: crash.frames,
            atosResults: parseAtosOutput(text: atosText),
            warnings: warnings
        )
    }
}
