import Foundation
import Security

public struct DeviceIdentifierStore: Sendable {
    
    private static let applicationTag = Data([0x00])
    
    private let accessGroup: String
    
    public init(accessGroup: String) {
        self.accessGroup = accessGroup
    }
    
    /// Returns the persistent device identifier without requiring a process lock or `ExclusiveLease`.
    ///
    /// On a fresh device, inserts atomically via `SecItemAdd` and re-reads on `errSecDuplicateItem`
    /// so concurrent callers converge on the same identifier.
    /// Before first unlock, throws `AuthError.protectedDataUnavailable`.
    public func deviceID() throws(AuthError) -> String {
        if let data = try readData() {
            if let existing = String(data: data, encoding: .utf8), !existing.isEmpty {
                return existing
            } else {
                let generated = UUID().uuidString.lowercased()
                try updateData(Data(generated.utf8))
                return generated
            }
        } else {
            let generated = UUID().uuidString.lowercased()
            let encoded = Data(generated.utf8)
            var addQuery = baseQuery()
            addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            addQuery[kSecValueData] = encoded
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            switch addStatus {
            case errSecSuccess:
                return generated
            case errSecDuplicateItem:
                if let data = try readData() {
                    if let winner = String(data: data, encoding: .utf8), !winner.isEmpty {
                        return winner
                    } else {
                        try updateData(encoded)
                        return generated
                    }
                } else {
                    throw .keychainFailure(errSecItemNotFound)
                }
            case errSecInteractionNotAllowed:
                throw .protectedDataUnavailable
            default:
                throw .keychainFailure(addStatus)
            }
        }
    }
    
    private func readData() throws(AuthError) -> Data? {
        var query = baseQuery()
        query[kSecReturnData] = kCFBooleanTrue
        query[kSecMatchLimit] = kSecMatchLimitOne
        var value: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        switch status {
        case errSecSuccess:
            return (value as? Data) ?? Data()
        case errSecItemNotFound:
            return nil
        case errSecInteractionNotAllowed:
            throw .protectedDataUnavailable
        default:
            throw .keychainFailure(status)
        }
    }
    
    private func updateData(_ data: Data) throws(AuthError) {
        let query = baseQuery()
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecInteractionNotAllowed:
            throw .protectedDataUnavailable
        default:
            throw .keychainFailure(status)
        }
    }
    
    private func baseQuery() -> [CFString: Any] {
        [
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: Self.applicationTag as NSData,
            kSecAttrAccessGroup: accessGroup as NSString,
        ]
    }
    
}
