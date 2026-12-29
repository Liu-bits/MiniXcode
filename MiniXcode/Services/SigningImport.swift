import Foundation

// MARK: - 签名材料导入（证书 / 描述文件真解析）
//
// 导入入口在 SlotsView 签名区，解析在这里，登记走 SigningManager 槽位。
// - .mobileprovision：CMS 签名包裹的 plist，真解析 Name / TeamIdentifier /
//   Entitlements.application-identifier / CreationDate / ExpirationDate。
// - .cer / .crt：DER 或 PEM 的 X.509 证书，真解析 subject CN、OU（Apple
//   证书里 OU 是 Team ID）与 validity 起止时间（自带小型 ASN.1 DER 读取器，
//   不引入第三方库）。
// - .p12 / .pfx：PKCS#12 加密包，没有密码解不开。这里不收集、不保存密码，
//   只登记文件名元数据，如实说明；真正签名时再走密码输入环节（未接入）。
// 文件本体由 WorkspaceStore 复制进 App 沙盒 Signing/ 目录供后续签名使用；
// SigningManager 槽位本身只存元数据。

public struct ParsedProvisioningProfile: Equatable {
    public var name: String
    public var uuid: String?
    public var teamID: String?
    public var teamName: String?
    /// Entitlements.application-identifier 去掉 Team 前缀后的 Bundle ID，
    /// 可能含通配符（如 "com.example.*"）。
    public var bundleIdentifier: String?
    public var createdAt: Date?
    public var expiresAt: Date?
}

public struct ParsedCertificate: Equatable {
    public var commonName: String?
    /// Apple 开发/分发证书 subject 的 OU 即 Team ID。
    public var organizationalUnit: String?
    public var notBefore: Date?
    public var notAfter: Date?
}

public enum SigningImportError: Error, Equatable, LocalizedError {
    case unsupportedFile(String)
    case unparseableProfile(String)
    case unparseableCertificate(String)
    case invalidDates

    public var errorDescription: String? {
        switch self {
        case .unsupportedFile(let fileName):
            return "不支持的文件「\(fileName)」，请选择 .cer / .p12 证书或 .mobileprovision 描述文件。"
        case .unparseableProfile(let fileName):
            return "「\(fileName)」里解析不出描述文件 plist，文件可能损坏或不是描述文件。"
        case .unparseableCertificate(let fileName):
            return "「\(fileName)」不是可解析的 X.509 证书（DER/PEM），文件可能损坏。"
        case .invalidDates:
            return "文件里的到期时间早于签发时间，拒绝登记。"
        }
    }
}

public struct SigningImportOutcome: Equatable {
    public var slot: SigningSlot
    /// 给 UI/控制台的如实说明（如 .p12 密码未收集、证书已过期）。
    public var message: String
}

public enum SigningMaterialParser {

    public static let certificateExtensions: Set<String> = ["cer", "crt", "p12", "pfx"]
    public static let profileExtensions: Set<String> = ["mobileprovision"]

