import Foundation

enum RecentWalletSearch: Codable, Equatable, Sendable {
    
    case token(assetID: String)
    case earn(productionID: String)
    case collectible(inscriptionHash: String)
    
}
