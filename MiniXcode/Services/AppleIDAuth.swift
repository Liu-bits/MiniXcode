import CommonCrypto
import CryptoKit
import Foundation
import Security

// MARK: - Apple ID 登录与签名材料自动申请
//
// 协议来源与许可核对（2026-12）：
// - AltSign（https://github.com/rileytestut/AltSign，AltSign.podspec 声明
//   license = "MIT"，Copyright (c) 2019 Riley Testut）：GrandSlam SRP-6a
//   登录、两步验证（/auth/verify/trusteddevice、GsService2/validate）、
//   apptokens（com.apple.gs.xcode.auth）、developerservices2 QH65B2
//   团队/设备/证书/App ID/描述文件接口、CSR 流程。
// - xtool（https://github.com/xtool-org/xtool，LICENSE.md 为 MIT，
//   Copyright (c) 2024 Kabir Oberai）：同一套 GrandSlam/DeveloperServices
//   请求格式、SRP 摘要细节、AppTokens 的 AES-GCM 解密。
// - zsign（https://github.com/zhlynn/zsign，MIT）：仅核对签名常识。
// - SideStore（AGPL-3.0，与本仓库 AGPL-3.0 兼容）与 omnisette/anisette
//   服务器：核对 Anisette V1 接口与 On-Device Anisette 限制。SideKit
//   没有明确 LICENSE 文件，未使用其任何代码。
// 上述引用只使用协议事实并独立实现；没有复制 GPL/非商用/协议不明代码。
//
// 诚实边界：
// - 邮箱与密码只发送给 Apple（gsa.apple.com、developerservices2.apple.com）；
//   不会写入日志，也不会上传到其他服务器。
// - Anisette 设备请求头从可配置的 Anisette 服务（默认
//   https://ani.sidestore.io）获取；该请求只做 GET，不携带邮箱或密码。
//   iOS 公开 API 无法在 App 内直接生成 Anisette 数据（需要 Apple 私有
//   CoreADI/AOSKit 库），所以这一步必须依赖外部 Anisette 服务；服务不可用
//   时如实报错，不假装登录成功。
// - iOS 禁止 App 读取本机 UDID。若 Apple 账号下还没有登记任何设备，
//   开发描述文件无法生成；此时需要用户填写 UDID（「高级」选项）或在
//   Xcode 里先登录一次，错误提示会明确说明。
// - 免费 Apple ID 账号下若已有旧开发证书，App 无法取得旧证书私钥。
//   自动流程先直接申请新证书；只有达到免费证书数量上限（3250）时，才吊销旧
//   开发证书并重试一次。登录按钮上方给出橙色警告，说明失败风险。

// MARK: - 模型

public struct AppleIDAnisetteData: Equatable {
    public var machineID: String
    public var oneTimePassword: String
    public var localUserID: String
    public var routingInfo: String
    public var deviceUniqueIdentifier: String
    public var deviceSerialNumber: String
    public var deviceDescription: String
    public var clientTime: String
    public var locale: String
    public var timeZone: String

    public init(
        machineID: String,
        oneTimePassword: String,
        localUserID: String,
        routingInfo: String,
        deviceUniqueIdentifier: String,
        deviceSerialNumber: String,
        deviceDescription: String,
        clientTime: String,
        locale: String,
        timeZone: String
    ) {
        self.machineID = machineID
        self.oneTimePassword = oneTimePassword
        self.localUserID = localUserID
        self.routingInfo = routingInfo
        self.deviceUniqueIdentifier = deviceUniqueIdentifier
        self.deviceSerialNumber = deviceSerialNumber
        self.deviceDescription = deviceDescription
        self.clientTime = clientTime
        self.locale = locale
        self.timeZone = timeZone
    }

    public var requestHeaders: [String: String] {
        [
            "X-Apple-I-MD-M": machineID,
            "X-Apple-I-MD": oneTimePassword,
            "X-Apple-I-MD-LU": localUserID,
            "X-Apple-I-MD-RINFO": routingInfo,
            "X-Mme-Device-Id": deviceUniqueIdentifier,
            "X-Apple-I-SRL-NO": deviceSerialNumber,
            "X-MMe-Client-Info": deviceDescription,
            "X-Apple-I-Client-Time": clientTime,
            "X-Apple-Locale": locale,
            "X-Apple-I-TimeZone": timeZone,
        ]
    }

    var grandSlamClientData: [String: Any] {
        var data: [String: Any] = [
            "bootstrap": true,
            "icscrec": true,
            "loc": locale,
            "pbe": false,
            "prkgen": true,
            "svct": "iCloud",
            "capp": "Xcode",
        ]
        for (key, value) in requestHeaders {
            data[key] = value
        }
        return data
    }
}

public struct AppleIDPendingTwoFactor: Equatable {
    public var dsid: String
    public var idmsToken: String
    public var authMode: String
    public var anisette: AppleIDAnisetteData

    public init(
        dsid: String,
        idmsToken: String,
        authMode: String,
        anisette: AppleIDAnisetteData
    ) {
        self.dsid = dsid
        self.idmsToken = idmsToken
        self.authMode = authMode
        self.anisette = anisette
    }
}

public struct AppleIDServiceSession: Equatable {
    public var email: String
    public var dsid: String
    public var authToken: String
    public var anisette: AppleIDAnisetteData
    public var tokenExpiry: Date?

    public init(
        email: String,
        dsid: String,
        authToken: String,
        anisette: AppleIDAnisetteData,
        tokenExpiry: Date? = nil
    ) {
        self.email = email
        self.dsid = dsid
        self.authToken = authToken
        self.anisette = anisette
        self.tokenExpiry = tokenExpiry
    }
}

public enum AppleIDAuthStep: Equatable {
    case twoFactorRequired(AppleIDPendingTwoFactor)
    case authenticated(AppleIDServiceSession)
}

public struct AppleIDTeam: Equatable {
    public var id: String
    public var name: String
    public var isFree: Bool

    public init(id: String, name: String, isFree: Bool) {
        self.id = id
        self.name = name
        self.isFree = isFree
    }
}

public struct AppleIDCertificateResult: Equatable {
    /// Apple Developer Services 里的证书资源 ID（创建描述文件时要用）。
    public var identifier: String?
    public var certificateData: Data
    public var privateKeyData: Data
    public var machineName: String

    public init(
        identifier: String? = nil,
        certificateData: Data,
        privateKeyData: Data,
        machineName: String
    ) {
        self.identifier = identifier
        self.certificateData = certificateData
        self.privateKeyData = privateKeyData
        self.machineName = machineName
    }
}

public struct AppleIDProfileResult: Equatable {
    public var profileData: Data
    public var provisioningProfileID: String?

    public init(profileData: Data, provisioningProfileID: String?) {
        self.profileData = profileData
        self.provisioningProfileID = provisioningProfileID
    }
}

// MARK: - 错误映射

public enum AppleIDErrorMapper {
    /// 把 GrandSlam / Apple 身份服务返回的 ec/em 或 HTTP 状态映射成用户看得懂的错误。
    public static func mapAppleError(
        code: Int?,
        message: String?,
        httpStatus: Int? = nil
    ) -> SigningError {
        let text = (message ?? "").lowercased()
        if let httpStatus {
            if httpStatus == 503 { return .serviceUnavailable }
            if httpStatus == 429 { return .rateLimited }
        }
        if let code {
            switch code {
            case -22406, -20101:
                return .invalidCredentials
            case -21669:
                return .invalidVerificationCode
            case -22411:
                return .accountLocked
            case -21670:
                return .rateLimited
            default:
                break
            }
        }
        if text.contains("app-specific password") || text.contains("app specific password") {
            return .appSpecificPasswordRequired
        }
        if text.contains("locked") || text.contains("disabled") || text.contains("unlock") {
            return .accountLocked
        }
        if text.contains("too many") || text.contains("rate limit") || text.contains("throttl") {
            return .rateLimited
        }
        if text.contains("verification") || text.contains("security code") {
            return .invalidVerificationCode
        }
        if text.contains("two-factor") || text.contains("two factor") {
            return .twoFactorRequired
        }
        if text.contains("incorrect") && (text.contains("password") || text.contains("apple id")) {
            return .invalidCredentials
        }
        let display = (message?.isEmpty == false) ? message! : "未知错误"
        return .appleError(code: code, message: display)
    }

