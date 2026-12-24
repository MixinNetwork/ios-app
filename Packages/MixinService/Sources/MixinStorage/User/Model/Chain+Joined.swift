import Foundation

extension Chain {
    
    enum JoinedCodingKeys: String, CodingKey {
        case chainID = "chain_id"
        case chainName = "chain_name"
        case chainSymbol = "chain_symbol"
        case chainIconURL = "chain_icon_url"
        case chainThreshold = "chain_threshold"
        case chainWithdrawalMemoPossibility = "chain_withdrawal_memo_possibility"
    }
    
    enum JoinedInitError: Error {
        case missingColumns
    }
    
    public init(joinedDecoder decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: JoinedCodingKeys.self)
        if let id = try? container.decodeIfPresent(String.self, forKey: .chainID),
           let name = try? container.decodeIfPresent(String.self, forKey: .chainName),
           let symbol = try? container.decodeIfPresent(String.self, forKey: .chainSymbol),
           let iconURL = try? container.decodeIfPresent(String.self, forKey: .chainIconURL),
           let threshold = try? container.decodeIfPresent(Int.self, forKey: .chainThreshold),
           let withdrawalMemoPossibility = try? container.decodeIfPresent(String.self, forKey: .chainWithdrawalMemoPossibility)
        {
            self.init(
                chainID: id,
                name: name,
                symbol: symbol,
                iconURL: iconURL,
                threshold: threshold,
                withdrawalMemoPossibility: withdrawalMemoPossibility,
            )
        } else {
            throw JoinedInitError.missingColumns
        }
    }
    
}
