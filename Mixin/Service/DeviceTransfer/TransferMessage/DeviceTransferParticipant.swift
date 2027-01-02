import Foundation
import MixinClient

struct DeviceTransferParticipant {
    
    let conversationId: String
    let userId: String
    let role: String
    let createdAt: String
    
    init(participant: Participant) {
        conversationId = participant.conversationID
        userId = participant.userID
        role = participant.role
        createdAt = participant.createdAt
    }
    
    func toParticipant() -> Participant {
        Participant(
            conversationID: conversationId,
            userID: userId,
            role: role,
            status: ParticipantStatus.start.rawValue,
            createdAt: createdAt,
        )
    }
    
}

extension DeviceTransferParticipant: DeviceTransferRecord {
    
    enum CodingKeys: String, CodingKey {
        case conversationId = "conversation_id"
        case userId = "user_id"
        case role
        case createdAt = "created_at"
    }
    
}
