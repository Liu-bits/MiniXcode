import CommonCrypto
import CryptoKit
import Foundation

// MARK: - 大整数（SRP 专用）
//
// 只实现 SRP-6a 需要的运算：加、减、乘、长除法、模幂、字节序列化。
// 采用 32 位小端肢（limb）表示，除法为 Knuth Algorithm D。
// 对应协议算法参考 xtool（MIT，Copyright (c) 2024 Kabir Oberai）的
// Sources/XKit/GrandSlam/Crypto/SRPClient.swift 与 AltSign（MIT，
// Copyright (c) 2019 Riley Testut）的 ALTAppleAPI+Authentication.m。
// 这里为独立重写实现，未复制其源码。

struct SRPBigUInt: Equatable {
    /// 小端序 32 位肢；去掉最高位 0 肢，0 用空数组表示。
    var limbs: [UInt32]

    init() {
        limbs = []
    }

    init(_ value: UInt64) {
        limbs = [UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]
        normalize()
    }

    init(_ rawLimbs: [UInt32]) {
        limbs = rawLimbs
        normalize()
    }

    /// 大端字节序。
    init(_ data: Data) {
        let bytes = [UInt8](data)
        var start = 0
        while start < bytes.count && bytes[start] == 0 {
            start += 1
        }
        guard start < bytes.count else {
            limbs = []
            return
        }
        let significant = Array(bytes[start...])
        var result: [UInt32] = []
        var index = significant.count
        while index > 0 {
            let lower = max(0, index - 4)
            var value: UInt32 = 0
            for i in lower..<index {
                value = (value << 8) | UInt32(significant[i])
            }
            result.append(value)
            index = lower
        }
        limbs = result
        normalize()
    }

    init(hex: String) {
        var result = SRPBigUInt()
        for character in hex {
            let digit: UInt32
            switch character {
            case "0"..."9": digit = UInt32(character.asciiValue! - 48)
            case "a"..."f": digit = UInt32(character.asciiValue! - 87)
            case "A"..."F": digit = UInt32(character.asciiValue! - 55)
            default: continue
            }
            result = result * SRPBigUInt(16) + SRPBigUInt(UInt64(digit))
        }
        self = result
    }

    private mutating func normalize() {
        while let last = limbs.last, last == 0 {
            limbs.removeLast()
        }
    }

    var isZero: Bool { limbs.isEmpty }

    var bitWidth: Int {
        guard let last = limbs.last else { return 0 }
        return (limbs.count - 1) * 32 + (32 - last.leadingZeroBitCount)
    }

    func bit(at index: Int) -> Bool {
        let limbIndex = index / 32
        guard limbIndex >= 0, limbIndex < limbs.count else { return false }
        return ((limbs[limbIndex] >> UInt32(index % 32)) & 1) == 1
    }

    /// 大端字节序，去掉前导 0；0 输出单字节 0。
    func serialize() -> Data {
        guard let top = limbs.last else { return Data([0]) }
        var bytes: [UInt8] = []
        let topBytes: [UInt8] = [
            UInt8((top >> 24) & 0xFF),
            UInt8((top >> 16) & 0xFF),
            UInt8((top >> 8) & 0xFF),
            UInt8(top & 0xFF),
        ]
        var topStart = 0
        while topStart < topBytes.count - 1 && topBytes[topStart] == 0 {
            topStart += 1
        }
        bytes.append(contentsOf: topBytes[topStart...])
        if limbs.count > 1 {
            var index = limbs.count - 2
            while index >= 0 {
                let limb = limbs[index]
                bytes.append(UInt8((limb >> 24) & 0xFF))
                bytes.append(UInt8((limb >> 16) & 0xFF))
                bytes.append(UInt8((limb >> 8) & 0xFF))
                bytes.append(UInt8(limb & 0xFF))
                index -= 1
            }
        }
        return Data(bytes)
    }

    func paddedSerialize(to byteCount: Int) -> Data {
        let raw = serialize()
        if raw.count >= byteCount { return raw }
        return Data(repeating: 0, count: byteCount - raw.count) + raw
    }

