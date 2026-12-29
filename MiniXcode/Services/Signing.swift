import Combine
import Foundation

// MARK: - Apple ID login state

public enum AppleIDLoginState: Equatable {
    case signedOut
    /// The user asked to sign in, but no real Apple service is wired up yet.
    /// This is deliberately not `signedIn`: we never fake a session.
    case awaitingRealService(email: String)
    /// Only reachable through `recordExternallyVerifiedSession`, i.e. after
    /// a real Apple authentication flow (future work) has verified it.
    case signedIn(email: String, teamID: String?, isPaidDeveloper: Bool)
    case sessionExpired(email: String)
    case failed(message: String)

    public var email: String? {
        switch self {
        case .signedOut, .failed: return nil
        case .awaitingRealService(let email),
             .signedIn(let email, _, _),
             .sessionExpired(let email):
            return email
        }
    }

    public var isSignedIn: Bool {
        if case .signedIn = self { return true }
        return false
    }

    public var isPaidDeveloper: Bool {
        if case .signedIn(_, _, let isPaid) = self { return isPaid }
        return false
    }

    public var displayText: String {
        switch self {
        case .signedOut: return "尚未导入完整签名材料"
        case .awaitingRealService(let email):
            return "\(email)：请导入证书和描述文件完成签名配置"
        case .signedIn(let email, _, let isPaid):
            return isPaid
                ? "\(email) · 签名材料已就绪（付费开发者有效期）"
                : "\(email) · 签名材料已就绪（免费 Apple ID 有效期）"
        case .sessionExpired(let email): return "\(email) 签名已过期，请更新证书和描述文件"
        case .failed(let message): return "登录失败：\(message)"
        }
    }
}

public enum SigningError: Error, Equatable, LocalizedError {
    case invalidEmail
    case realServiceNotConnected
    case invalidSlotDates

    public var errorDescription: String? {
        switch self {
        case .invalidEmail: return "邮箱格式不正确"
        case .realServiceNotConnected:
            return "当前版本不支持 Apple ID 直接登录。请导入证书和描述文件完成签名配置。"
        case .invalidSlotDates: return "到期时间早于签发时间"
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

/// Apple ID login state + certificate/profile slots + 7-day renewal logic.
///
/// Honest scope: `isRealAppleServiceConnected == false`. `attemptSignIn`
/// validates the email and records the intent, then reports that no real
/// Apple service is connected — it never collects a password and never
/// pretends a session or certificate exists. Slot install/clear only
/// manages local metadata for files the user provides.
public final class SigningManager: ObservableObject {
    /// Free Apple ID provisioning profiles expire after 7 days.
    public static let freeProfileLifetimeDays = 7
    public static let paidProfileLifetimeDays = 365
    /// Start reminding this many days before expiry.
    public static let reminderLeadDays = 2

    @Published public private(set) var loginState: AppleIDLoginState
    @Published public private(set) var slots: [SigningSlot]
    @Published public private(set) var lastRenewalCheckAt: Date?

    public let isRealAppleServiceConnected = false
    public var serviceNotice: String {
        "当前可用的签名链路是材料导入：导入证书（.cer/.crt/.p12）和描述文件"
            + "（.mobileprovision）后，本机会解析名称、Team ID、Bundle ID 与到期时间，"
            + "并复制到 App 沙盒供签名使用；不需要也不会保存 Apple ID 密码。"
    }

    public init(
        slots: [SigningSlot] = SigningSlot.emptySlots,
        loginState: AppleIDLoginState = .signedOut
    ) {
        // Normalise so every kind always has exactly one slot.
        self.slots = SigningSlotKind.allCases.map { kind in
            slots.first { $0.kind == kind } ?? .empty(kind)
        }
        self.loginState = loginState
    }

    // MARK: Login

    /// Records a sign-in attempt. Fails honestly until a real Apple
    /// authentication service is connected; takes no password by design.
    @discardableResult
    public func attemptSignIn(email: String) -> Result<Void, SigningError> {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isPlausibleEmail(trimmed) else {
            loginState = .failed(message: SigningError.invalidEmail.localizedDescription)
            return .failure(.invalidEmail)
        }
        loginState = .awaitingRealService(email: trimmed)
        return .failure(.realServiceNotConnected)
    }

    /// For the future real auth flow only: call after Apple has actually
    /// verified the session. Nothing in the current build calls this from
    /// user input alone.
    public func recordExternallyVerifiedSession(
        email: String,
        teamID: String?,
        isPaidDeveloper: Bool
    ) {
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
        loginState = .sessionExpired(email: email)
    }

    public func signOut() {
        loginState = .signedOut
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