    public static func mapTransportError(_ error: Error) -> SigningError {
        if let signing = error as? SigningError { return signing }
        if let urlError = error as? URLError {
            return .network(urlError.localizedDescription)
        }
        return .network(error.localizedDescription)
    }
}

// MARK: - HTTP

enum AppleIDHTTP {
    static func send(
        _ request: URLRequest,
        maxAttempts: Int = 4
    ) async throws -> (Data, HTTPURLResponse) {
        var lastError: Error?
        for attempt in 0..<maxAttempts {
            do {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 30
                configuration.timeoutIntervalForResource = 60
                let session = URLSession(configuration: configuration)
                defer { session.finishTasksAndInvalidate() }
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw SigningError.network("服务器响应无效")
                }
                if http.statusCode == 503, attempt < maxAttempts - 1 {
                    let delay = UInt64(min(4000, 400 * (1 << attempt))) * 1_000_000
                    try? await Task.sleep(nanoseconds: delay)
                    continue
                }
                return (data, http)
            } catch let error as SigningError {
                throw error
            } catch let error as URLError {
                lastError = error
                let retryable: [URLError.Code] = [
                    .timedOut, .networkConnectionLost, .cannotConnectToHost,
                    .notConnectedToInternet, .cannotFindHost,
                ]
                if attempt < maxAttempts - 1, retryable.contains(error.code) {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                throw SigningError.network(error.localizedDescription)
            } catch {
                throw AppleIDErrorMapper.mapTransportError(error)
            }
        }
        throw SigningError.network(lastError?.localizedDescription ?? "网络请求失败")
    }
}

// MARK: - Anisette 服务

public protocol AnisetteProviding {
    func fetch(from serverURL: URL) async throws -> AppleIDAnisetteData
}

/// 读取 Anisette 服务 V1 接口（GET /）。服务器返回设备请求头 JSON，
/// 不接收邮箱或密码。默认服务器 https://ani.sidestore.io 可在高级里修改。
public struct RemoteAnisetteClient: AnisetteProviding {
    public init() {}

    public func fetch(from serverURL: URL) async throws -> AppleIDAnisetteData {
        var request = URLRequest(url: serverURL)
        request.httpMethod = "GET"
        request.setValue("MiniXcode", forHTTPHeaderField: "User-Agent")
        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await AppleIDHTTP.send(request)
        } catch {
            let message = (error as? SigningError)?.localizedDescription
                ?? error.localizedDescription
            throw SigningError.anisetteUnavailable(message)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SigningError.anisetteUnavailable("服务器返回 HTTP \(http.statusCode)")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            throw SigningError.anisetteUnavailable("返回内容不是 JSON")
        }
        let stringDictionary = dictionary.compactMapValues { value -> String? in
            if let string = value as? String { return string }
            if let number = value as? NSNumber { return number.stringValue }
            return nil
        }
        func value(_ keys: String...) -> String? {
            for key in keys {
                if let found = stringDictionary[key], !found.isEmpty {
                    return found
                }
            }
            return nil
        }
        let oneTimePassword = value("X-Apple-I-MD", "oneTimePassword")
        let machineID = value("X-Apple-I-MD-M", "machineID")
        let localUserID = value("X-Apple-I-MD-LU", "localUserID")
        let routingInfo = value("X-Apple-I-MD-RINFO", "routingInfo")
        let deviceID = value("X-Mme-Device-Id", "deviceUniqueIdentifier")
        guard let oneTimePassword, let machineID, let localUserID,
              let routingInfo, let deviceID else {
            throw SigningError.anisetteUnavailable("缺少 X-Apple-I-MD 等设备请求头")
        }
        let formatter = ISO8601DateFormatter()
        let clientTime = value("X-Apple-I-Client-Time", "date")
            ?? formatter.string(from: Date())
        let locale = value("X-Apple-Locale", "locale") ?? "en_US"
        let timeZone = value("X-Apple-I-TimeZone", "timeZone")
            ?? TimeZone.current.abbreviation() ?? "GMT"
        let serial = value("X-Apple-I-SRL-NO", "deviceSerialNumber") ?? "0"
        let clientInfo = value("X-MMe-Client-Info", "X-Mme-Client-Info", "deviceDescription")
            ?? "<MacBookPro13,3> <Mac OS X;10.12.6;16G29> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
        return AppleIDAnisetteData(
            machineID: machineID,
            oneTimePassword: oneTimePassword,
            localUserID: localUserID,
            routingInfo: routingInfo,
            deviceUniqueIdentifier: deviceID,
            deviceSerialNumber: serial,
            deviceDescription: clientInfo,
            clientTime: clientTime,
            locale: locale,
            timeZone: timeZone
        )
    }
}

// MARK: - 后端接口（可在测试中替换）

public protocol AppleIDAuthBackend {
    func authenticate(
        email: String,
        password: String,
        anisetteServerURL: URL
    ) async throws -> AppleIDAuthStep

    func verifyTwoFactorCode(
        _ code: String,
        email: String,
        password: String,
        pending: AppleIDPendingTwoFactor,
        anisetteServerURL: URL
    ) async throws -> AppleIDServiceSession

    func fetchTeams(session: AppleIDServiceSession) async throws -> [AppleIDTeam]

    func ensureCertificate(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        machineName: String
    ) async throws -> AppleIDCertificateResult

    func ensureAppID(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        bundleIdentifier: String
    ) async throws -> String

    func addDeviceIfNeeded(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        udid: String,
        name: String
    ) async throws

    func downloadProvisioningProfile(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        appIDID: String,
        certificateID: String
    ) async throws -> AppleIDProfileResult
}

// MARK: - 真实实现

public struct AppleIDAuthService: AppleIDAuthBackend {
    public var anisetteProvider: AnisetteProviding
    public static let defaultAnisetteServer = "https://ani.sidestore.io"

    public init(anisetteProvider: AnisetteProviding = RemoteAnisetteClient()) {
        self.anisetteProvider = anisetteProvider
    }

    // MARK: 登录（GrandSlam）

    public func authenticate(
        email: String,
        password: String,
        anisetteServerURL: URL
    ) async throws -> AppleIDAuthStep {
        let anisette = try await fetchAnisette(from: anisetteServerURL)
        // GSA 的 SRP 要求 Apple ID 小写。
        let username = email.lowercased()
        let outcome = try await grandSlamAuthenticate(
            username: username,
            password: password,
            anisette: anisette
        )
        switch outcome {
        case .twoFactor(let dsid, let idmsToken, let authMode):
            return .twoFactorRequired(AppleIDPendingTwoFactor(
                dsid: dsid,
                idmsToken: idmsToken,
                authMode: authMode,
                anisette: anisette
            ))
        case .login(let dsid, let idmsToken, let sk, let cookie):
            let token = try await fetchXcodeToken(
                dsid: dsid,
                idmsToken: idmsToken,
                sk: sk,
                cookie: cookie,
                anisette: anisette
            )
            let session = AppleIDServiceSession(
                email: email,
                dsid: dsid,
                authToken: token.value,
                anisette: anisette,
                tokenExpiry: token.expiry
            )
            return .authenticated(session)
        }
    }

