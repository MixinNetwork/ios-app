import Foundation

struct RawTransactionRequest: Encodable {
    
    enum CodingKeys: String, CodingKey {
        case assetId = "asset_id"
        case opponentMultisig = "opponent_multisig"
        case amount
        case pin = "pin_base64"
        case traceId = "trace_id"
        case memo
    }
    
    let assetId: String
    let opponentMultisig: OpponentMultisig
    let amount: String
    var pin: String
    let traceId: String
    let memo: String
    
    init(assetId: String, opponentMultisig: OpponentMultisig, amount: String, pin: String, traceId: String, memo: String) {
        self.assetId = assetId
        self.opponentMultisig = opponentMultisig
        self.amount = AmountFormatter.formattedAmount(amount)
        self.pin = pin
        self.traceId = traceId
        self.memo = memo
    }
    
}

struct OpponentMultisig: Encodable {
    
    let receivers: [String]
    let threshold: Int
    
    init(receivers: [String], threshold: Int) {
        self.receivers = receivers
        self.threshold = threshold
    }
    
}
