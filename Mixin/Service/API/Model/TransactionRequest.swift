import Foundation

struct TransactionRequest: Sendable {
    
    let id: String
    let raw: String
    
    init(id: String, raw: String) {
        self.id = id
        self.raw = raw
    }
    
}

extension TransactionRequest: Encodable {
    
    enum CodingKeys: String, CodingKey {
        case id = "request_id"
        case raw
    }
    
}
