import Foundation

struct CircleConversationResponse: Sendable, Equatable, Decodable {
    
    let circleID: String
    let conversationID: String
    let userID: String?
    let createdAt: String
    
    private enum CodingKeys: String, CodingKey {
        case circleID = "circle_id"
        case conversationID = "conversation_id"
        case userID = "user_id"
        case createdAt = "created_at"
    }
    
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        circleID = try container.decode(String.self, forKey: .circleID)
        conversationID = try container.decode(String.self, forKey: .conversationID)
        userID = try container.decodeIfPresent(String.self, forKey: .userID)
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }
    
}
