import Foundation
import Security

final class Keychain: Sendable {
    
    static let shared = Keychain()
    
    private let keyEncryptedPIN = "encrypted_pin"
    private let authenticationService = "one.mixin.ios.authentication"
    
    private func getData(_ key: String) -> Data? {
        let query: [CFString: Any] = [kSecAttrService: authenticationService,
                                      kSecClass: kSecClassGenericPassword,
                                      kSecAttrAccount: key,
                                      kSecReturnData: kCFBooleanTrue!,
                                      kSecMatchLimit: kSecMatchLimitOne,
                                      kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]

        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
            return nil
        }

        return result as? Data
    }

    func encryptedPIN() -> String? {
        guard let data = getData(keyEncryptedPIN) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func storeEncryptedPIN(_ value: String) -> Bool {
        guard let data = value.data(using: .utf8) else {
            return false
        }
        return set(data, key: keyEncryptedPIN)
    }

    @discardableResult
    private func remove(_ key: String) -> Bool {
        let attributes = [kSecAttrService: authenticationService,
                          kSecClass: kSecClassGenericPassword,
                          kSecAttrAccount: key,
                          kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as CFDictionary
        return SecItemDelete(attributes) == errSecSuccess
    }

    @discardableResult
    func set(_ value: Data, key: String) -> Bool {
        let query: [CFString: Any] = [kSecAttrService: authenticationService,
                                           kSecClass: kSecClassGenericPassword,
                                           kSecAttrAccount: key,
                                           kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        switch SecItemCopyMatching(query as CFDictionary, nil) {
        case errSecSuccess:
            return SecItemUpdate(query as CFDictionary, [kSecValueData: value] as CFDictionary) == errSecSuccess
        case errSecItemNotFound:
            var attributes = query
            attributes[kSecValueData] = value
            return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        default:
            return false
        }
    }
    
}

extension Keychain {

    func clearPIN() {
        remove(keyEncryptedPIN)
    }

}
