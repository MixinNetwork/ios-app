import Foundation
import MixinFoundation

class PaymentResponse: Decodable {
    
    let status: UnknownableEnum<PaymentStatus>
    
}