    static func < (lhs: SRPBigUInt, rhs: SRPBigUInt) -> Bool {
        if lhs.limbs.count != rhs.limbs.count {
            return lhs.limbs.count < rhs.limbs.count
        }
        var index = lhs.limbs.count - 1
        while index >= 0 {
            if lhs.limbs[index] != rhs.limbs[index] {
                return lhs.limbs[index] < rhs.limbs[index]
            }
            index -= 1
        }
        return false
    }

    static func + (lhs: SRPBigUInt, rhs: SRPBigUInt) -> SRPBigUInt {
        let count = max(lhs.limbs.count, rhs.limbs.count)
        var result: [UInt32] = []
        result.reserveCapacity(count + 1)
        var carry: UInt64 = 0
        for i in 0..<count {
            let a = i < lhs.limbs.count ? UInt64(lhs.limbs[i]) : 0
            let b = i < rhs.limbs.count ? UInt64(rhs.limbs[i]) : 0
            let sum = a + b + carry
            result.append(UInt32(truncatingIfNeeded: sum))
            carry = sum >> 32
        }
        if carry > 0 {
            result.append(UInt32(truncatingIfNeeded: carry))
        }
        return SRPBigUInt(result)
    }

    /// 要求 lhs >= rhs。
    static func - (lhs: SRPBigUInt, rhs: SRPBigUInt) -> SRPBigUInt {
        var result = lhs.limbs
        var borrow: Int64 = 0
        for i in 0..<result.count {
            let b = i < rhs.limbs.count ? Int64(rhs.limbs[i]) : 0
            var diff = Int64(result[i]) - b - borrow
            if diff < 0 {
                diff += Int64(1) << 32
                borrow = 1
            } else {
                borrow = 0
            }
            result[i] = UInt32(truncatingIfNeeded: diff)
        }
        return SRPBigUInt(result)
    }

    static func * (lhs: SRPBigUInt, rhs: SRPBigUInt) -> SRPBigUInt {
        if lhs.isZero || rhs.isZero { return SRPBigUInt() }
        var result = [UInt32](repeating: 0, count: lhs.limbs.count + rhs.limbs.count + 1)
        for i in 0..<lhs.limbs.count {
            var carry: UInt64 = 0
            for j in 0..<rhs.limbs.count {
                let product = UInt64(lhs.limbs[i]) * UInt64(rhs.limbs[j])
                    + UInt64(result[i + j]) + carry
                result[i + j] = UInt32(truncatingIfNeeded: product)
                carry = product >> 32
            }
            var index = i + rhs.limbs.count
            while carry > 0 {
                let sum = UInt64(result[index]) + carry
                result[index] = UInt32(truncatingIfNeeded: sum)
                carry = sum >> 32
                index += 1
            }
        }
        return SRPBigUInt(result)
    }

    func shiftedLeft(_ bits: Int) -> SRPBigUInt {
        if isZero || bits <= 0 { return self }
        let wordShift = bits / 32
        let bitShift = bits % 32
        var result = [UInt32](repeating: 0, count: limbs.count + wordShift + 1)
        var carry: UInt32 = 0
        for i in 0..<limbs.count {
            let value = (UInt64(limbs[i]) << UInt64(bitShift)) | UInt64(carry)
            result[i + wordShift] = UInt32(truncatingIfNeeded: value)
            carry = UInt32(truncatingIfNeeded: value >> 32)
        }
        result[limbs.count + wordShift] = carry
        return SRPBigUInt(result)
    }

    func shiftedRight(_ bits: Int) -> SRPBigUInt {
        if isZero || bits <= 0 { return self }
        let wordShift = bits / 32
        let bitShift = bits % 32
        if wordShift >= limbs.count { return SRPBigUInt() }
        var result = [UInt32](repeating: 0, count: limbs.count - wordShift)
        if bitShift == 0 {
            for i in wordShift..<limbs.count {
                result[i - wordShift] = limbs[i]
            }
        } else {
            for i in wordShift..<limbs.count {
                let low = limbs[i] >> UInt32(bitShift)
                let high: UInt32 = (i + 1 < limbs.count)
                    ? (limbs[i + 1] << UInt32(32 - bitShift))
                    : 0
                result[i - wordShift] = low | high
            }
        }
        return SRPBigUInt(result)
    }

