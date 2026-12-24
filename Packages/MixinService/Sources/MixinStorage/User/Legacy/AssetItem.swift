import Foundation
import GRDB
import MixinFoundation

public final class AssetItem: Asset, @unchecked Sendable {
    
    public var chain: Chain?
    
    public init(asset: Asset, chain: Chain) {
        self.chain = chain
        super.init(
            assetId: asset.assetId,
            type: asset.type,
            symbol: asset.symbol,
            name: asset.name,
            iconUrl: asset.iconUrl,
            balance: asset.balance,
            destination: asset.destination,
            tag: asset.tag,
            priceBtc: asset.priceBtc,
            priceUsd: asset.priceUsd,
            changeUsd: asset.changeUsd,
            chainId: asset.chainId,
            confirmations: asset.confirmations,
            assetKey: asset.assetKey,
            reserve: asset.reserve,
            depositEntries: asset.depositEntries,
            withdrawalMemoPossibility: asset.withdrawalMemoPossibility,
        )
    }
    
    public required init(from decoder: Decoder) throws {
        try super.init(from: decoder)
        
        enum JoinQueryCodingKeys: String, CodingKey {
            case chainId
            case name = "chainName"
            case symbol = "chainSymbol"
            case iconUrl = "chainIconUrl"
            case threshold = "chainThreshold"
        }
        
        if let container = try? decoder.container(keyedBy: JoinQueryCodingKeys.self),
           let iconUrl = try? container.decodeIfPresent(String.self, forKey: .iconUrl),
           let name = try? container.decodeIfPresent(String.self, forKey: .name),
           let symbol = try? container.decodeIfPresent(String.self, forKey: .symbol),
           let chainId = try? container.decodeIfPresent(String.self, forKey: .chainId),
           let threshold = try? container.decodeIfPresent(Int.self, forKey: .threshold)
        {
            self.chain = Chain(
                chainID: chainId,
                name: name,
                symbol: symbol,
                iconURL: iconUrl,
                threshold: threshold,
                withdrawalMemoPossibility: self.withdrawalMemoPossibility ?? "",
            )
        } else {
            self.chain = nil
        }
    }
    
}
