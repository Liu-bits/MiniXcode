import SwiftUI
import UniformTypeIdentifiers

/// 工具链槽位页：导入用户自备的 Xcode .aea / .xip，
/// `XcodeArchive.inspect` 真解析（文件头 magic / xar TOC / AEA segment 表，
/// 不看扩展名猜），展示解析结果与提取计划，再真提取 iPhoneOS.sdk
/// 填 ArchiveSlot 槽位并落 manifest。签名区接 SigningManager
/// （只收邮箱、不收密码，真服务未接入时如实说明）。
///
/// 状态色：绿 = 就绪，灰 = 缺，橙 = 处理中/需更新，红 = 失败。
/// 解析完成 ≠ 槽位就绪：只有提取完成且标志文件在磁盘上才置绿。
struct SlotsView: View {
    @ObservedObject var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    @State private var showSigningImporter = false
    @State private var pendingSigningKind: SigningSlotKind = .certificate
    @State private var signingMessage: String?
    @State private var importError: String?
    @State private var email = ""
    @State private var signInMessage: String?
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    summaryCard
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                archiveSection
                slotsSection
                signingSection
                downloadSection
            }
            .navigationTitle("工具链槽位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: Self.importableTypes,
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .fileImporter(
                isPresented: $showSigningImporter,
                allowedContentTypes: Self.signingImportableTypes(
                    for: pendingSigningKind
                ),
                allowsMultipleSelection: false
            ) { result in
                handleSigningImport(result)
            }
            .alert("导入失败", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("好", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .confirmationDialog(
                "清空已提取的工具链？",
                isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button("清空工具链文件", role: .destructive) {
                    store.clearToolchain()
                }
                Button("取消", role: .cancel) { }
            } message: {
                Text("会删除已提取的 iPhoneOS.sdk 与槽位登记，签名材料登记不受影响。之后需重新导入安装包提取。")
            }
        }
    }

    // MARK: - 汇总卡

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: store.toolchainReady ? "checkmark.seal.fill" : "shippingbox.fill")
                    .foregroundStyle(store.toolchainReady ? Color.green : MXTheme.accent)
                Text(store.toolchainReady ? "工具链槽位已就绪" : "工具链未就绪")
                    .font(.headline)
                Spacer()
                Text("\(store.readySlotCount)/\(store.archiveSlots.count)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(
                value: Double(store.readySlotCount),
                total: Double(max(1, store.archiveSlots.count))
            )
            .tint(store.toolchainReady ? .green : MXTheme.accent)
            .accessibilityLabel("工具链槽位就绪进度")
            .accessibilityValue(
                "\(store.readySlotCount)/\(store.archiveSlots.count)"
            )
            Text(store.readiness.summary)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .mxGlassCard()
        .padding(.vertical, 4)
    }

    // MARK: - 安装包（inspect 真解析 + 提取）

    private var archiveSection: some View {
        Section("Xcode 安装包") {
            switch store.archiveState {
            case .inspecting(let fileName):
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在解析 \(fileName)…")
                        .font(.subheadline)
                }
            case .extracting(let fraction, let currentPath):
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("正在提取到槽位… \(Int(fraction * 100))%")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Button("取消", role: .destructive) {
                            store.cancelExtraction()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    ProgressView(value: fraction)
                        .accessibilityLabel("提取进度")
                        .accessibilityValue("\(Int(fraction * 100))%")
                    Text(currentPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            case .clearing:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在清空工具链文件…")
                        .font(.subheadline)
                }
            case .idle, .inspected, .failed:
                EmptyView()
            }

            if let info = store.archiveInfo {
                VStack(alignment: .leading, spacing: 4) {
                    Label(info.fileName, systemImage: "archivebox.fill")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(info.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(info.format.displayName) · \(ByteCountFormatter.string(fromByteCount: Int64(info.fileSize), countStyle: .file)) · \(info.innerPayloadDescription)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(info.warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.vertical, 2)

                if let plan = store.extractionPlan {
                    DisclosureGroup("提取计划（\(plan.steps.count) 步）") {
                        ForEach(plan.steps) { step in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(step.title)
                                    .font(.caption.weight(.semibold))
                                Text(step.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 1)
                        }
                        if let bytes = plan.decompressedPayloadByteCount {
                            Text("解压后 payload 约 \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))，只提取 iPhoneOS.sdk 部分落盘。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline)
                }

                HStack {
                    Button("提取到槽位") {
                        store.extractArchive()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.archiveState.isBusy)
                    Button("更换安装包") {
                        showImporter = true
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.archiveState.isBusy)
                    Spacer()
                    Button("移除", role: .destructive) {
                        store.clearArchive()
                    }
                    .disabled(store.archiveState.isBusy)
                }
                .controlSize(.small)
            } else if !store.archiveState.isBusy {
                if case .failed(let message) = store.archiveState {
                    Label(message, systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Button {
                    showImporter = true
                } label: {
                    Label("导入 .aea / .xip 安装包", systemImage: "square.and.arrow.down")
                }
                Text("导入后先真解析文件结构给你看，确认提取计划后再提取，不会直接占空间。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 槽位

    private var slotsSection: some View {
        Section {
            ForEach(store.archiveSlots) { slot in
                slotRow(slot)
            }
            Button(role: .destructive) {
                showClearConfirm = true
            } label: {
                Label("清空已提取的工具链", systemImage: "trash")
            }
            .disabled(store.archiveState.isBusy || store.readySlotCount == 0)
        } header: {
            Text("槽位")
        } footer: {
            Text("iOS SDK、系统框架、Swift 标准库来自同一次 iPhoneOS.sdk 提取；签名工具槽位由下方签名材料登记填充。提取文件只保存在本机 App 沙盒内。")
        }
    }

    private func slotRow(_ slot: ArchiveSlot) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbolName(for: slot.kind))
                .font(.title3)
                .foregroundStyle(statusColor(slot.state))
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(statusColor(slot.state).opacity(0.12))
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(slot.kind.displayName)
                    .font(.body.weight(.medium))
                Text(statusText(slot))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            statusBadge(slot.state)
        }
        .padding(.vertical, 2)
    }

    private func symbolName(for kind: ArchiveSlotKind) -> String {
        switch kind {
        case .sdk: return "iphone"
        case .swiftStandardLibrary: return "swift"
        case .frameworks: return "square.grid.2x2.fill"
        case .signingTools: return "checkmark.seal.fill"
        }
    }

    @ViewBuilder
    private func statusBadge(_ state: ArchiveSlotState) -> some View {
        switch state {
        case .ready:
            Label("就绪", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
                .labelStyle(.iconOnly)
                .accessibilityLabel("就绪")
        case .empty:
            Label("缺失", systemImage: "circle.dashed")
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(.iconOnly)
                .accessibilityLabel("缺失")
        case .importing, .extracting, .verifying:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(state.displayText)
        case .stale:
            Label("需更新", systemImage: "clock.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .labelStyle(.iconOnly)
                .accessibilityLabel("需更新")
        case .failed:
            Label("失败", systemImage: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .labelStyle(.iconOnly)
                .accessibilityLabel("失败")
        }
    }

    private func statusColor(_ state: ArchiveSlotState) -> Color {
        switch state {
        case .ready: return .green
        case .empty: return .secondary
        case .importing, .extracting, .verifying, .stale: return .orange
        case .failed: return .red
        }
    }

    private func statusText(_ slot: ArchiveSlot) -> String {
        switch slot.state {
        case .ready:
            var parts = ["已就绪"]
            if slot.versionDisplayText != "—" {
                parts.append(slot.versionDisplayText)
            }
            if let source = slot.sourceArchiveName {
                parts.append("来自 \(source)")
            }
            if slot.fileCount > 0 {
                parts.append("\(slot.fileCount) 个文件")
            }
            return parts.joined(separator: " · ")
        case .empty:
            return slot.kind.detail
        case .importing, .extracting, .verifying, .stale, .failed:
            return slot.state.displayText
        }
    }

    // MARK: - 签名（SigningManager）

    private var signingSection: some View {
        Section {
            Text(store.signingManager.loginState.displayText)
                .font(.subheadline)
            if store.signingManager.loginState.email == nil {
                HStack {
                    TextField("Apple ID 邮箱", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("登录") {
                        signInMessage = store.attemptSignIn(email: email)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(email.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } else {
                Button("退出登录", role: .destructive) {
                    store.signOut()
                    signInMessage = nil
                }
            }
            if let signInMessage {
                Text(signInMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            ForEach(store.signingManager.slots) { slot in
                signingSlotRow(slot)
            }
            if let signingMessage {
                Text(signingMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(store.signingManager.renewalAssessment().message)
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("签名")
        } footer: {
            Text(store.signingManager.serviceNotice
                + "证书支持 .cer/.crt/.p12，描述文件选 .mobileprovision；"
                + "导入时真解析名称/Team/到期时间，文件存入 App 沙盒。"
                + "这里不收集、不保存你的 Apple ID 密码，.p12 的密码也不收集。")
        }
    }

    private func signingSlotRow(_ slot: SigningSlot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: slot.kind == .certificate
                    ? "checkmark.seal.fill" : "doc.badge.gearshape.fill")
                    .foregroundStyle(signingSlotColor(slot))
                Text("\(slot.kind.displayName)槽位")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(signingSlotText(slot))
                    .font(.subheadline)
                    .foregroundStyle(signingSlotColor(slot))
                    .lineLimit(1)
            }
            if slot.isInstalled {
                VStack(alignment: .leading, spacing: 2) {
                    if !slot.displayName.isEmpty {
                        Text(slot.displayName)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let bundleID = slot.bundleIdentifier {
                        Text("Bundle ID：\(bundleID)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let teamID = slot.teamID {
                        Text("Team ID：\(teamID)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let detail = signingExpiryText(slot) {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let fileName = slot.fileName {
                        Text("文件：\(fileName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            HStack {
                Button(slot.isInstalled ? "更换" : "导入\(slot.kind.displayName)") {
                    pendingSigningKind = slot.kind
                    showSigningImporter = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                if slot.isInstalled {
                    Button("移除", role: .destructive) {
                        store.clearSigningMaterial(kind: slot.kind)
                        signingMessage = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Spacer()
            }
        }
        .padding(.vertical, 2)
    }

    private func signingSlotColor(_ slot: SigningSlot) -> Color {
        guard slot.isInstalled else { return .secondary }
        switch slot.status(
            now: Date(),
            isPaidDeveloper: store.signingManager.loginState.isPaidDeveloper
        ) {
        case .empty: return .secondary
        case .valid: return .green
        case .expiringSoon: return .orange
        case .expired: return .red
        }
    }

    private func signingExpiryText(_ slot: SigningSlot) -> String? {
        let isPaid = store.signingManager.loginState.isPaidDeveloper
        guard let expiry = slot.effectiveExpiry(isPaidDeveloper: isPaid) else {
            return "到期时间未知（.p12 加密包未解析）"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        var text = "到期：\(formatter.string(from: expiry))"
        if let days = slot.daysRemaining(now: Date(), isPaidDeveloper: isPaid) {
            text += days >= 0 ? "（还剩 \(days) 天）" : "（已过期 \(-days) 天）"
        }
        return text
    }

    private func signingSlotText(_ slot: SigningSlot) -> String {
        guard slot.isInstalled else { return "未安装" }
        let status = slot.status(
            now: Date(),
            isPaidDeveloper: store.signingManager.loginState.isPaidDeveloper
        )
        switch status {
        case .empty: return "未安装"
        case .valid: return "已安装"
        case .expiringSoon: return "即将到期"
        case .expired: return "已过期"
        }
    }

    // MARK: - 下载说明

    private var downloadSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("去哪下载安装包", systemImage: "arrow.down.circle")
                    .font(.subheadline.weight(.semibold))
                Text("在 Apple Developer 下载页登录自己的 Apple ID，下载最新 Xcode。优先选 .aea（约 2 GB 级），.xip 也可以。下载后回到这里导入。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Link("打开 Apple Developer 下载页",
                     destination: URL(string: "https://developer.apple.com/download/")!)
                    .font(.footnote)
            }
            .padding(.vertical, 2)
        } footer: {
            Text("安装包是用户自备的官方文件，App 不内置、不分发 Apple 工具链；导入与提取都在本机完成，不会上传。")
        }
    }

    // MARK: - 文件导入

    /// .aea / .xip 没有系统 UTType，用扩展名构造；再兜底 .data 并在回调里校验扩展名，
    /// 保证「文件」App 里这两个文件可选、选错有明确报错。
    private static var importableTypes: [UTType] {
        var types: [UTType] = [.data]
        for ext in ["aea", "xip"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }

    /// 证书/描述文件同样没有可靠的系统 UTType，用扩展名构造 + .data 兜底，
    /// 回调里由 SigningMaterialParser 按扩展名/内容真校验。
    private static func signingImportableTypes(
        for kind: SigningSlotKind
    ) -> [UTType] {
        var types: [UTType] = [.data]
        let extensions = kind == .certificate
            ? ["cer", "crt", "p12", "pfx"]
            : ["mobileprovision"]
        for ext in extensions {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }

    private func handleSigningImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            if let message = store.importSigningMaterial(url: url) {
                signingMessage = message
            } else {
                importError = store.lastError ?? "签名材料导入失败。"
                store.lastError = nil
                signingMessage = nil
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            // 真解析在 WorkspaceStore 里后台跑（inspect 以 magic 为准，
            // 安全作用域访问由 store 保持到提取完成/移除为止）。
            store.importArchive(url: url)
        }
    }
}
