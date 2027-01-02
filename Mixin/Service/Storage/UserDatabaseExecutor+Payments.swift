import Foundation
import GRDB
import MixinClient
import MixinReporting

extension UserDatabaseExecutor {
    
    func recentTrace(
        assetID: String,
        amount: String,
        opponentID: String?,
        destination: String?,
        tag: String?,
        since: String,
    ) async throws(DatabaseFailure) -> Trace? {
        try await read { db in
            var sql: SQL = """
                SELECT * FROM traces
                WHERE asset_id = \(assetID) AND amount = \(amount) AND created_at >= \(since)
                """
            if let opponentID, !opponentID.isEmpty {
                sql.append(literal: " AND opponent_id = \(opponentID)")
            } else if let destination, !destination.isEmpty {
                sql.append(literal: " AND destination = \(destination)")
                if let tag, !tag.isEmpty {
                    sql.append(literal: " AND tag = \(tag)")
                }
            } else {
                return nil
            }
            sql.append(literal: " ORDER BY created_at DESC LIMIT 1")
            return try Trace.fetchOne(db, SQLRequest<Trace>(literal: sql))
        }
    }
    
    func saveTrace(_ trace: Trace, removingBefore cutoff: String) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(sql: "DELETE FROM traces WHERE created_at < ?", arguments: [cutoff])
            try trace.save(db)
        }
    }
    
    func updateTrace(id: String, snapshotID: String) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(
                sql: "UPDATE traces SET snapshot_id = ? WHERE trace_id = ?",
                arguments: [snapshotID, id],
            )
        }
    }
    
    func latestPaymentDate(receiverID: String) async throws(DatabaseFailure) -> String? {
        try await read { db in
            try String.fetchOne(
                db,
                sql: "SELECT created_at FROM raw_transactions WHERE receiver_id = ? ORDER BY created_at DESC, rowid DESC LIMIT 1",
                arguments: [receiverID],
            )
        }
    }
    
    func pendingPayment() async throws(DatabaseFailure) -> [RawTransaction] {
        try await read { db in
            guard let transaction = try RawTransaction.fetchOne(
                db,
                sql: """
                    SELECT * FROM raw_transactions WHERE state = 'unspent' AND type IN (?, ?)
                    ORDER BY created_at ASC, rowid ASC LIMIT 1
                    """,
                arguments: [RawTransaction.TransactionType.transfer.rawValue, RawTransaction.TransactionType.withdrawal.rawValue],
            ) else {
                return []
            }
            if transaction.type == RawTransaction.TransactionType.withdrawal.rawValue,
               let fee = try RawTransaction.fetchOne(
                   db,
                   sql: "SELECT * FROM raw_transactions WHERE request_id = ?",
                   arguments: [UUID.uniqueObjectIDString(transaction.requestID, "FEE")],
               ) {
                return [transaction, fee]
            }
            return [transaction]
        }
    }
    
    func markTransactionsSigned(requestIDs: [String]) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(literal: "UPDATE raw_transactions SET state = 'signed' WHERE request_id IN \(requestIDs)")
        }
    }
    
    func savePaymentSnapshots(_ snapshots: [SafeSnapshot], db: Database) throws {
        guard !snapshots.isEmpty else {
            return
        }
        for snapshot in snapshots {
            try snapshot.save(db)
            if let traceID = snapshot.traceID {
                try db.execute(
                    sql: "UPDATE traces SET snapshot_id = ? WHERE trace_id = ?",
                    arguments: [snapshot.snapshotID, traceID],
                )
            }
        }
        db.afterNextTransaction { [self] _ in
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: UserStore.SafeSnapshots.didSaveNotification,
                    object: self,
                    userInfo: [UserStore.SafeSnapshots.snapshotsUserInfoKey: snapshots],
                )
            }
        }
    }
    
}

extension MixinClient {
    
    nonisolated func insertTransferMessages(
        for snapshots: [SafeSnapshot],
        senderID: String,
        recipientID: String,
        inscriptionContent: String?,
        createdAt: String,
        db: Database,
        onNewConversation: @escaping @Sendable (String) -> Void,
    ) throws {
        guard !snapshots.isEmpty else {
            return
        }
        let conversationID = UUID.uniqueObjectIDString(sorting: [senderID, recipientID])
        try db.execute(
            sql: """
                INSERT INTO conversations(conversation_id, owner_id, category, status, created_at)
                VALUES (?, ?, 'CONTACT', 0, ?) ON CONFLICT(conversation_id) DO NOTHING
                """,
            arguments: [conversationID, recipientID, createdAt],
        )
        let needsCreation = db.changesCount > 0
        var messageIDs: [String] = []
        for snapshot in snapshots {
            let messageID = UUID().uuidString.lowercased()
            let category = snapshot.isInscription ? "SYSTEM_SAFE_INSCRIPTION" : "SYSTEM_SAFE_SNAPSHOT"
            try db.execute(
                sql: """
                    INSERT INTO messages(id, conversation_id, user_id, category, content, status, action, snapshot_id, created_at)
                    VALUES (?, ?, ?, ?, ?, 'DELIVERED', ?, ?, ?)
                    """,
                arguments: [
                    messageID, conversationID, senderID, category, inscriptionContent,
                    snapshot.type, snapshot.snapshotID, createdAt,
                ],
            )
            try db.execute(
                sql: """
                    UPDATE conversations SET last_message_id = ?, last_message_created_at = ?
                    WHERE conversation_id = ? AND (last_message_created_at IS NULL OR last_message_created_at <= ?)
                    """,
                arguments: [messageID, createdAt, conversationID, createdAt],
            )
            messageIDs.append(messageID)
        }
        db.afterNextTransaction { [self, messageIDs] _ in
            Task {
                await didInsertLocalMessages(ids: messageIDs, conversationID: conversationID)
            }
        }
        if needsCreation {
            db.afterNextTransaction { _ in
                onNewConversation(conversationID)
            }
        }
    }
    
}

extension SignedInSession {
    
    /// Marks already-broadcast raw transactions signed without failing the payment.
    /// Retries once on a mid-write lifecycle interruption (parking until access resumes),
    /// and submits `RecoverRawTransactionTask` if updating still fails.
    func markBroadcastTransactionsSigned(requestIDs: [String]) async {
        for attempt in 0..<2 {
            do {
                try await client.markTransactionsSigned(requestIDs: requestIDs)
                return
            } catch {
                if attempt == 0,
                   !Task.isCancelled,
                   !(error is CancellationError),
                   MixinClientError.isLifecycleInterruption(error)
                {
                    continue
                }
                if !MixinClientError.isLifecycleInterruption(error) {
                    ErrorReporting.report(error: error)
                }
                managedTasks.submit(RecoverRawTransactionTask())
                return
            }
        }
    }
    
}
