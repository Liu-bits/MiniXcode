import Combine
import Foundation

// MARK: - Apple ID login state

/// 登录并自动申请签名材料的阶段（UI 直接显示）。
public enum SigningStage: String, Equatable {
    case connecting = "正在连接 Apple…"
    case authenticating = "正在验证 Apple ID 邮箱和密码…"
    case awaitingTwoFactor = "等待双重认证验证码…"
    case verifyingCode = "正在校验双重认证验证码…"
    case fetchingTeams = "正在读取开发者团队…"
    case checkingCertificate = "正在检查并申请开发证书…"
    case creatingAppID = "正在登记 App ID…"
    case registeringDevice = "正在检查测试设备…"
    case downloadingProfile = "正在下载描述文件…"
    case finishing = "正在保存签名材料…"

    public var displayText: String { rawValue }
}

public enum AppleIDLoginState: Equatable {
    case signedOut
    /// 正在真实登录 / 自动申请签名材料；`stage` 说明当前步骤。
    case signingIn(stage: SigningStage, email: String)
    /// Apple 已接受邮箱和密码，正在等待双重认证验证码。
    case awaitingTwoFactor(email: String, destination: String?)
    /// 只有真实 Apple 登录成功后，或本机已导入完整有效材料时才进入。
    case signedIn(email: String, teamID: String?, isPaidDeveloper: Bool)
    case sessionExpired(email: String)
    case failed(message: String)

    public var email: String? {
        switch self {
        case .signedOut, .failed: return nil
        case .signingIn(_, let email),
             .awaitingTwoFactor(let email, _),
             .signedIn(let email, _, _),
             .sessionExpired(let email):
            return email
        }
    }

    public var isSignedIn: Bool {
        if case .signedIn = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .signingIn, .awaitingTwoFactor: return true
        case .signedOut, .signedIn, .sessionExpired, .failed: return false
        }
    }

    public var isAwaitingTwoFactor: Bool {
        if case .awaitingTwoFactor = self { return true }
        return false
    }

    public var isPaidDeveloper: Bool {
        if case .signedIn(_, _, let isPaid) = self { return isPaid }
        return false
    }

    public var displayText: String {
        switch self {
        case .signedOut:
            return "用 Apple ID 登录，自动获取开发证书与描述文件"
        case .signingIn(let stage, let email):
            return "\(email) · \(stage.displayText)"
        case .awaitingTwoFactor(let email, _):
            return "\(email) · 已发送双重认证验证码，请输入 6 位验证码"
        case .signedIn(let email, _, let isPaid):
            return isPaid
                ? "\(email) · 签名材料已就绪（付费开发者有效期）"
                : "\(email) · 签名材料已就绪（免费 Apple ID 有效期）"
        case .sessionExpired(let email):
            return "\(email) 签名已过期，请重新登录以更新证书和描述文件"
        case .failed(let message):
            return "登录失败：\(message)"
        }
    }
}

