import Foundation
import MixinClient

enum Web3AddressValidator {
    
    enum Web3TransferValidationResult {
        case address(address: String, label: AddressLabel?)
        case insufficientBalance(
            transferring: BalanceRequirement,
            fee: BalanceRequirement,
            toAddress: String,
            toAddressLabel: AddressLabel?,
        )
        case rentExemptionFailed(Solana.RentExemptionFailedReason)
        case transfer(operation: Web3TransferOperation, toAddressLabel: AddressLabel?)
    }
    
    enum ValidationError: Error, LocalizedError {
        
        case invalidFormat
        case unknownAssetKey
        case mismatchedDestination
        case mismatchedTag
        
        var errorDescription: String? {
            switch self {
            case .invalidFormat:
                R.string.localizable.invalid_payment_link()
            case .unknownAssetKey:
                R.string.localizable.insufficient_balance()
            case .mismatchedDestination, .mismatchedTag:
                R.string.localizable.invalid_address()
            }
        }
        
    }
    
    static func validate(
        session: SignedInSession,
        string: String,
        payment: Web3SendingTokenPayment,
        onSuccess: @escaping @MainActor (Web3TransferValidationResult) -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) {
        Task {
            do {
                let walletID = payment.wallet.walletID
                
                // Web3 wallet don’t support Bitcoin at the moment, so there’s no need to check if the link is for Lightning.
                let link = try ExternalTransfer(string: string)
                guard payment.chain.chainID == link.chainID else {
                    throw ValidationError.invalidFormat
                }
                let chain = payment.chain
                
                let linkToken: Web3TokenItem
                switch link.tokenID {
                case .assetID(let id):
                    if let localToken = try await session.web3Store.tokens.token(walletID: walletID, assetID: id) {
                        linkToken = localToken
                    } else {
                        guard let address = try await session.web3Store.addresses.address(walletID: walletID, chainID: link.chainID) else {
                            throw ValidationError.invalidFormat
                        }
                        let remoteToken = try await session.route.web3.asset(assetID: id, address: address.destination)
                        try await session.web3Store.tokens.save(tokens: [remoteToken], zeroOutOthers: false)
                        let chain = try await session.client.chains.fetch(id: remoteToken.chainID)
                        linkToken = Web3TokenItem(token: remoteToken, hidden: false, chain: chain)
                    }
                case .assetKey(let key):
                    if let localToken = try await session.web3Store.tokens.token(walletID: walletID, assetKey: key) {
                        linkToken = localToken
                    } else {
                        throw ValidationError.unknownAssetKey
                    }
                }
                
                let amount = try await link.decimalAmount {
                    // Since the amount is decoded from the link, it should be calculated using the token specified in the link.
                    Int(linkToken.precision)
                }
                if let amount, amount > 0 {
                    if linkToken.assetID != payment.token.assetID {
                        throw ValidationError.invalidFormat
                    }
                    let token = linkToken
                    let (address, label) = try await validate(
                        session: session,
                        chainID: link.chainID,
                        assetID: token.assetID,
                        destination: link.destination
                    )
                    let addressPayment = Web3SendingTokenToAddressPayment(
                        payment: payment,
                        toAddress: address,
                        toAddressLabel: label
                    )
                    let operation: Web3TransferOperation = switch chain.specification {
                    case .bitcoin:
                        try await BitcoinTransferToAddressOperation(
                            signedInSession: session,
                            payment: addressPayment,
                            decimalAmount: amount,
                        )
                    case .pearl:
                        try await PearlTransferToAddressOperation(
                            signedInSession: session,
                            payment: addressPayment,
                            decimalAmount: amount,
                        )
                    case let .evm(chainID):
                        try await EVMTransferToAddressOperation(
                            signedInSession: session,
                            evmChainID: chainID,
                            payment: addressPayment,
                            decimalAmount: amount,
                            feePolicy: .alwaysNative,
                        )
                    case .solana:
                        try await SolanaTransferToAddressOperation(
                            signedInSession: session,
                            payment: addressPayment,
                            decimalAmount: amount,
                            feePolicy: .alwaysNative,
                        )
                    }
                    let fee = try await operation.reloadFee().selected
                    if let operation = operation as? SolanaTransferToAddressOperation {
                        let accountExists = await operation.receiverAccountExists
                        assert(accountExists != nil)
                        let reason = if payment.sendingNativeToken {
                            Solana.checkRentExemptionForSOLTransfer(
                                senderSOLBalance: payment.token.decimalBalance,
                                sendAmount: amount,
                                fee: fee,
                                receiverAccountExists: accountExists ?? false
                            )
                        } else {
                            Solana.checkRentExemptionForSPLTokenTransfer(
                                senderSOLBalance: operation.nativeFeeToken.decimalBalance,
                                fee: fee,
                                receiverAccountExists: accountExists ?? false
                            )
                        }
                        if let reason {
                            await MainActor.run {
                                onSuccess(.rentExemptionFailed(reason))
                            }
                            return
                        }
                    }
                    let transferRequirement = BalanceRequirement(token: token, amount: amount)
                    let feeRequirement = BalanceRequirement(token: fee.token, amount: fee.amount)
                    let requirements = transferRequirement.merging(with: feeRequirement)
                    let isBalanceSufficient = requirements.allSatisfy(\.isSufficient)
                    await MainActor.run {
                        if isBalanceSufficient {
                            onSuccess(.transfer(operation: operation, toAddressLabel: label))
                        } else {
                            onSuccess(.insufficientBalance(
                                transferring: transferRequirement,
                                fee: feeRequirement,
                                toAddress: address,
                                toAddressLabel: label,
                            ))
                        }
                    }
                } else {
                    let (address, label) = try await validate(
                        session: session,
                        chainID: link.chainID,
                        assetID: payment.token.assetID,
                        destination: link.destination
                    )
                    await MainActor.run {
                        onSuccess(.address(address: address, label: label))
                    }
                }
            } catch TransferLinkError.notTransferLink {
                do {
                    let (address, label) = try await validate(
                        session: session,
                        chainID: payment.chain.chainID,
                        assetID: payment.token.assetID,
                        destination: string
                    )
                    await MainActor.run {
                        onSuccess(.address(address: address, label: label))
                    }
                } catch {
                    await MainActor.run {
                        onFailure(error)
                    }
                }
            } catch {
                await MainActor.run {
                    onFailure(error)
                }
            }
        }
    }
    
