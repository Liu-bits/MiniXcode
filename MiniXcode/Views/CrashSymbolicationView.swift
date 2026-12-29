import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 崩溃符号化助手页（独立新增，待统一接线到诊断页）。
///
/// 诚实边界界面明说：iOS 沙盒不能运行 atos/dwarfdump、读不到
/// 系统崩溃目录；.ips 需从「设置 → 隐私与安全性 → 分析与改进
/// → 分析数据」导出后导入（或粘贴），dSYM 清单需在 Mac 上跑
/// dwarfdump --uuid 后粘贴/导入；本页做 UUID+架构匹配、偏移/
/// slide 计算、生成 Mac 上执行的 atos 命令、列未匹配清单，
/// atos 输出可粘贴回来对照。没有 dSYM 不编造函数名。
struct CrashSymbolicationPane: View {
    @EnvironmentObject private var settings: AppSettings

    @State private var crashText = ""
    @State private var dsymText = ""
    @State private var atosText = ""
    @State private var inputTab = 0 // 0 崩溃 / 1 dSYM 清单 / 2 atos 输出
    @State private var includeSymbolicated = false
    @State private var preferredBaseText = ""
    @State private var report: MXSymbolicationReport?
    @State private var importTarget: ImportTarget?
    @State private var importError: String?
    @State private var copiedCommands = false
    @State private var copiedReport = false