    /// 先看扩展名；扩展名不明时嗅探内容（描述文件含 plist 标记，
    /// 证书 DER 以 SEQUENCE 0x30 开头、PEM 有 BEGIN CERTIFICATE 头）。
    public static func detectKind(fileName: String, data: Data) -> SigningSlotKind? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if profileExtensions.contains(ext) { return .provisioningProfile }
        if certificateExtensions.contains(ext) { return .certificate }
        if extractPlistData(from: data) != nil,
           (try? parseProvisioningProfile(data: data)) != nil {
            return .provisioningProfile
        }
        if data.first == 0x30 || isPEM(data) { return .certificate }
        return nil
    }

    public static func isPasswordProtectedContainer(fileName: String) -> Bool {
        ["p12", "pfx"].contains((fileName as NSString).pathExtension.lowercased())
    }

    // MARK: 描述文件

    /// .mobileprovision 是 CMS SignedData 包裹 plist：XML plist 直接切
    /// `<?xml ... </plist>` 段解析；二进制 plist 找 bplist00 起点尝试。
    static func extractPlistData(from data: Data) -> Data? {
        let bytes = [UInt8](data)
        if let start = find([UInt8]("<?xml".utf8), in: bytes),
           let endTag = find([UInt8]("</plist>".utf8), in: bytes, from: start) {
            return Data(bytes[start..<(endTag + "</plist>".count)])
        }
        if let start = find([UInt8]("bplist00".utf8), in: bytes) {
            return Data(bytes[start...])
        }
        return nil
    }

    private static func find(_ needle: [UInt8], in haystack: [UInt8], from: Int = 0) -> Int? {
        guard !needle.isEmpty, haystack.count - from >= needle.count else { return nil }
        var index = from
        let last = haystack.count - needle.count
        while index <= last {
            if Array(haystack[index..<(index + needle.count)]) == needle {
                return index
            }
            index += 1
        }
        return nil
    }

    public static func parseProvisioningProfile(
        data: Data
    ) throws -> ParsedProvisioningProfile {
        guard let plistData = extractPlistData(from: data),
              let object = try? PropertyListSerialization.propertyList(
                  from: plistData, options: [], format: nil
              ),
              let dict = object as? [String: Any] else {
            throw SigningImportError.unparseableProfile("")
        }
        let teamID = (dict["TeamIdentifier"] as? [String])?.first
            ?? (dict["TeamIdentifier"] as? String)
        var bundleID: String?
        if let entitlements = dict["Entitlements"] as? [String: Any],
           let appID = entitlements["application-identifier"] as? String {
            // 形如 "ABCDE12345.com.example.app"，去掉 Team 前缀。
            if let teamID, appID.hasPrefix(teamID + ".") {
                bundleID = String(appID.dropFirst(teamID.count + 1))
            } else if let dot = appID.firstIndex(of: ".") {
                bundleID = String(appID[appID.index(after: dot)...])
            } else {
                bundleID = appID
            }
        }
        return ParsedProvisioningProfile(
            name: (dict["Name"] as? String)
                ?? (dict["AppIDName"] as? String)
                ?? "描述文件",
            uuid: dict["UUID"] as? String,
            teamID: teamID,
            teamName: dict["TeamName"] as? String,
            bundleIdentifier: bundleID,
            createdAt: dict["CreationDate"] as? Date,
            expiresAt: dict["ExpirationDate"] as? Date
        )
    }

    // MARK: 证书

    static func isPEM(_ data: Data) -> Bool {
        guard let text = String(data: data.prefix(256), encoding: .utf8) else {
            return false
        }
        return text.contains("-----BEGIN CERTIFICATE-----")
    }

    static func derData(from data: Data) -> Data? {
        guard isPEM(data), let text = String(data: data, encoding: .utf8) else {
            return data
        }
        let base64 = text
            .components(separatedBy: .newlines)
            .filter { !$0.hasPrefix("-----") && !$0.contains(":") }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Data(base64Encoded: base64)
    }

    /// 解析 X.509：Certificate SEQ → tbsCertificate SEQ →
    /// [0] version? / serial / signature / issuer / validity / subject。
    public static func parseCertificate(data: Data) throws -> ParsedCertificate {
        guard let der = derData(from: data) else {
            throw SigningImportError.unparseableCertificate("")
        }
        var reader = DERReader(bytes: [UInt8](der))
        guard let cert = reader.readTLV(), cert.tag == 0x30 else {
            throw SigningImportError.unparseableCertificate("")
        }
        var certBody = DERReader(bytes: cert.content)
        guard let tbs = certBody.readTLV(), tbs.tag == 0x30 else {
            throw SigningImportError.unparseableCertificate("")
        }
        var tbsReader = DERReader(bytes: tbs.content)
        var fields: [DERElement] = []
        while let element = tbsReader.readTLV() {
            fields.append(element)
        }
        // 跳过可选的 [0] 显式版本号，其后依次是 serial/signature/issuer/
        // validity/subject。
        var index = 0
        if fields.first?.tag == 0xA0 { index = 1 }
        guard fields.count >= index + 5 else {
            throw SigningImportError.unparseableCertificate("")
        }
        let validity = fields[index + 3]
        let subject = fields[index + 4]
        var notBefore: Date?
        var notAfter: Date?
        if validity.tag == 0x30 {
            var validityReader = DERReader(bytes: validity.content)
            if let start = validityReader.readTLV() {
                notBefore = parseASN1Time(tag: start.tag, content: start.content)
            }
            if let end = validityReader.readTLV() {
                notAfter = parseASN1Time(tag: end.tag, content: end.content)
            }
        }
        let attributes = parseNameAttributes(subject)
        return ParsedCertificate(
            commonName: attributes["2.5.4.3"],
            organizationalUnit: attributes["2.5.4.11"],
            notBefore: notBefore,
            notAfter: notAfter
        )
    }

    /// Name = SEQ OF SET OF SEQ { OID, value }，只取字符串型值。
    private static func parseNameAttributes(_ name: DERElement) -> [String: String] {
        guard name.tag == 0x30 else { return [:] }
        var result: [String: String] = [:]
        var reader = DERReader(bytes: name.content)
        while let rdn = reader.readTLV() {
            guard rdn.tag == 0x31 else { continue }
            var setReader = DERReader(bytes: rdn.content)
            while let pair = setReader.readTLV(), pair.tag == 0x30 {
                var pairReader = DERReader(bytes: pair.content)
                guard let oidElement = pairReader.readTLV(), oidElement.tag == 0x06,
                      let valueElement = pairReader.readTLV() else { continue }
                let oid = decodeOID(oidElement.content)
                if let value = decodeDirectoryString(valueElement) {
                    result[oid] = value
                }
            }
        }
        return result
    }

    private static func decodeOID(_ bytes: [UInt8]) -> String {
        guard let first = bytes.first else { return "" }
        var parts = [Int(first) / 40, Int(first) % 40]
        var value = 0
        for byte in bytes.dropFirst() {
            value = (value << 7) | Int(byte & 0x7F)
            if byte & 0x80 == 0 {
                parts.append(value)
                value = 0
            }
        }
        return parts.map(String.init).joined(separator: ".")
    }

    private static func decodeDirectoryString(_ element: DERElement) -> String? {
        switch element.tag {
        case 0x0C: // UTF8String
            return String(bytes: element.content, encoding: .utf8)
        case 0x13, 0x16, 0x14: // PrintableString / IA5String / TeletexString
            return String(bytes: element.content, encoding: .ascii)
        case 0x1E: // BMPString (UTF-16BE)
            return String(bytes: element.content, encoding: .utf16BigEndian)
        default:
            return nil
        }
    }

    /// UTCTime (0x17) YYMMDDHHMMSSZ；GeneralizedTime (0x18) YYYYMMDDHHMMSSZ。
    /// 支持 ±HHMM 时区偏移后缀。
    static func parseASN1Time(tag: UInt8, content: [UInt8]) -> Date? {
        guard tag == 0x17 || tag == 0x18,
              let text = String(bytes: content, encoding: .ascii) else {
            return nil
        }
        var digits = ""
        var offsetMinutes = 0
        var index = text.startIndex
        while index < text.endIndex, text[index].isNumber {
            digits.append(text[index])
            index = text.index(after: index)
        }
        if index < text.endIndex, text[index] == "+" || text[index] == "-" {
            let sign = text[index] == "-" ? -1 : 1
            let rest = String(text[text.index(after: index)...])
                .filter(\.isNumber)
            if rest.count >= 4,
               let hours = Int(rest.prefix(2)),
               let minutes = Int(rest.dropFirst(2).prefix(2)) {
                offsetMinutes = sign * (hours * 60 + minutes)
            }
        }
        let yearLength = tag == 0x17 ? 2 : 4
        guard digits.count >= yearLength + 10 else { return nil }
        func field(_ start: Int, _ length: Int) -> Int? {
            let from = digits.index(digits.startIndex, offsetBy: start)
            let to = digits.index(from, offsetBy: length)
            return Int(digits[from..<to])
        }
        guard var year = field(0, yearLength),
              let month = field(yearLength, 2),
              let day = field(yearLength + 2, 2),
              let hour = field(yearLength + 4, 2),
              let minute = field(yearLength + 6, 2),
              let second = field(yearLength + 8, 2) else {
            return nil
        }
        if tag == 0x17 {
            year += year < 50 ? 2000 : 1900
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        components.timeZone = TimeZone(secondsFromGMT: offsetMinutes * 60)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: components)
    }
}

