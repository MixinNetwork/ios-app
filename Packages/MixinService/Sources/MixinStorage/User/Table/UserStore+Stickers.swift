import Foundation
import GRDB

private let itemSQL = """
    SELECT s.sticker_id, s.name, s.asset_url, s.asset_type, s.asset_width, s.asset_height,
           s.last_used_at, a.category, COALESCE(a.added, 0) AS added, a.album_id
    FROM stickers s
    LEFT JOIN sticker_relationships r ON s.sticker_id = r.sticker_id
    LEFT JOIN albums a ON r.album_id = a.album_id
    """

extension UserStore {
    
    public typealias Stickers = StickersTable<UserStore>
    
    public struct StickersTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func stickerExists(id stickerID: String) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM stickers WHERE sticker_id = ? LIMIT 1",
                    arguments: [stickerID],
                ) != nil
            }
        }
        
        package func stickerExists(id stickerID: String) throws(StorageError) -> Bool where Executor == UserStore {
            try database.readSync { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM stickers WHERE sticker_id = ? LIMIT 1",
                    arguments: [stickerID],
                ) != nil
            }
        }
        
        public func save(_ sticker: Sticker) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try sticker.save(db)
            }
        }
        
        public func upsertPreservingLastUseAt(_ sticker: Sticker) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try Self.upsert(sticker, in: db)
            }
        }
        
        private static func upsert(_ sticker: Sticker, in db: Database) throws {
            try db.execute(
                sql: """
                INSERT INTO stickers (
                    sticker_id, name, asset_url, asset_type, asset_width, asset_height, last_used_at, album_id
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(sticker_id) DO UPDATE SET
                    name = excluded.name,
                    asset_url = excluded.asset_url,
                    asset_type = excluded.asset_type,
                    asset_width = excluded.asset_width,
                    asset_height = excluded.asset_height,
                    album_id = excluded.album_id
                """,
                arguments: [
                    sticker.stickerID,
                    sticker.name,
                    sticker.assetURL,
                    sticker.assetType,
                    sticker.assetWidth,
                    sticker.assetHeight,
                    sticker.lastUseAt,
                    sticker.albumID,
                ],
            )
        }
        public func fetch(id stickerID: String) async throws(Executor.DatabaseFailure) -> Sticker? {
            try await database.read { db in
                try Sticker.fetchOne(
                    db,
                    sql: "SELECT * FROM stickers WHERE sticker_id = ? LIMIT 1",
                    arguments: [stickerID],
                )
            }
        }
        
        public func albums() async throws(Executor.DatabaseFailure) -> [StickerAlbum] {
            try await database.read { db in
                try StickerAlbum.fetchAll(db, sql: "SELECT * FROM albums")
            }
        }
        
        public func item(id: String) async throws(Executor.DatabaseFailure) -> StickerItem? {
            try await database.read { db in
                try StickerItem.fetchOne(
                    db,
                    sql: itemSQL + " WHERE s.sticker_id = ? ORDER BY a.added DESC LIMIT 1",
                    arguments: [id],
                )
            }
        }
        
        public func systemAlbum(stickerID: String) async throws(Executor.DatabaseFailure) -> StickerAlbum? {
            try await database.read { db in
                try StickerAlbum.fetchOne(
                    db,
                    sql: """
                    SELECT a.* FROM albums a JOIN sticker_relationships r ON a.album_id = r.album_id
                    WHERE r.sticker_id = ? AND a.category = 'SYSTEM' LIMIT 1
                    """,
                    arguments: [stickerID],
                )
            }
        }
        
        public func items(albumIDs: [String]) async throws(Executor.DatabaseFailure) -> [String: [StickerItem]] {
            guard !albumIDs.isEmpty else {
                return [:]
            }
            let keys = Array(repeating: "?", count: albumIDs.count).joined(separator: ",")
            return try await database.read { db in
                let rows = try StickerItem.fetchAll(
                    db,
                    sql: itemSQL + " WHERE a.album_id IN (\(keys)) ORDER BY r.created_at DESC",
                    arguments: StatementArguments(albumIDs),
                )
                return Dictionary(grouping: rows) { $0.albumID ?? "" }
            }
        }
        
        public func favorites() async throws(Executor.DatabaseFailure) -> [StickerItem] {
            try await database.read { db in
                try StickerItem.fetchAll(
                    db,
                    sql: itemSQL + " WHERE a.category = 'PERSONAL' ORDER BY r.created_at DESC",
                )
            }
        }
        
        public func recent(limit: Int) async throws(Executor.DatabaseFailure) -> [StickerItem] {
            try await database.read { db in
                try StickerItem.fetchAll(
                    db,
                    sql: itemSQL + """
                     WHERE s.last_used_at IS NOT NULL AND a.album_id IS NOT NULL
                     GROUP BY s.sticker_id ORDER BY s.last_used_at DESC LIMIT ?
                    """,
                    arguments: [limit],
                )
            }
        }
        
        public func markUsed(id: String, at date: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(sql: "UPDATE stickers SET last_used_at = ? WHERE sticker_id = ?", arguments: [date, id])
            }
        }
        
        @discardableResult
        public func save(
            album: StickerAlbum,
            stickers: [(sticker: Sticker, createdAt: String)],
        ) async throws(Executor.DatabaseFailure) -> StickerAlbum {
            try await database.write { db in
                var updated = album
                if let existing = try StickerAlbum.fetchOne(db, key: album.albumID), existing.isAdded {
                    updated.isAdded = true
                    updated.orderedAt = existing.orderedAt
                }
                try updated.save(db)
                for (sticker, createdAt) in stickers {
                    try Self.upsert(sticker, in: db)
                    try db.execute(
                        sql: "INSERT OR REPLACE INTO sticker_relationships (album_id, sticker_id, created_at) VALUES (?, ?, ?)",
                        arguments: [album.albumID, sticker.stickerID, createdAt],
                    )
                }
                return updated
            }
        }
        
        public func removeFavorites(ids: [String]) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                for id in ids {
                    try db.execute(
                        sql: """
                        DELETE FROM sticker_relationships WHERE sticker_id = ?
                        AND album_id IN (SELECT album_id FROM albums WHERE category = 'PERSONAL')
                        """,
                        arguments: [id],
                    )
                }
            }
        }
        
        public func setAdded(_ added: Bool, albumID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE albums SET added = ?,
                    ordered_at = CASE WHEN ? THEN (SELECT COALESCE(MAX(ordered_at) + 1, 0) FROM albums) ELSE 0 END
                    WHERE album_id = ?
                    """,
                    arguments: [added, added, albumID],
                )
            }
        }
        
        public func reorder(albumIDs: [String]) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                for (index, id) in albumIDs.reversed().enumerated() {
                    try db.execute(sql: "UPDATE albums SET ordered_at = ? WHERE album_id = ?", arguments: [index, id])
                }
            }
        }
        
    }
    
}