    func quotientAndRemainder(
        dividingBy divisor: SRPBigUInt
    ) -> (quotient: SRPBigUInt, remainder: SRPBigUInt) {
        precondition(!divisor.isZero, "division by zero")
        if self < divisor { return (SRPBigUInt(), self) }
        let n = divisor.limbs.count
        if n == 1 {
            let d = UInt64(divisor.limbs[0])
            var quotient = [UInt32](repeating: 0, count: limbs.count)
            var remainder: UInt64 = 0
            var index = limbs.count - 1
            while index >= 0 {
                let current = (remainder << 32) | UInt64(limbs[index])
                quotient[index] = UInt32(truncatingIfNeeded: current / d)
                remainder = current % d
                index -= 1
            }
            return (SRPBigUInt(quotient), SRPBigUInt(remainder))
        }

        let shift = divisor.limbs[n - 1].leadingZeroBitCount
        let normalizedDivisor = divisor.shiftedLeft(shift).limbs
        var dividend = shiftedLeft(shift).limbs
        let m = dividend.count - n
        if m < 0 { return (SRPBigUInt(), self) }
        while dividend.count < m + n + 1 {
            dividend.append(0)
        }
        var quotient = [UInt32](repeating: 0, count: m + 1)
        let base: UInt64 = 1 << 32

        var j = m
        while j >= 0 {
            let numerator = (UInt64(dividend[j + n]) << 32) | UInt64(dividend[j + n - 1])
            var qhat = numerator / UInt64(normalizedDivisor[n - 1])
            var rhat = numerator % UInt64(normalizedDivisor[n - 1])
            while qhat >= base
                || qhat * UInt64(normalizedDivisor[n - 2])
                    > (rhat << 32) + UInt64(dividend[j + n - 2]) {
                qhat -= 1
                rhat += UInt64(normalizedDivisor[n - 1])
                if rhat >= base { break }
            }

            var borrow: UInt64 = 0
            for i in 0..<n {
                let product = qhat * UInt64(normalizedDivisor[i]) + borrow
                let low = UInt32(truncatingIfNeeded: product)
                borrow = product >> 32
                if dividend[j + i] < low {
                    dividend[j + i] = dividend[j + i] &- low
                    borrow += 1
                } else {
                    dividend[j + i] -= low
                }
            }
            let top = UInt64(dividend[j + n])
            if top < borrow {
                qhat -= 1
                var carry: UInt64 = 0
                for i in 0..<n {
                    let sum = UInt64(dividend[j + i])
                        + UInt64(normalizedDivisor[i]) + carry
                    dividend[j + i] = UInt32(truncatingIfNeeded: sum)
                    carry = sum >> 32
                }
                dividend[j + n] = UInt32(truncatingIfNeeded: top &+ carry &- borrow)
            } else {
                dividend[j + n] = UInt32(truncatingIfNeeded: top - borrow)
            }
            quotient[j] = UInt32(truncatingIfNeeded: qhat)
            j -= 1
        }

        let remainder = SRPBigUInt(Array(dividend[0..<n])).shiftedRight(shift)
        return (SRPBigUInt(quotient), remainder)
    }

    static func % (lhs: SRPBigUInt, rhs: SRPBigUInt) -> SRPBigUInt {
        lhs.quotientAndRemainder(dividingBy: rhs).remainder
    }

    func power(_ exponent: SRPBigUInt, modulus: SRPBigUInt) -> SRPBigUInt {
        if modulus == SRPBigUInt(1) { return SRPBigUInt() }
        var result = SRPBigUInt(1)
        let base = self % modulus
        var index = exponent.bitWidth - 1
        while index >= 0 {
            result = (result * result) % modulus
            if exponent.bit(at: index) {
                result = (result * base) % modulus
            }
            index -= 1
        }
        return result
    }
}