public enum SigningError: Error, Equatable, LocalizedError {
    case invalidEmail
    case emptyPassword
    case invalidBundleIdentifier(String)
    case invalidVerificationCode
    case invalidCredentials
    case accountLocked
    case appSpecificPasswordRequired
    case twoFactorRequired
    case rateLimited
    case serviceUnavailable
    case network(String)
    case anisetteUnavailable(String)
    case protocolUnsupported(String)
    case noTeams
    case certificateIssuanceFailed(String)
    case appIDFailed(String)
    case deviceRegistrationFailed(String)
    case provisioningProfileFailed(String)
    case appleError(code: Int?, message: String)
    case cancelled
    case invalidSlotDates
    case materialStorageFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEmail:
            return "邮箱格式不正确，请填写完整的 Apple ID 邮箱（例如 name@example.com）。"
        case .emptyPassword:
            return "请输入 Apple ID 密码。"
        case .invalidBundleIdentifier(let value):
            return "Bundle ID「\(value)」无效：需要形如 com.example.app 的反向域名（先创建项目或填写 Bundle ID）。"
        case .invalidVerificationCode:
            return "验证码不正确或已过期，请重新输入 6 位数字验证码。"
        case .invalidCredentials:
            return "Apple ID 邮箱或密码不正确。请检查后重试；如果你开启了双重认证，密码仍是 Apple ID 登录密码。"
        case .accountLocked:
            return "这个 Apple ID 已被锁定或停用，请先在 Apple 官方渠道解锁账号后再试。"
        case .appSpecificPasswordRequired:
            return "这个 Apple ID 要求使用 App 专用密码；目前登录流程支持 Apple ID 登录密码加双重认证验证码。"
        case .twoFactorRequired:
            return "这个 Apple ID 已开启双重认证，请重新点「登录」并在弹出验证码输入后填写 6 位验证码。"
        case .rateLimited:
            return "请求过于频繁，Apple 暂时限制了登录或申请，请稍等几分钟再试。"
        case .serviceUnavailable:
            return "Apple 服务暂时不可用，请稍后重试。"
        case .network(let detail):
            return "网络请求失败：\(detail)"
        case .anisetteUnavailable(let detail):
            return "无法从 Anisette 服务获取登录所需的设备请求头：\(detail)。"
                + "这一步不发送邮箱或密码。请先检查网络后重试；仍然失败时，打开「高级：导入已有证书」检查或更换 Anisette 服务地址，"
                + "也可以在那里手动导入已有证书和描述文件，不使用在线登录。"
        case .protocolUnsupported(let detail):
            return "Apple 返回了当前版本无法处理的响应：\(detail)"
        case .noTeams:
            return "这个 Apple ID 没有可用的开发者团队。请先在 Apple Developer 网站或 Xcode 里同意开发者协议。"
        case .certificateIssuanceFailed(let detail):
            return "开发证书申请失败：\(detail)"
        case .appIDFailed(let detail):
            return "App ID 登记失败：\(detail)"
        case .deviceRegistrationFailed(let detail):
            return "测试设备登记失败：\(detail)"
        case .provisioningProfileFailed(let detail):
            return "描述文件下载失败：\(detail)。如果这是第一次用这个账号，通常是因为账号下还没有登记任何测试设备。"
                + "下一步（二选一）：① 用数据线把 iPhone 连到电脑，在 Finder（macOS 10.15 及以上）或 iTunes（Windows）里点设备图标，"
                + "点一下序列号/UDID 那一行即可复制 UDID，然后回到「工具链 → 签名 → 高级：导入已有证书」把 UDID 填进「测试设备 UDID」并点「保存高级设置」，再重新登录；"
                + "② 或在电脑的 Xcode 里用同一个 Apple ID 登录一次并连接这台 iPhone（Xcode 会自动登记设备），然后回到这里重新登录。"
        case .appleError(let code, let message):
            if let code {
                return "Apple 返回错误（\(code)）：\(message)"
            }
            return "Apple 返回错误：\(message)"
        case .cancelled:
            return "已取消登录。"
        case .invalidSlotDates:
            return "到期时间早于签发时间"
        case .materialStorageFailed(let detail):
            return "证书和描述文件已从 Apple 取回，但保存到本机失败：\(detail)"
        }
    }
}

// MARK: - Certificate / provisioning-profile slots

public enum SigningSlotKind: String, Codable, CaseIterable, Equatable {
    case certificate
    case provisioningProfile

    public var displayName: String {
        switch self {
        case .certificate: return "证书"
        case .provisioningProfile: return "描述文件"
        }
    }
}

public enum SigningSlotStatus: Equatable {
    case empty
    case valid
    case expiringSoon
    case expired
}

/// One slot in the signing tray: metadata about an installed certificate or
/// provisioning profile. Only metadata lives here — no private keys, no
/// passwords, nothing secret is stored by this layer.
public struct SigningSlot: Identifiable, Codable, Equatable {
    public var id: UUID
    public var kind: SigningSlotKind
    public var displayName: String
    public var fileName: String?
    public var bundleIdentifier: String?
    public var teamID: String?
    public var issuedAt: Date?
    public var expiresAt: Date?
    public var isInstalled: Bool

    public init(
        id: UUID = UUID(),
        kind: SigningSlotKind,
        displayName: String = "",
        fileName: String? = nil,
        bundleIdentifier: String? = nil,
        teamID: String? = nil,
        issuedAt: Date? = nil,
        expiresAt: Date? = nil,
        isInstalled: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.fileName = fileName
        self.bundleIdentifier = bundleIdentifier
        self.teamID = teamID
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.isInstalled = isInstalled
    }

    public static func empty(_ kind: SigningSlotKind) -> SigningSlot {
        SigningSlot(kind: kind)
    }

    public static var emptySlots: [SigningSlot] {
        SigningSlotKind.allCases.map { .empty($0) }
    }

    /// Expiry from the file itself when known; otherwise derived from the
    /// issue date (free Apple ID profiles live 7 days, paid ones a year).
    public func effectiveExpiry(isPaidDeveloper: Bool) -> Date? {
        if let expiresAt { return expiresAt }
        guard let issuedAt else { return nil }
        return SigningManager.expiryDate(issuedAt: issuedAt, isPaidDeveloper: isPaidDeveloper)
    }

