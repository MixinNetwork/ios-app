import Foundation
import MixinClient

struct MobileNumberLoginContext {
    
    let client: OnboardingClient
    let phoneNumber: String
    let displayPhoneNumber: String
    let deactivation: Deactivation?
    
    var verificationID: String
    var hasEmergencyContact: Bool
    
}
