import Foundation
import GRDB
import MixinClient

extension Web3Store {
    
    struct Wallets: Sendable {
        
        let database: ManagedDatabaseExecutor
        
        func hasClassicWallet() async throws -> Bool {
            try await database.read { db in
                let value = try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM wallets WHERE category = ? LIMIT 1",
                    arguments: [Web3Wallet.Category.classic.rawValue],
                )
                return value == 1
            }
        }
        
        func hasWallet(chainID: String) async throws -> Bool {
            let sql = """
            SELECT 1
            FROM wallets w
                INNER JOIN addresses a ON w.wallet_id = a.wallet_id
            WHERE a.chain_id = ?
            LIMIT 1
            """
            return try await database.read { db in
                let value = try Int.fetchOne(db, sql: sql, arguments: [chainID])
                return value == 1
            }
        }
        
        func chainUnavailableWallets(chainID: String) async throws -> [Web3Wallet] {
            let sql = """
            SELECT w.*
            FROM wallets w
            WHERE w.category IN (?,?)
              AND NOT EXISTS (
                SELECT 1
                FROM addresses a
                WHERE a.wallet_id = w.wallet_id
                  AND a.chain_id = ?
              )
            """
            return try await database.read { db in
                try Web3Wallet.fetchAll(
                    db,
                    sql: sql,
                    arguments: [
                        Web3Wallet.Category.classic.rawValue,
                        Web3Wallet.Category.importedMnemonic.rawValue,
                        chainID,
                    ],
                )
            }
        }
        
        func selectedWallet(walletID: String?) async throws -> Web3Wallet? {
            try await database.read { db in
                if let walletID,
                   let wallet = try Web3Wallet.fetchOne(
                       db,
                       sql: "SELECT * FROM wallets WHERE wallet_id = ?",
                       arguments: [walletID],
                   )
                {
                    return wallet
                }
                return try Web3Wallet.fetchOne(
                    db,
                    sql: "SELECT * FROM wallets WHERE category = ?",
                    arguments: [Web3Wallet.Category.classic.rawValue],
                )
            }
        }
        
        func wallets() async throws -> [Web3Wallet] {
            try await database.read { db in
                try Web3Wallet.fetchAll(db, sql: "SELECT * FROM wallets")
            }
        }
        
        func walletIDs() async throws -> [String] {
            try await database.read { db in
                try String.fetchAll(db, sql: "SELECT wallet_id FROM wallets")
            }
        }
        
        func walletDigests() async throws -> [WalletDigest] {
            try await database.read { db in
                try Web3Wallet.fetchAll(db, sql: "SELECT * FROM wallets").map { wallet in
                    let hasLegacyAddress = try Bool.fetchOne(
                        db,
                        sql: "SELECT TRUE FROM addresses WHERE wallet_id = ? AND path IS NULL LIMIT 1",
                        arguments: [wallet.walletID],
                    ) ?? false
                    let tokenDigests = try TokenDigest.fetchAll(
                        db,
                        sql: Web3TokenDAO.SQL.tokenDigests,
                        arguments: [wallet.walletID],
                    )
                    let chainIDs = try String.fetchSet(
                        db,
                        sql: "SELECT DISTINCT chain_id FROM addresses WHERE wallet_id = ?",
                        arguments: [wallet.walletID],
                    )
                    return WalletDigest(
                        wallet: .common(wallet),
                        tokens: tokenDigests,
                        supportedChainIDs: chainIDs,
                        hasLegacyAddress: hasLegacyAddress,
                    )
                }
            }
        }
        
        func wallet(id: String) async throws -> Web3Wallet? {
            try await database.read { db in
                try Web3Wallet.fetchOne(
                    db,
                    sql: "SELECT * FROM wallets WHERE wallet_id = ?",
                    arguments: [id],
                )
            }
        }
        
        func wallet(destination: String) async throws -> Web3Wallet? {
            let sql = """
            SELECT w.*
            FROM wallets w
                INNER JOIN addresses a ON w.wallet_id = a.wallet_id
            WHERE a.destination = ? COLLATE NOCASE
            LIMIT 1
            """
            return try await database.read { db in
                try Web3Wallet.fetchOne(db, sql: sql, arguments: [destination])
            }
        }
        
