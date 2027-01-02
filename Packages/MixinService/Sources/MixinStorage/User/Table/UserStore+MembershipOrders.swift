import Foundation
import GRDB

extension UserDatabaseExecutor {
    
    public func membershipOrders(limit: Int?) async throws(DatabaseFailure) -> [MembershipOrder] {
        try await read { db in
            try MembershipOrder.fetchAll(
                db,
                sql: "SELECT * FROM membership_orders ORDER BY created_at DESC LIMIT ?",
                arguments: [limit ?? -1],
            )
        }
    }
    
    public func membershipOrder(id: UUID) async throws(DatabaseFailure) -> MembershipOrder? {
        try await read { db in
            try MembershipOrder.fetchOne(
                db,
                sql: "SELECT * FROM membership_orders WHERE order_id IN (?, ?, ?) LIMIT 1",
                arguments: [id, id.uuidString, id.uuidString.lowercased()],
            )
        }
    }
    
    public func lastPendingMembershipOrder() async throws(DatabaseFailure) -> MembershipOrder? {
        try await read { db in
            try MembershipOrder.fetchOne(db, sql: """
                SELECT * FROM membership_orders WHERE status = 'initial' ORDER BY created_at DESC LIMIT 1
                """)
        }
    }
    
    package func saveMembershipOrders(_ orders: [MembershipOrder]) async throws(DatabaseFailure) {
        try await write { db in
            for order in orders {
                // Older GRDB records may use a UUID blob or an uppercase string as their primary key.
                try db.execute(
                    sql: "DELETE FROM membership_orders WHERE order_id IN (?, ?)",
                    arguments: [order.orderID, order.orderID.uuidString],
                )
                try order.save(db)
            }
        }
    }
    
}