// MARK: - SRP-6a（GrandSlam）
//
// 协议细节核对自 AltSign（MIT）与 xtool（MIT）的 GrandSlam 实现：
// - 2048 位 RFC5054 群，g = 2；
// - 协议列表固定 ["s2k", "s2k_fo"]，摘要上下文按顺序累积
//   "s2k,s2k_fo" + "|" + sp + "|" + spd + "|" + sc + "|"；
// - PBKDF2-HMAC-SHA256，s2k 用 SHA256(password) 原始字节，
//   s2k_fo 用 SHA256(password) 的小写十六进制字符串；
// - 解密 spd 使用 AES-256-CBC/PKCS7（32 字节 key），key = HMAC-SHA256(K, "extra data key:")，
//   iv = HMAC-SHA256(K, "extra data iv:") 前 16 字节。

enum SRPError: Error, Equatable {
    case handshakeFailed
    case cryptoFailed
}

struct SRPSession {
    static let N = SRPBigUInt(hex: """
        AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC319294\
        3DB56050A37329CBB4A099ED8193E0757767A13DD52312AB4B03310D\
        CD7F48A9DA04FD50E8083969EDB767B0CF6095179A163AB3661A05FB\
        D5FAAAE82918A9962F0B93B855F97993EC975EEAA80D740ADBF4FF74\
        7359D041D5C33EA71D281E446B14773BCA97B43A23FB801676BD207A\
        436C6481F1D2B9078717461A5B9D32E688F87748544523B524B0D57D\
        5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6AF874E73\
        03CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB6\
        94B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F\
        9E4AFF73
        """)
    static let g = SRPBigUInt(2)

    private let clientPrivate: SRPBigUInt
    private let clientPublic: SRPBigUInt
    private var digest = SHA256()
    private var clientKey: SymmetricKey?
    private var expectedHAMK: Data?

    init() {
        let random = SymmetricKey(size: .bits256).withUnsafeBytes { buffer in
            Data(bytes: buffer.baseAddress!, count: buffer.count)
        }
        let privateKey = SRPBigUInt(random)
        clientPrivate = privateKey
        clientPublic = Self.g.power(privateKey, modulus: Self.N)
    }

    mutating func add(string: String) {
        digest.update(data: Data(string.utf8))
    }

    /// 二进制字段：先加 4 字节小端长度，再加内容（与 AltSign/xtool 一致）。
    mutating func add(data: Data) {
        var length = UInt32(data.count).littleEndian
        withUnsafeBytes(of: &length) { buffer in
            digest.update(bufferPointer: buffer)
        }
        digest.update(data: data)
    }

    func publicKey() -> Data {
        clientPublic.serialize()
    }

