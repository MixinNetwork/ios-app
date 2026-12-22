import Foundation

struct TIPWatchResponse: Decodable, Sendable {
    
    let counter: UInt64
    let genesis: String
    
}
