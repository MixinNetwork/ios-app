import Foundation
import GRDB
import MixinStorage

struct InscriptionCollectionPreview {
    
    let collectionHash: String
    let name: String
    let iconURL: String
    let description: String?
    let inscriptionCount: Int
    let asset: String
    
    func replacing(name: String, description: String?) -> InscriptionCollectionPreview {
        InscriptionCollectionPreview(
            collectionHash: self.collectionHash,
            name: name,
            iconURL: self.iconURL,
            description: description,
            inscriptionCount: self.inscriptionCount,
            asset: self.asset
        )
    }
    
}

extension InscriptionCollectionPreview: Decodable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case collectionHash = "collection_hash"
        case name
        case iconURL = "icon_url"
        case description
        case inscriptionCount = "inscription_count"
        case asset
    }
    
}