    mutating func processChallenge(
        username: String,
        password: String,
        salt: Data,
        iterations: Int,
        isLegacyProtocol: Bool,
        serverPublicKey rawB: Data
    ) throws -> Data {
        let serverPublic = SRPBigUInt(rawB)
        guard !(serverPublic % Self.N).isZero else {
            throw SRPError.handshakeFailed
        }

        let privateKey = clientPrivate
        let publicKey = clientPublic

        let hashedPassword = Data(SHA256.hash(data: Data(password.utf8)))
        let pbkdfInput: Data
        if isLegacyProtocol {
            let hex = hashedPassword.map { String(format: "%02x", $0) }.joined()
            pbkdfInput = Data(hex.utf8)
        } else {
            pbkdfInput = hashedPassword
        }
        let passkey = try Self.pbkdf2SHA256(
            password: pbkdfInput,
            salt: salt,
            iterations: iterations,
            outputBytes: 32
        )
        var innerInput = Data(":".utf8)
        innerInput.append(passkey)
        let innerHash = Data(SHA256.hash(data: innerInput))
        var xInput = Data(salt)
        xInput.append(innerHash)
        let x = SRPBigUInt(Data(SHA256.hash(data: xInput)))

        let u = Self.hashPair(publicKey, serverPublic)
        let k = Self.hashPair(Self.N, Self.g)

        let gx = Self.g.power(x, modulus: Self.N)
        let term = (gx * k) % Self.N
        let diff = (serverPublic + Self.N - term) % Self.N
        let exponent = privateKey + (u * x)
        let shared = diff.power(exponent, modulus: Self.N)
        let K = Data(SHA256.hash(data: shared.serialize()))
        clientKey = SymmetricKey(data: K)

        let aData = publicKey.serialize()
        let gHash = Data(SHA256.hash(data: Self.g.paddedSerialize(to: 256)))
        let nHash = Data(SHA256.hash(data: Self.N.serialize()))
        let xorHash = zip(gHash, nHash).map { $0 ^ $1 }
        let hI = Data(SHA256.hash(data: Data(username.utf8)))
        var mInput = Data(xorHash)
        mInput.append(hI)
        mInput.append(salt)
        mInput.append(aData)
        mInput.append(rawB)
        mInput.append(K)
        let M = Data(SHA256.hash(data: mInput))

        var hamkInput = Data(aData)
        hamkInput.append(M)
        hamkInput.append(K)
        expectedHAMK = Data(SHA256.hash(data: hamkInput))
        return M
    }

    func verifyHAMK(_ hamk: Data) -> Bool {
        guard let expectedHAMK else { return false }
        return expectedHAMK == hamk
    }

    mutating func verifyNegProto(_ negProto: Data) -> Bool {
        guard let key = try? sessionKey(name: "HMAC key:") else { return false }
        let hash = Data(digest.finalize())
        let mac = HMAC<SHA256>.authenticationCode(
            for: hash, using: SymmetricKey(data: key)
        )
        return Data(mac) == negProto
    }

    func decryptCBC(_ ciphertext: Data) throws -> Data {
        let key = try sessionKey(name: "extra data key:")
        let ivFull = try sessionKey(name: "extra data iv:")
        let iv = Data(ivFull.prefix(16))
        return try Self.aesCBCDecrypt(ciphertext: ciphertext, key: key, iv: iv)
    }

    private func sessionKey(name: String) throws -> Data {
        guard let clientKey else { throw SRPError.handshakeFailed }
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data(name.utf8), using: clientKey
        )
        return Data(mac)
    }

    private static func hashPair(_ first: SRPBigUInt, _ second: SRPBigUInt) -> SRPBigUInt {
        var input = first.paddedSerialize(to: 256)
        input.append(second.paddedSerialize(to: 256))
        return SRPBigUInt(Data(SHA256.hash(data: input)))
    }

    // MARK: 加密原语

    static func pbkdf2SHA256(
        password: Data,
        salt: Data,
        iterations: Int,
        outputBytes: Int
    ) throws -> Data {
        // CommonCrypto 的 CCKeyDerivationPBKDF 密码参数是 const char*，用 Int8 数组传递。
        let passwordBytes = [Int8](password.map { Int8(bitPattern: $0) })
        let saltBytes = [UInt8](salt)
        var derived = [UInt8](repeating: 0, count: outputBytes)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            passwordBytes, passwordBytes.count,
            saltBytes, saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            UInt32(max(iterations, 1)),
            &derived, derived.count
        )
        guard status == kCCSuccess else { throw SRPError.cryptoFailed }
        return Data(derived)
    }

    static func aesCBCDecrypt(ciphertext: Data, key: Data, iv: Data) throws -> Data {
        let keyBytes = [UInt8](key)
        let ivBytes = [UInt8](iv)
        let input = [UInt8](ciphertext)
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var moved = 0
        let status = CCCrypt(
            CCOperation(kCCDecrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding),
            keyBytes, keyBytes.count,
            ivBytes,
            input, input.count,
            &output, output.count,
            &moved
        )
        guard status == kCCSuccess else { throw SRPError.cryptoFailed }
        return Data(output[0..<moved])
    }
}