        func walletNames(like template: String) async throws -> [String] {
            try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT name FROM wallets WHERE name LIKE ?",
                    arguments: [template],
                )
            }
        }
        
        // Key is address.destination, value is wallet.name
        func walletNames() async throws -> [String: String] {
            let sql = """
            SELECT w.name, a.destination
            FROM wallets w
                INNER JOIN addresses a ON w.wallet_id = a.wallet_id
            """
            return try await database.read { db in
                var names: [String: String] = [:]
                let rows = try Row.fetchCursor(db, sql: sql)
                while let row = try rows.next() {
                    guard let destination: String = row["destination"] else {
                        continue
                    }
                    names[destination] = row["name"]
                }
                return names
            }
        }
        
        func save(
            wallets: [Web3Wallet],
            addresses: [Web3Address],
        ) async throws {
            try await database.write { db in
                for wallet in wallets {
                    try wallet.save(db)
                }
                for address in addresses {
                    try address.save(db)
                }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Web3WalletDAO.walletsDidSaveNotification,
                    object: self,
                    userInfo: [Web3WalletDAO.UserInfoKey.wallets: wallets],
                )
            }
        }
        
        func deleteWallet(id: String) async throws {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM wallets WHERE wallet_id = ?",
                    arguments: [id],
                )
                let destinations = try String.fetchAll(
                    db,
                    sql: "DELETE FROM addresses WHERE wallet_id = ? RETURNING destination",
                    arguments: [id],
                )
                try Web3Store.Properties.deleteTransactionOffset(addresses: destinations, in: db)
                if !destinations.isEmpty {
                    try db.execute(literal: "DELETE FROM raw_transactions WHERE account IN \(destinations)")
                    try db.execute(literal: "DELETE FROM transactions WHERE address IN \(destinations)")
                    try db.execute(literal: "DELETE FROM outputs WHERE address IN \(destinations)")
                }
                try db.execute(sql: "DELETE FROM tokens WHERE wallet_id = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM tokens_extra WHERE wallet_id = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM orders WHERE wallet_id = ?", arguments: [id])
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Web3WalletDAO.walletsDidDeleteNotification,
                    object: self,
                    userInfo: [Web3WalletDAO.UserInfoKey.walletID: id],
                )
            }
        }
        
        func deleteWalletsAndAddresses() async throws {
            try await database.write { db in
                try db.execute(sql: "DELETE FROM wallets")
                try db.execute(sql: "DELETE FROM addresses")
            }
        }
        
    }
    
    struct SafeWallets: Sendable {
        
        let database: ManagedDatabaseExecutor
        
        func hasSafeWallet(chainID: String) async throws -> Bool {
            try await database.read { db in
                let value = try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM safe_wallets WHERE chain_id = ? LIMIT 1",
                    arguments: [chainID],
                )
                return value == 1
            }
        }
        
        func wallet(safeAddress: String) async throws -> SafeWallet? {
            try await database.read { db in
                try SafeWallet.fetchOne(
                    db,
                    sql: "SELECT * FROM safe_wallets WHERE address = ?",
                    arguments: [safeAddress],
                )
            }
        }
        
        func walletDigests() async throws -> [WalletDigest] {
            try await database.read { db in
                try SafeWallet.fetchAll(db, sql: "SELECT * FROM safe_wallets").map { wallet in
                    let tokenDigests = try TokenDigest.fetchAll(
                        db,
                        sql: Web3TokenDAO.SQL.tokenDigests,
                        arguments: [wallet.walletID],
                    )
                    return WalletDigest(
                        wallet: .safe(wallet),
                        tokens: tokenDigests,
                        supportedChainIDs: [wallet.chainID],
                        hasLegacyAddress: false,
                    )
                }
            }
        }
        
        func replace(
            wallets: [SafeWallet],
            tokens: [Web3Token],
        ) async throws {
            try await database.write { db in
                let walletIDs = try String.fetchAll(
                    db,
                    sql: "DELETE FROM safe_wallets RETURNING wallet_id",
                )
                if !walletIDs.isEmpty {
                    try db.execute(literal: "DELETE FROM tokens WHERE wallet_id IN \(walletIDs)")
                }
                for wallet in wallets {
                    try wallet.save(db)
                }
                for token in tokens {
                    try token.save(db)
                }
            }
        }
        
    }
    
    struct Addresses: Sendable {
        
        static let addressDidChangeNotification = Notification.Name("one.mixin.services.Web3AddressDAO.AddressDidChange")
        
        let database: ManagedDatabaseExecutor
        
        static func destination(
            walletID: String,
            chainID: String,
            in db: GRDB.Database,
        ) throws -> String? {
            try String.fetchOne(
                db,
                sql: "SELECT destination FROM addresses WHERE wallet_id = ? AND chain_id = ?",
                arguments: [walletID, chainID],
            )
        }
        
        func selectedWalletAddress(
            walletID: String?,
            chainID: String,
        ) async throws -> Web3Address? {
            try await database.read { db in
                if let walletID {
                    return try Web3Address.fetchOne(
                        db,
                        sql: """
                        SELECT a.*
                        FROM addresses a
                            INNER JOIN wallets w ON w.wallet_id = a.wallet_id
                        WHERE w.wallet_id = ? AND a.chain_id = ?
                        """,
                        arguments: [walletID, chainID],
                    )
                } else {
                    return try Web3Address.fetchOne(
                        db,
                        sql: """
                        SELECT a.*
                        FROM addresses a
                            INNER JOIN wallets w ON w.wallet_id = a.wallet_id
                        WHERE w.category = ? AND a.chain_id = ?
                        """,
                        arguments: [Web3Wallet.Category.classic.rawValue, chainID],
                    )
                }
            }
        }
        
        func addresses() async throws -> [Web3Address] {
            try await database.read { db in
                try Web3Address.fetchAll(db, sql: "SELECT * FROM addresses")
            }
        }
        
        func address(
            walletID: String,
            chainID: String,
        ) async throws -> Web3Address? {
            try await database.read { db in
                try Web3Address.fetchOne(
                    db,
                    sql: "SELECT * FROM addresses WHERE wallet_id = ? AND chain_id = ?",
                    arguments: [walletID, chainID],
                )
            }
        }
        
        func addresses(walletID: String) async throws -> [Web3Address] {
            try await database.read { db in
                try Web3Address.fetchAll(
                    db,
                    sql: "SELECT * FROM addresses WHERE wallet_id = ?",
                    arguments: [walletID],
                )
            }
        }
        
        func allDestinations() async throws -> Set<String> {
            try await database.read { db in
                try String.fetchSet(db, sql: "SELECT DISTINCT destination FROM addresses")
            }
        }
        
        func destinations(walletID: String) async throws -> Set<String> {
            try await database.read { db in
                try String.fetchSet(
                    db,
                    sql: "SELECT DISTINCT destination FROM addresses WHERE wallet_id = ?",
                    arguments: [walletID],
                )
            }
        }
        
        func chainIDs(walletID: String) async throws -> Set<String> {
            try await database.read { db in
                try String.fetchSet(
                    db,
                    sql: "SELECT DISTINCT chain_id FROM addresses WHERE wallet_id = ?",
                    arguments: [walletID],
                )
            }
        }
        
        func networks(walletID: String) async throws -> [Web3WalletNetwork] {
            let sql = """
            SELECT c.name, c.chain_id, c.icon_url, a.path, a.destination
            FROM addresses a
                INNER JOIN chains c ON a.chain_id = c.chain_id
            WHERE a.wallet_id = ?
            """
            return try await database.read { db in
                try Web3WalletNetwork.fetchAll(db, sql: sql, arguments: [walletID])
            }
        }
        
        func paths(walletCategory: Web3Wallet.Category) async throws -> [String] {
            let sql = """
            SELECT a.path
            FROM addresses a
                INNER JOIN wallets w ON w.wallet_id = a.wallet_id
            WHERE w.category = ? AND a.path IS NOT NULL
            """
            return try await database.read { db in
                try String.fetchAll(db, sql: sql, arguments: [walletCategory.rawValue])
            }
        }
        
        func firstWalletID(matching addresses: [String]) async throws -> String? {
            guard !addresses.isEmpty else {
                return nil
            }
            return try await database.read { db in
                for address in addresses {
                    if let walletID = try String.fetchOne(
                        db,
                        sql: "SELECT wallet_id FROM addresses WHERE destination = ?",
                        arguments: [address],
                    ) {
                        return walletID
                    }
                }
                return nil
            }
        }
        
        func save(addresses: [Web3Address]) async throws {
            guard !addresses.isEmpty else {
                return
            }
            try await database.write { db in
                for address in addresses {
                    try address.save(db)
                }
            }
            await MainActor.run {
                NotificationCenter.default.post(name: Self.addressDidChangeNotification, object: nil)
            }
        }
        
    }
    
}