    /// Whole days left; negative once expired, `nil` when unknown/empty.
    public func daysRemaining(now: Date, isPaidDeveloper: Bool) -> Int? {
        guard isInstalled, let expiry = effectiveExpiry(isPaidDeveloper: isPaidDeveloper) else {
            return nil
        }
        return Calendar.current.dateComponents([.day], from: now, to: expiry).day
    }

    public func status(now: Date, isPaidDeveloper: Bool) -> SigningSlotStatus {
        guard isInstalled else { return .empty }
        guard let expiry = effectiveExpiry(isPaidDeveloper: isPaidDeveloper) else {
            return .valid
        }
        if expiry <= now { return .expired }
        if let days = daysRemaining(now: now, isPaidDeveloper: isPaidDeveloper), days <= 2 {
            return .expiringSoon
        }
        return .valid
    }
}

// MARK: - Renewal reminders

public enum RenewalUrgency: Equatable {
    case notInstalled
    case none
    case warning
    case critical
    case expired
}

public struct RenewalAssessment: Equatable {
    public var urgency: RenewalUrgency
    public var earliestExpiry: Date?
    public var daysRemaining: Int?
    public var nextReminderDate: Date?
    public var message: String

    public var shouldRemindNow: Bool {
        switch urgency {
        case .warning, .critical, .expired: return true
        case .notInstalled, .none: return false
        }
    }
}

// MARK: - Manager

/// 用户主动勾选「记住登录」后保存到 Keychain 的内容。
public struct RememberedLogin: Codable, Equatable {
    public var email: String
    public var password: String

    public init(email: String, password: String) {
        self.email = email
        self.password = password
    }
}

/// 登录并自动申请到的签名材料，交给 WorkspaceStore 写入沙盒与 Keychain。
public struct SigningProvisionedMaterials: Equatable {
    public var certificateData: Data
    public var privateKeyData: Data
    public var profileData: Data
    public var certificateFileName: String
    public var profileFileName: String
    public var teamID: String
    public var teamName: String
    public var bundleIdentifier: String
    public var isPaidDeveloper: Bool

    public init(
        certificateData: Data,
        privateKeyData: Data,
        profileData: Data,
        certificateFileName: String,
        profileFileName: String,
        teamID: String,
        teamName: String,
        bundleIdentifier: String,
        isPaidDeveloper: Bool
    ) {
        self.certificateData = certificateData
        self.privateKeyData = privateKeyData
        self.profileData = profileData
        self.certificateFileName = certificateFileName
        self.profileFileName = profileFileName
        self.teamID = teamID
        self.teamName = teamName
        self.bundleIdentifier = bundleIdentifier
        self.isPaidDeveloper = isPaidDeveloper
    }
}

/// 自动申请成功时用来一次性更新多个签名槽位的参数。
public struct SigningSlotInstall {
    public var kind: SigningSlotKind
    public var displayName: String
    public var fileName: String?
    public var bundleIdentifier: String?
    public var teamID: String?
    public var issuedAt: Date?
    public var expiresAt: Date?

    public init(
        kind: SigningSlotKind,
        displayName: String,
        fileName: String? = nil,
        bundleIdentifier: String? = nil,
        teamID: String? = nil,
        issuedAt: Date? = nil,
        expiresAt: Date? = nil
    ) {
        self.kind = kind
        self.displayName = displayName
        self.fileName = fileName
        self.bundleIdentifier = bundleIdentifier
        self.teamID = teamID
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
    }
}

/// Apple ID 登录状态 + 自动申请证书/描述文件 + 槽位与 7 天续签提醒。
///
/// 真实范围：
/// - `signIn` 通过 `AppleIDAuthBackend`（默认 `AppleIDAuthService`）跑真实
///   GrandSlam 登录（SRP-6a）与双重认证，成功后自动读取团队、申请开发证书、
///   登记 App ID、按需登记设备、下载开发描述文件并装入槽位。
/// - 密码默认只在本次登录流程的内存里（含等待验证码的短时间），成功、失败、
///   取消、退出都会清空；只有用户主动勾选「记住登录」时才存入 Keychain。
/// - 任何一步失败都会映射成用户看得懂的错误，不假装登录成功。
public final class SigningManager: ObservableObject {
    /// Free Apple ID provisioning profiles expire after 7 days.
    public static let freeProfileLifetimeDays = 7
    public static let paidProfileLifetimeDays = 365
    /// Start reminding this many days before expiry.
    public static let reminderLeadDays = 2
    /// Keychain service 名（仅用户勾选「记住登录」时写入）。
    public static let rememberedLoginService = "com.minixcode.appleid.login"

