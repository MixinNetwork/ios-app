import Foundation

struct AuthorizationRequest: Codable {
    
    let authorizationId: String
    let scopes: [String]
    let pin: String?
    
    enum CodingKeys: String, CodingKey {
        case authorizationId = "authorization_id"
        case scopes
        case pin = "pin_base64"
    }
    
    init(authorizationId: String, scopes: [String], pin: String?) {
        self.authorizationId = authorizationId
        self.scopes = scopes
        self.pin = pin
    }
    
}
