import Foundation
import GRDB

public struct Circle: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "circles"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let circleID: String
    public var name: String
    public var createdAt: String
    
    public init(
        circleID: String,
        name: String,
        createdAt: String,
    ) {
        self.circleID = circleID
        self.name = name
        self.createdAt = createdAt
    }
    
    public enum CodingKeys: String, CodingKey {
        case circleID = "circle_id"
        case name
        case createdAt = "created_at"
    }
    
}
