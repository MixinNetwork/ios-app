import Foundation
import GRDB

public struct Chain: DatabaseColumnConvertible, Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "chains"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let chainID: String
    public let name: String
    public let symbol: String
    public let iconURL: String
    public let threshold: Int
    public let withdrawalMemoPossibility: String
    
    public init(
        chainID: String,
        name: String,
        symbol: String,
        iconURL: String,
        threshold: Int,
        withdrawalMemoPossibility: String,
    ) {
        self.chainID = chainID
        self.name = name
        self.symbol = symbol
        self.iconURL = iconURL
        self.threshold = threshold
        self.withdrawalMemoPossibility = withdrawalMemoPossibility
    }
    
    public enum CodingKeys: String, CodingKey {
        case chainID = "chain_id"
        case name
        case symbol
        case iconURL = "icon_url"
        case threshold
        case withdrawalMemoPossibility = "withdrawal_memo_possibility"
    }
    
}
