import Foundation
import MixinFoundation
import GRDB
import MixinClient

class Web3Transaction: Codable, Identifiable, @unchecked Sendable {
    
    enum CodingKeys: String, CodingKey {
        case transactionHash = "transaction_hash"
        case chainID = "chain_id"
        case address = "address"
        case transactionType = "transaction_type"
        case status = "status"
        case blockNumber = "block_number"
        case fee = "fee"
        case senders = "senders"
        case receivers = "receivers"
        case approvals = "approvals"
        case sendAssetID = "send_asset_id"
        case receiveAssetID = "receive_asset_id"
        case transactionAt = "transaction_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case level
        case sponsorFeeAssetID = "sponsor_fee_asset_id"
        case sponsorFeeAmount = "sponsor_fee_amount"
    }
    
    let transactionHash: String
    let chainID: String
    let address: String
    let transactionType: UnknownableEnum<TransactionType>
    let status: Status
    let blockNumber: Int
    let fee: String
    let senders: [Sender]?
    let receivers: [Receiver]?
    let approvals: [Approval]?
    let sendAssetID: String?
    let receiveAssetID: String?
    let transactionAt: String
    let createdAt: String
    let updatedAt: String
    let level: Int
    let sponsorFeeAssetID: String?
    let sponsorFeeAmount: String?
    
    var compactHash: String {
        TextTruncation.truncateMiddle(
            string: transactionHash,
            prefixCount: 8,
            suffixCount: 6
        )
    }
    
    var transferAssetID: String? {
        switch transactionType.knownCase {
        case .transferIn:
            receiveAssetID
        case .transferOut:
            sendAssetID
        default:
            nil
        }
    }
    
    // A simple transfer is a basic transaction of type `transfer_in` or `transfer_out`, involving exactly one asset change.
    var simpleTransfer: SimpleTransfer? {
        switch transactionType.knownCase {
        case .transferIn:
            if let senders, senders.count == 1, let sender = senders.first {
                SimpleTransfer(sender: sender)
            } else {
                nil
            }
        case .transferOut:
            if let receivers, receivers.count == 1, let receiver = receivers.first {
                SimpleTransfer(receiver: receiver)
            } else {
                nil
            }
        default:
            nil
        }
    }
    
    var assetChanges: [AssetChange] {
        let sendings: [AssetChange] = senders?.compactMap { sender in
            if let amount = Decimal(string: sender.amount, locale: .enUSPOSIX) {
                AssetChange(
                    assetID: sender.assetID,
                    amount: -abs(amount) // Required for historical records in database
                )
            } else {
                nil
            }
        } ?? []
        let receivings: [AssetChange] = receivers?.compactMap { receiver in
            if let amount = Decimal(string: receiver.amount, locale: .enUSPOSIX) {
                AssetChange(
                    assetID: receiver.assetID,
                    amount: abs(amount) // Required for historical records in database
                )
            } else {
                nil
            }
        } ?? []
        return switch transactionType.knownCase {
        case .transferIn:
            receivings
        case .transferOut:
            sendings
        case .swap, .approval, .unknown, .none:
            sendings + receivings
        }
    }
    
    var transactionAtDate: Date? { DateFormatter.iso8601Full.date(from: transactionAt) }
    
    var allAssetIDs: Set<String> {
        let senderIDs = senders?.map(\.assetID) ?? []
        let receiverIDs = receivers?.map(\.assetID) ?? []
        let approvalIDs = approvals?.map(\.assetID) ?? []
        return Set(senderIDs + receiverIDs + approvalIDs)
    }
    
    init(
        transactionHash: String, chainID: String, address: String,
        transactionType: UnknownableEnum<TransactionType>,
        status: Status, blockNumber: Int, fee: String,
        senders: [Sender]?, receivers: [Receiver]?, approvals: [Approval]?,
        sendAssetID: String?, receiveAssetID: String?,
        transactionAt: String, createdAt: String, updatedAt: String,
        level: Int, sponsorFeeAssetID: String?, sponsorFeeAmount: String?,
    ) {
        self.transactionHash = transactionHash
        self.chainID = chainID
        self.address = address
        self.transactionType = transactionType
        self.status = status
        self.blockNumber = blockNumber
        self.fee = fee
        self.senders = senders
        self.receivers = receivers
        self.approvals = approvals
        self.sendAssetID = sendAssetID
        self.receiveAssetID = receiveAssetID
        self.transactionAt = transactionAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.level = level
        self.sponsorFeeAssetID = sponsorFeeAssetID
        self.sponsorFeeAmount = sponsorFeeAmount
    }
    
    func matches(with another: Web3Transaction) -> Bool {
        self.transactionHash == another.transactionHash
        && self.chainID == another.chainID
        && self.address == another.address
    }
    
}

extension Web3Transaction: TableRecord, PersistableRecord, FetchableRecord {
    
    static let databaseTableName = "transactions"
    
}

extension Web3Transaction: MaliciousDistinguishable {
    
    var isMalicious: Bool {
        level <= Web3Reputation.Level.spam.rawValue
    }
    
}

extension Web3Transaction {
    
