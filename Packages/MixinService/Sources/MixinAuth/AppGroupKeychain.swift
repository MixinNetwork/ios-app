import Foundation
import Security
import MixinFoundation

public struct AppGroupKeychain: Sendable {
    
    package enum Key: UInt8, Sendable, Equatable, Hashable, CaseIterable {
        
        // 0x00 is reserved for `DeviceIdentifierStore` (write-once, lock-free device ID).
        case sessionSecret = 0x01
        case pinToken = 0x02
        case ephemeralSeed = 0x03
        case encryptedTIPPriv = 0x04
        case encryptedSalt = 0x05
        case mnemonics = 0x06
        case encryptedImportedWalletMnemonics = 0x07
        case encryptedImportedWalletPrivateKeys = 0x08
        
        package var applicationTag: Data {
            Data([rawValue])
        }
        
    }
    
    private let accessGroup: String?
    private let lease: ExclusiveLease
    
    package init(accessGroup: String?, lease: ExclusiveLease) {
        self.accessGroup = accessGroup
        self.lease = lease
    }
    
    package func data(for key: Key) throws(AuthError) -> Data? {
        guard lease.isActive else {
            throw .sessionInactive
        }
        var query = baseQuery(for: key)
        query[kSecReturnData] = kCFBooleanTrue
        query[kSecMatchLimit] = kSecMatchLimitOne
        var value: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        switch status {
        case errSecSuccess:
            return value as? Data
        case errSecItemNotFound:
            return nil
        case errSecInteractionNotAllowed:
            throw .protectedDataUnavailable
        default:
            throw .keychainFailure(status)
        }
    }
    
    package func setData(_ data: Data, for key: Key) throws(AuthError) {
        guard lease.isActive else {
            throw .sessionInactive
        }
        let query = baseQuery(for: key)
        let updateAttributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var addQuery = query
            addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            addQuery[kSecValueData] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            switch addStatus {
            case errSecSuccess:
                return
            case errSecInteractionNotAllowed:
                throw .protectedDataUnavailable
            default:
                throw .keychainFailure(addStatus)
            }
        case errSecInteractionNotAllowed:
            throw .protectedDataUnavailable
        default:
            throw .keychainFailure(updateStatus)
        }
    }
    
    package func removeData(for key: Key) throws(AuthError) {
        guard lease.isActive else {
            throw .sessionInactive
        }
        let query = baseQuery(for: key)
        let status = SecItemDelete(query as CFDictionary)
        switch status {
        case errSecSuccess, errSecItemNotFound:
            return
        case errSecInteractionNotAllowed:
            throw .protectedDataUnavailable
        default:
            throw .keychainFailure(status)
        }
    }
    
    package func removeSessionItems() throws(AuthError) {
        guard lease.isActive else {
            throw .sessionInactive
        }
        // A session can be restored until its secret is removed. Keep it until the others are gone.
        for key in Key.allCases where key != .sessionSecret {
            try removeData(for: key)
        }
        try removeData(for: .sessionSecret)
    }
    
    private func baseQuery(for key: Key) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: key.applicationTag as NSData,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup] = accessGroup as NSString
        }
        return query
    }
    
}
