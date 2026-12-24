import MixinFoundation

struct LightningPaymentResponse: Decodable, Sendable {
    
    struct Asset: Decodable, Sendable {
        let assetID: String
        
        enum CodingKeys: String, CodingKey {
            case assetID = "asset_id"
        }
    }
    
    let asset: Asset
    let status: UnknownableEnum<PaymentStatus>
    let amount: String
    let destination: String
    let minimum: String
    let maximum: String
}
