import Foundation
import GRDB

public struct ExpiredMessage: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "expired_messages"
    
    public var messageID: String
    public var expireIn: Int64
    public var expireAt: Int64?
    
    public init(
        messageID: String,
        expireIn: Int64,
        expireAt: Int64?,
    ) {
        self.messageID = messageID
        self.expireIn = expireIn
        if let expireAt {
            self.expireAt = expireAt
        } else if expireIn > 60 * 60 * 24 {
            // If a message is set to be expired after more than 24hrs, it will be deleted on time despite reading status
            let (end, overflow) = Int64(Date().timeIntervalSince1970).addingReportingOverflow(expireIn)
            self.expireAt = overflow ? .max : end
        }
    }
    
    public enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case expireIn = "expire_in"
        case expireAt = "expire_at"
    }
    
}
