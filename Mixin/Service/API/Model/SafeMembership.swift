import Foundation
import MixinClient

struct SafeMembership: Sendable, Decodable {
    
    enum Plan: String, Sendable, CaseIterable, Decodable, Comparable {
        
        case basic
        case standard
        case premium
        
        init(userMembershipPlan plan: User.Membership.Plan) {
            switch plan {
            case .advance:
                self = .basic
            case .elite:
                self = .standard
            case .prosperity:
                self = .premium
            }
        }
        
        static func < (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.basic, .standard), (.standard, .premium):
                true
            default:
                false
            }
        }
        
        static func > (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.standard, .basic), (.premium, .standard):
                true
            default:
                false
            }
        }
        
    }
    
    struct PlanDetail: Sendable, Decodable {
        
        enum CodingKeys: String, CodingKey {
            case plan = "plan"
            case accountQuota = "account_quota"
            case transactionQuota = "transaction_quota"
            case accountantsQuota = "accountants_quota"
            case membersQuota = "members_quota"
            case amount = "amount"
            case discountAmount = "amount_discount"
            case paymentAmount = "amount_payment"
            case appleSubscriptionID = "apple_subscription_id"
        }
        
        let plan: Plan
        let accountQuota: Int
        let transactionQuota: Int
        let accountantsQuota: Int
        let membersQuota: Int
        let amount: String
        let discountAmount: String
        let paymentAmount: String
        let appleSubscriptionID: String
        
        init(
            plan: Plan, accountQuota: Int, transactionQuota: Int,
            accountantsQuota: Int, membersQuota: Int,
            amount: String, discountAmount: String,
            paymentAmount: String, appleSubscriptionID: String
        ) {
            self.plan = plan
            self.accountQuota = accountQuota
            self.transactionQuota = transactionQuota
            self.accountantsQuota = accountantsQuota
            self.membersQuota = membersQuota
            self.amount = amount
            self.discountAmount = discountAmount
            self.paymentAmount = paymentAmount
            self.appleSubscriptionID = appleSubscriptionID
        }
        
    }
    
    struct Transaction: Sendable, Decodable {
        
        enum CodingKeys: String, CodingKey {
            case assetID = "asset_id"
            case fee = "fee"
            case recoveryFee = "recovery_fee"
        }
        
        let assetID: String
        let fee: Decimal
        let recoveryFee: Decimal
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.assetID = try container.decode(String.self, forKey: .assetID)
            self.fee = try container.decodeStringAsDecimal(forKey: .fee)
            self.recoveryFee = try container.decodeStringAsDecimal(forKey: .recoveryFee)
        }
        
    }
    
    let plans: [PlanDetail]
    let transaction: Transaction
    
}