    @Published public private(set) var loginState: AppleIDLoginState
    @Published public private(set) var slots: [SigningSlot]
    @Published public private(set) var lastRenewalCheckAt: Date?
    /// 等待验证码时 Apple 返回的待验证上下文（仅在内存里）。
    @Published public private(set) var pendingTwoFactor: AppleIDPendingTwoFactor?
    /// 验证码输错/网络失败时给用户的提示；不清空验证码输入状态，允许重试。
    @Published public private(set) var verificationError: String?
    /// 最近一次登录失败的结构化错误。
    @Published public private(set) var lastError: SigningError?
    /// 最近一次自动申请成功的时间。
    @Published public private(set) var lastProvisionedAt: Date?

    public let isRealAppleServiceConnected = true
    public var serviceNotice: String {
        "用 Apple ID 邮箱和密码登录后，App 会向 Apple 申请开发证书和描述文件并装入签名槽位。"
            + "密码只用于本次登录，不写入日志；只有勾选「记住登录」才存入本机 Keychain。"
            + "Anisette 只从你配置的服务获取设备请求头（请求不含邮箱或密码）。"
            + "免费 Apple ID 账号下已有旧开发证书且达到证书数量上限时，会先吊销旧证书再申请新证书；登录前界面有提示。"
            + "也可以从「高级：导入已有证书」手动导入证书和描述文件。"
    }

    /// 自动申请成功后由 WorkspaceStore 落盘：写证书/描述文件到 Signing/ 并把
    /// 证书私钥存入 Keychain。返回 false 表示落盘失败，登录按失败处理并回滚槽位。
    public var onProvisionedMaterials: ((SigningProvisionedMaterials) -> Bool)?

    private let backend: AppleIDAuthBackend
    private let secretStore: SecretStore
    /// 仅在一次登录流程（含等待验证码）期间保存在内存里。
    private var pendingEmail: String?
    private var pendingPassword: String?
    private var pendingRememberMe = false
    private var pendingAnisetteServerURL: URL?
    private var pendingBundleIdentifier: String?
    private var pendingUDID = ""
    private var pendingDeviceName = "MiniXcode Device"
    /// 每次取消/重新登录递增；await 返回后代数不一致就丢弃结果。
    private var loginGeneration = 0

    public init(
        slots: [SigningSlot] = SigningSlot.emptySlots,
        loginState: AppleIDLoginState = .signedOut,
        backend: AppleIDAuthBackend = AppleIDAuthService(),
        secretStore: SecretStore = KeychainSecretStore()
    ) {
        // Normalise so every kind always has exactly one slot.
        self.slots = SigningSlotKind.allCases.map { kind in
            slots.first { $0.kind == kind } ?? .empty(kind)
        }
        self.loginState = loginState
        self.backend = backend
        self.secretStore = secretStore
    }

    // MARK: Login

    /// 真实登录 + 自动准备签名材料。
    /// - Parameters:
    ///   - rememberMe: 只有 true 时才把邮箱和密码写入 Keychain。
    ///   - anisetteServerURL: Anisette V1 服务地址（GET 返回设备请求头）。
    ///   - bundleIdentifier: 要登记的 App ID；为 nil/无效时失败并提示。
    ///   - udid: 可选。账号下没有设备时用来登记测试设备；留空则依赖已有设备。
    @MainActor
    @discardableResult
    public func signIn(
        email: String,
        password: String,
        rememberMe: Bool = false,
        anisetteServerURL: URL,
        bundleIdentifier: String? = nil,
        udid: String = "",
        deviceName: String = "MiniXcode Device"
    ) async -> Result<Void, SigningError> {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isPlausibleEmail(trimmedEmail) else {
            return fail(.invalidEmail)
        }
        guard !password.isEmpty else {
            return fail(.emptyPassword)
        }
        // 先校验 Bundle ID，避免登录成功后才发现没项目可申请描述文件。
        let trimmedBundleID = bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard Self.isPlausibleBundleIdentifier(trimmedBundleID) else {
            return fail(.invalidBundleIdentifier(trimmedBundleID))
        }
        loginGeneration += 1
        let generation = loginGeneration
        pendingEmail = trimmedEmail
        pendingPassword = password
        pendingRememberMe = rememberMe
        pendingAnisetteServerURL = anisetteServerURL
        pendingBundleIdentifier = trimmedBundleID
        pendingUDID = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingDeviceName = deviceName
        pendingTwoFactor = nil
        verificationError = nil
        lastError = nil
        loginState = .signingIn(stage: .connecting, email: trimmedEmail)

        loginState = .signingIn(stage: .authenticating, email: trimmedEmail)
        do {
            let step = try await backend.authenticate(
                email: trimmedEmail,
                password: password,
                anisetteServerURL: anisetteServerURL
            )
            guard isCurrent(generation) else { return .failure(.cancelled) }
            switch step {
            case .twoFactorRequired(let pending):
                pendingTwoFactor = pending
                loginState = .awaitingTwoFactor(
                    email: trimmedEmail,
                    destination: Self.twoFactorDestinationText(for: pending.authMode)
                )
                return .success(())
            case .authenticated(let session):
                return await completeProvisioning(
                    session: session, generation: generation
                )
            }
        } catch {
            guard isCurrent(generation) else { return .failure(.cancelled) }
            return fail(AppleIDErrorMapper.mapTransportError(error))
        }
    }