    public func verifyTwoFactorCode(
        _ code: String,
        email: String,
        password: String,
        pending: AppleIDPendingTwoFactor,
        anisetteServerURL: URL
    ) async throws -> AppleIDServiceSession {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 6, trimmed.allSatisfy({ $0.isNumber }) else {
            throw SigningError.invalidVerificationCode
        }
        let anisette = try await fetchAnisette(from: anisetteServerURL)
        try await validateTwoFactorCode(
            trimmed,
            pending: pending,
            anisette: anisette
        )
        // Apple 的流程：验证码通过后重新跑一遍 SRP 登录，这次直接返回会话。
        let step = try await authenticate(
            email: email,
            password: password,
            anisetteServerURL: anisetteServerURL
        )
        switch step {
        case .authenticated(let session):
            return session
        case .twoFactorRequired:
            throw SigningError.protocolUnsupported("双重认证验证码已提交，但 Apple 仍要求再次验证")
        }
    }

    private func fetchAnisette(from url: URL) async throws -> AppleIDAnisetteData {
        do {
            return try await anisetteProvider.fetch(from: url)
        } catch let error as SigningError {
            if case .anisetteUnavailable = error { throw error }
            throw SigningError.anisetteUnavailable(error.localizedDescription)
        } catch {
            throw SigningError.anisetteUnavailable(error.localizedDescription)
        }
    }

    private enum GrandSlamOutcome {
        case twoFactor(dsid: String, idmsToken: String, authMode: String)
        case login(dsid: String, idmsToken: String, sk: Data, cookie: Data)
    }

    private func grandSlamAuthenticate(
        username: String,
        password: String,
        anisette: AppleIDAnisetteData
    ) async throws -> GrandSlamOutcome {
        var srp = SRPSession()
        srp.add(string: "s2k,s2k_fo")
        srp.add(string: "|")
        let publicKey = srp.publicKey()

        let initResult = try await sendGrandSlamOperation(
            operation: "init",
            username: username,
            extra: [
                "ps": ["s2k", "s2k_fo"],
                "A2k": publicKey,
            ],
            anisette: anisette
        )
        let initResponse = initResult.response
        guard let selectedProtocol = initResponse["sp"] as? String,
              let cookie = initResponse["c"] as? String,
              let salt = dataValue(initResponse["s"]),
              let iterations = intValue(initResponse["i"]),
              let serverPublicKey = dataValue(initResponse["B"]) else {
            throw SigningError.protocolUnsupported("GrandSlam 初始化响应缺少字段")
        }

        srp.add(string: "|")
        srp.add(string: selectedProtocol)
        let m1: Data
        do {
            m1 = try srp.processChallenge(
                username: username,
                password: password,
                salt: salt,
                iterations: iterations,
                isLegacyProtocol: selectedProtocol != "s2k",
                serverPublicKey: serverPublicKey
            )
        } catch {
            throw SigningError.protocolUnsupported("SRP 握手计算失败")
        }

        let completeResult = try await sendGrandSlamOperation(
            operation: "complete",
            username: username,
            extra: [
                "c": cookie,
                "M1": m1,
            ],
            anisette: anisette
        )
        let completeResponse = completeResult.response
        let completeStatus = completeResult.status
        guard let hamk = dataValue(completeResponse["M2"]),
              let encryptedResponse = dataValue(completeResponse["spd"]),
              let negProto = dataValue(completeResponse["np"]) else {
            throw SigningError.protocolUnsupported("GrandSlam 完成响应缺少字段")
        }
        let sc = dataValue(completeResponse["sc"])

        srp.add(string: "|")
        srp.add(data: encryptedResponse)
        srp.add(string: "|")
        if let sc { srp.add(data: sc) }
        srp.add(string: "|")

        guard srp.verifyHAMK(hamk), srp.verifyNegProto(negProto) else {
            throw SigningError.protocolUnsupported("GrandSlam 服务器校验失败（会话摘要不匹配）")
        }
        let decrypted: Data
        do {
            decrypted = try srp.decryptCBC(encryptedResponse)
        } catch {
            throw SigningError.protocolUnsupported("无法解密 GrandSlam 登录响应")
        }
        guard let plist = try? PropertyListSerialization.propertyList(
            from: decrypted, options: [], format: nil
        ) as? [String: Any] else {
            throw SigningError.protocolUnsupported("GrandSlam 登录响应不是 plist")
        }

        // 双重认证标记：xtool 从解密后的 plist 读 status-code=409 与 url；
        // AltSign 从顶层 Status.au 读 trustedDeviceSecondaryAuth 等。两处都认。
        let plistStatus = intValue(plist["status-code"])
        let plistURL = plist["url"] as? String
        let topAuthType = completeStatus["au"] as? String
        let twoFactorModes = ["trustedDeviceSecondaryAuth", "secondaryAuth", "repair"]
        let isTwoFactor = plistStatus == 409
            || twoFactorModes.contains(plistURL ?? "")
            || twoFactorModes.contains(topAuthType ?? "")
        if isTwoFactor {
            guard let adsid = plist["adsid"] as? String,
                  let idmsToken = plist["GsIdmsToken"] as? String else {
                throw SigningError.protocolUnsupported("双重认证响应缺少 adsid / GsIdmsToken")
            }
            let authMode = plistURL ?? topAuthType ?? ""
            if authMode == "repair" {
                throw SigningError.protocolUnsupported("该 Apple ID 需要在 Apple 官方渠道修复账号后才能登录")
            }
            return .twoFactor(dsid: adsid, idmsToken: idmsToken, authMode: authMode)
        }

        guard let dsid = plist["adsid"] as? String,
              let idmsToken = plist["GsIdmsToken"] as? String,
              let sk = dataValue(plist["sk"]),
              let cookieData = dataValue(plist["c"]) else {
            throw SigningError.protocolUnsupported("登录响应缺少 adsid / GsIdmsToken / sk / c")
        }
        return .login(dsid: dsid, idmsToken: idmsToken, sk: sk, cookie: cookieData)
    }