// MARK: - 最小 DER 读取器

struct DERElement {
    var tag: UInt8
    var content: [UInt8]
}

struct DERReader {
    var bytes: [UInt8]
    var position = 0

    mutating func readTLV() -> DERElement? {
        guard position < bytes.count else { return nil }
        let tag = bytes[position]
        position += 1
        // 高标签号（tag & 0x1F == 0x1F）证书里用不到，遇到即放弃解析。
        guard tag & 0x1F != 0x1F, position < bytes.count else { return nil }
        var length = Int(bytes[position])
        position += 1
        if length & 0x80 != 0 {
            let count = length & 0x7F
            guard count > 0, count <= 4, position + count <= bytes.count else {
                return nil
            }
            length = 0
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[position])
                position += 1
            }
        }
        guard position + length <= bytes.count else { return nil }
        let content = Array(bytes[position..<(position + length)])
        position += length
        return DERElement(tag: tag, content: content)
    }
}

// MARK: - 登记进 SigningManager

extension SigningManager {

    /// 真解析后登记进对应槽位。解析失败/不支持如实报错，不登记假材料。
    public func importMaterial(
        data: Data,
        fileName: String,
        now: Date = Date()
    ) -> Result<SigningImportOutcome, SigningImportError> {
        guard let kind = SigningMaterialParser.detectKind(
            fileName: fileName, data: data
        ) else {
            return .failure(.unsupportedFile(fileName))
        }
        switch kind {
        case .provisioningProfile:
            let profile: ParsedProvisioningProfile
            do {
                profile = try SigningMaterialParser.parseProvisioningProfile(data: data)
            } catch {
                return .failure(.unparseableProfile(fileName))
            }
            switch installSlot(
                kind: .provisioningProfile,
                displayName: profile.name,
                fileName: fileName,
                bundleIdentifier: profile.bundleIdentifier,
                teamID: profile.teamID,
                issuedAt: profile.createdAt,
                expiresAt: profile.expiresAt
            ) {
            case .success(let slot):
                var message = "已登记描述文件「\(profile.name)」"
                if let bundleID = profile.bundleIdentifier {
                    message += "（Bundle ID \(bundleID)）"
                }
                if let expiresAt = profile.expiresAt, expiresAt <= now {
                    message += "，注意：该描述文件已过期"
                }
                return .success(SigningImportOutcome(slot: slot, message: message))
            case .failure:
                return .failure(.invalidDates)
            }

        case .certificate:
            if SigningMaterialParser.isPasswordProtectedContainer(fileName: fileName) {
                // .p12 加密包：不收集密码，只登记元数据，如实说明。
                let baseName = (fileName as NSString).deletingPathExtension
                switch installSlot(
                    kind: .certificate,
                    displayName: baseName.isEmpty ? fileName : baseName,
                    fileName: fileName
                ) {
                case .success(let slot):
                    return .success(SigningImportOutcome(
                        slot: slot,
                        message: "已登记 .p12 证书文件（加密包，未收集密码，"
                            + "到期时间未知；真正签名时还需输入其密码，该环节尚未接入）"
                    ))
                case .failure:
                    return .failure(.invalidDates)
                }
            }
            let certificate: ParsedCertificate
            do {
                certificate = try SigningMaterialParser.parseCertificate(data: data)
            } catch {
                return .failure(.unparseableCertificate(fileName))
            }
            let baseName = (fileName as NSString).deletingPathExtension
            switch installSlot(
                kind: .certificate,
                displayName: certificate.commonName
                    ?? (baseName.isEmpty ? fileName : baseName),
                fileName: fileName,
                teamID: certificate.organizationalUnit,
                issuedAt: certificate.notBefore,
                expiresAt: certificate.notAfter
            ) {
            case .success(let slot):
                var message = "已登记证书「\(slot.displayName)」"
                if let notAfter = certificate.notAfter, notAfter <= now {
                    message += "，注意：该证书已过期"
                }
                return .success(SigningImportOutcome(slot: slot, message: message))
            case .failure:
                return .failure(.invalidDates)
            }
        }
    }
}