    /// 提交 6 位双重认证验证码。验证通过后重新完成登录并继续自动申请签名材料。
    /// 验证码错误/网络失败时保留在等待验证码状态并给出原因，可重试或取消。
    @MainActor
    @discardableResult
    public func submitVerificationCode(_ code: String) async -> Result<Void, SigningError> {
        guard let pending = pendingTwoFactor,
              let email = pendingEmail,
              let password = pendingPassword,
              let serverURL = pendingAnisetteServerURL else {
            // 没有待验证的登录流程（例如已取消或已用导入材料建立会话）：
            // 只报错，不改写当前登录状态。
            verificationError = SigningError.invalidVerificationCode.localizedDescription
            return .failure(.invalidVerificationCode)
        }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 6, trimmed.allSatisfy({ $0.isNumber }) else {
            verificationError = SigningError.invalidVerificationCode.localizedDescription
            return .failure(.invalidVerificationCode)
        }
        let generation = loginGeneration
        verificationError = nil
        lastError = nil
        loginState = .signingIn(stage: .verifyingCode, email: email)
        do {
            let session = try await backend.verifyTwoFactorCode(
                trimmed,
                email: email,
                password: password,
                pending: pending,
                anisetteServerURL: serverURL
            )
            guard isCurrent(generation) else { return .failure(.cancelled) }
            pendingTwoFactor = nil
            return await completeProvisioning(session: session, generation: generation)
        } catch {
            guard isCurrent(generation) else { return .failure(.cancelled) }
            let mapped = AppleIDErrorMapper.mapTransportError(error)
            pendingTwoFactor = pending
            verificationError = mapped.localizedDescription
            lastError = mapped
            loginState = .awaitingTwoFactor(
                email: email,
                destination: Self.twoFactorDestinationText(for: pending.authMode)
            )
            return .failure(mapped)
        }
    }

    /// 取消正在进行的登录/验证码/材料申请。内存里的密码立即清空，in-flight 结果丢弃。
    public func cancelSignIn() {
        guard loginState.isBusy || pendingPassword != nil || pendingTwoFactor != nil else { return }
        loginGeneration += 1
        clearPendingSecrets()
        pendingTwoFactor = nil
        verificationError = nil
        lastError = nil
        loginState = .signedOut
    }

    /// 退出登录（不清除已记住的登录；忘记密码用 clearRememberedLogin）。
    public func signOut() {
        loginGeneration += 1
        clearPendingSecrets()
        pendingTwoFactor = nil
        verificationError = nil
        lastError = nil
        loginState = .signedOut
    }

    /// 只有在真实 Apple 登录成功后（或本机导入的完整材料验证通过后）才能调用。
    public func recordExternallyVerifiedSession(
        email: String,
        teamID: String?,
        isPaidDeveloper: Bool
    ) {
        // 导入材料建立的本地会话：丢弃尚未完成的在线登录与内存密码。
        loginGeneration += 1
        clearPendingSecrets()
        pendingTwoFactor = nil
        verificationError = nil
        loginState = .signedIn(
            email: email,
            teamID: teamID,
            isPaidDeveloper: isPaidDeveloper
        )
    }

    public func markSessionExpired() {
        if let email = loginState.email {
            loginState = .sessionExpired(email: email)
        }
    }

    /// 本地导入的材料已齐全但证书/描述文件过期：明确告诉用户要更新，
    /// 不把过期材料显示成“已就绪”。
    public func recordExpiredSession(email: String) {
        loginGeneration += 1
        clearPendingSecrets()
        pendingTwoFactor = nil
        verificationError = nil
        loginState = .sessionExpired(email: email)
    }

    // MARK: 记住登录（Keychain，仅用户主动勾选时调用）

    @discardableResult
    public func saveRememberedLogin(_ login: RememberedLogin) -> Bool {
        guard let data = try? JSONEncoder().encode(login) else { return false }
        return secretStore.save(
            data,
            service: Self.rememberedLoginService,
            account: "credentials"
        )
    }

