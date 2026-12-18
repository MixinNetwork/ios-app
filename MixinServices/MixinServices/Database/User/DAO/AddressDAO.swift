import Foundation
import GRDB

public final class AddressDAO: UserDatabaseDAO {
    
    public static let shared = AddressDAO()
    public static let addressDidChangeNotification = NSNotification.Name("one.mixin.services.AddressDAO.addressDidChange")
    
    private let addressItemSQL = """
        SELECT a.*, t.icon_url AS token_icon_url, c.icon_url AS token_chain_icon_url
        FROM addresses a
            LEFT JOIN tokens t ON a.asset_id = t.asset_id
            LEFT JOIN chains c ON t.chain_id = c.chain_id
        
    """
    
    public func getAddress(addressId: String) -> Address? {
        db.select(where: Address.column(of: .addressId) == addressId)
    }
    
    public func address(chainID: String, destination: String, tag: String) -> Address? {
        db.select(
            with: "SELECT * FROM addresses WHERE chain_id = ? AND destination = ? AND tag = ?",
            arguments: [chainID, destination, tag]
        )
    }
    
    public func getAddresses(chainId: String) -> [Address] {
        db.select(where: Address.column(of: .chainId) == chainId,
                  order: [Address.column(of: .updatedAt).desc])
    }
    
    public func addressItem(id: String) -> AddressItem? {
        db.select(with: addressItemSQL + "WHERE a.address_id = ?\nORDER BY a.updated_at DESC", arguments: [id])
    }
    
    public func addressItems() -> [AddressItem] {
        db.select(with: addressItemSQL + "ORDER BY a.last_used_at DESC, a.updated_at DESC")
    }
    
    public func label(chainID: String, address: String) -> String? {
        db.select(
            with: "SELECT label FROM addresses WHERE chain_id = ? AND destination = ?",
            arguments: [chainID, address]
        )
    }
    
    public func insertOrUpdateAddress(addresses: [Address]) {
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
        let didWrite = db.write { db in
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
        if didWrite {
            NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
        }
    }
    
    // Only increases, matches EVM destinations case-insensitively and tags exactly
    public func markAddressUsed(
        chainID: String,
        destination: String,
        tag: String,
        usedAt: Date,
    ) {
        let usedAt = usedAt.toUTCString()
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
        db.write { db in
            try db.execute(sql: sql, arguments: [usedAt, chainID, destination, tag, usedAt])
            if db.changesCount > 0 {
                db.afterNextTransaction { _ in
                    NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
                }
            }
        }
    }
    
    public func deleteAddress(addressId: String) {
        db.delete(Address.self, where: Address.column(of: .addressId) == addressId) { _ in
            NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
        }
    }
    
}
