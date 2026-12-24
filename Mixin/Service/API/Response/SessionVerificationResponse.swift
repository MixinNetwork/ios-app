import Foundation

struct SessionVerificationResponse: Sendable, Equatable, Decodable {
    
    let id: String
    let hasEmergencyContact: Bool
    let deactivationRequestedAt: String?
    let deactivationEffectiveAt: String?
    
    private enum CodingKeys: String, CodingKey {
        case id
        case hasEmergencyContact = "has_emergency_contact"
        case deactivationRequestedAt = "deactivation_requested_at"
        case deactivationEffectiveAt = "deactivation_effective_at"
    }
    
}
