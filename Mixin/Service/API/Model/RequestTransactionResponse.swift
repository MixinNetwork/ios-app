import Foundation

struct RequestTransactionResponse: Sendable {
    
    let requestID: String
    let state: String
    let views: [String]
    
}

extension RequestTransactionResponse: Decodable {
    
    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case state
        case views
    }
    
}
