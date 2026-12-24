import Foundation

struct TIPSecretReadResponse: Decodable, Sendable {
    
    enum CodingKeys: String, CodingKey {
        case seedBase64 = "seed_base64"
    }
    
    let seedBase64: String
    
}
