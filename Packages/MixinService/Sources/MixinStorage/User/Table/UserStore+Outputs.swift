import Foundation
import GRDB

extension UserStore {
    
    public enum Outputs {
        
        public enum ConflictResolution: Sendable {
            case replaceIfNotSigned
            case replaceAll(asset: String?)
        }
        
        public enum ValidationError: Error {
            case unavailableInputs
        }
        
        public static let didSignOutputNotification = Notification.Name("one.mixin.service.OutputDAO.DidSign")
        public static let didInsertInscriptionOutputsNotification = Notification.Name("one.mixin.service.OutputDAO.DidInsertInscriptions")
        public static let outputIDsUserInfoKey = "o"
        
        public static func availableOutputs(
            asset: String,
            offset: Int,
            limit: Int,
            db: Database,
        ) throws -> [Output] {
            try Output.fetchAll(
                db,
                sql: """
                    SELECT * FROM outputs
                    WHERE state IN ('unspent', 'pending') AND asset = ? AND inscription_hash IS NULL
                    ORDER BY created_at ASC, rowid ASC LIMIT ? OFFSET ?
                    """,
                arguments: [asset, limit, offset],
            )
        }
        
    }
    
}

extension UserDatabaseExecutor {
    
    public func availableOutputs(asset: String, limit: Int) async throws(DatabaseFailure) -> [Output] {
        try await read { db in
            try UserStore.Outputs.availableOutputs(asset: asset, offset: 0, limit: limit, db: db)
        }
    }
    
    public func outputs(
        asset: String?,
        before outputID: String?,
        limit: Int,
    ) async throws(DatabaseFailure) -> [Output] {
        try await read { db in
            var sql: SQL = "SELECT * FROM outputs WHERE inscription_hash IS NULL"
            if let asset {
                sql.append(literal: " AND asset = \(asset)")
            }
            if let outputID {
                sql.append(literal: " AND rowid < (SELECT rowid FROM outputs WHERE output_id = \(outputID))")
            }
            sql.append(literal: " ORDER BY rowid DESC LIMIT \(limit)")
            return try Output.fetchAll(db, SQLRequest<Output>(literal: sql))
        }
    }
    
    public func missingOutputAssets(_ ids: Set<String>) async throws(DatabaseFailure) -> Set<String> {
        try await read { db in
            let known = try SQLRequest<String>(literal: """
                SELECT kernel_asset_id FROM tokens WHERE kernel_asset_id IN \(ids)
                """).fetchAll(db)
            return ids.subtracting(known)
        }
    }
    
    public func latestOutputSequence() async throws(DatabaseFailure) -> Int? {
        try await read { db in
            try Int.fetchOne(db, sql: "SELECT MAX(sequence) FROM outputs")
        }
    }
    
    public func insertOrReplace(
        outputs: [Output],
        onConflict resolution: UserStore.Outputs.ConflictResolution,
        alongsideTransaction work: @Sendable (Database) throws -> Void,
    ) async throws(DatabaseFailure) {
        let insertedInscriptions = try await write { db in
            let outputsToSave: [Output]
            switch resolution {
            case .replaceIfNotSigned:
                // A page can predate a local signature.
                let signed = try SQLRequest<String>(literal: """
                    SELECT output_id FROM outputs WHERE output_id IN \(outputs.map(\.id)) AND state = 'signed'
                    """).fetchSet(db)
                outputsToSave = outputs.filter { !signed.contains($0.id) }
            case .replaceAll(let asset):
                if let asset {
                    try db.execute(sql: "DELETE FROM outputs WHERE asset = ?", arguments: [asset])
                } else {
                    try db.execute(sql: "DELETE FROM outputs")
                }
                outputsToSave = outputs
            }
            for output in outputsToSave {
                try output.save(db)
            }
            try work(db)
            return outputsToSave.contains { $0.inscriptionHash != nil }
        }
        if insertedInscriptions {
            await MainActor.run {
                NotificationCenter.default.post(name: UserStore.Outputs.didInsertInscriptionOutputsNotification, object: self)
            }
        }
    }
    
    public func signOutputs(
        with ids: [String],
        alongsideTransaction change: @Sendable (Database) throws -> Void,
    ) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(literal: """
                UPDATE outputs SET state = 'signed'
                WHERE output_id IN \(ids) AND state IN ('unspent', 'pending')
                """)
            guard !ids.isEmpty, db.changesCount == ids.count else {
                throw UserStore.Outputs.ValidationError.unavailableInputs
            }
            try change(db)
        }
        await MainActor.run {
            NotificationCenter.default.post(
                name: UserStore.Outputs.didSignOutputNotification,
                object: self,
                userInfo: [UserStore.Outputs.outputIDsUserInfoKey: ids],
            )
        }
    }
    
}