    private static func validate(
        session: SignedInSession,
        chainID: String,
        assetID: String,
        destination: String,
    ) async throws -> (address: String, label: AddressLabel?) {
        let response = try await session.client.http.checkAddress(
            chainID: chainID,
            assetID: assetID,
            destination: destination,
            tag: nil,
            skippingTag: false,
        )
        guard destination.lowercased() == response.destination.lowercased() else {
            throw ValidationError.mismatchedDestination
        }
        guard response.tag.isNilOrEmpty else {
            throw ValidationError.mismatchedTag
        }
        if let entry = try await session.client.primaryDepositEntry(chainID: chainID),
           entry.destination == response.destination
        {
            return (address: entry.destination, label: .wallet(.privacy))
        } else if let wallet = try await session.web3Store.wallets.wallet(destination: response.destination),
                  let address = try await session.web3Store.addresses.address(walletID: wallet.walletID, chainID: chainID)
        {
            return (address: address.destination, label: try await .receivingWallet(wallet, client: session.client))
        } else if let wallet = try await session.web3Store.safeWallets.wallet(safeAddress: response.destination) {
            return (address: response.destination, label: .wallet(.safe(wallet)))
        } else if let address = try await session.client.withdrawalAddress(chainID: chainID, destination: response.destination, tag: "") {
            return (address: address.destination, label: .addressBook(address.label))
        } else {
            return (address: response.destination, label: nil)
        }
    }
    
}
