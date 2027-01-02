import Foundation

struct TIPSigner: Decodable, Sendable {
    
    let identity: String
    let index: Int
    let api: String
    
}

extension TIPSigner: Equatable {
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.index == rhs.index
    }
    
}
