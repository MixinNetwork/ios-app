import Foundation
import GRDB

public final class RawTransactionDAO: UserDatabaseDAO {
    
    public static let shared = RawTransactionDAO()
        
    public func unspentRawTransactionCount(types: Set<RawTransaction.TransactionType>) -> Int {
        let types = types.map({ "\($0.rawValue)" }).joined(separator: ",")
        let count: Int? = db.select(with: "SELECT count(1) FROM raw_transactions WHERE state = 'unspent' AND type IN (\(types))")
        return count ?? 0
    }
    
    public func firstUnspentRawTransaction(types: Set<RawTransaction.TransactionType>) -> RawTransaction? {
        let types = types.map({ "\($0.rawValue)" }).joined(separator: ",")
        return db.select(with: "SELECT * FROM raw_transactions WHERE state = 'unspent' AND type IN (\(types)) ORDER BY created_at ASC, rowid ASC LIMIT 1")
    }
    
    public func latestCreatedAt(receiverID: String) -> String? {
        db.select(with: "SELECT created_at FROM raw_transactions WHERE receiver_id = ? ORDER BY created_at DESC, rowid DESC LIMIT 1", arguments: [receiverID])
    }
    
    public func rawTransaction(with requestID: String) -> RawTransaction? {
        db.select(with: "SELECT * FROM raw_transactions WHERE request_id = ?", arguments: [requestID])
    }
    
    public func signRawTransactions(requestIDs: any Sequence<String>) {
        let ids = Array(requestIDs)
        guard !ids.isEmpty else {
            return
        }
        let now = Date()
        db.write { db in
            let query: GRDB.SQL = """
            UPDATE raw_transactions
            SET state = \(RawTransaction.State.signed.rawValue)
            WHERE request_id IN \(ids)
            """
            let (sql, arguments) = try query.build(db)
            try db.execute(sql: sql, arguments: arguments)
            try AddressDAO.shared.markWithdrawalAddressesUsed(requestIDs: ids, usedAt: now, db: db)
        }
    }
    
    public func deleteAll() {
        db.execute(sql: "DELETE FROM raw_transactions")
    }
    
}
