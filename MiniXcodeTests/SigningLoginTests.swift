import CryptoKit
import XCTest
@testable import MiniXcode

/// 登录段功能测试：不连真实 Apple（全部用 MockAppleIDBackend 与内存 SecretStore）。
/// 覆盖：登录状态机 → 双重认证 → 自动申请槽位、错误映射、取消、密码默认不落盘、
/// 仅勾选「记住登录」时写入机密存储、阶段推进、SRP 大整数与 AppToken 解密。
final class SigningLoginTests: XCTestCase {

    // MARK: - 测试夹具

    private static let server = URL(string: "https://ani.example")!

    private func makePending() -> AppleIDPendingTwoFactor {
        AppleIDPendingTwoFactor(
            dsid: "DSID-2FA",
            idmsToken: "IDMS-2FA",
            authMode: "trustedDeviceSecondaryAuth",
            anisette: MockAppleIDBackend.sampleAnisette
        )
    }

    private func makeSession(email: String) -> AppleIDServiceSession {
        AppleIDServiceSession(
            email: email,
            dsid: "DSID-1",
            authToken: "XCODE-GS-TOKEN",
            anisette: MockAppleIDBackend.sampleAnisette
        )
    }

    private func configureHappyMaterials(_ backend: MockAppleIDBackend) throws {
        backend.certificateResult = AppleIDCertificateResult(
            identifier: "CERT123",
            certificateData: makeTestCertificateDER(),
            privateKeyData: Data([0x01, 0x02, 0x03, 0x04]),
            machineName: "MiniXcode"
        )
        backend.profileResult = AppleIDProfileResult(
            profileData: try makeTestProfileData(),
            provisioningProfileID: "PROFILE-UUID"
        )
    }

    private func makeSUT() -> (SigningManager, MockAppleIDBackend, InMemorySecretStore) {
        let backend = MockAppleIDBackend()
        let secrets = InMemorySecretStore()
        let manager = SigningManager(backend: backend, secretStore: secrets)
        return (manager, backend, secrets)
    }

    private func stageName(_ state: AppleIDLoginState?) -> SigningStage? {
        if case .signingIn(let stage, _) = state { return stage }
        return nil
    }

    // MARK: - 主流程

    func testSignInAutomaticallyProvisionsSlotsAndStoresNoPasswordByDefault() async throws {
        let (manager, backend, secrets) = makeSUT()
        try configureHappyMaterials(backend)
        var provisioned: SigningProvisionedMaterials?
        manager.onProvisionedMaterials = {
            provisioned = $0
            return true
        }

        let result = await manager.signIn(
            email: "Dev@Example.com",
            password: "pw-secret",
            rememberMe: false,
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo",
            udid: "00008110-001234567890001E",
            deviceName: "Test iPhone"
        )
        guard case .success = result else {
            return XCTFail("expected success, got \(result), state \(manager.loginState), error \(String(describing: manager.lastError))")
        }
        XCTAssertEqual(
            manager.loginState,
            .signedIn(email: "Dev@Example.com", teamID: "TEAM123", isPaidDeveloper: false)
        )
        XCTAssertTrue(manager.loginState.isSignedIn)
        XCTAssertNil(manager.pendingTwoFactor)
        XCTAssertNil(manager.verificationError)
        XCTAssertNil(manager.lastError)

        XCTAssertEqual(backend.calls, [
            "authenticate", "fetchTeams", "ensureCertificate",
            "ensureAppID", "addDeviceIfNeeded", "downloadProvisioningProfile",
        ])
        XCTAssertEqual(backend.capturedPasswords, ["pw-secret"])
        XCTAssertEqual(backend.capturedBundleIDs, ["com.example.demo"])
        XCTAssertEqual(backend.capturedUDIDs, ["00008110-001234567890001E"])
        XCTAssertEqual(backend.capturedCertificateIDs, ["CERT123"])

        let certificate = manager.slot(for: .certificate)
        XCTAssertTrue(certificate.isInstalled)
        XCTAssertEqual(certificate.displayName, "Apple Development: Test User")
        XCTAssertEqual(certificate.teamID, "TEAM123")
        XCTAssertEqual(certificate.fileName, "apple-development-TEAM123.cer")
        XCTAssertNotNil(certificate.expiresAt)

        let profile = manager.slot(for: .provisioningProfile)
        XCTAssertTrue(profile.isInstalled)
        XCTAssertEqual(profile.displayName, "MiniXcode Profile")
        XCTAssertEqual(profile.bundleIdentifier, "com.example.demo")
        XCTAssertEqual(profile.teamID, "TEAM123")
        XCTAssertEqual(profile.fileName, "minixcode-com.example.demo.mobileprovision")

        let materials = try XCTUnwrap(provisioned)
        XCTAssertEqual(materials.certificateFileName, "apple-development-TEAM123.cer")
        XCTAssertEqual(materials.profileFileName, "minixcode-com.example.demo.mobileprovision")
        XCTAssertEqual(materials.teamID, "TEAM123")
        XCTAssertEqual(materials.teamName, "Test Team")
        XCTAssertEqual(materials.bundleIdentifier, "com.example.demo")
        XCTAssertFalse(materials.isPaidDeveloper)
        XCTAssertEqual(materials.privateKeyData, Data([0x01, 0x02, 0x03, 0x04]))
        XCTAssertNotNil(manager.lastProvisionedAt)

        // 未勾选「记住登录」：密码不进入机密存储。
        XCTAssertEqual(secrets.saveCount, 0)
        XCTAssertNil(manager.loadRememberedLogin())
        XCTAssertNil(secrets.load(
            service: SigningManager.rememberedLoginService,
            account: "credentials"
        ))
    }

