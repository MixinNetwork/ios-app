import Foundation
import MixinStorage
import MixinTransport

struct OutgoingEncodeContext: Sendable {
    let message: Message
    let content: String
    let recipientID: String?
    let expireIn: Int64
    let deadline: ContinuousClock.Instant?
}

enum OutgoingEncodeOutcome: Sendable {
    case encoded(BlazeMessageParam)
    case fallbackToPlain(MessageCategory, checksum: String)
}

protocol OutgoingMessageEncoder: Sendable {
    var supportedCategories: [MessageCategory] { get }
    func encode(context: OutgoingEncodeContext) async throws -> OutgoingEncodeOutcome
}

struct OutgoingCategoryRegistry: Sendable {
    
    private let encodersByCategory: [MessageCategory: any OutgoingMessageEncoder]
    
    init(encoders: [any OutgoingMessageEncoder]) {
        var map: [MessageCategory: any OutgoingMessageEncoder] = [:]
        for encoder in encoders {
            for category in encoder.supportedCategories {
                map[category] = encoder
            }
        }
        self.encodersByCategory = map
    }
    
    func encoder(for rawCategory: String) -> (any OutgoingMessageEncoder)? {
        guard let category = MessageCategory(rawValue: rawCategory) else {
            return nil
        }
        return encodersByCategory[category]
    }
    
}
