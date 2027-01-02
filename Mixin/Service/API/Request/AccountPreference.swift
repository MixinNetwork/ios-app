import Foundation

enum AccountPreference: Sendable, Encodable {
    
    case receiveMessageSource(String)
    case acceptConversationSource(String)
    case acceptSearchSource(String)
    case currency(String)
    case transferNotification(currency: String, threshold: Double)
    case transferConfirmation(currency: String, threshold: Double)
    
    private enum CodingKeys: String, CodingKey {
        case receiveMessageSource = "receive_message_source"
        case acceptConversationSource = "accept_conversation_source"
        case acceptSearchSource = "accept_search_source"
        case currency = "fiat_currency"
        case transferNotification = "transfer_notification_threshold"
        case transferConfirmation = "transfer_confirmation_threshold"
    }
    
    func encode(to encoder: Encoder) throws {
        var body = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .receiveMessageSource(value):
            try body.encode(value, forKey: .receiveMessageSource)
        case let .acceptConversationSource(value):
            try body.encode(value, forKey: .acceptConversationSource)
        case let .acceptSearchSource(value):
            try body.encode(value, forKey: .acceptSearchSource)
        case let .currency(code):
            try body.encode(code, forKey: .currency)
        case let .transferNotification(code, threshold):
            try body.encode(code, forKey: .currency)
            try body.encode(threshold, forKey: .transferNotification)
        case let .transferConfirmation(code, threshold):
            try body.encode(code, forKey: .currency)
            try body.encode(threshold, forKey: .transferConfirmation)
        }
    }
    
}
