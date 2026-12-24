import Foundation
import GRDB

extension SignalKeyStore {
    
    public func localIdentityKeyPair() throws(StorageError) -> SignalIdentityKeyPair? {
        guard let row = try store.readSync({ db in
            try Row.fetchOne(
                db,
                sql: "SELECT publicKey, privateKey FROM identities WHERE address = ?",
                arguments: [Self.localIdentityAddress],
            )
        }),
            let publicKey: Data = row["publicKey"],
            let privateKey: Data = row["privateKey"]
        else {
            return nil
        }
        return SignalIdentityKeyPair(
            publicKey: publicKey,
            privateKey: privateKey,
        )
    }
    
    public func localRegistrationID() throws(StorageError) -> UInt32? {
        guard let registrationID = try store.readSync({ db in
            try Int.fetchOne(
                db,
                sql: "SELECT registrationId FROM identities WHERE address = ?",
                arguments: [Self.localIdentityAddress],
            )
        }) else {
            return nil
        }
        guard let id = UInt32(exactly: registrationID) else {
            throw .queryFailed("Invalid local Signal registration ID")
        }
        return id
    }
    
    public func isTrustedIdentity(
        _ identityKey: Data,
        for address: SignalAddress,
        isSending: Bool,
    ) throws(StorageError) -> Bool {
        guard address.name != Self.localIdentityAddress, let localAccountID, !localAccountID.isEmpty else {
            return false
        }
        if address.name == localAccountID {
            return try self.identityKey(for: address.name) == identityKey
        }
        guard isSending, let existingKey = try self.identityKey(for: address.name) else {
            return true
        }
        return existingKey == identityKey
    }
    
    package func identityKey(for userID: String) throws(StorageError) -> Data? {
        guard userID != Self.localIdentityAddress else {
            throw .queryFailed("Reserved Signal identity address")
        }
        let identifier = userID == localAccountID ? Self.localIdentityAddress : userID
        return try store.readSync { db in
            try Data.fetchOne(
                db,
                sql: "SELECT publicKey FROM identities WHERE address = ?",
                arguments: [identifier],
            )
        }
    }
    
    @discardableResult
    public func saveIdentity(
        _ identityKey: Data,
        for address: SignalAddress,
    ) throws(StorageError) -> Bool {
        guard address.name != Self.localIdentityAddress else {
            throw .queryFailed("Reserved Signal identity address")
        }
        return try store.writeSync { db in
            let existingKey = try Data.fetchOne(
                db,
                sql: "SELECT publicKey FROM identities WHERE address = ?",
                arguments: [address.name],
            )
            let timestamp = Date().timeIntervalSince1970
            if let existingKey {
                guard existingKey != identityKey else {
                    return false
                }
                try db.execute(
                    sql: "UPDATE identities SET publicKey = ?, timestamp = ? WHERE address = ?",
                    arguments: [identityKey, timestamp, address.name],
                )
                return true
            } else {
                try db.execute(
                    sql: """
                    INSERT INTO identities (address, registrationId, publicKey, privateKey, nextPreKeyId, timestamp)
                    VALUES (?, NULL, ?, NULL, NULL, ?)
                    """,
                    arguments: [address.name, identityKey, timestamp],
                )
                return false
            }
        }
    }
    
    public func deleteIdentity(for address: String) throws(StorageError) {
        guard address != Self.localIdentityAddress else {
            throw .queryFailed("Reserved Signal identity address")
        }
        try store.writeSync { db in
            try db.execute(
                sql: "DELETE FROM identities WHERE address = ?",
                arguments: [address],
            )
        }
    }
    
}
