import Foundation

struct AccountLog: Sendable, Codable {
    
    enum Category: Sendable {
        case incorrectPIN
        case all
    }
    
    let code: String
    let ipAddress: String
    let ipLocation: String
    let createdAt: String
    
    enum CodingKeys: String, CodingKey {
        case code = "code"
        case ipAddress = "ip_address"
        case ipLocation = "ip_location"
        case createdAt = "created_at"
    }
    
}