    private enum ImportTarget: Identifiable {
        case crash, dsym, atos
        var id: Int { hashValue }
    }

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.strings.language.isChinese }

    var body: some View {
        List {
            honestSection
            inputSection
            if let report {
                summarySection(report)
                matchesSection(report)
                unmatchedSection(report)
                framesSection(report)
                commandsSection(report)
                atosResultsSection(report)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(s.t("崩溃符号化", "Symbolication"))
        .fileImporter(
            isPresented: Binding(
                get: { importTarget != nil },
                set: { if !$0 { importTarget = nil } }
            ),
            allowedContentTypes: [.item]
        ) { result in
            handleImport(result)
        }
        .alert(
            s.t("导入失败", "Import Failed"),
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )
        ) {
            Button(s.t("好", "OK"), role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }

    // MARK: 诚实边界

    private var honestSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    s.t("在 iPhone 上能做与不能做的",
                        "What works on iPhone, and what doesn't"),
                    systemImage: "info.circle"
                )
                .font(.subheadline.weight(.semibold))
                Text(s.t(
                    "iOS 沙盒不能运行 atos/dwarfdump，也读不到系统崩溃目录。请从「设置 → 隐私与安全性 → 分析与改进 → 分析数据」导出 .ips 后导入（或粘贴文本）；dSYM 清单在 Mac 上跑 dwarfdump --uuid 后粘贴进来。本页负责按 UUID+架构匹配、算地址偏移/slide、生成 Mac 上执行的 atos 命令并列出未匹配清单。",
                    "The iOS sandbox cannot run atos/dwarfdump or read the system crash directory. Export the .ips from Settings → Privacy & Security → Analytics & Improvements → Analytics Data and import it (or paste text); paste the dSYM list from running dwarfdump --uuid on a Mac. This page matches by UUID + arch, computes offsets/slide, generates atos commands to run on a Mac, and lists what's unmatched."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    // MARK: 输入

    private var inputSection: some View {
        Section(s.t("输入", "Input")) {
            Picker(s.t("输入类型", "Input type"), selection: $inputTab) {
                Text(s.t("崩溃日志", "Crash Log")).tag(0)
                Text(s.t("dSYM 清单", "dSYM List")).tag(1)
                Text(s.t("atos 输出", "atos Output")).tag(2)
            }
            .pickerStyle(.segmented)

            TextEditor(text: currentTextBinding)
                .font(MXTheme.codeFont(size: 12))
                .frame(minHeight: 150)
                .accessibilityLabel(currentPlaceholder)

            inputButtons

            Text(currentHint)
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle(
                s.t("atos 命令包含已符号化帧",
                    "Include already-symbolicated frames in atos commands"),
                isOn: $includeSymbolicated
            )
            .font(.subheadline)

            HStack {
                Text(s.t("首选基址（算 slide，可选）",
                         "Preferred base (for slide, optional)"))
                    .font(.subheadline)
                Spacer()
                TextField("0x100000000", text: $preferredBaseText)
                    .font(MXTheme.codeFont(size: 12))
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .frame(maxWidth: 150)
            }

            Button {
                analyze()
            } label: {
                Label(s.t("分析匹配", "Analyze"),
                      systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(crashText.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var inputButtons: some View {
        HStack(spacing: 10) {
            Button {
                importTarget = [.crash, .dsym, .atos][inputTab]
            } label: {
                Label(s.t("导入文件", "Import File"),
                      systemImage: "doc.badge.plus")
            }
            Button {
                if let pasted = UIPasteboard.general.string {
                    currentTextBinding.wrappedValue = pasted
                }
            } label: {
                Label(s.t("粘贴", "Paste"), systemImage: "doc.on.clipboard")
            }
            Button {
                fillSample()
            } label: {
                Label(s.t("示例", "Sample"), systemImage: "text.book.closed")
            }
            Spacer(minLength: 0)
            Button(role: .destructive) {
                currentTextBinding.wrappedValue = ""
            } label: {
                Label(s.t("清空", "Clear"), systemImage: "trash")
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .labelStyle(.titleAndIcon)
    }

    private var currentTextBinding: Binding<String> {
        switch inputTab {
        case 1: return $dsymText
        case 2: return $atosText
        default: return $crashText
        }
    }

    private var currentPlaceholder: String {
        switch inputTab {
        case 1:
            return s.t("dSYM 清单文本", "dSYM list text")
        case 2:
            return s.t("atos 输出文本", "atos output text")
        default:
            return s.t("崩溃日志文本（.ips / .crash）",
                       "Crash log text (.ips / .crash)")
        }
    }

    private var currentHint: String {
        switch inputTab {
        case 1:
            return MXCrashSymbolication.dwarfdumpHintText(chinese: chinese)
        case 2:
            return s.t(
                "把 Mac 上 atos 命令的输出粘贴回来，分析后在下方对照解析。",
                "Paste the atos output from your Mac; it is parsed below after analyzing."
            )
        default:
            return s.t(
                "支持 .ips（JSON）与旧版 .crash 文本；解析 usedImages / Binary Images 的 UUID、架构与加载地址。",
                "Supports .ips (JSON) and legacy .crash text; parses UUID, arch and load address from usedImages / Binary Images."
            )
        }
    }

    private func analyze() {
        report = MXCrashSymbolication.analyze(
            crashText: crashText, dsymText: dsymText, atosText: atosText
        )
        copiedCommands = false
        copiedReport = false
    }

    private func handleImport(_ result: Result<URL, Error>) {
        let target = importTarget
        importTarget = nil
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing { url.stopAccessingSecurityScopedResource() }
            }
            guard let text = try? String(contentsOf: url, encoding: .utf8)
            else {
                importError = s.t(
                    "读不到「\(url.lastPathComponent)」的文本内容（需 UTF-8 文本）。",
                    "Could not read text from “\(url.lastPathComponent)” (UTF-8 text required)."
                )
                return
            }
            switch target {
            case .dsym: dsymText = text
            case .atos: atosText = text
            default: crashText = text
            }
        }
    }

    /// 明确标注的示例数据（假 UUID），只为试流程。
    private func fillSample() {
        crashText = Self.sampleCrash
        dsymText = Self.sampleDSYM
        atosText = ""
        inputTab = 0
        analyze()
    }

    private static let sampleCrash = """
    Process:               SampleApp [123]
    Code Type:             ARM-64 (Native)
    Exception Type:        EXC_BAD_ACCESS (SIGSEGV)
    Crashed Thread:        0

    Thread 0 Crashed:
    0   SampleApp   0x0000000100003abc 0x100000000 + 15036
    1   SampleApp   0x0000000100004120 0x100000000 + 16672
    2   libsystem_pthread.dylib   0x00000001a2b3c4d5 _pthread_start + 136

    Binary Images:
           0x100000000 -        0x1000fffff SampleApp arm64  <a1b2c3d4e5f6478899aabbccddeeff00> /private/var/containers/Bundle/Application/EXAMPLE/SampleApp.app/SampleApp
           0x1a2b00000 -        0x1a2bfffff libsystem_pthread.dylib arm64e  <11112222333344445555666677778888> /usr/lib/system/libsystem_pthread.dylib
    """

    private static let sampleDSYM = """
    UUID: A1B2C3D4-E5F6-4788-99AA-BBCCDDEEFF00 (arm64) /Users/you/Archives/SampleApp.app.dSYM/Contents/Resources/DWARF/SampleApp
    """
}

// MARK: - 结果区

extension CrashSymbolicationPane {

    @ViewBuilder
    func summarySection(_ report: MXSymbolicationReport) -> some View {
        Section(s.t("结果", "Result")) {
            LabeledContent(
                s.t("进程", "Process"),
                value: report.processName ?? s.t("未知", "Unknown")
            )
            LabeledContent(
                s.t("镜像 / 已匹配 / 未匹配",
                    "Images / Matched / Unmatched"),
                value: "\(report.images.count) / \(report.matchedCount)"
                    + " / \(report.unmatchedImages.count)"
            )
            LabeledContent(
                s.t("未符号化帧", "Unsymbolicated Frames"),
                value: "\(report.unsymbolicatedFrames.count)"
                    + " / \(report.frames.count)"
            )
            ForEach(Array(report.warnings.enumerated()), id: \.offset) {
                _, warning in
                Label(
                    warning.message(chinese: chinese),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string =
                        report.textReport(chinese: chinese)
                    copiedReport = true
                } label: {
                    Label(
                        copiedReport ? s.t("已复制", "Copied")
                            : s.t("复制报告", "Copy Report"),
                        systemImage: copiedReport
                            ? "checkmark" : "doc.on.doc"
                    )
                }
                ShareLink(item: report.textReport(chinese: chinese)) {
                    Label(s.t("分享报告", "Share Report"),
                          systemImage: "square.and.arrow.up")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    func matchesSection(_ report: MXSymbolicationReport) -> some View {
        if !report.matches.isEmpty {
            Section(s.t("镜像匹配", "Image Matching")) {
                ForEach(report.matches) { match in
                    matchRow(match)
                }
            }
        }
    }

    private func matchRow(_ match: MXImageMatch) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: statusIcon(match.status))
                    .foregroundStyle(statusColor(match.status))
                    .accessibilityHidden(true)
                Text(match.image.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(statusText(match.status))
                    .font(.caption)
                    .foregroundStyle(statusColor(match.status))
            }
            Text(matchDetail(match))
                .font(MXTheme.codeFont(size: 11))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func matchDetail(_ match: MXImageMatch) -> String {
        var parts: [String] = []
        if let arch = match.image.arch { parts.append(arch) }
        parts.append("UUID " + (match.image.uuid ?? s.t("未知", "unknown")))
        parts.append(s.t("加载 ", "load ")
            + MXCrashSymbolication.formatHex(match.image.loadAddress))
        if let size = match.image.size {
            parts.append(s.t("大小 ", "size ")
                + MXCrashSymbolication.formatHex(size))
        }
        if let path = match.dsym?.path {
            parts.append("dSYM " + path)
        }
        return parts.joined(separator: " · ")
    }

    private func statusIcon(
        _ status: MXSymbolicationMatchStatus
    ) -> String {
        switch status {
        case .matched: return "checkmark.circle.fill"
        case .matchedArchMismatch: return "exclamationmark.circle.fill"
        case .unmatched: return "xmark.circle.fill"
        case .systemUnmatched: return "minus.circle"
        case .missingUUID: return "questionmark.circle"
        }
    }

    private func statusColor(
        _ status: MXSymbolicationMatchStatus
    ) -> Color {
        switch status {
        case .matched: return .green
        case .matchedArchMismatch: return .orange
        case .unmatched: return .red
        case .systemUnmatched, .missingUUID: return .secondary
        }
    }

    private func statusText(
        _ status: MXSymbolicationMatchStatus
    ) -> String {
        switch status {
        case .matched: return s.t("已匹配", "Matched")
        case .matchedArchMismatch:
            return s.t("UUID 对上·架构不一致", "UUID ok · arch differs")
        case .unmatched: return s.t("缺 dSYM", "Missing dSYM")
        case .systemUnmatched: return s.t("系统镜像", "System image")
        case .missingUUID: return s.t("无 UUID", "No UUID")
        }
    }

    @ViewBuilder
    func unmatchedSection(_ report: MXSymbolicationReport) -> some View {
        if !report.unmatchedImages.isEmpty || !report.unusedDSYMs.isEmpty {
            Section(s.t("未匹配清单", "Unmatched")) {
                Text(report.unmatchedListText(chinese: chinese))
                    .font(MXTheme.codeFont(size: 11))
                    .textSelection(.enabled)
                if !report.unusedDSYMs.isEmpty {
                    Text(s.t(
                        "清单里没用上的 dSYM（可能拿错构建）：",
                        "Unused dSYMs (possibly wrong build):"
                    ))
                    .font(.caption.weight(.semibold))
                    ForEach(report.unusedDSYMs) { entry in
                        Text(unusedText(entry))
                            .font(MXTheme.codeFont(size: 11))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func unusedText(_ entry: MXDSYMEntry) -> String {
        var text = entry.uuid
        if let arch = entry.arch { text += " (\(arch))" }
        if let path = entry.path { text += " " + path }
        return text
    }

    @ViewBuilder
    func framesSection(_ report: MXSymbolicationReport) -> some View {
        if !report.frames.isEmpty {
            Section(s.t("崩溃线程帧与偏移", "Crashed Thread Frames & Offsets")) {
                ForEach(report.frames) { frame in
                    frameRow(frame, report: report)
                }
                if let base = preferredBase {
                    slideRows(report, preferredBase: base)
                } else if !preferredBaseText.isEmpty {
                    Label(
                        s.t("首选基址不是合法十六进制，未计算 slide。",
                            "Preferred base is not valid hex; slide not computed."),
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            }
        }
    }

    private var preferredBase: UInt64? {
        let text = preferredBaseText
            .trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return MXCrashSymbolication.parseHex(text)
    }

    private func frameRow(
        _ frame: MXCrashFrameRef, report: MXSymbolicationReport
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(frameTitle(frame))
                .font(.subheadline)
                .lineLimit(2)
            Text(frameDetail(frame, report: report))
                .font(MXTheme.codeFont(size: 11))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }

    private func frameTitle(_ frame: MXCrashFrameRef) -> String {
        if frame.isSymbolicated, let symbol = frame.symbol {
            return "\(frame.frameIndex)  \(symbol)"
        }
        return "\(frame.frameIndex)  \(frame.imageName)"
            + s.t("（未符号化）", " (unsymbolicated)")
    }

    private func frameDetail(
        _ frame: MXCrashFrameRef, report: MXSymbolicationReport
    ) -> String {
        var parts = [frame.imageName]
        if let address = frame.address {
            parts.append(MXCrashSymbolication.formatHex(address))
        }
        if let offset = frame.imageOffset {
            parts.append(s.t("偏移 ", "offset ")
                + MXCrashSymbolication.formatHex(offset)
                + " (+\(offset))")
        }
        if let base = preferredBase,
           let address = frame.address,
           let imageIndex = frame.imageIndex,
           report.images.indices.contains(imageIndex),
           let unslid = report.images[imageIndex].unslidAddress(
               frameAddress: address, preferredBase: base
           ) {
            parts.append(s.t("去 slide ", "unslid ")
                + MXCrashSymbolication.formatHex(unslid))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func slideRows(
        _ report: MXSymbolicationReport, preferredBase: UInt64
    ) -> some View {
        ForEach(report.matches.filter { $0.dsym != nil }) { match in
            if let slide = match.image.slide(
                preferredBase: preferredBase
            ) {
                LabeledContent(
                    s.t("\(match.image.name) slide",
                        "\(match.image.name) slide"),
                    value: MXCrashSymbolication.formatHex(slide)
                )
                .font(MXTheme.codeFont(size: 11))
            }
        }
    }

    @ViewBuilder
    func commandsSection(_ report: MXSymbolicationReport) -> some View {
        let commands = report.atosCommands(
            includeSymbolicated: includeSymbolicated
        )
        Section(s.t("atos 命令（Mac 上执行）", "atos Commands (run on Mac)")) {
            if commands.isEmpty {
                Text(s.t(
                    "没有可生成的命令：需要已匹配 dSYM 的镜像里有未符号化帧（或打开上方「包含已符号化帧」）。",
                    "No commands to generate: a matched image needs unsymbolicated frames (or enable “include already-symbolicated” above)."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                Text(commands)
                    .font(MXTheme.codeFont(size: 11))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .mxGlassCard(cornerRadius: 10)
                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = commands
                        copiedCommands = true
                    } label: {
                        Label(
                            copiedCommands ? s.t("已复制", "Copied")
                                : s.t("复制命令", "Copy Commands"),
                            systemImage: copiedCommands
                                ? "checkmark" : "doc.on.doc"
                        )
                    }
                    ShareLink(item: commands) {
                        Label(s.t("分享命令", "Share Commands"),
                              systemImage: "square.and.arrow.up")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    func atosResultsSection(_ report: MXSymbolicationReport) -> some View {
        if !report.atosResults.isEmpty {
            Section(s.t("atos 输出解析", "Parsed atos Output")) {
                ForEach(report.atosResults) { line in
                    atosRow(line)
                }
            }
        }
    }

    private func atosRow(_ line: MXAtosResultLine) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: line.isResolved
                    ? "checkmark.circle.fill" : "questionmark.circle")
                    .foregroundStyle(line.isResolved
                        ? Color.green : Color.secondary)
                    .accessibilityHidden(true)
                Text(line.symbol ?? line.rawLine)
                    .font(.subheadline)
                    .lineLimit(2)
            }
            Text(atosDetail(line))
                .font(MXTheme.codeFont(size: 11))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }

    private func atosDetail(_ line: MXAtosResultLine) -> String {
        var parts: [String] = []
        if let image = line.imageName { parts.append(image) }
        if let fileLine = line.fileLine { parts.append(fileLine) }
        if let offset = line.symbolOffset { parts.append("+\(offset)") }
        if !line.isResolved {
            parts.append(s.t("atos 未解出（多半 dSYM 不对或地址不对）",
                             "unresolved by atos (likely wrong dSYM or address)"))
        }
        return parts.joined(separator: " · ")
    }
}