    private func sendGrandSlamOperation(
        operation: String,
        username: String,
        extra: [String: Any],
        anisette: AppleIDAnisetteData
    ) async throws -> (response: [String: Any], status: [String: Any]) {
        var requestParameters: [String: Any] = [
            "o": operation,
            "u": username,
            "cpd": anisette.grandSlamClientData,
        ]
        for (key, value) in extra {
            requestParameters[key] = value
        }
        let body: [String: Any] = [
            "Header": ["Version": "1.0.1"],
            "Request": requestParameters,
        ]
        guard let bodyData = try? PropertyListSerialization.data(
            fromPropertyList: body, format: .xml, options: 0
        ) else {
            throw SigningError.protocolUnsupported("无法编码 GrandSlam 请求")
        }
        var request = URLRequest(
            url: URL(string: "https://gsa.apple.com/grandslam/GsService2")!
        )
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("text/x-xml-plist", forHTTPHeaderField: "Content-Type")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(anisette.deviceDescription, forHTTPHeaderField: "X-MMe-Client-Info")
        request.setValue("akd/1.0 CFNetwork/978.0.7 Darwin/18.7.0", forHTTPHeaderField: "User-Agent")

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await AppleIDHTTP.send(request)
        } catch {
            throw AppleIDErrorMapper.mapTransportError(error)
        }
        if http.statusCode == 503 { throw SigningError.serviceUnavailable }
        if http.statusCode == 429 { throw SigningError.rateLimited }
        guard let dictionary = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) as? [String: Any] else {
            throw SigningError.protocolUnsupported("GrandSlam 响应无法解析（HTTP \(http.statusCode)）")
        }
        // 错误码在顶层 Status.ec / Status.em（AltSign 与 xtool 都这样读），
        // 有的响应也会放在 Response.Status 里；两处都检查。
        let topStatus = dictionary["Status"] as? [String: Any] ?? [:]
        let response = dictionary["Response"] as? [String: Any]
        let responseStatus = response?["Status"] as? [String: Any] ?? [:]
        if let code = intValue(topStatus["ec"]), code != 0 {
            throw AppleIDErrorMapper.mapAppleError(
                code: code,
                message: topStatus["em"] as? String,
                httpStatus: http.statusCode
            )
        }
        if let code = intValue(responseStatus["ec"]), code != 0 {
            throw AppleIDErrorMapper.mapAppleError(
                code: code,
                message: (responseStatus["em"] as? String) ?? (topStatus["em"] as? String),
                httpStatus: http.statusCode
            )
        }
        if let code = intValue(dictionary["ec"]), code != 0 {
            throw AppleIDErrorMapper.mapAppleError(
                code: code, message: dictionary["em"] as? String,
                httpStatus: http.statusCode
            )
        }
        guard let response else {
            throw SigningError.protocolUnsupported("GrandSlam 响应结构异常（HTTP \(http.statusCode)）")
        }
        var mergedStatus = topStatus
        for (key, value) in responseStatus where mergedStatus[key] == nil {
            mergedStatus[key] = value
        }
        return (response, mergedStatus)
    }

    private func validateTwoFactorCode(
        _ code: String,
        pending: AppleIDPendingTwoFactor,
        anisette: AppleIDAnisetteData
    ) async throws {
        let identityToken = Data("\(pending.dsid):\(pending.idmsToken)".utf8)
            .base64EncodedString()
        var headers: [String: String] = [
            "Content-Type": "text/x-xml-plist",
            "Accept": "text/x-xml-plist",
            "Accept-Language": "en-us",
            "User-Agent": "Xcode",
            "X-Apple-App-Info": "com.apple.gs.xcode.auth",
            "X-Xcode-Version": "26.5 (17F42)",
            "X-Apple-Identity-Token": identityToken,
        ]
        for (key, value) in anisette.requestHeaders {
            headers[key] = value
        }

        // 让受信任设备弹出验证码提示；失败（例如没有受信任设备）不直接终止，
        // 仍允许用户输入别处生成的验证码。
        var trigger = URLRequest(
            url: URL(string: "https://gsa.apple.com/auth/verify/trusteddevice")!
        )
        trigger.httpMethod = "GET"
        for (key, value) in headers {
            trigger.setValue(value, forHTTPHeaderField: key)
        }
        _ = try? await AppleIDHTTP.send(trigger)

        headers["security-code"] = code
        var validate = URLRequest(
            url: URL(string: "https://gsa.apple.com/grandslam/GsService2/validate")!
        )
        validate.httpMethod = "GET"
        for (key, value) in headers {
            validate.setValue(value, forHTTPHeaderField: key)
        }
        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await AppleIDHTTP.send(validate)
        } catch {
            throw AppleIDErrorMapper.mapTransportError(error)
        }
        if http.statusCode == 503 { throw SigningError.serviceUnavailable }
        if http.statusCode == 429 { throw SigningError.rateLimited }

        if let dictionary = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) as? [String: Any] {
            let topStatus = dictionary["Status"] as? [String: Any] ?? [:]
            var codeValue = intValue(topStatus["ec"]) ?? intValue(dictionary["ec"])
            var message = (topStatus["em"] as? String) ?? (dictionary["em"] as? String)
            if codeValue == nil,
               let response = dictionary["Response"] as? [String: Any],
               let status = response["Status"] as? [String: Any] {
                codeValue = intValue(status["ec"])
                message = status["em"] as? String
            }
            if let codeValue, codeValue != 0 {
                throw AppleIDErrorMapper.mapAppleError(
                    code: codeValue, message: message, httpStatus: http.statusCode
                )
            }
            if let codeValue, codeValue == 0 { return }
        }
        if http.statusCode >= 400 {
            throw AppleIDErrorMapper.mapAppleError(
                code: nil, message: "验证码校验失败", httpStatus: http.statusCode
            )
        }
        // 有些成功响应是空的或非 plist。
        if !data.isEmpty {
            guard (try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
            )) != nil else {
                throw SigningError.protocolUnsupported("验证码响应无法解析（HTTP \(http.statusCode)）")
            }
        }
    }

    // MARK: AppTokens

    private func fetchXcodeToken(
        dsid: String,
        idmsToken: String,
        sk: Data,
        cookie: Data,
        anisette: AppleIDAnisetteData
    ) async throws -> (value: String, expiry: Date) {
        let app = "com.apple.gs.xcode.auth"
        var hmac = HMAC<SHA256>(key: SymmetricKey(data: sk))
        hmac.update(data: Data("apptokens".utf8))
        hmac.update(data: Data(dsid.utf8))
        hmac.update(data: Data(app.utf8))
        let checksum = Data(hmac.finalize())

        var requestParameters: [String: Any] = [
            "o": "apptokens",
            "u": dsid,
            "app": [app],
            "c": cookie,
            "t": idmsToken,
            "checksum": checksum,
            "cpd": anisette.grandSlamClientData,
        ]
        let body: [String: Any] = [
            "Header": ["Version": "1.0.1"],
            "Request": requestParameters,
        ]
        guard let bodyData = try? PropertyListSerialization.data(
            fromPropertyList: body, format: .xml, options: 0
        ) else {
            throw SigningError.protocolUnsupported("无法编码 apptokens 请求")
        }
        var request = URLRequest(
            url: URL(string: "https://gsa.apple.com/grandslam/GsService2")!
        )
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("text/x-xml-plist", forHTTPHeaderField: "Content-Type")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(anisette.deviceDescription, forHTTPHeaderField: "X-MMe-Client-Info")
        request.setValue("akd/1.0 CFNetwork/978.0.7 Darwin/18.7.0", forHTTPHeaderField: "User-Agent")

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await AppleIDHTTP.send(request)
        } catch {
            throw AppleIDErrorMapper.mapTransportError(error)
        }
        if http.statusCode == 503 { throw SigningError.serviceUnavailable }
        if http.statusCode == 429 { throw SigningError.rateLimited }
        guard let dictionary = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) as? [String: Any],
              let response = dictionary["Response"] as? [String: Any] else {
            throw SigningError.protocolUnsupported("apptokens 响应无法解析")
        }
        let topStatus = dictionary["Status"] as? [String: Any] ?? [:]
        if let code = intValue(topStatus["ec"]), code != 0 {
            throw AppleIDErrorMapper.mapAppleError(
                code: code, message: topStatus["em"] as? String,
                httpStatus: http.statusCode
            )
        }
        if let status = response["Status"] as? [String: Any] {
            let code = intValue(status["ec"])
            if let code, code != 0 {
                throw AppleIDErrorMapper.mapAppleError(
                    code: code, message: status["em"] as? String,
                    httpStatus: http.statusCode
                )
            }
        }
        guard let encryptedToken = dataValue(response["et"]) else {
            throw SigningError.protocolUnsupported("apptokens 响应缺少加密令牌")
        }
        let decrypted: Data
        do {
            decrypted = try Self.decryptAppToken(gcm: encryptedToken, sk: sk)
        } catch {
            throw SigningError.protocolUnsupported("无法解密 apptoken")
        }
        guard let tokenPlist = try? PropertyListSerialization.propertyList(
            from: decrypted, options: [], format: nil
        ) as? [String: Any],
              let tokens = tokenPlist["t"] as? [String: Any],
              let entry = tokens[app] as? [String: Any],
              let token = entry["token"] as? String else {
            throw SigningError.protocolUnsupported("apptoken 内容缺少 token")
        }
        let expiryMilliseconds = intValue(entry["expiry"]) ?? 0
        let expiry = Date(timeIntervalSince1970: Double(expiryMilliseconds) / 1000)
        return (token, expiry)
    }

    static func decryptAppToken(gcm: Data, sk: Data) throws -> Data {
        guard gcm.count > 35 else { throw SRPError.cryptoFailed }
        let combined = [UInt8](gcm)
        // 前 3 字节是 AAD（Apple 目前用 "XYZ"，与 xtool 一致按前 3 字节处理，
        // 不硬编码校验，避免 Apple 更换标记时误报）。
        let nonceData = Data(combined[3..<19])
        let ciphertext = Data(combined[19..<(combined.count - 16)])
        let tag = Data(combined[(combined.count - 16)...])
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let box = try AES.GCM.SealedBox(
            nonce: nonce,
            ciphertext: ciphertext,
            tag: tag
        )
        let aad = Data(combined[0..<3])
        return try AES.GCM.open(
            box,
            using: SymmetricKey(data: sk),
            authenticating: aad
        )
    }

    // MARK: Developer Services

    public func fetchTeams(session: AppleIDServiceSession) async throws -> [AppleIDTeam] {
        let response: [String: Any]
        do {
            response = try await sendDeveloperAction(
                "listTeams.action",
                parameters: [:],
                session: session,
                teamID: nil
            )
        } catch let error as AppleIDAPIError {
            switch error {
            case .resultCode(let code, let message):
                throw SigningError.appleError(code: code, message: "读取开发者团队失败：\(message)")
            case .http(let status, let message):
                if status == 503 || status == 429 {
                    throw AppleIDErrorMapper.mapAppleError(
                        code: nil, message: message, httpStatus: status
                    )
                }
                throw SigningError.appleError(
                    code: nil, message: "读取开发者团队失败（HTTP \(status)）：\(message)"
                )
            case .decode(let message):
                throw SigningError.protocolUnsupported(message)
            case .transport(let message):
                throw SigningError.network(message)
            }
        }
        let rawTeams = response["teams"] as? [[String: Any]] ?? []
        let teams: [AppleIDTeam] = rawTeams.compactMap { entry in
            guard let id = entry["teamId"] as? String,
                  let name = entry["name"] as? String else { return nil }
            let type = entry["type"] as? String ?? ""
            let memberships = entry["memberships"] as? [[String: Any]] ?? []
            let hasPaidMembership = memberships.contains { membership in
                let membershipName = membership["name"] as? String ?? ""
                return membershipName.localizedCaseInsensitiveContains("Apple Developer Program")
            }
            let isFree: Bool
            if type == "Company/Organization" {
                isFree = false
            } else if type == "Individual" {
                isFree = !hasPaidMembership
            } else {
                isFree = !hasPaidMembership
            }
            return AppleIDTeam(id: id, name: name, isFree: isFree)
        }
        guard !teams.isEmpty else { throw SigningError.noTeams }
        // 付费账号优先用付费团队；免费账号只有个人免费团队。
        return teams.sorted { (!$0.isFree) && $1.isFree }
    }

    public func ensureCertificate(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        machineName: String
    ) async throws -> AppleIDCertificateResult {
        // 先生成本机密钥与 CSR：本地生成失败时不会动账号里的旧证书。
        let generated: AppleIDCSRKeypair
        do {
            generated = try AppleIDCSR.generate()
        } catch {
            throw SigningError.certificateIssuanceFailed(
                "生成 RSA 密钥与 CSR 失败：\(error.localizedDescription)"
            )
        }
        let body: [String: Any] = [
            "data": [
                "type": "certificates",
                "attributes": [
                    "csrContent": generated.csrPEM,
                    "certificateType": "DEVELOPMENT",
                ],
            ],
        ]
        // 先直接申请，不吊销旧证书。只有免费账号达到证书数量上限（3250）时，
        // 才吊销旧开发证书并重试一次；付费账号或仍有名额时不会动旧证书。
        do {
            return try await createCertificate(
                body: body, generated: generated,
                session: session, team: team, machineName: machineName
            )
        } catch let firstError as AppleIDAPIError {
            guard team.isFree, Self.isCertificateLimitError(firstError) else {
                throw mapCertificateError(firstError)
            }
            let existing = try await fetchDevelopmentCertificateIDs(
                session: session, team: team
            )
            guard !existing.isEmpty else {
                throw mapCertificateError(firstError)
            }
            for identifier in existing {
                do {
                    try await deleteCertificate(
                        identifier: identifier, session: session, team: team
                    )
                } catch let error as AppleIDAPIError {
                    throw SigningError.certificateIssuanceFailed(
                        "达到免费账号证书数量上限，但无法吊销旧开发证书：\(mapCertificateError(error).localizedDescription)"
                    )
                }
            }
            do {
                return try await createCertificate(
                    body: body, generated: generated,
                    session: session, team: team, machineName: machineName
                )
            } catch let retryError as AppleIDAPIError {
                throw SigningError.certificateIssuanceFailed(
                    "旧开发证书已被吊销，但新证书申请失败：\(mapCertificateError(retryError).localizedDescription)"
                )
            }
        }
    }

    private func createCertificate(
        body: [String: Any],
        generated: AppleIDCSRKeypair,
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        machineName: String
    ) async throws -> AppleIDCertificateResult {
        let (status, json) = try await sendJSONAPI(
            method: "POST",
            path: "certificates",
            body: body,
            session: session,
            teamID: team.id
        )
        guard (200..<300).contains(status),
              let data = json["data"] as? [String: Any],
              let identifier = data["id"] as? String,
              let attributes = data["attributes"] as? [String: Any],
              let certificateString = attributes["certificateContent"] as? String,
              let certificateData = Data(base64Encoded: certificateString) else {
            throw SigningError.certificateIssuanceFailed(
                "Apple 响应里没有证书内容（data.attributes.certificateContent）"
            )
        }
        return AppleIDCertificateResult(
            identifier: identifier,
            certificateData: certificateData,
            privateKeyData: generated.privateKeyPKCS1,
            machineName: machineName
        )
    }

    private static func isCertificateLimitError(_ error: AppleIDAPIError) -> Bool {
        switch error {
        case .resultCode(let code, let message):
            return code == 3250 || message.contains("3250")
        case .http(_, let message):
            return message.contains("3250")
        case .decode, .transport:
            return false
        }
    }

    private func mapCertificateError(_ error: AppleIDAPIError) -> SigningError {
        switch error {
        case .resultCode(let code, let message):
            if code == 3250 {
                return .certificateIssuanceFailed(
                    "Apple 拒绝了证书请求（3250）：\(message)。"
                        + "免费账号证书数量有限；如果旧证书已被吊销，请再次点「登录」重新申请，"
                        + "或在 Apple Developer 账号里吊销旧开发证书。"
                )
            }
            return .certificateIssuanceFailed("\(message)（代码 \(code)）")
        case .http(let status, let message):
            if status == 503 || status == 429 {
                return AppleIDErrorMapper.mapAppleError(
                    code: nil, message: message, httpStatus: status
                )
            }
            return .certificateIssuanceFailed("HTTP \(status)：\(message)")
        case .decode(let message):
            return .certificateIssuanceFailed(message)
        case .transport(let message):
            return .network(message)
        }
    }

    public func ensureAppID(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        bundleIdentifier: String
    ) async throws -> String {
        do {
            let (_, list) = try await sendJSONAPI(
                method: "GET",
                path: "bundleIds",
                queryItems: ["filter[identifier]": bundleIdentifier],
                session: session,
                teamID: team.id
            )
            let bundleIDs = list["data"] as? [[String: Any]] ?? []
            if let existing = bundleIDs.first(where: { entry in
                let attributes = entry["attributes"] as? [String: Any] ?? [:]
                return (attributes["identifier"] as? String) == bundleIdentifier
            }), let identifier = existing["id"] as? String {
                return identifier
            }
            let body: [String: Any] = [
                "data": [
                    "type": "bundleIds",
                    "attributes": [
                        "name": Self.sanitizedAppName(bundleIdentifier),
                        "platform": "IOS",
                        "identifier": bundleIdentifier,
                    ],
                ],
            ]
            let (status, created) = try await sendJSONAPI(
                method: "POST",
                path: "bundleIds",
                body: body,
                session: session,
                teamID: team.id
            )
            guard (200..<300).contains(status),
                  let data = created["data"] as? [String: Any],
                  let identifier = data["id"] as? String else {
                throw SigningError.appIDFailed("Apple 响应里没有 Bundle ID 标识")
            }
            return identifier
        } catch let error as AppleIDAPIError {
            throw mapAppIDError(error)
        }
    }

    private func mapAppIDError(_ error: AppleIDAPIError) -> SigningError {
        switch error {
        case .resultCode(let code, let message):
            switch code {
            case 35:
                return .appIDFailed("App ID 名称无效（35）：\(message)")
            case 9120:
                return .appIDFailed("免费账号 7 天内最多登记 10 个 App ID（9120）")
            case 9401:
                return .appIDFailed("这个 Bundle ID 已被占用（9401）：\(message)")
            case 9412:
                return .appIDFailed("Bundle ID 无效（9412）：\(message)")
            default:
                return .appIDFailed("\(message)（代码 \(code)）")
            }
        case .http(let status, let message):
            if status == 503 || status == 429 {
                return AppleIDErrorMapper.mapAppleError(
                    code: nil, message: message, httpStatus: status
                )
            }
            return .appIDFailed("HTTP \(status)：\(message)")
        case .decode(let message):
            return .appIDFailed(message)
        case .transport(let message):
            return .network(message)
        }
    }

    public func addDeviceIfNeeded(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        udid: String,
        name: String
    ) async throws {
        let trimmed = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let devices = try await fetchDevices(session: session, team: team)
            if devices.contains(where: { device in
                let attributes = device["attributes"] as? [String: Any] ?? [:]
                let existingUDID = attributes["udid"] as? String ?? ""
                return existingUDID.caseInsensitiveCompare(trimmed) == .orderedSame
            }) {
                return
            }
            let body: [String: Any] = [
                "data": [
                    "type": "devices",
                    "attributes": [
                        "name": name,
                        "platform": "IOS",
                        "udid": trimmed,
                    ],
                ],
            ]
            let (status, _) = try await sendJSONAPI(
                method: "POST",
                path: "devices",
                body: body,
                session: session,
                teamID: team.id
            )
            if status == 409 { return } // 已经登记过
            guard (200..<300).contains(status) else {
                throw AppleIDAPIError.http(status, "Apple 拒绝了设备登记")
            }
        } catch let error as AppleIDAPIError {
            throw mapDeviceError(error)
        }
    }

    private func mapDeviceError(_ error: AppleIDAPIError) -> SigningError {
        switch error {
        case .resultCode(let code, let message):
            if code == 35 {
                return .deviceRegistrationFailed("设备 UDID 无效（35）：\(message)")
            }
            return .deviceRegistrationFailed("\(message)（代码 \(code)）")
        case .http(let status, let message):
            if status == 503 || status == 429 {
                return AppleIDErrorMapper.mapAppleError(
                    code: nil, message: message, httpStatus: status
                )
            }
            return .deviceRegistrationFailed("HTTP \(status)：\(message)")
        case .decode(let message):
            return .deviceRegistrationFailed(message)
        case .transport(let message):
            return .network(message)
        }
    }

    public func downloadProvisioningProfile(
        session: AppleIDServiceSession,
        team: AppleIDTeam,
        appIDID: String,
        certificateID: String
    ) async throws -> AppleIDProfileResult {
        do {
            let devices = try await fetchDevices(session: session, team: team)
            let eligibleDevices = devices.filter(Self.deviceSupportsIOSApps)
            let deviceIDs = eligibleDevices.compactMap { $0["id"] as? String }
            guard !deviceIDs.isEmpty else {
                throw SigningError.provisioningProfileFailed(
                    "这个开发者团队下还没有登记任何 iPhone/iPad 测试设备"
                )
            }
            guard !certificateID.isEmpty else {
                throw SigningError.provisioningProfileFailed("缺少证书标识，无法创建描述文件")
            }

            let profileName = "MiniXcode Profile \(appIDID)"
            let (_, existingJSON) = try await sendJSONAPI(
                method: "GET",
                path: "profiles",
                queryItems: ["filter[name]": profileName],
                session: session,
                teamID: team.id
            )
            let existingProfiles = (existingJSON["data"] as? [[String: Any]] ?? [])
                .filter { entry in
                    let attributes = entry["attributes"] as? [String: Any] ?? [:]
                    return (attributes["name"] as? String) == profileName
                }
            for entry in existingProfiles {
                if let profileID = entry["id"] as? String {
                    _ = try? await sendJSONAPI(
                        method: "DELETE",
                        path: "profiles/\(Self.pathSegment(profileID))",
                        session: session,
                        teamID: team.id
                    )
                }
            }

            let body: [String: Any] = [
                "data": [
                    "type": "profiles",
                    "attributes": [
                        "name": profileName,
                        "profileType": "IOS_APP_DEVELOPMENT",
                    ],
                    "relationships": [
                        "bundleId": [
                            "data": ["type": "bundleIds", "id": appIDID],
                        ],
                        "devices": [
                            "data": deviceIDs.map { ["type": "devices", "id": $0] },
                        ],
                        "certificates": [
                            "data": [["type": "certificates", "id": certificateID]],
                        ],
                    ],
                ],
            ]
            let (status, json) = try await sendJSONAPI(
                method: "POST",
                path: "profiles",
                body: body,
                session: session,
                teamID: team.id
            )
            guard (200..<300).contains(status),
                  let data = json["data"] as? [String: Any],
                  let attributes = data["attributes"] as? [String: Any],
                  let profileString = attributes["profileContent"] as? String,
                  let profileData = Data(base64Encoded: profileString) else {
                throw SigningError.provisioningProfileFailed(
                    "Apple 响应里没有描述文件内容（data.attributes.profileContent）"
                )
            }
            let identifier = (attributes["uuid"] as? String) ?? (data["id"] as? String)
            return AppleIDProfileResult(
                profileData: profileData,
                provisioningProfileID: identifier
            )
        } catch let error as AppleIDAPIError {
            throw mapProfileError(error)
        }
    }

    private func mapProfileError(_ error: AppleIDAPIError) -> SigningError {
        switch error {
        case .resultCode(let code, let message):
            if code == 8201 {
                return .provisioningProfileFailed("App ID 不存在（8201）：\(message)")
            }
            return .provisioningProfileFailed("\(message)（代码 \(code)）")
        case .http(let status, let message):
            if status == 503 || status == 429 {
                return AppleIDErrorMapper.mapAppleError(
                    code: nil, message: message, httpStatus: status
                )
            }
            return .provisioningProfileFailed("HTTP \(status)：\(message)")
        case .decode(let message):
            return .provisioningProfileFailed(message)
        case .transport(let message):
            return .network(message)
        }
    }

    private enum AppleIDAPIError: Error {
        case resultCode(Int, String)
        case http(Int, String)
        case decode(String)
        case transport(String)
    }

    private func commonDeveloperHeaders(
        session: AppleIDServiceSession
    ) -> [String: String] {
        var headers: [String: String] = [
            "User-Agent": "Xcode",
            "Accept-Language": "en-us",
            "X-Apple-App-Info": "com.apple.gs.xcode.auth",
            "X-Xcode-Version": "26.5 (17F42)",
            "X-Apple-I-Identity-Id": session.dsid,
            "X-Apple-GS-Token": session.authToken,
        ]
        for (key, value) in session.anisette.requestHeaders {
            headers[key] = value
        }
        return headers
    }

    /// 兼容旧接口（QH65B2 XML plist），目前只用于 listTeams.action。
    /// 协议细节核对自 AltSign（MIT）与 xtool（MIT）。
    private func sendDeveloperAction(
        _ action: String,
        parameters: [String: Any],
        session: AppleIDServiceSession,
        teamID: String?
    ) async throws -> [String: Any] {
        guard let url = URL(
            string: "https://developerservices2.apple.com/services/QH65B2/\(action)?clientId=XABBG36SBA"
        ) else {
            throw AppleIDAPIError.decode("无法构造开发者服务 URL")
        }
        var body: [String: Any] = [
            "clientId": "XABBG36SBA",
            "protocolVersion": "QH65B2",
            "requestId": UUID().uuidString.uppercased(),
        ]
        if let teamID { body["teamId"] = teamID }
        for (key, value) in parameters {
            body[key] = value
        }
        guard let bodyData = try? PropertyListSerialization.data(
            fromPropertyList: body, format: .xml, options: 0
        ) else {
            throw AppleIDAPIError.decode("无法编码开发者服务请求")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        let headers = commonDeveloperHeaders(session: session)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("text/x-xml-plist", forHTTPHeaderField: "Content-Type")
        request.setValue("text/x-xml-plist", forHTTPHeaderField: "Accept")

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await AppleIDHTTP.send(request)
        } catch {
            throw AppleIDAPIError.transport(
                AppleIDErrorMapper.mapTransportError(error).localizedDescription
            )
        }
        if http.statusCode == 503 { throw AppleIDAPIError.http(503, "Apple 服务暂时不可用，请稍后重试") }
        if http.statusCode == 429 { throw AppleIDAPIError.http(429, "请求过于频繁，请稍后再试") }
        guard let dictionary = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) as? [String: Any] else {
            throw AppleIDAPIError.decode(
                "开发者服务响应无法解析（HTTP \(http.statusCode)）"
            )
        }
        if let resultCode = intValue(dictionary["resultCode"]), resultCode != 0 {
            let message = (dictionary["userString"] as? String)
                ?? (dictionary["resultString"] as? String)
                ?? "Apple 返回错误"
            throw AppleIDAPIError.resultCode(resultCode, message)
        }
        if http.statusCode >= 400 {
            let message = (dictionary["userString"] as? String)
                ?? (dictionary["resultString"] as? String)
                ?? "HTTP \(http.statusCode)"
            throw AppleIDAPIError.http(http.statusCode, message)
        }
        return dictionary
    }

    /// 新版 Developer Services JSON:API（services/v1），核对自 xtool（MIT）的
    /// DeveloperAPI 生成客户端与 DeveloperServices+OpenAPI 中间件。
    /// - GET/DELETE：真实请求为 POST + X-HTTP-Method-Override，body 是
    ///   {"urlEncodedQueryParams": "<含 teamId 的查询串>"}。
    /// - POST：body["data"]["attributes"]["teamId"] 自动补团队 ID。
    private func sendJSONAPI(
        method: String,
        path: String,
        queryItems: [String: String] = [:],
        body: [String: Any]? = nil,
        session: AppleIDServiceSession,
        teamID: String
    ) async throws -> (status: Int, json: [String: Any]) {
        guard let url = URL(
            string: "https://developerservices2.apple.com/services/v1/\(path)"
        ) else {
            throw AppleIDAPIError.decode("无法构造开发者服务 URL")
        }
        var request = URLRequest(url: url)
        let headers = commonDeveloperHeaders(session: session)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("application/vnd.api+json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/vnd.api+json", forHTTPHeaderField: "Accept")

        let upperMethod = method.uppercased()
        switch upperMethod {
        case "GET", "DELETE":
            request.httpMethod = "POST"
            var items = [URLQueryItem(name: "teamId", value: teamID)]
            for key in queryItems.keys.sorted() {
                items.append(URLQueryItem(name: key, value: queryItems[key] ?? ""))
            }
            var components = URLComponents()
            components.queryItems = items
            let query = components.percentEncodedQuery ?? components.query ?? ""
            let payload: [String: Any] = ["urlEncodedQueryParams": query]
            guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
                throw AppleIDAPIError.decode("无法编码查询参数")
            }
            request.httpBody = bodyData
            request.setValue(upperMethod, forHTTPHeaderField: "X-HTTP-Method-Override")
        default:
            request.httpMethod = upperMethod
            var payload = body ?? [:]
            if var data = payload["data"] as? [String: Any] {
                var attributes = data["attributes"] as? [String: Any] ?? [:]
                attributes["teamId"] = teamID
                data["attributes"] = attributes
                payload["data"] = data
            }
            if !payload.isEmpty {
                guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
                    throw AppleIDAPIError.decode("无法编码开发者服务请求")
                }
                request.httpBody = bodyData
            }
        }

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await AppleIDHTTP.send(request)
        } catch {
            throw AppleIDAPIError.transport(
                AppleIDErrorMapper.mapTransportError(error).localizedDescription
            )
        }
        if http.statusCode == 503 { throw AppleIDAPIError.http(503, "Apple 服务暂时不可用，请稍后重试") }
        if http.statusCode == 429 { throw AppleIDAPIError.http(429, "请求过于频繁，请稍后再试") }

        if data.isEmpty {
            if http.statusCode >= 400 {
                throw AppleIDAPIError.http(http.statusCode, "HTTP \(http.statusCode)")
            }
            return (http.statusCode, [:])
        }
        guard let dictionary = try? JSONSerialization.jsonObject(with: data)
            as? [String: Any] else {
            throw AppleIDAPIError.decode(
                "开发者服务响应不是 JSON（HTTP \(http.statusCode)）"
            )
        }
        if http.statusCode == 409 {
            return (409, dictionary)
        }
        if http.statusCode >= 400 {
            var message = "HTTP \(http.statusCode)"
            var numericCode: Int?
            if let errors = dictionary["errors"] as? [[String: Any]],
               let first = errors.first {
                message = (first["detail"] as? String)
                    ?? (first["title"] as? String)
                    ?? message
                if let codeString = first["code"] as? String {
                    numericCode = Int(codeString)
                } else if let codeNumber = first["code"] as? NSNumber {
                    numericCode = codeNumber.intValue
                }
            }
            if let numericCode {
                throw AppleIDAPIError.resultCode(numericCode, message)
            }
            throw AppleIDAPIError.http(http.statusCode, message)
        }
        if let resultCode = intValue(dictionary["resultCode"]), resultCode != 0 {
            let message = (dictionary["userString"] as? String)
                ?? (dictionary["resultString"] as? String)
                ?? "Apple 返回错误"
            throw AppleIDAPIError.resultCode(resultCode, message)
        }
        return (http.statusCode, dictionary)
    }

    private func fetchDevices(
        session: AppleIDServiceSession,
        team: AppleIDTeam
    ) async throws -> [[String: Any]] {
        let (_, json) = try await sendJSONAPI(
            method: "GET",
            path: "devices",
            session: session,
            teamID: team.id
        )
        return json["data"] as? [[String: Any]] ?? []
    }

    private static func deviceSupportsIOSApps(_ entry: [String: Any]) -> Bool {
        let attributes = entry["attributes"] as? [String: Any] ?? [:]
        if let status = attributeString(attributes["status"]),
           status.uppercased() == "DISABLED" {
            return false
        }
        if let deviceClass = attributeString(attributes["deviceClass"]) {
            let normalized = deviceClass.uppercased()
            if !normalized.isEmpty {
                return ["IPHONE", "IPAD", "IPOD"].contains(normalized)
            }
        }
        return true
    }

    private static func attributeString(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let dictionary = value as? [String: Any] {
            if let value1 = dictionary["value1"] as? String { return value1 }
            if let value2 = dictionary["value2"] as? String { return value2 }
        }
        return nil
    }

    private func fetchDevelopmentCertificateIDs(
        session: AppleIDServiceSession,
        team: AppleIDTeam
    ) async throws -> [String] {
        do {
            let (_, dictionary) = try await sendJSONAPI(
                method: "GET",
                path: "certificates",
                session: session,
                teamID: team.id
            )
            let dataArray = dictionary["data"] as? [[String: Any]] ?? []
            return dataArray.compactMap { entry in
                let attributes = entry["attributes"] as? [String: Any] ?? [:]
                let type = Self.attributeString(attributes["certificateType"])?.uppercased() ?? ""
                guard type == "DEVELOPMENT" || type == "IOS_DEVELOPMENT" else {
                    return nil
                }
                return entry["id"] as? String
            }
        } catch let error as AppleIDAPIError {
            throw mapCertificateError(error)
        }
    }

    private func deleteCertificate(
        identifier: String,
        session: AppleIDServiceSession,
        team: AppleIDTeam
    ) async throws {
        _ = try await sendJSONAPI(
            method: "DELETE",
            path: "certificates/\(Self.pathSegment(identifier))",
            session: session,
            teamID: team.id
        )
    }

    private static func pathSegment(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    // MARK: 工具

    private static func sanitizedAppName(_ bundleIdentifier: String) -> String {
        let base = bundleIdentifier.split(separator: ".").last.map(String.init)
            ?? bundleIdentifier
        let allowed = base.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == " "
        }
        let cleaned = String(String.UnicodeScalarView(allowed))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = cleaned.isEmpty ? "MiniXcode App" : "MiniXcode \(cleaned)"
        return String(name.prefix(40))
    }

}

