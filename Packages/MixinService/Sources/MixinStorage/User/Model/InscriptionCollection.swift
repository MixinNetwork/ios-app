import Foundation
import GRDB

public struct InscriptionCollection: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "inscription_collections"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let collectionHash: String
    public let supply: String
    public let unit: String
    public let symbol: String
    public let name: String
    public let iconURL: String
    public let createdAt: String
    public let updatedAt: String
    public let description: String?
    
    public init(
        collectionHash: String,
        supply: String,
        unit: String,
        symbol: String,
        name: String,
        iconURL: String,
        createdAt: String,
        updatedAt: String,
        description: String?,
    ) {
        self.collectionHash = collectionHash
        self.supply = supply
        self.unit = unit
        self.symbol = symbol
        self.name = name
        self.iconURL = iconURL
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.description = description
    }
    
    public enum CodingKeys: String, CodingKey {
        case collectionHash = "collection_hash"
        case supply
        case unit
        case symbol
        case name
        case iconURL = "icon_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case description
    }
    
}
