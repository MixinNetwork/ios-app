import Foundation
import GRDB
import MixinFoundation

public struct Inscription: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "inscription_items"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let inscriptionHash: String
    public let collectionHash: String
    public let sequence: UInt64
    public let contentType: String
    public let contentURL: String
    public let occupiedBy: String?
    public let occupiedAt: String?
    public let createdAt: String
    public let updatedAt: String
    public let traits: String?
    public let owner: String?
    
    public init(
        inscriptionHash: String,
        collectionHash: String,
        sequence: UInt64,
        contentType: String,
        contentURL: String,
        occupiedBy: String?,
        occupiedAt: String?,
        createdAt: String,
        updatedAt: String,
        traits: String?,
        owner: String?,
    ) {
        self.inscriptionHash = inscriptionHash
        self.collectionHash = collectionHash
        self.sequence = sequence
        self.contentType = contentType
        self.contentURL = contentURL
        self.occupiedBy = occupiedBy
        self.occupiedAt = occupiedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.traits = traits
        self.owner = owner
    }
    
    public enum CodingKeys: String, CodingKey {
        case inscriptionHash = "inscription_hash"
        case collectionHash = "collection_hash"
        case sequence
        case contentType = "content_type"
        case contentURL = "content_url"
        case occupiedBy = "occupied_by"
        case occupiedAt = "occupied_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case traits
        case owner
    }
    
}

extension Inscription {
    
    public static func isHashValid(_ hash: String) -> Bool {
        if let data = Data(hexEncodedString: hash) {
            return data.count == 32
        } else {
            return false
        }
    }
    
}
