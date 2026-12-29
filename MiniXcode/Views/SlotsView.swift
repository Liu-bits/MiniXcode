import SwiftUI
import UniformTypeIdentifiers

/// 工具链页：导入用户自备的 Xcode .aea / .xip，
/// `XcodeArchive.inspect` 真解析（文件头 magic / xar TOC / AEA segment 表，
/// 不看扩展名猜），解析成功后自动真提取 iPhoneOS.sdk 并落 manifest。
/// 签名区接 SigningManager：导入证书与描述文件后建立本机签名会话。
///
/// 状态色：绿 = 就绪，灰 = 缺，橙 = 处理中/需更新，红 = 失败。
struct SlotsView: View {
    @ObservedObject var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    /// 文件选择器打开时记住目标：回调里不能依赖弹层绑定值，
    /// SwiftUI 会先把 isPresented 置 false 再回调，靠它会走错分支。
    @State private var importerTarget: ImportTarget = .archive
    @State private var signingMessage: String?
    @State private var importError: String?
    @State private var showClearConfirm = false

    private enum ImportTarget {
        case archive
        case certificate
        case profile
    }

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
                signingSection
                downloadSection
            }
            .navigationTitle("工具链")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: false
            ) { result in
                switch importerTarget {
                case .archive:
                    handleImport(result)
                case .certificate, .profile:
                    handleSigningImport(result)
                }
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
                Text("会删除已提取的 iPhoneOS.sdk 与提取记录，签名材料不受影响。之后需重新导入安装包提取。")
            }
        }
    }

    // MARK: - 汇总卡

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: store.toolchainReady ? "checkmark.seal.fill" : "shippingbox.fill")
                    .foregroundStyle(store.toolchainReady ? Color.green : MXTheme.accent)
                Text(store.toolchainReady ? "工具链已就绪" : "工具链未就绪")
                    .font(.headline)
            }
            Text(store.toolchainReady
                ? "SDK 已提取完成，可以开始构建；打包可安装 IPA 还需要下方签名材料。"
                : "导入 Xcode 的 .aea 或 .xip 安装包并提取 SDK 后即可使用。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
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
                        Text("正在提取… \(Int(fraction * 100))%")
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
                    Text("\(info.format.displayName) · \(ByteCountFormatter.string(fromByteCount: Int64(info.fileSize), countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("只提取 iPhoneOS.sdk 部分，其余内容不落盘。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)

                HStack {
                    Button(store.toolchainReady ? "重新提取" : "开始提取") {
                        store.extractArchive()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.archiveState.isBusy)
                    Button("更换安装包") {
                        openImporter(.archive)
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
                if case .failed(let message) = store.archiveState {
                    Label(message, systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } else if !store.archiveState.isBusy {
                if case .failed(let message) = store.archiveState {
                    Label(message, systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Button {
                    openImporter(.archive)
                } label: {
                    Label("导入 .aea / .xip 安装包", systemImage: "square.and.arrow.down")
                }
                Text("选中 .aea 或 .xip 后立即在本机解析并开始提取 SDK，可随时取消。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 签名（SigningManager）

    private var signingSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: store.signingReady
                    ? "checkmark.seal.fill" : "seal")
                    .foregroundStyle(store.signingReady
                        ? Color.green : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(signingSummaryTitle)
                        .font(.subheadline.weight(.medium))
                    Text(signingSummaryMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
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
            Text(store.signingManager.serviceNotice)
        }
    }

    private var signingSummaryTitle: String {
        if store.signingReady { return "签名材料已就绪" }
        if case .sessionExpired = store.signingManager.loginState {
            return "签名材料已过期"
        }
        return "尚未导入完整签名材料"
    }

    private var signingSummaryMessage: String {
        if store.signingReady { return store.signingManager.loginState.displayText }
        if case .sessionExpired = store.signingManager.loginState {
            return store.signingManager.loginState.displayText
        }
        return "导入证书和描述文件后即可用于签名，不需要在这里输入 Apple ID 密码。"
    }

    private func signingSlotRow(_ slot: SigningSlot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: slot.kind == .certificate
                    ? "checkmark.seal.fill" : "doc.badge.gearshape.fill")
                    .foregroundStyle(signingSlotColor(slot))
                Text(slot.kind.displayName)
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
                    openImporter(slot.kind == .certificate ? .certificate : .profile)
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
            return "到期时间未知（证书受密码保护）"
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

    /// .aea / .xip 与证书/描述文件没有可靠的系统 UTType，统一用 .item
    /// 让所有文件可选，回调里按扩展名/文件头真校验（LiveContainer 的
    /// 文件选择器也只对 .item 稳定可选）。
    private func openImporter(_ target: ImportTarget) {
        importerTarget = target
        showImporter = true
    }

    private func handleSigningImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled {
                importError = error.localizedDescription
            }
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
            if (error as? CocoaError)?.code != .userCancelled {
                importError = error.localizedDescription
            }
        case .success(let urls):
            guard let url = urls.first else { return }
            // 真解析在 WorkspaceStore 里后台跑，解析成功后自动开始提取。
            store.importArchive(url: url)
            if let error = store.lastError {
                importError = error
                store.lastError = nil
            } else if case .failed(let message) = store.archiveState {
                importError = message
            }
        }
    }
}
