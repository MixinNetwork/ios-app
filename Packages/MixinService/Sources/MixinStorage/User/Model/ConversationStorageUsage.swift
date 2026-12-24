import Foundation
import GRDB

public struct ConversationStorageUsage: Sendable, Decodable, FetchableRecord {
    
    public let conversationID: String
    public let ownerID: String?
    public let category: String?
    public let name: String?
    public let iconURL: String?
    
    public let ownerIdentityNumber: String
    public let ownerFullName: String?
    public let ownerAvatarURL: String?
    public let ownerIsVerified: Bool?
    public let ownerAppID: String?
    public let ownerMembership: User.Membership?
    
    public let mediaSize: Int64?
    
    public func getConversationName() -> String {
        guard category == "CONTACT" else {
            return name ?? ""
        }
        return ownerFullName ?? ""
    }
    
}