    public func loadRememberedLogin() -> RememberedLogin? {
        guard let data = secretStore.load(
            service: Self.rememberedLoginService,
            account: "credentials"
        ), let login = try? JSONDecoder().decode(RememberedLogin.self, from: data),
           !login.email.isEmpty, !login.password.isEmpty else {
            return nil
        }
        return login
    }

    public func clearRememberedLogin() {
        secretStore.delete(
            service: Self.rememberedLoginService,
            account: "credentials"
        )
    }

    // MARK: 自动申请签名材料

    @MainActor
    private func completeProvisioning(
        session: AppleIDServiceSession,
        generation: Int
    ) async -> Result<Void, SigningError> {
        do {
            loginState = .signingIn(stage: .fetchingTeams, email: session.email)
            let teams = try await backend.fetchTeams(session: session)
            guard isCurrent(generation) else { return .failure(.cancelled) }
            guard let team = teams.first(where: { !$0.isFree }) ?? teams.first else {
                return fail(.noTeams)
            }

            let bundleID = pendingBundleIdentifier ?? ""
            guard Self.isPlausibleBundleIdentifier(bundleID) else {
                return fail(.invalidBundleIdentifier(bundleID))
            }

            loginState = .signingIn(stage: .checkingCertificate, email: session.email)
            let certificate = try await backend.ensureCertificate(
                session: session, team: team, machineName: pendingDeviceName
            )
            guard isCurrent(generation) else { return .failure(.cancelled) }

            loginState = .signingIn(stage: .creatingAppID, email: session.email)
            let appIDID = try await backend.ensureAppID(
                session: session, team: team, bundleIdentifier: bundleID
            )
            guard isCurrent(generation) else { return .failure(.cancelled) }

            loginState = .signingIn(stage: .registeringDevice, email: session.email)
            try await backend.addDeviceIfNeeded(
                session: session,
                team: team,
                udid: pendingUDID,
                name: pendingDeviceName
            )
            guard isCurrent(generation) else { return .failure(.cancelled) }

            loginState = .signingIn(stage: .downloadingProfile, email: session.email)
            let profile = try await backend.downloadProvisioningProfile(
                session: session,
                team: team,
                appIDID: appIDID,
                certificateID: certificate.identifier ?? ""
            )
            guard isCurrent(generation) else { return .failure(.cancelled) }

            loginState = .signingIn(stage: .finishing, email: session.email)
            guard let parsedCertificate = try? SigningMaterialParser.parseCertificate(
                data: certificate.certificateData
            ), parsedCertificate.commonName != nil else {
                return fail(.certificateIssuanceFailed("Apple 返回的证书无法解析"))
            }
            guard let parsedProfile = try? SigningMaterialParser.parseProvisioningProfile(
                data: profile.profileData
            ), parsedProfile.teamID != nil else {
                return fail(.provisioningProfileFailed("Apple 返回的描述文件无法解析"))
            }

            let now = Date()
            let certificateFileName = "apple-development-\(team.id).cer"
            let profileFileName = "minixcode-\(bundleID).mobileprovision"
            // 两个槽位要么一起更新，要么都不动；日期校验失败时不会留下单个槽位。
            let previousSlots = slots
            let installResult = installSlotsAtomically([
                SigningSlotInstall(
                    kind: .certificate,
                    displayName: parsedCertificate.commonName ?? "Apple Development 证书",
                    fileName: certificateFileName,
                    bundleIdentifier: nil,
                    teamID: parsedCertificate.organizationalUnit ?? team.id,
                    issuedAt: parsedCertificate.notBefore ?? now,
                    expiresAt: parsedCertificate.notAfter
                ),
                SigningSlotInstall(
                    kind: .provisioningProfile,
                    displayName: parsedProfile.name,
                    fileName: profileFileName,
                    bundleIdentifier: parsedProfile.bundleIdentifier ?? bundleID,
                    teamID: parsedProfile.teamID ?? team.id,
                    issuedAt: parsedProfile.createdAt ?? now,
                    expiresAt: parsedProfile.expiresAt
                ),
            ])
            if case .failure(let error) = installResult {
                return fail(error)
            }

            let isPaid = !team.isFree
            let materials = SigningProvisionedMaterials(
                certificateData: certificate.certificateData,
                privateKeyData: certificate.privateKeyData,
                profileData: profile.profileData,
                certificateFileName: certificateFileName,
                profileFileName: profileFileName,
                teamID: team.id,
                teamName: team.name,
                bundleIdentifier: bundleID,
                isPaidDeveloper: isPaid
            )
            // 沙盒文件或私钥 Keychain 写入失败时回滚槽位，不假装签名材料已就绪。
            let stored = onProvisionedMaterials?(materials) ?? true
            if !stored {
                restoreSlots(previousSlots)
                return fail(.materialStorageFailed(
                    "可能是存储空间不足或 Keychain 不可用，请检查后重试。"
                ))
            }

            if pendingRememberMe, let email = pendingEmail, let password = pendingPassword {
                _ = saveRememberedLogin(RememberedLogin(email: email, password: password))
            }
            clearPendingSecrets()
            pendingTwoFactor = nil
            verificationError = nil
            lastError = nil
            lastProvisionedAt = now
            loginState = .signedIn(
                email: session.email, teamID: team.id, isPaidDeveloper: isPaid
            )
            return .success(())
        } catch {
            guard isCurrent(generation) else { return .failure(.cancelled) }
            return fail(AppleIDErrorMapper.mapTransportError(error))
        }
    }

