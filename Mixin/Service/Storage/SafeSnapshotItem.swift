import Foundation
import GRDB
import MixinClient

struct SafeSnapshotItem: Decodable, FetchableRecord, Identifiable, Sendable, InscriptionContentProvider {
    
    enum JoinedQueryCodingKeys: String, CodingKey {
        case tokenSymbol = "token_symbol"
        case tokenUSDPrice = "token_price_usd"
        case tokenConfirmations = "token_confirmations"
        case opponentUserID = "opponent_user_id"
        case opponentFullname = "opponent_fullname"
        case opponentAvatarURL = "opponent_avatar_url"
        case inscriptionContentType = "inscription_content_type"
        case inscriptionContentURL = "inscription_content_url"
        case inscriptionCollectionIconURL = "inscription_collection_icon"
    }
    
    let snapshot: SafeSnapshot
    
    let tokenSymbol: String?
    let tokenUSDPrice: String?
    let tokenConfirmations: Int?
    
    let opponentUserID: String?
    let opponentFullname: String?
    let opponentAvatarURL: String?
    
    let inscriptionContentType: String?
    let inscriptionContentURL: String?
    let inscriptionCollectionIconURL: String?
    
    var id: String { snapshot.snapshotID }
    
    var decimalTokenUSDPrice: Decimal? {
        if let price = tokenUSDPrice {
            Decimal(string: price, locale: .enUSPOSIX)
        } else {
            nil
        }
    }
    
    init(from decoder: Decoder) throws {
        self.snapshot = try SafeSnapshot(from: decoder)
        let container = try decoder.container(keyedBy: JoinedQueryCodingKeys.self)
        
        self.tokenSymbol = try container.decodeIfPresent(String.self, forKey: .tokenSymbol)
        self.tokenUSDPrice = try container.decodeIfPresent(String.self, forKey: .tokenUSDPrice)
        self.tokenConfirmations = try container.decodeIfPresent(Int.self, forKey: .tokenConfirmations)
        
        self.opponentUserID = try container.decodeIfPresent(String.self, forKey: .opponentUserID)
        self.opponentFullname = try container.decodeIfPresent(String.self, forKey: .opponentFullname)
        self.opponentAvatarURL = try container.decodeIfPresent(String.self, forKey: .opponentAvatarURL)
        
        self.inscriptionContentType = try container.decodeIfPresent(String.self, forKey: .inscriptionContentType)
        self.inscriptionContentURL = try container.decodeIfPresent(String.self, forKey: .inscriptionContentURL)
        self.inscriptionCollectionIconURL = try container.decodeIfPresent(String.self, forKey: .inscriptionCollectionIconURL)
    }
    
}