// MARK: - 解析与 DER/CSR 工具

private func dataValue(_ value: Any?) -> Data? {
    if let data = value as? Data { return data }
    if let string = value as? String { return Data(base64Encoded: string) }
    return nil
}

private func intValue(_ value: Any?) -> Int? {
    if let number = value as? NSNumber { return number.intValue }
    if let int = value as? Int { return int }
    if let string = value as? String { return Int(string) }
    return nil
}

/// RSA 2048 密钥 + PKCS#10 CSR（SHA256withRSA），用系统 Security 生成，
/// 私钥以 PKCS#1 DER 导出（随后存入 Keychain），不写文件。
struct AppleIDCSRKeypair {
    var csrPEM: String
    var privateKeyPKCS1: Data
}

enum AppleIDCSRError: Error, LocalizedError {
    case keyGenerationFailed(String)
    case publicKeyExportFailed
    case signingFailed(String)
    case privateKeyExportFailed

    var errorDescription: String? {
        switch self {
        case .keyGenerationFailed(let detail):
            return "无法生成 RSA 密钥（\(detail)）"
        case .publicKeyExportFailed:
            return "无法导出公钥"
        case .signingFailed(let detail):
            return "CSR 签名失败（\(detail)）"
        case .privateKeyExportFailed:
            return "无法导出私钥"
        }
    }
}