    // MARK: 内部工具

    private func isCurrent(_ generation: Int) -> Bool {
        generation == loginGeneration
    }

    private func clearPendingSecrets() {
        pendingEmail = nil
        pendingPassword = nil
        pendingRememberMe = false
        pendingAnisetteServerURL = nil
        pendingBundleIdentifier = nil
        pendingUDID = ""
        pendingDeviceName = "MiniXcode Device"
    }

    @discardableResult
    private func fail(_ error: SigningError) -> Result<Void, SigningError> {
        clearPendingSecrets()
        pendingTwoFactor = nil
        verificationError = nil
        lastError = error
        loginState = .failed(message: error.localizedDescription)
        return .failure(error)
    }

    public static func twoFactorDestinationText(for authMode: String) -> String? {
        let mode = authMode.lowercased()
        if mode.isEmpty || mode.contains("trusteddevice") {
            return "受信任设备"
        }
        if mode.contains("secondaryauth") {
            return "短信或其他受信任设备"
        }
        if mode.contains("repair") {
            return "需要在 Apple 官方渠道修复账号"
        }
        return "受信任设备"
    }

    public static func isPlausibleBundleIdentifier(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 155, !trimmed.contains("..") else {
            return false
        }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        // Apple Bundle ID 只允许 ASCII 字母、数字、连字符和句点（不允许下划线/中文）。
        let asciiAlphanumerics = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
        )
        for part in parts {
            guard !part.isEmpty, part.count <= 63 else { return false }
            let scalars = part.unicodeScalars
            guard let first = scalars.first,
                  asciiAlphanumerics.contains(first) else {
                return false
            }
            guard scalars.allSatisfy({
                asciiAlphanumerics.contains($0) || $0 == "-"
            }) else {
                return false
            }
        }
        return true
    }

    public static func isPlausibleEmail(_ value: String) -> Bool {
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
            && !value.contains(" ")
    }

    // MARK: Slots

    public func slot(for kind: SigningSlotKind) -> SigningSlot {
        slots.first { $0.kind == kind } ?? .empty(kind)
    }

    /// Installs local metadata into a slot (e.g. after the user imports a
    /// certificate/profile file). Does not contact Apple.
    @discardableResult
    public func installSlot(
        kind: SigningSlotKind,
        displayName: String,
        fileName: String? = nil,
        bundleIdentifier: String? = nil,
        teamID: String? = nil,
        issuedAt: Date? = nil,
        expiresAt: Date? = nil
    ) -> Result<SigningSlot, SigningError> {
        if let issuedAt, let expiresAt, expiresAt < issuedAt {
            return .failure(.invalidSlotDates)
        }
        let slot = SigningSlot(
            kind: kind,
            displayName: displayName,
            fileName: fileName,
            bundleIdentifier: bundleIdentifier,
            teamID: teamID,
            issuedAt: issuedAt,
            expiresAt: expiresAt,
            isInstalled: true
        )
        replace(slot)
        return .success(slot)
    }

    /// 自动申请成功时一次性更新多个槽位：任一日期无效则全部不更新，
    /// 避免只装入了证书、描述文件失败留下半成品。
    @discardableResult
    public func installSlotsAtomically(
        _ installs: [SigningSlotInstall]
    ) -> Result<[SigningSlot], SigningError> {
        for item in installs {
            if let issuedAt = item.issuedAt, let expiresAt = item.expiresAt,
               expiresAt < issuedAt {
                return .failure(.invalidSlotDates)
            }
        }
        var updated = slots
        var created: [SigningSlot] = []
        for item in installs {
            let slot = SigningSlot(
                kind: item.kind,
                displayName: item.displayName,
                fileName: item.fileName,
                bundleIdentifier: item.bundleIdentifier,
                teamID: item.teamID,
                issuedAt: item.issuedAt,
                expiresAt: item.expiresAt,
                isInstalled: true
            )
            if let index = updated.firstIndex(where: { $0.kind == slot.kind }) {
                updated[index] = slot
            } else {
                updated.append(slot)
            }
            created.append(slot)
        }
        slots = updated
        return .success(created)
    }

    /// 落盘失败时恢复安装前的槽位。
    public func restoreSlots(_ previous: [SigningSlot]) {
        slots = SigningSlotKind.allCases.map { kind in
            previous.first { $0.kind == kind } ?? .empty(kind)
        }
    }

    public func clearSlot(kind: SigningSlotKind) {
        replace(.empty(kind))
    }

    private func replace(_ slot: SigningSlot) {
        if let index = slots.firstIndex(where: { $0.kind == slot.kind }) {
            slots[index] = slot
        } else {
            slots.append(slot)
        }
    }

    public var installedSlots: [SigningSlot] {
        slots.filter(\.isInstalled)
    }

    // MARK: Expiry & renewal

    public static func expiryDate(issuedAt: Date, isPaidDeveloper: Bool) -> Date {
        let days = isPaidDeveloper ? paidProfileLifetimeDays : freeProfileLifetimeDays
        return Calendar.current.date(byAdding: .day, value: days, to: issuedAt) ?? issuedAt
    }

    /// Reminder moments for one expiry: 2 days before, 1 day before, and
    /// at expiry itself — only those still in the future relative to `now`.
    public static func reminderDates(expiry: Date, now: Date) -> [Date] {
        [reminderLeadDays, 1, 0]
            .compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: expiry) }
            .filter { $0 >= now }
            .sorted()
    }

    /// Pure calculation — safe to call from a SwiftUI view body.
    public func renewalAssessment(now: Date = Date()) -> RenewalAssessment {
        let isPaid = loginState.isPaidDeveloper
        let installed = installedSlots
        guard !installed.isEmpty else {
            return RenewalAssessment(
                urgency: .notInstalled,
                earliestExpiry: nil,
                daysRemaining: nil,
                nextReminderDate: nil,
                message: "还没有导入证书和描述文件。"
            )
        }

        let expiries = installed.compactMap { $0.effectiveExpiry(isPaidDeveloper: isPaid) }
        guard let earliest = expiries.min() else {
            return RenewalAssessment(
                urgency: .none,
                earliestExpiry: nil,
                daysRemaining: nil,
                nextReminderDate: nil,
                message: "已安装签名材料，但没有到期时间信息。"
            )
        }

        let days = Calendar.current.dateComponents([.day], from: now, to: earliest).day ?? 0
        let reminders = Self.reminderDates(expiry: earliest, now: now)

        if earliest <= now {
            return RenewalAssessment(
                urgency: .expired,
                earliestExpiry: earliest,
                daysRemaining: days,
                nextReminderDate: nil,
                message: "签名已过期，App 会打不开。请导入新的证书和描述文件后重新签名。"
            )
        }
        if days <= 1 {
            return RenewalAssessment(
                urgency: .critical,
                earliestExpiry: earliest,
                daysRemaining: days,
                nextReminderDate: reminders.first,
                message: "签名将在 \(max(days, 0)) 天内到期，尽快续签。"
            )
        }
        if days <= Self.reminderLeadDays {
            return RenewalAssessment(
                urgency: .warning,
                earliestExpiry: earliest,
                daysRemaining: days,
                nextReminderDate: reminders.first,
                message: "签名还有 \(days) 天到期，记得续签（免费 Apple ID 只有 7 天）。"
            )
        }
        return RenewalAssessment(
            urgency: .none,
            earliestExpiry: earliest,
            daysRemaining: days,
            nextReminderDate: reminders.first,
            message: "签名还有 \(days) 天，到期前 \(Self.reminderLeadDays) 天会提醒续签。"
        )
    }

    public func shouldRemind(now: Date = Date()) -> Bool {
        renewalAssessment(now: now).shouldRemindNow
    }

    /// Records that a renewal check happened (e.g. on app launch) and
    /// returns the assessment. Not for use inside a view body.
    @discardableResult
    public func checkRenewal(now: Date = Date()) -> RenewalAssessment {
        lastRenewalCheckAt = now
        return renewalAssessment(now: now)
    }

    // MARK: Slot persistence (metadata only, no secrets)

    public func encodeSlots() throws -> Data {
        try encodeSlots(slots)
    }

    /// 编码指定数组：@Published 的 willSet 阶段 slots 还没更新，
    /// 调用方拿到新数组时用这个入口立即持久化，不落后一拍。
    public func encodeSlots(_ slots: [SigningSlot]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(slots)
    }

    public func loadSlots(from data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([SigningSlot].self, from: data)
        slots = SigningSlotKind.allCases.map { kind in
            decoded.first { $0.kind == kind } ?? .empty(kind)
        }
    }
}
