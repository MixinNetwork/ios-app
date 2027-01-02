import Foundation
import GRDB

struct GroupInCommon {
    
    let conversationId: String
    let iconURL: String?
    let name: String
    let participantsCount: Int
    
}

extension GroupInCommon: Decodable, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case conversationId = "conversation_id"
        case iconURL = "icon_url"
        case name
        case participantsCount
    }
    
}