enum AppleIDCSR {
    static func generate() throws -> AppleIDCSRKeypair {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: false,
            ],
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(
            attributes as CFDictionary, &error
        ) else {
            let detail = error?.takeRetainedValue().localizedDescription ?? "未知错误"
            throw AppleIDCSRError.keyGenerationFailed(detail)
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw AppleIDCSRError.publicKeyExportFailed
        }
        var exportError: Unmanaged<CFError>?
        guard let publicKeyCF = SecKeyCopyExternalRepresentation(
            publicKey, &exportError
        ) else {
            throw AppleIDCSRError.publicKeyExportFailed
        }
        let publicKeyData = publicKeyCF as Data
        guard let privateKeyCF = SecKeyCopyExternalRepresentation(
            privateKey, &exportError
        ) else {
            throw AppleIDCSRError.privateKeyExportFailed
        }
        let privateKeyData = privateKeyCF as Data

        let subject = derSequence(
            derSet(derSequence(
                derOID([0x55, 0x04, 0x03]) + derUTF8String("MiniXcode")
            )) + derSet(derSequence(
                derOID([0x55, 0x04, 0x0A]) + derUTF8String("MiniXcode")
            ))
        )

        let rsaAlgorithm = derSequence(
            derOID([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01])
                + derNull()
        )
        let subjectPublicKeyInfo = derSequence(
            rsaAlgorithm + derBitString(publicKeyData)
        )
        let certificationRequestInfo = derSequence(
            derInteger(0) + subject + subjectPublicKeyInfo
        )
        var signError: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            privateKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            certificationRequestInfo as CFData,
            &signError
        ) as Data? else {
            let detail = signError?.takeRetainedValue().localizedDescription ?? "未知错误"
            throw AppleIDCSRError.signingFailed(detail)
        }
        let sha256Algorithm = derSequence(
            derOID([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B])
                + derNull()
        )
        let certificationRequest = derSequence(
            certificationRequestInfo + sha256Algorithm + derBitString(signature)
        )
        let base64 = certificationRequest.base64EncodedString()
        var pem = "-----BEGIN CERTIFICATE REQUEST-----\n"
        var index = base64.startIndex
        while index < base64.endIndex {
            let end = base64.index(index, offsetBy: 64, limitedBy: base64.endIndex)
                ?? base64.endIndex
            pem += String(base64[index..<end]) + "\n"
            index = end
        }
        pem += "-----END CERTIFICATE REQUEST-----\n"
        return AppleIDCSRKeypair(csrPEM: pem, privateKeyPKCS1: privateKeyData)
    }

    private static func derLength(_ length: Int) -> Data {
        if length < 0x80 {
            return Data([UInt8(length)])
        }
        var bytes: [UInt8] = []
        var value = length
        while value > 0 {
            bytes.insert(UInt8(value & 0xFF), at: 0)
            value >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    private static func derTLV(tag: UInt8, content: Data) -> Data {
        Data([tag]) + derLength(content.count) + content
    }

    private static func derSequence(_ content: Data) -> Data {
        derTLV(tag: 0x30, content: content)
    }

    private static func derSet(_ content: Data) -> Data {
        derTLV(tag: 0x31, content: content)
    }

    private static func derInteger(_ value: Int) -> Data {
        if value == 0 { return Data([0x02, 0x01, 0x00]) }
        var bytes: [UInt8] = []
        var remaining = value
        while remaining > 0 {
            bytes.insert(UInt8(remaining & 0xFF), at: 0)
            remaining >>= 8
        }
        if let first = bytes.first, first & 0x80 != 0 {
            bytes.insert(0x00, at: 0)
        }
        return derTLV(tag: 0x02, content: Data(bytes))
    }

    private static func derOID(_ bytes: [UInt8]) -> Data {
        derTLV(tag: 0x06, content: Data(bytes))
    }

    private static func derNull() -> Data {
        Data([0x05, 0x00])
    }

    private static func derUTF8String(_ string: String) -> Data {
        derTLV(tag: 0x0C, content: Data(string.utf8))
    }

    private static func derBitString(_ bytes: Data) -> Data {
        derTLV(tag: 0x03, content: Data([0x00]) + bytes)
    }
}