    enum Status: String, Codable {
        case pending
        case success
        case failed
        case notFound = "notfound"
    }
    
    enum TransactionType: String, Codable {
        case transferIn = "transfer_in"
        case transferOut = "transfer_out"
        case swap
        case approval
        case unknown
    }
    
    class Receiver: Codable {
        
        enum CodingKeys: String, CodingKey {
            case assetID = "asset_id"
            case amount = "amount"
            case to = "to"
        }
        
        let assetID: String
        let amount: String
        let to: String?
        
        init(
            assetID: String,
            absoluteAmountFrom amount: String,
            to: String?
        ) {
            self.assetID = assetID
            self.amount = if amount.hasPrefix("+") || amount.hasPrefix("-") {
                String(amount.dropFirst())
            } else {
                amount
            }
            self.to = to
        }
        
    }
    
    class Sender: Codable {
        
        enum CodingKeys: String, CodingKey {
            case assetID = "asset_id"
            case amount = "amount"
            case from = "from"
        }
        
        let assetID: String
        let amount: String
        let from: String?
        
        init(
            assetID: String,
            absoluteAmountFrom amount: String,
            from: String?
        ) {
            self.assetID = assetID
            self.amount = if amount.hasPrefix("+") || amount.hasPrefix("-") {
                String(amount.dropFirst())
            } else {
                amount
            }
            self.from = from
        }
        
    }
    
    class Approval: Codable {
        
        enum ApprovalType: String {
            case unlimited
            case other = "approval"
        }
        
        enum CodingKeys: String, CodingKey {
            case assetID = "asset_id"
            case amount = "amount"
            case to = "to"
            case approvalType = "approval_type"
        }
        
        let assetID: String
        let amount: String
        let to: String
        let approvalType: UnknownableEnum<ApprovalType>
        
        var decimalAmount: Decimal { Decimal(string: amount, locale: .enUSPOSIX) ?? 0 }
        var localizedAmount: String {
            CurrencyFormatter.localizedString(
                from: decimalAmount,
                format: .precision,
                sign: .never
            )
        }
        
        init(assetID: String, amount: String, to: String, approvalType: ApprovalType) {
            self.assetID = assetID
            self.amount = amount
            self.to = to
            self.approvalType = .known(approvalType)
        }
        
    }
    
}

extension Web3Transaction {
    
    enum DisplayType {
        case receive
        case send
        case swap
        case approval
        case pending
    }
    
    enum Order {
        case newest
        case oldest
    }
    
    struct Filter: CustomStringConvertible {
        
        // For array-type properties, when the value is empty,
        // it indicates that this filter should not be applied.
        
        var type: DisplayType?
        var tokens: [Web3TokenItem]
        var reputationOptions: Set<Web3Reputation.FilterOption>
        var addresses: [AddressItem]
        var startDate: Date?
        var endDate: Date?
        
        var description: String {
            "<Filter type: \(String(describing: type)), tokens: \(tokens.map(\.symbol)), reputation: \(reputationOptions), addresses: \(addresses.map(\.label)), startDate: \(String(describing: startDate)), endDate: \(String(describing: endDate))>"
        }
        
        init(
            type: DisplayType? = nil,
            tokens: [Web3TokenItem] = [],
            reputationOptions: Set<Web3Reputation.FilterOption> = [],
            addresses: [AddressItem] = [],
            startDate: Date? = nil,
            endDate: Date? = nil
        ) {
            self.type = type
            self.tokens = tokens
            self.reputationOptions = reputationOptions
            self.addresses = addresses
            self.startDate = startDate
            self.endDate = endDate
        }
        
    }
    
}

extension Web3Transaction {
    
    struct SimpleTransfer {
        
        let assetID: String
        let fromAddress: String?
        let toAddress: String?
        let directionalAmount: Decimal
        let localizedAmountString: String
        
        init?(receiver: Receiver) {
            guard !receiver.assetID.isEmpty else {
                return nil
            }
            guard let decimalAmount = Decimal(string: receiver.amount, locale: .enUSPOSIX) else {
                return nil
            }
            self.assetID = receiver.assetID
            self.fromAddress = nil
            self.toAddress = receiver.to
            self.directionalAmount = -decimalAmount
            self.localizedAmountString = CurrencyFormatter.localizedString(
                from: -decimalAmount,
                format: .precision,
                sign: .whenNotZero
            )
        }
        
        init?(sender: Sender) {
            guard !sender.assetID.isEmpty else {
                return nil
            }
            guard let decimalAmount = Decimal(string: sender.amount, locale: .enUSPOSIX) else {
                return nil
            }
            self.assetID = sender.assetID
            self.fromAddress = sender.from
            self.toAddress = nil
            self.directionalAmount = decimalAmount
            self.localizedAmountString = CurrencyFormatter.localizedString(
                from: decimalAmount,
                format: .precision,
                sign: .whenNotZero
            )
        }
        
    }
    
}

extension Web3Transaction {
    
    struct AssetChange {
        
        let assetID: String
        
        // Positive for incoming, negative for outgoing
        let amount: Decimal
        
    }
    
}
