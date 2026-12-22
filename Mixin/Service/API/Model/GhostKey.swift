import Foundation

struct GhostKey: Decodable, Sendable {
    
    let type: String
    let mask: String
    let keys: [String]
    
}
