import Foundation
import GRDB

public struct SignalSession: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "sessions"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let address: String
    public let device: Int32
    public let record: Data
    public let timestamp: TimeInterval
    
    public init(
        address: String,
        device: Int32,
        record: Data,
        timestamp: TimeInterval,
    ) {
        self.address = address
        self.device = device
        self.record = record
        self.timestamp = timestamp
    }
    
}
