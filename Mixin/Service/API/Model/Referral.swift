import Foundation
import MixinFoundation

struct Referral: Decodable {
    
    struct Code: Decodable {
        
        enum CodingKeys: String, CodingKey {
            case code = "code"
            case inviterPercent = "inviter_percent"
            case isDefault = "is_default"
        }
        
        let code: String
        let inviterPercent: String
        let isDefault: Bool
        
    }
    
    enum CodingKeys: String, CodingKey {
        case codes = "codes"
        case tradingCommissionRatio = "trading_commission_ratio"
        case membershipLevel = "membership_level"
        case expiredAt = "expired_at"
        case hasBeenInvited = "has_been_invited"
    }
    
    let codes: [Code]
    let tradingCommissionRatio: String
    let membershipLevel: String
    let expiredAt: String
    let hasBeenInvited: Bool
    
}

extension Referral {
    
    struct RebatingCode {
        let code: String
        let rebate: Decimal
    }
    
    var availableRebatingCode: RebatingCode? {
        guard let expiration = DateFormatter.iso8601Full.date(from: expiredAt),
              expiration.timeIntervalSinceNow > 0,
              let code = codes.first(where: \.isDefault)
        else {
            return nil
        }
        let inviterPercent = Decimal(string: code.inviterPercent, locale: .enUSPOSIX)
        let commissionRatio = Decimal(string: tradingCommissionRatio, locale: .enUSPOSIX)
        let rebate: Decimal = if let commissionRatio, let inviterPercent {
            commissionRatio * max(0, 1 - inviterPercent)
        } else {
            0
        }
        return RebatingCode(code: code.code, rebate: rebate)
    }
    
}
