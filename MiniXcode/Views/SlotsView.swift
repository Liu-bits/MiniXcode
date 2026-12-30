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
    // 登录表单：密码只在界面上保留到本次请求返回，不写入日志/文件。
    @State private var appleIDEmail = ""
    @State private var appleIDPassword = ""
    @State private var rememberLogin = false
    @State private var verificationCode = ""
    @State private var showAdvancedImport = false
    @State private var advancedAnisetteURL = ""
    @State private var advancedUDID = ""
    @State private var didLoadSigningFields = false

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
            .onAppear { loadSigningFieldsIfNeeded() }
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
            case .extracting(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(progress.phase.displayText)… \(Int(progress.fraction * 100))%")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                        Spacer()
                        Button("取消", role: .destructive) {
                            store.cancelExtraction()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    ProgressView(value: progress.fraction)
                        .accessibilityLabel("提取进度")
                        .accessibilityValue("\(Int(progress.fraction * 100))%")
                    Text("已扫描 \(progress.scannedEntryCount) 条 · 已处理 \(byteText(progress.processedByteCount)) / \(byteText(progress.totalByteCount))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if progress.extractedFileCount > 0 || progress.phase == .extracting {
                        Text("已写出 \(progress.extractedFileCount) 个文件")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Text(progress.currentPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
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

    private func byteText(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    // MARK: - 签名（Apple ID 登录主流程 + 高级：导入已有证书）

    private var signingSection: some View {
        Section {
            signingStatusRow
            if store.signingManager.loginState.isBusy {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(store.signingManager.loginState.displayText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("取消", role: .destructive) {
                        cancelSigning()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            if store.signingManager.pendingTwoFactor != nil {
                verificationCodeForm
            } else {
                appleIDLoginForm
            }
            if case .signedIn = store.signingManager.loginState {
                signedInActions
            }
            ForEach(store.signingManager.slots) { slot in
                compactSlotRow(slot)
            }
            Text(store.signingManager.renewalAssessment().message)
                .font(.caption)
                .foregroundStyle(.secondary)
            advancedImportSection
        } header: {
            Text("签名")
        } footer: {
            Text(store.signingManager.serviceNotice)
        }
    }

    private var signingStatusRow: some View {
        HStack(spacing: 8) {
            Image(systemName: store.signingReady
                ? "checkmark.seal.fill" : "seal")
                .foregroundStyle(store.signingReady
                    ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(signingSummaryTitle)
                    .font(.subheadline.weight(.medium))
                Text(store.signingManager.loginState.displayText)
                    .font(.caption)
                    .foregroundStyle(loginStateColor)
            }
        }
    }

    private var loginStateColor: Color {
        switch store.signingManager.loginState {
        case .failed, .sessionExpired:
            return .red
        case .signedIn:
            return .secondary
        case .signedOut, .signingIn, .awaitingTwoFactor:
            return .secondary
        }
    }

    private var appleIDLoginForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Apple ID 邮箱", text: $appleIDEmail)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(store.signingManager.loginState.isBusy)
            SecureField("Apple ID 密码", text: $appleIDPassword)
                .textContentType(.password)
                .disabled(store.signingManager.loginState.isBusy)
            Toggle("记住登录（密码存入本机 Keychain）", isOn: $rememberLogin)
                .font(.caption)
                .disabled(store.signingManager.loginState.isBusy)
                .onChange(of: rememberLogin) { newValue in
                    if !newValue, store.signingManager.loadRememberedLogin() != nil {
                        store.forgetRememberedSigningLogin()
                        signingMessage = "已取消记住登录，并从 Keychain 删除了保存的密码。"
                    }
                }
            if store.currentProject == nil {
                Text("还没有打开项目：请先创建或打开一个项目，登录后会自动为它的 Bundle ID 申请描述文件。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text("注意：免费 Apple ID 账号下如果已有旧开发证书，点「登录」后会先直接申请新证书；只有账号达到免费证书数量上限时，App 才会先吊销旧开发证书再申请新证书（旧证书的私钥不在本机，无法保留）。如果吊销后申请失败（例如网络中断），旧证书会失效；可以再次点「登录」重新申请，或改用付费开发者账号，或在下方「高级：导入已有证书」手动导入已有证书和描述文件。")
                .font(.caption2)
                .foregroundStyle(.orange)
            Button {
                startSigning()
            } label: {
                Label(
                    store.signingManager.loginState.isSignedIn
                        ? "重新登录并更新签名材料" : "登录",
                    systemImage: "person.crop.circle.badge.checkmark"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(
                store.signingManager.loginState.isBusy
                    || appleIDEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || appleIDPassword.isEmpty
            )
            Text("密码只用于本次 Apple 登录请求，不写入日志，也不会上传到 Apple 之外的任何服务器。默认不保存；只有打开上面的「记住登录」才会存入本机 Keychain。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var verificationCodeForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("双重认证验证码")
                .font(.subheadline.weight(.medium))
            Text("Apple 已向你的\(twoFactorDestinationText)发送 6 位验证码。请查看后输入看到的 6 位数字验证码。")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                TextField("6 位验证码", text: $verificationCode)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .disabled(isVerifyingCode)
                    .onChange(of: verificationCode) { newValue in
                        verificationCode = String(newValue.filter(\.isNumber).prefix(6))
                    }
                Button("验证") {
                    submitVerificationCode()
                }
                .buttonStyle(.borderedProminent)
                .disabled(verificationCode.count != 6 || isVerifyingCode)
            }
            if let error = store.signingManager.verificationError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text("验证码错误可以重新输入；点上面的「取消」会立即清空内存里的密码并退出登录流程。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var signedInActions: some View {
        HStack {
            if store.signingManager.loadRememberedLogin() != nil {
                Button("忘记已保存的密码") {
                    store.forgetRememberedSigningLogin()
                    rememberLogin = false
                    appleIDPassword = ""
                    signingMessage = "已从 Keychain 删除保存的密码。"
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Spacer()
            Button("退出登录", role: .destructive) {
                store.signOut()
                appleIDPassword = ""
                verificationCode = ""
                signingMessage = nil
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .font(.caption)
    }

    private var isVerifyingCode: Bool {
        if case .signingIn(_, _) = store.signingManager.loginState { return true }
        return false
    }

    private var twoFactorDestinationText: String {
        guard let pending = store.signingManager.pendingTwoFactor else {
            return "受信任设备"
        }
        return SigningManager.twoFactorDestinationText(for: pending.authMode)
            ?? "受信任设备"
    }

    private var advancedImportSection: some View {
        DisclosureGroup("高级：导入已有证书", isExpanded: $showAdvancedImport) {
            VStack(alignment: .leading, spacing: 10) {
                Text("普通使用不需要这一步。只有你已经持有 .cer/.p12 证书和 .mobileprovision 描述文件时，才在这里手动导入。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(store.signingManager.slots) { slot in
                    signingSlotRow(slot)
                }
                if let signingMessage {
                    Text(signingMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Divider()
                Text("Anisette 服务地址")
                    .font(.caption.weight(.medium))
                TextField("https://ani.sidestore.io", text: $advancedAnisetteURL)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Text("测试设备 UDID（可选）")
                    .font(.caption.weight(.medium))
                TextField("这台 iPhone 的 UDID（账号下没有设备时填写）", text: $advancedUDID)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text("UDID 是什么：这台 iPhone/iPad 的唯一编号。怎么找：用数据线连到电脑，在 Finder（macOS 10.15 及以上）或 iTunes（Windows）里点设备图标，再点序列号/UDID 那一行即可复制。也可以先在电脑 Xcode 里用同一 Apple ID 登录一次并连接这台设备，Xcode 会自动登记。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button("保存高级设置") {
                    store.updateSigningSettings(
                        anisetteServerURL: advancedAnisetteURL,
                        udid: advancedUDID
                    )
                    advancedAnisetteURL = store.signingAnisetteServerURL
                    advancedUDID = store.signingUDID
                    signingMessage = "已保存高级设置（不含密码）。"
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Text("Anisette 服务只提供 Apple 登录需要的设备请求头（GET 请求，不包含邮箱或密码），默认使用 https://ani.sidestore.io。如果提示无法获取设备请求头：先确认手机能上网再重试；仍失败可在这里换一个可用的 Anisette 服务地址并保存，或改用上面的「导入已有证书」不走在线登录。\n登录只支持 Apple ID 登录密码加双重认证验证码，不支持 App 专用密码。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
    }

    private var signingSummaryTitle: String {
        if store.signingReady { return "签名材料已就绪" }
        if case .sessionExpired = store.signingManager.loginState {
            return "签名材料已过期"
        }
        if store.signingManager.loginState.isSignedIn {
            return "已登录，签名材料还在准备中"
        }
        return "用 Apple ID 登录以获取签名材料"
    }

    private func compactSlotRow(_ slot: SigningSlot) -> some View {
        HStack(spacing: 6) {
            Image(systemName: slot.kind == .certificate
                ? "checkmark.seal.fill" : "doc.badge.gearshape.fill")
                .foregroundStyle(signingSlotColor(slot))
            Text(slot.kind.displayName)
                .font(.caption)
            Spacer()
            Text(slot.isInstalled ? signingSlotText(slot) : "未获取")
                .font(.caption)
                .foregroundStyle(signingSlotColor(slot))
            if slot.isInstalled {
                Text(slot.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private func loadSigningFieldsIfNeeded() {
        guard !didLoadSigningFields else { return }
        didLoadSigningFields = true
        advancedAnisetteURL = store.signingAnisetteServerURL
        advancedUDID = store.signingUDID
        if let saved = store.signingManager.loadRememberedLogin() {
            appleIDEmail = saved.email
            appleIDPassword = saved.password
            rememberLogin = true
        }
    }

    private func startSigning() {
        let email = appleIDEmail
        let password = appleIDPassword
        let remember = rememberLogin
        verificationCode = ""
        signingMessage = nil
        importError = nil
        Task { @MainActor in
            _ = await store.signIn(email: email, password: password, rememberMe: remember)
            // 一次登录请求结束后界面不再保留密码；等待验证码期间由内存状态机暂存，
            // 取消/成功/失败都会清空。
            switch store.signingManager.loginState {
            case .signedIn, .awaitingTwoFactor, .failed:
                appleIDPassword = ""
            default:
                break
            }
        }
    }

    private func submitVerificationCode() {
        let code = verificationCode
        verificationCode = ""
        Task { @MainActor in
            _ = await store.submitSigningVerificationCode(code)
            if store.signingManager.loginState.isSignedIn {
                appleIDPassword = ""
            }
        }
    }

    private func cancelSigning() {
        store.cancelSigning()
        appleIDPassword = ""
        verificationCode = ""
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
