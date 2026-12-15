import Foundation
import Security

/// PLaMo API キーをキーチェーンに保存する。
/// iPhone では共有メニューの拡張 (YacoolShare) からも読めるよう、アプリと拡張で共有するグループに置く。
enum APIKeyStore {
    private static let service = "com.iga-network.yaku.plamo-api"
    private static let account = "default"
    #if os(iOS)
    /// アプリと拡張の entitlements の keychain-access-groups と同じ (先頭はチーム ID)
    static let sharedAccessGroup = "3DMS3A7V3B.com.iga-network.yaku.shared"
    #endif

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// 保存・削除に使う問い合わせ (iPhone では共有するグループを指定する)
    private static var sharedQuery: [String: Any] {
        var query = baseQuery
        #if os(iOS)
        query[kSecAttrAccessGroup as String] = sharedAccessGroup
        #endif
        return query
    }

    /// グループを指定せずに探す (アプリが使えるグループすべてから見つかる)
    static func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else { return nil }
        return key
    }

    struct SaveError: Error, LocalizedError {
        var status: OSStatus
        var errorDescription: String? { "API キーをキーチェーンに保存できませんでした (\(status))。" }
    }

    static func save(_ key: String) throws {
        let data = Data(key.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(sharedQuery as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = sharedQuery
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "Yacool PLaMo API key"
            #if os(iOS)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            #endif
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SaveError(status: status) }
    }

    static func delete() {
        // 共有するグループに移す前の古い項目も消す
        SecItemDelete(baseQuery as CFDictionary)
    }

    #if os(iOS)
    /// 共有するグループに入れる前に保存したキーを、グループへ移す (アプリの起動時に呼ぶ)。
    /// 先に共有するグループへ保存し、うまくいったときだけ古い項目を消す
    static func migrateToSharedGroup() {
        var shared = sharedQuery
        shared[kSecMatchLimit as String] = kSecMatchLimitOne
        guard SecItemCopyMatching(shared as CFDictionary, nil) == errSecItemNotFound else { return }
        var legacy = baseQuery
        legacy[kSecAttrAccessGroup as String] = legacyAccessGroup
        var query = legacy
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty,
              (try? save(key)) != nil else { return }
        SecItemDelete(legacy as CFDictionary)
    }

    /// 以前の保存先 (アプリだけのグループ)
    private static let legacyAccessGroup = "3DMS3A7V3B.com.iga-network.yaku"
    #endif
}
