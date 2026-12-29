import GRDB
import MixinClient

extension UserStore {
    
    enum Addresses {
        static let didChangeNotification = Notification.Name("one.mixin.services.AddressDAO.addressDidChange")
    }
    
}

extension UserDatabaseExecutor {
    
    func withdrawalAddress(id: String) async throws(DatabaseFailure) -> Address? {
        try await read { db in
            try Address.fetchOne(db, sql: "SELECT * FROM addresses WHERE address_id = ?", arguments: [id])
        }
    }
    
    func withdrawalAddressItems() async throws(DatabaseFailure) -> [AddressItem] {
        try await read { db in
            try AddressItem.fetchAll(
                db,
                sql: """
                    SELECT a.*, t.icon_url AS token_icon_url, c.icon_url AS token_chain_icon_url
                    FROM addresses a
                        LEFT JOIN tokens t ON a.asset_id = t.asset_id
                        LEFT JOIN chains c ON t.chain_id = c.chain_id
                    ORDER BY a.last_used_at DESC, a.updated_at DESC
                    """,
            )
        }
    }
    
    func withdrawalAddresses(chainID: String) async throws(DatabaseFailure) -> [Address] {
        try await read { db in
            try Address.fetchAll(
                db,
                sql: "SELECT * FROM addresses WHERE chain_id = ? ORDER BY updated_at DESC",
                arguments: [chainID],
            )
        }
    }
    
    func withdrawalAddress(
        chainID: String,
        destination: String,
        tag: String,
    ) async throws(DatabaseFailure) -> Address? {
        try await read { db in
            try Address.fetchOne(
                db,
                sql: "SELECT * FROM addresses WHERE chain_id = ? AND destination = ? AND tag = ?",
                arguments: [chainID, destination, tag],
            )
        }
    }
    
    func saveWithdrawalAddresses(_ addresses: [Address]) async throws(DatabaseFailure) {
        guard !addresses.isEmpty else {
            return
        }
        // A label or fee change keeps the local date. A different recipient starts unused.
        let sql = """
        INSERT INTO addresses (address_id, type, chain_id, asset_id, destination, label, tag, fee, dust, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(address_id) DO UPDATE SET
            type = excluded.type,
            chain_id = excluded.chain_id,
            asset_id = excluded.asset_id,
            destination = excluded.destination,
            label = excluded.label,
            tag = excluded.tag,
            fee = excluded.fee,
            dust = excluded.dust,
            updated_at = excluded.updated_at,
            last_used_at = CASE
                WHEN chain_id = excluded.chain_id AND COALESCE(tag, '') = excluded.tag
                    AND (destination = excluded.destination OR (? AND destination = excluded.destination COLLATE NOCASE))
                THEN last_used_at
            END
        """
        try await write { db in
            for address in addresses {
                try db.execute(
                    sql: sql,
                    arguments: [
                        address.addressId, address.type, address.chainId, address.assetId,
                        address.destination, address.label, address.tag, address.fee, address.dust,
                        address.updatedAt, ChainID.evmChainIDs.contains(address.chainId),
                    ],
                )
            }
        }
        await MainActor.run {
            NotificationCenter.default.post(name: UserStore.Addresses.didChangeNotification, object: self)
        }
    }
    
    // Only increases, matches EVM destinations case-insensitively and tags exactly
    func markAddressUsed(
        chainID: String,
        destination: String,
        tag: String,
        usedAt: Date,
    ) async throws(DatabaseFailure) {
        let usedAtString = usedAt.rfc3339String()
        let destinationCondition = if ChainID.evmChainIDs.contains(chainID) {
            "destination = ? COLLATE NOCASE"
        } else {
            "destination = ?"
        }
        let sql = """
        UPDATE addresses SET last_used_at = ?
        WHERE chain_id = ? AND \(destinationCondition) AND COALESCE(tag, '') = ?
            AND (last_used_at IS NULL OR last_used_at < ?)
        """
        let didUpdate = try await write { db -> Bool in
            try db.execute(sql: sql, arguments: [usedAtString, chainID, destination, tag, usedAtString])
            return db.changesCount > 0
        }
        if didUpdate {
            await MainActor.run {
                NotificationCenter.default.post(name: UserStore.Addresses.didChangeNotification, object: self)
            }
        }
    }
    
    func deleteWithdrawalAddress(id: String) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(sql: "DELETE FROM addresses WHERE address_id = ?", arguments: [id])
        }
        await MainActor.run {
            NotificationCenter.default.post(name: UserStore.Addresses.didChangeNotification, object: self)
        }
    }
    
}