    func testStageAdvancesThroughProvisioningSteps() async throws {
        let (manager, backend, _) = makeSUT()
        try configureHappyMaterials(backend)
        var observed: [(String, AppleIDLoginState)] = []
        backend.onCall = { [weak manager] name in
            if let state = manager?.loginState {
                observed.append((name, state))
            }
        }

        let result = await manager.signIn(
            email: "dev@example.com",
            password: "pw",
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .success = result else {
            return XCTFail("expected success, got \(result)")
        }
        let byCall = Dictionary(uniqueKeysWithValues: observed.map { ($0.0, $0.1) })
        XCTAssertEqual(stageName(byCall["authenticate"]), .authenticating)
        XCTAssertEqual(stageName(byCall["fetchTeams"]), .fetchingTeams)
        XCTAssertEqual(stageName(byCall["ensureCertificate"]), .checkingCertificate)
        XCTAssertEqual(stageName(byCall["ensureAppID"]), .creatingAppID)
        XCTAssertEqual(stageName(byCall["addDeviceIfNeeded"]), .registeringDevice)
        XCTAssertEqual(stageName(byCall["downloadProvisioningProfile"]), .downloadingProfile)
    }

    func testPaidTeamIsReportedAsPaidDeveloper() async throws {
        let (manager, backend, _) = makeSUT()
        try configureHappyMaterials(backend)
        backend.teams = [
            AppleIDTeam(id: "FREE1", name: "Free Team", isFree: true),
            AppleIDTeam(id: "PAID1", name: "Paid Team", isFree: false),
        ]
        let result = await manager.signIn(
            email: "dev@example.com",
            password: "pw",
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .success = result else {
            return XCTFail("expected success, got \(result)")
        }
        XCTAssertEqual(
            manager.loginState,
            .signedIn(email: "dev@example.com", teamID: "PAID1", isPaidDeveloper: true)
        )
        XCTAssertTrue(manager.loginState.isPaidDeveloper)
    }

    // MARK: - 双重认证

    func testTwoFactorFlowRetriesAndCompletes() async throws {
        let (manager, backend, _) = makeSUT()
        try configureHappyMaterials(backend)
        let pending = makePending()
        backend.authenticateHandler = { _, _, _ in .twoFactorRequired(pending) }
        backend.verifyHandler = { code, email, password, pending, _ in
            XCTAssertEqual(code, "654321")
            XCTAssertEqual(email, "dev@example.com")
            XCTAssertEqual(password, "pw-secret")
            return AppleIDServiceSession(
                email: email,
                dsid: pending.dsid,
                authToken: "TOKEN",
                anisette: pending.anisette
            )
        }

        let first = await manager.signIn(
            email: "dev@example.com",
            password: "pw-secret",
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .success = first else {
            return XCTFail("expected awaiting 2FA, got \(first)")
        }
        XCTAssertEqual(
            manager.loginState,
            .awaitingTwoFactor(email: "dev@example.com", destination: "受信任设备")
        )
        XCTAssertEqual(manager.pendingTwoFactor, pending)
        XCTAssertTrue(manager.loginState.isAwaitingTwoFactor)
        XCTAssertTrue(manager.loginState.isBusy)
        XCTAssertFalse(manager.loginState.isSignedIn)
        XCTAssertFalse(backend.calls.contains("fetchTeams"))

        // 格式不对：留在等待验证码状态，不调用后端。
        let malformed = await manager.submitVerificationCode("12ab")
        guard case .failure(.invalidVerificationCode) = malformed else {
            return XCTFail("expected invalidVerificationCode, got \(malformed)")
        }
        XCTAssertTrue(manager.loginState.isAwaitingTwoFactor)
        XCTAssertNotNil(manager.verificationError)
        XCTAssertTrue(backend.capturedCodes.isEmpty)

        // 后端说验证码错：仍在等待验证码，可以重试。
        backend.verifyError = .invalidVerificationCode
        let wrong = await manager.submitVerificationCode("000000")
        guard case .failure(.invalidVerificationCode) = wrong else {
            return XCTFail("expected invalidVerificationCode, got \(wrong)")
        }
        XCTAssertTrue(manager.loginState.isAwaitingTwoFactor)
        XCTAssertEqual(manager.pendingTwoFactor, pending)
        XCTAssertEqual(
            manager.verificationError,
            SigningError.invalidVerificationCode.localizedDescription
        )
        XCTAssertEqual(backend.capturedCodes, ["000000"])

        // 重试正确验证码：继续完成自动申请。
        backend.verifyError = nil
        let good = await manager.submitVerificationCode("654321")
        guard case .success = good else {
            return XCTFail("expected success, got \(good), state \(manager.loginState)")
        }
        XCTAssertEqual(
            manager.loginState,
            .signedIn(email: "dev@example.com", teamID: "TEAM123", isPaidDeveloper: false)
        )
        XCTAssertNil(manager.pendingTwoFactor)
        XCTAssertNil(manager.verificationError)
        XCTAssertEqual(backend.capturedPasswords, ["pw-secret", "pw-secret", "pw-secret"])
        XCTAssertEqual(backend.capturedCodes, ["000000", "654321"])
    }

    func testSubmitCodeWithoutPendingTwoFactorFails() async {
        let (manager, backend, _) = makeSUT()
        let result = await manager.submitVerificationCode("123456")
        guard case .failure(.invalidVerificationCode) = result else {
            return XCTFail("expected invalidVerificationCode, got \(result)")
        }
        XCTAssertTrue(backend.capturedCodes.isEmpty)
        XCTAssertFalse(manager.loginState.isSignedIn)
    }

    func testCancelWhileAwaitingTwoFactorClearsPendingState() async {
        let (manager, backend, _) = makeSUT()
        backend.authenticateHandler = { _, _, _ in .twoFactorRequired(self.makePending()) }
        let first = await manager.signIn(
            email: "dev@example.com",
            password: "pw-secret",
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .success = first else { return XCTFail("expected awaiting 2FA") }
        XCTAssertTrue(manager.loginState.isAwaitingTwoFactor)

        manager.cancelSignIn()
        XCTAssertEqual(manager.loginState, .signedOut)
        XCTAssertNil(manager.pendingTwoFactor)
        XCTAssertNil(manager.verificationError)

        // 取消后内存里的 pending 密码已清空：再提交验证码必须失败且不调后端。
        let afterCancel = await manager.submitVerificationCode("123456")
        guard case .failure(.invalidVerificationCode) = afterCancel else {
            return XCTFail("expected failure after cancel, got \(afterCancel)")
        }
        XCTAssertTrue(backend.capturedCodes.isEmpty)
        XCTAssertTrue(manager.slots.allSatisfy { !$0.isInstalled })
    }

    func testCancelDuringAuthenticateDiscardsLateResult() async {
        let (manager, backend, _) = makeSUT()
        try? configureHappyMaterials(backend)
        backend.authenticateHandler = { email, _, _ in
            try? await Task.sleep(nanoseconds: 150_000_000)
            return .authenticated(AppleIDServiceSession(
                email: email,
                dsid: "DSID-1",
                authToken: "TOKEN",
                anisette: MockAppleIDBackend.sampleAnisette
            ))
        }
        let task = Task {
            await manager.signIn(
                email: "dev@example.com",
                password: "pw-secret",
                anisetteServerURL: Self.server,
                bundleIdentifier: "com.example.demo"
            )
        }
        // 等登录真正进入「验证中」再取消，避免调度慢导致取消落空。
        var attempts = 0
        while !manager.loginState.isBusy && attempts < 100 {
            try? await Task.sleep(nanoseconds: 10_000_000)
            attempts += 1
        }
        XCTAssertTrue(manager.loginState.isBusy)
        manager.cancelSignIn()
        let result = await task.value
        guard case .failure(.cancelled) = result else {
            return XCTFail("expected cancelled, got \(result)")
        }
        XCTAssertEqual(manager.loginState, .signedOut)
        XCTAssertFalse(backend.calls.contains("fetchTeams"))
        XCTAssertTrue(manager.slots.allSatisfy { !$0.isInstalled })
    }

    // MARK: - 错误映射与失败状态

    func testAppleErrorMapperCoversCommonFailures() {
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: -22406, message: "bad"),
            .invalidCredentials
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: -21669, message: "bad code"),
            .invalidVerificationCode
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: -22411, message: nil),
            .accountLocked
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: -21670, message: nil),
            .rateLimited
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: nil, message: "x", httpStatus: 503),
            .serviceUnavailable
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: nil, message: "x", httpStatus: 429),
            .rateLimited
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(
                code: nil,
                message: "Your Apple ID or password was entered incorrectly."
            ),
            .invalidCredentials
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: nil, message: "This Apple ID is locked."),
            .accountLocked
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(
                code: nil,
                message: "Use an app-specific password."
            ),
            .appSpecificPasswordRequired
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: nil, message: "Too many requests"),
            .rateLimited
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: -1, message: "Something"),
            .appleError(code: -1, message: "Something")
        )
        XCTAssertEqual(
            AppleIDErrorMapper.mapAppleError(code: nil, message: "Two-factor authentication required"),
            .twoFactorRequired
        )

        let errors: [SigningError] = [
            .invalidEmail, .emptyPassword, .invalidBundleIdentifier("x"),
            .invalidVerificationCode, .invalidCredentials, .accountLocked,
            .appSpecificPasswordRequired, .twoFactorRequired, .rateLimited,
            .serviceUnavailable,
            .network("超时"), .anisetteUnavailable("超时"),
            .protocolUnsupported("响应异常"), .noTeams,
            .certificateIssuanceFailed("拒绝"), .appIDFailed("冲突"),
            .deviceRegistrationFailed("UDID"), .provisioningProfileFailed("无设备"),
            .cancelled, .materialStorageFailed("磁盘已满"),
        ]
        for error in errors {
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
        XCTAssertTrue(
            SigningError.provisioningProfileFailed("x").localizedDescription.contains("UDID")
        )
        XCTAssertTrue(
            SigningError.anisetteUnavailable("x").localizedDescription.contains("不包含邮箱或密码")
        )
    }

    func testBackendErrorsBecomeUserFacingFailuresWithoutFakeSession() async throws {
        let (manager, backend, secrets) = makeSUT()
        backend.authenticateError = .invalidCredentials
        let wrongPassword = await manager.signIn(
            email: "dev@example.com",
            password: "wrong-password",
            rememberMe: true,
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .failure(.invalidCredentials) = wrongPassword else {
            return XCTFail("expected invalidCredentials, got \(wrongPassword)")
        }
        XCTAssertEqual(
            manager.loginState,
            .failed(message: SigningError.invalidCredentials.localizedDescription)
        )
        XCTAssertFalse(manager.loginState.isSignedIn)
        XCTAssertTrue(manager.slots.allSatisfy { !$0.isInstalled })
        // 登录失败时即使勾了「记住登录」也不写密码。
        XCTAssertEqual(secrets.saveCount, 0)
        XCTAssertNil(manager.loadRememberedLogin())

        // 证书申请失败：停在失败状态，不再继续申请 App ID。
        backend.authenticateError = nil
        try configureHappyMaterials(backend)
        backend.certificateError = .certificateIssuanceFailed("Apple 拒绝了证书请求（3250）")
        let certFailure = await manager.signIn(
            email: "dev@example.com",
            password: "pw",
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .failure(.certificateIssuanceFailed(_)) = certFailure else {
            return XCTFail("expected certificateIssuanceFailed, got \(certFailure)")
        }
        XCTAssertFalse(manager.loginState.isSignedIn)
        XCTAssertFalse(backend.calls.contains("ensureAppID"))
        XCTAssertTrue(manager.slots.allSatisfy { !$0.isInstalled })

        // 描述文件失败（例如账号下没有登记设备）：明确失败，不假装就绪。
        backend.certificateError = nil
        backend.profileError = .provisioningProfileFailed("这个开发者团队下还没有登记任何 iPhone/iPad 测试设备")
        let profileFailure = await manager.signIn(
            email: "dev@example.com",
            password: "pw",
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .failure(.provisioningProfileFailed(_)) = profileFailure else {
            return XCTFail("expected provisioningProfileFailed, got \(profileFailure)")
        }
        XCTAssertFalse(manager.loginState.isSignedIn)
        XCTAssertTrue(backend.calls.contains("downloadProvisioningProfile"))
        // 描述文件失败时不得留下已装入的证书槽位（不能有半成品）。
        XCTAssertTrue(manager.slots.allSatisfy { !$0.isInstalled })
        XCTAssertFalse(
            manager.loginState.displayText.contains("已就绪")
        )
        XCTAssertNil(secrets.load(
            service: SigningManager.rememberedLoginService,
            account: "credentials"
        ))
    }

    func testExternalImportedSessionClearsPendingTwoFactorAndPassword() async {
        let (manager, backend, _) = makeSUT()
        backend.authenticateHandler = { _, _, _ in .twoFactorRequired(self.makePending()) }
        let first = await manager.signIn(
            email: "dev@example.com",
            password: "pw-pending",
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .success = first else { return XCTFail("expected awaiting 2FA") }
        XCTAssertTrue(manager.loginState.isAwaitingTwoFactor)

        // 等待验证码期间导入了本地材料：丢弃在途登录，内存密码与待验证上下文清空。
        manager.recordExternallyVerifiedSession(
            email: "imported", teamID: "TEAM123", isPaidDeveloper: false
        )
        XCTAssertTrue(manager.loginState.isSignedIn)
        XCTAssertNil(manager.pendingTwoFactor)
        let submit = await manager.submitVerificationCode("123456")
        guard case .failure(.invalidVerificationCode) = submit else {
            return XCTFail("expected invalidVerificationCode, got \(submit)")
        }
        XCTAssertTrue(backend.capturedCodes.isEmpty)
        XCTAssertTrue(manager.loginState.isSignedIn)
    }

    func testStorageFailureRollsBackSlotsAndDoesNotRememberPassword() async throws {
        let (manager, backend, secrets) = makeSUT()
        try configureHappyMaterials(backend)
        var storageAttempts = 0
        manager.onProvisionedMaterials = { _ in
            storageAttempts += 1
            return false
        }
        let result = await manager.signIn(
            email: "dev@example.com",
            password: "pw-storage",
            rememberMe: true,
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .failure(.materialStorageFailed(_)) = result else {
            return XCTFail("expected materialStorageFailed, got \(result)")
        }
        XCTAssertEqual(storageAttempts, 1)
        XCTAssertFalse(manager.loginState.isSignedIn)
        XCTAssertTrue(manager.slots.allSatisfy { !$0.isInstalled })
        // 落盘失败不能写「记住登录」。
        XCTAssertEqual(secrets.saveCount, 0)
        XCTAssertNil(manager.loadRememberedLogin())
    }

    func testAtomicSlotInstallRejectsHalfInstall() {
        let manager = SigningManager()
        let now = Date()
        let result = manager.installSlotsAtomically([
            SigningSlotInstall(
                kind: .certificate,
                displayName: "Cert",
                issuedAt: now,
                expiresAt: now.addingTimeInterval(3600)
            ),
            SigningSlotInstall(
                kind: .provisioningProfile,
                displayName: "Profile",
                issuedAt: now,
                expiresAt: now.addingTimeInterval(-3600)
            ),
        ])
        guard case .failure(.invalidSlotDates) = result else {
            return XCTFail("expected invalidSlotDates, got \(result)")
        }
        XCTAssertTrue(manager.slots.allSatisfy { !$0.isInstalled })
    }

    func testInvalidEmailEmptyPasswordAndInvalidBundleIDAreRejectedBeforeBackend() async {
        let (manager, backend, _) = makeSUT()
        let badEmail = await manager.signIn(
            email: "not-an-email", password: "pw",
            anisetteServerURL: Self.server, bundleIdentifier: "com.example.demo"
        )
        guard case .failure(.invalidEmail) = badEmail else {
            return XCTFail("expected invalidEmail, got \(badEmail)")
        }
        let emptyPassword = await manager.signIn(
            email: "dev@example.com", password: "",
            anisetteServerURL: Self.server, bundleIdentifier: "com.example.demo"
        )
        guard case .failure(.emptyPassword) = emptyPassword else {
            return XCTFail("expected emptyPassword, got \(emptyPassword)")
        }
        let badBundle = await manager.signIn(
            email: "dev@example.com", password: "pw",
            anisetteServerURL: Self.server, bundleIdentifier: "not a bundle id"
        )
        guard case .failure(.invalidBundleIdentifier(_)) = badBundle else {
            return XCTFail("expected invalidBundleIdentifier, got \(badBundle)")
        }
        let missingBundle = await manager.signIn(
            email: "dev@example.com", password: "pw",
            anisetteServerURL: Self.server, bundleIdentifier: nil
        )
        guard case .failure(.invalidBundleIdentifier(_)) = missingBundle else {
            return XCTFail("expected invalidBundleIdentifier, got \(missingBundle)")
        }
        XCTAssertTrue(backend.calls.isEmpty)
        XCTAssertFalse(manager.loginState.isSignedIn)
    }

    // MARK: - 记住登录与密码不落盘

    func testRememberLoginOnlyStoresWhenUserOptsIn() async throws {
        let (manager, backend, secrets) = makeSUT()
        try configureHappyMaterials(backend)
        let result = await manager.signIn(
            email: "dev@example.com",
            password: "pw-remember",
            rememberMe: true,
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .success = result else {
            return XCTFail("expected success, got \(result)")
        }
        XCTAssertEqual(secrets.saveCount, 1)
        XCTAssertEqual(
            manager.loadRememberedLogin(),
            RememberedLogin(email: "dev@example.com", password: "pw-remember")
        )
        XCTAssertEqual(secrets.lastSavedAccount, "credentials")

        // 退出登录只清会话，不删已记住的登录；忘记密码需显式调用。
        manager.signOut()
        XCTAssertEqual(manager.loginState, .signedOut)
        XCTAssertEqual(manager.loadRememberedLogin()?.password, "pw-remember")
        manager.clearRememberedLogin()
        XCTAssertNil(manager.loadRememberedLogin())
        XCTAssertNil(secrets.load(
            service: SigningManager.rememberedLoginService,
            account: "credentials"
        ))
    }

    func testSignInFlowNeverSavesPasswordWhenRememberMeIsOff() async throws {
        let (manager, backend, secrets) = makeSUT()
        try configureHappyMaterials(backend)
        let result = await manager.signIn(
            email: "dev@example.com",
            password: "never-save-me",
            rememberMe: false,
            anisetteServerURL: Self.server,
            bundleIdentifier: "com.example.demo"
        )
        guard case .success = result else {
            return XCTFail("expected success, got \(result)")
        }
        XCTAssertEqual(secrets.saveCount, 0)
        // 只有注册「记住登录」用的 service/account 才可能存密码；这里任何带密码
        // 的写入都没有发生，内存存储里也没有该字符串。
        XCTAssertFalse(secrets.contains(where: "never-save-me"))
        XCTAssertNil(manager.loadRememberedLogin())
    }

    // MARK: - 底层协议辅助

    func testSRPBigUIntArithmeticAndModPow() {
        XCTAssertEqual(SRPBigUInt(4).power(SRPBigUInt(13), modulus: SRPBigUInt(497)).serialize(), SRPBigUInt(445).serialize())
        XCTAssertEqual(SRPBigUInt(hex: "0100").serialize(), Data([0x01, 0x00]))
        XCTAssertTrue(SRPBigUInt(Data([0x00, 0x00])).isZero)
        XCTAssertEqual(SRPBigUInt(hex: "FFFFFFFFFFFFFFFF").limbs, [0xFFFFFFFF, 0xFFFFFFFF])
        let product = SRPBigUInt(hex: "FFFFFFFF") * SRPBigUInt(hex: "FFFFFFFF")
        XCTAssertEqual(product.serialize(), SRPBigUInt(hex: "FFFFFFFE00000001").serialize())
        let division = SRPBigUInt(hex: "10000000000000000").quotientAndRemainder(dividingBy: SRPBigUInt(hex: "FFFFFFFF"))
        XCTAssertEqual(division.quotient.serialize(), SRPBigUInt(hex: "100000001").serialize())
        XCTAssertEqual(division.remainder.serialize(), SRPBigUInt(1).serialize())
        XCTAssertEqual(SRPSession.N.bitWidth, 2048)
        XCTAssertEqual(SRPSession.g.serialize(), Data([2]))
    }

    func testSRPSessionPublicKeyAndPBKDF2() throws {
        let session = SRPSession()
        XCTAssertFalse(session.publicKey().isEmpty)
        XCTAssertLessThanOrEqual(session.publicKey().count, 256)
        let derived = try SRPSession.pbkdf2SHA256(
            password: Data("password".utf8),
            salt: Data("salt".utf8),
            iterations: 1,
            outputBytes: 32
        )
        // RFC 6070 向量（SHA-256 版本：password/salt/1 = 120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b）。
        XCTAssertEqual(
            derived.map { String(format: "%02x", $0) }.joined(),
            "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"
        )
    }

    func testAppTokenDecryptionUsesXYZAADAnd16ByteNonce() throws {
        let sk = Data((0..<32).map { UInt8($0) })
        let nonceData = Data((0..<16).map { UInt8(0xA0 + $0) })
        let plaintext = try PropertyListSerialization.data(
            fromPropertyList: [
                "t": [
                    "com.apple.gs.xcode.auth": [
                        "token": "TOKEN-123",
                        "expiry": 1_800_000_000_000,
                    ],
                ],
            ],
            format: .xml,
            options: 0
        )
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let sealed = try AES.GCM.seal(
            plaintext,
            using: SymmetricKey(data: sk),
            nonce: nonce,
            authenticating: Data("XYZ".utf8)
        )
        var gcm = Data("XYZ".utf8)
        gcm.append(nonceData)
        gcm.append(sealed.ciphertext)
        gcm.append(sealed.tag)

        let decrypted = try AppleIDAuthService.decryptAppToken(gcm: gcm, sk: sk)
        XCTAssertEqual(decrypted, plaintext)

        var tampered = gcm
        tampered[tampered.count - 1] ^= 0xFF
        XCTAssertThrowsError(try AppleIDAuthService.decryptAppToken(gcm: tampered, sk: sk))
    }

    func testTeamFreeClassificationFromLegacyListTeamsShape() async throws {
        // 直接验证签名槽位用的团队判定逻辑约定：免费/付费来自 Apple team。
        let paid = AppleIDTeam(id: "T1", name: "Org", isFree: false)
        let free = AppleIDTeam(id: "T2", name: "Free", isFree: true)
        let backend = MockAppleIDBackend()
        backend.teams = [free, paid]
        let manager = SigningManager(backend: backend, secretStore: InMemorySecretStore())
        try configureHappyMaterials(backend)
        let result = await manager.signIn(
            email: "dev@example.com", password: "pw",
            anisetteServerURL: Self.server, bundleIdentifier: "com.example.demo"
        )
        guard case .success = result else { return XCTFail("expected success") }
        // 付费团队优先。
        XCTAssertEqual(manager.loginState.email, "dev@example.com")
        XCTAssertTrue(manager.loginState.isPaidDeveloper)
    }

    func testIsPlausibleBundleIdentifier() {
        XCTAssertTrue(SigningManager.isPlausibleBundleIdentifier("com.example.app"))
        XCTAssertTrue(SigningManager.isPlausibleBundleIdentifier("com.example.my-app2"))
        XCTAssertFalse(SigningManager.isPlausibleBundleIdentifier(""))
        XCTAssertFalse(SigningManager.isPlausibleBundleIdentifier("nodot"))
        XCTAssertFalse(SigningManager.isPlausibleBundleIdentifier("com..example"))
        XCTAssertFalse(SigningManager.isPlausibleBundleIdentifier("com.example app"))
        XCTAssertFalse(SigningManager.isPlausibleBundleIdentifier(".com.example"))
        XCTAssertFalse(SigningManager.isPlausibleBundleIdentifier("com.example.\u{4E2D}\u{6587}"))
    }
}

// MARK: - Mock 后端

final class MockAppleIDBackend: AppleIDAuthBackend {
    static let sampleAnisette = AppleIDAnisetteData(
        machineID: "MACHINE",
        oneTimePassword: "OTP",
        localUserID: "LOCALUSER",
        routingInfo: "17106176",
        deviceUniqueIdentifier: "DEVICE-UUID",
        deviceSerialNumber: "0",
        deviceDescription: "<MacBookPro13,3> <Mac OS X;10.12.6;16G29> <com.apple.AuthKit/1 (com.apple.akd/1.0)>",
        clientTime: "2026-12-30T00:00:00Z",
        locale: "en_US",
        timeZone: "GMT"
    )

    var authenticateHandler: ((String, String, URL) async throws -> AppleIDAuthStep)?
    var verifyHandler: ((String, String, String, AppleIDPendingTwoFactor, URL) async throws -> AppleIDServiceSession)?
    var teams: [AppleIDTeam] = [
        AppleIDTeam(id: "TEAM123", name: "Test Team", isFree: true),
    ]
    var certificateResult = AppleIDCertificateResult(
        identifier: "CERT123",
        certificateData: Data(),
        privateKeyData: Data([0x01, 0x02, 0x03, 0x04]),
        machineName: "MiniXcode"
    )
    var appIDResult = "BUNDLE123"
    var profileResult = AppleIDProfileResult(
        profileData: Data(),
        provisioningProfileID: "PROFILE-UUID"
    )

    var authenticateError: SigningError?
    var verifyError: SigningError?
    var teamsError: SigningError?
    var certificateError: SigningError?
    var appIDError: SigningError?
    var deviceError: SigningError?
    var profileError: SigningError?

    private(set) var calls: [String] = []
    private(set) var capturedPasswords: [String] = []
    private(set) var capturedCodes: [String] = []
    private(set) var capturedUDIDs: [String] = []
    private(set) var capturedBundleIDs: [String] = []
    private(set) var capturedCertificateIDs: [String] = []
    var onCall: ((String) -> Void)?

    private func session(email: String, anisette: AppleIDAnisetteData = MockAppleIDBackend.sampleAnisette) -> AppleIDServiceSession {
        AppleIDServiceSession(
            email: email,
            dsid: "DSID-1",
            authToken: "TOKEN",
            anisette: anisette
        )
    }

    func authenticate(
        email: String,
        password: String,
        anisetteServerURL: URL
    ) async throws -> AppleIDAuthStep {
        calls.append("authenticate")
        capturedPasswords.append(password)
        onCall?("authenticate")
        if let authenticateError { throw authenticateError }
        if let authenticateHandler {
            return try await authenticateHandler(email, password, anisetteServerURL)
        }
        return .authenticated(session(email: email))
    }

    func verifyTwoFactorCode(
        _ code: String,
        email: String,
        password: String,
        pending: AppleIDPendingTwoFactor,
        anisetteServerURL: URL
    ) async throws -> AppleIDServiceSession {
        calls.append("verifyTwoFactor")
        capturedCodes.append(code)
        capturedPasswords.append(password)
        onCall?("verifyTwoFactor")
        if let verifyError { throw verifyError }
        if let verifyHandler {
            return try await verifyHandler(code, email, password, pending, anisetteServerURL)
        }
        return session(email: email, anisette: pending.anisette)
    }

    func fetchTeams(session: AppleIDServiceSession) async throws -> [AppleIDTeam] {
        calls.append("fetchTeams")
        onCall?("fetchTeams")
        if let teamsError { throw teamsError }
        return teams
    }

    func ensureCertificate(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        machineName: String
    ) async throws -> AppleIDCertificateResult {
        calls.append("ensureCertificate")
        onCall?("ensureCertificate")
        if let certificateError { throw certificateError }
        return certificateResult
    }

    func ensureAppID(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        bundleIdentifier: String
    ) async throws -> String {
        calls.append("ensureAppID")
        capturedBundleIDs.append(bundleIdentifier)
        onCall?("ensureAppID")
        if let appIDError { throw appIDError }
        return appIDResult
    }

    func addDeviceIfNeeded(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        udid: String,
        name: String
    ) async throws {
        calls.append("addDeviceIfNeeded")
        capturedUDIDs.append(udid)
        onCall?("addDeviceIfNeeded")
        if let deviceError { throw deviceError }
    }

    func downloadProvisioningProfile(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        appIDID: String,
        certificateID: String
    ) async throws -> AppleIDProfileResult {
        calls.append("downloadProvisioningProfile")
        capturedCertificateIDs.append(certificateID)
        onCall?("downloadProvisioningProfile")
        if let profileError { throw profileError }
        return profileResult
    }
}

// MARK: - 合成测试材料（可被现有解析器解析）

private func testTLV(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
    var length: [UInt8]
    if content.count < 0x80 {
        length = [UInt8(content.count)]
    } else if content.count <= 0xFF {
        length = [0x81, UInt8(content.count)]
    } else {
        length = [0x82, UInt8(content.count >> 8), UInt8(content.count & 0xFF)]
    }
    return [tag] + length + content
}

private func testName(_ attributes: [(oid: [UInt8], value: String)]) -> [UInt8] {
    var rdns: [UInt8] = []
    for attribute in attributes {
        let pair = testTLV(
            0x30,
            testTLV(0x06, attribute.oid) + testTLV(0x0C, [UInt8](attribute.value.utf8))
        )
        rdns += testTLV(0x31, pair)
    }
    return testTLV(0x30, rdns)
}

private func makeTestCertificateDER() -> Data {
    let version = testTLV(0xA0, testTLV(0x02, [0x02]))
    let serial = testTLV(0x02, [0x01, 0x02, 0x03])
    let signature = testTLV(0x30, testTLV(0x06, [0x2A, 0x86, 0x48]))
    let issuer = testName([(oid: [0x55, 0x04, 0x03], value: "Apple WWDR")])
    let validity = testTLV(
        0x30,
        testTLV(0x17, [UInt8]("260101000000Z".utf8))
            + testTLV(0x17, [UInt8]("280101000000Z".utf8))
    )
    let subject = testName([
        (oid: [0x55, 0x04, 0x0B], value: "TEAM123"),
        (oid: [0x55, 0x04, 0x03], value: "Apple Development: Test User"),
    ])
    let tbs = testTLV(0x30, version + serial + signature + issuer + validity + subject)
    let certificate = testTLV(0x30, tbs + signature + testTLV(0x03, [0x00, 0xFF]))
    return Data(certificate)
}

private func makeTestProfileData() throws -> Data {
    let now = Date()
    let dictionary: [String: Any] = [
        "Name": "MiniXcode Profile",
        "UUID": "PROFILE-UUID",
        "TeamIdentifier": ["TEAM123"],
        "TeamName": "Test Team",
        "CreationDate": now.addingTimeInterval(-60),
        "ExpirationDate": now.addingTimeInterval(7 * 24 * 60 * 60),
        "Entitlements": [
            "application-identifier": "TEAM123.com.example.demo",
        ],
    ]
    return try PropertyListSerialization.data(
        fromPropertyList: dictionary, format: .xml, options: 0
    )
}

private extension InMemorySecretStore {
    /// 测试辅助：内存存储里是否出现过某段明文（确认密码从未被写入）。
    func contains(where plaintext: String) -> Bool {
        let needle = Data(plaintext.utf8)
        for account in ["credentials"] {
            if let data = load(
                service: SigningManager.rememberedLoginService,
                account: account
            ), data.range(of: needle) != nil {
                return true
            }
        }
        return false
    }
}
