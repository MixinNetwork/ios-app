import Foundation
import GRDB
import MixinClient

extension UserDatabaseExecutor {
    
    func trace(
        assetID: String,
        amount: String,
        opponentID: String?,
        destination: String?,
        tag: String?,
        createdAt: String,
    ) async throws -> Trace? {
        try await read { db in
            if let opponentID, !opponentID.isEmpty {
                try Trace.fetchOne(
                    db,
                    sql: """
                        SELECT * FROM traces
                        WHERE asset_id = ? AND amount = ? AND opponent_id = ? AND created_at >= ?
                        ORDER BY created_at DESC LIMIT 1
                    """,
                    arguments: [assetID, amount, opponentID, createdAt],
                )
            } else if let destination, !destination.isEmpty {
                if let tag, !tag.isEmpty {
                    try Trace.fetchOne(
                        db,
                        sql: """
                            SELECT * FROM traces
                            WHERE asset_id = ? AND amount = ? AND destination = ? AND tag = ? AND created_at >= ?
                            ORDER BY created_at DESC LIMIT 1
                        """,
                        arguments: [assetID, amount, destination, tag, createdAt],
                    )
                } else {
                    try Trace.fetchOne(
                        db,
                        sql: """
                            SELECT * FROM traces
                            WHERE asset_id = ? AND amount = ? AND destination = ? AND created_at >= ?
                            ORDER BY created_at DESC LIMIT 1
                        """,
                        arguments: [assetID, amount, destination, createdAt],
                    )
                }
            } else {
                nil
            }
        }
    }
    
    func trace(id: String) async throws -> Trace? {
        try await read { db in
            try Trace.fetchOne(db, sql: "SELECT * FROM traces WHERE trace_id = ?", arguments: [id])
        }
    }
    
    func deleteTrace(id: String) async throws {
        try await write { db in
            try db.execute(sql: "DELETE FROM traces WHERE trace_id = ?", arguments: [id])
        }
    }
    
    func saveTrace(_ trace: Trace) async throws {
        let cutoff = Date().addingTimeInterval(-6 * .hour).rfc3339String()
        try await write { db in
            try db.execute(sql: "DELETE FROM traces WHERE created_at < ?", arguments: [cutoff])
            try trace.save(db)
        }
    }
    
    func updateTraceSnapshot(traceID: String, snapshotID: String) async throws {
        try await write { db in
            try db.execute(
                sql: "UPDATE traces SET snapshot_id = ? WHERE trace_id = ?",
                arguments: [snapshotID, traceID],
            )
        }
    }
    
}
