import Foundation
import MixinFoundation
import MixinClient

extension Web3Transaction {
    
    convenience init(
        rawTransaction: Web3RawTransaction,
        simulation: TransactionSimulation?,
        fee: Web3DisplayFee?,
        myAddress: String,
    ) {
        let nativeFee: String
        let sponsorFeeAssetID: String?
        let sponsorFeeAmount: String?
        if let fee {
            if fee.gasless {
                nativeFee = ""
                sponsorFeeAssetID = fee.token.assetID
                sponsorFeeAmount = fee.amount.formatted(
                    fee.token.canonicalFormatStyle
                )
            } else {
                nativeFee = fee.amount.formatted(
                    fee.token.canonicalFormatStyle
                )
                sponsorFeeAssetID = nil
                sponsorFeeAmount = nil
            }
        } else {
            nativeFee = ""
            sponsorFeeAssetID = nil
            sponsorFeeAmount = nil
        }
        
        var receiveChanges: [BalanceChange] = []
        var sendChanges: [BalanceChange] = []
        for change in simulation?.balanceChanges ?? [] {
            let amount = Decimal(string: change.amount, locale: .enUSPOSIX) ?? 0
            if amount < 0 {
                sendChanges.append(change)
            } else if amount > 0 {
                receiveChanges.append(change)
            } else {
                // zero amount as invalid
            }
        }
        
        let type: TransactionType
        if let approves = simulation?.approves, !approves.isEmpty {
            type = .approval
        } else {
            switch (sendChanges.isEmpty, receiveChanges.isEmpty) {
            case (true, true):
                type = .unknown
            case (true, false):
                type = .transferIn
            case (false, true):
                type = .transferOut
            case (false, false):
                type = .swap
            }
        }
        
        let senders: [Web3Transaction.Sender]?
        let receivers: [Web3Transaction.Receiver]?
        let approvals: [Web3Transaction.Approval]?
        switch type {
        case .transferIn:
            senders = nil
            receivers = receiveChanges.map { change in
                Web3Transaction.Receiver(
                    assetID: change.assetID,
                    absoluteAmountFrom: change.amount,
                    to: myAddress
                )
            }
            approvals = nil
        case .transferOut:
            senders = sendChanges.map { change in
                Web3Transaction.Sender(
                    assetID: change.assetID,
                    absoluteAmountFrom: change.amount,
                    from: myAddress
                )
            }
            receivers = nil
            approvals = nil
        case .swap:
            senders = sendChanges.map { change in
                Web3Transaction.Sender(
                    assetID: change.assetID,
                    absoluteAmountFrom: change.amount,
                    from: myAddress
                )
            }
            receivers = receiveChanges.map { change in
                Web3Transaction.Receiver(
                    assetID: change.assetID,
                    absoluteAmountFrom: change.amount,
                    to: myAddress
                )
            }
            approvals = nil
        case .approval:
            senders = sendChanges.map { change in
                Web3Transaction.Sender(
                    assetID: change.assetID,
                    absoluteAmountFrom: change.amount,
                    from: myAddress
                )
            }
            receivers = receiveChanges.map { change in
                Web3Transaction.Receiver(
                    assetID: change.assetID,
                    absoluteAmountFrom: change.amount,
                    to: myAddress
                )
            }
            approvals = simulation?.approves?.map { approve in
                switch approve.amount {
                case .unlimited:
                    Approval(
                        assetID: approve.assetID,
                        amount: "",
                        to: approve.spender,
                        approvalType: .unlimited
                    )
                case .limited(let value):
                    Approval(
                        assetID: approve.assetID,
                        amount: TokenAmountFormatter.string(from: value),
                        to: approve.spender,
                        approvalType: .other
                    )
                }
            }
        case .unknown:
            senders = nil
            receivers = nil
            approvals = nil
        }
        
        self.init(
            transactionHash: rawTransaction.hash,
            chainID: rawTransaction.chainID,
            address: rawTransaction.account,
            transactionType: .known(type),
            status: .pending,
            blockNumber: -1,
            fee: nativeFee,
            senders: senders,
            receivers: receivers,
            approvals: approvals,
            sendAssetID: sendChanges.first?.assetID,
            receiveAssetID: receiveChanges.first?.assetID,
            transactionAt: rawTransaction.createdAt,
            createdAt: rawTransaction.createdAt,
            updatedAt: rawTransaction.createdAt,
            level: Web3Reputation.Level.good.rawValue,
            sponsorFeeAssetID: sponsorFeeAssetID,
            sponsorFeeAmount: sponsorFeeAmount,
        )
    }
    
}
