import Foundation
import Security

// MARK: - 本机机密存储（仅 Keychain；Apple ID 密码默认不落盘）
//
// 只有用户主动勾选「记住登录」时才把邮箱和密码写入 Keychain；
// 未勾选时密码只留在本次登录流程的内存里，登录完成/失败/取消即清空。
// 签名私钥（登录后生成的 RSA 私钥，不是 Apple ID 密码）也存 Keychain。
// 绝不把密码写进日志、JSON 或任意文件。

public protocol SecretStore {
    @discardableResult
    func save(_ data: Data, service: String, account: String) -> Bool
    func load(service: String, account: String) -> Data?
    func delete(service: String, account: String)
}

public struct KeychainSecretStore: SecretStore {
    public init() {}

    private func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    @discardableResult
    public func save(_ data: Data, service: String, account: String) -> Bool {
        let query = baseQuery(service: service, account: account)
        _ = SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        // 仅本机、首次解锁后可读，不随备份迁移到其他设备。
        attributes[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    public func load(service: String, account: String) -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    public func delete(service: String, account: String) {
        _ = SecItemDelete(baseQuery(service: service, account: account) as CFDictionary)
    }
}

/// 测试用内存实现：接口与 Keychain 一致，不碰系统 Keychain。
public final class InMemorySecretStore: SecretStore {
    private var values: [String: Data] = [:]
    public private(set) var saveCount = 0
    public private(set) var lastSavedAccount: String?

    public init() {}

    private func key(_ service: String, _ account: String) -> String {
        service + "|" + account
    }

    @discardableResult
    public func save(_ data: Data, service: String, account: String) -> Bool {
        values[key(service, account)] = data
        saveCount += 1
        lastSavedAccount = account
        return true
    }

    public func load(service: String, account: String) -> Data? {
        values[key(service, account)]
    }

    public func delete(service: String, account: String) {
        values.removeValue(forKey: key(service, account))
    }
}
