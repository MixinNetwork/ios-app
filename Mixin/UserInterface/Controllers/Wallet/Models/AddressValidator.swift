import Foundation
import MixinClient

enum AddressValidator {
    
    enum WithdrawalValidationResult {
        case tagNeeded(AddressInfoInputViewController)
        case addressVerified(MixinTokenItem, Payment.WithdrawalDestination)
        case insufficientBalance(
            withdrawing: BalanceRequirement,
            fee: BalanceRequirement,
            destination: Payment.WithdrawalDestination,
        )
        case withdrawPayment(Payment, Payment.WithdrawalDestination, WithdrawFeeItem)
    }
    
    enum ValidationError: Error, LocalizedError {
        
        case unknownAssetKey
        case invalidFormat
        case amountTooSmall
        case mismatchedDestination
        case mismatchedTag
        
        var errorDescription: String? {
            switch self {
            case .unknownAssetKey:
                R.string.localizable.insufficient_balance()
            case .invalidFormat, .amountTooSmall:
                R.string.localizable.invalid_payment_link()
            case .mismatchedDestination, .mismatchedTag:
                R.string.localizable.invalid_address()
            }
        }
        
    }
    
    static func validate(
        session: SignedInSession,
        string: String,
        withdrawing withdrawingToken: MixinTokenItem?,
        onSuccess: @escaping @MainActor (WithdrawalValidationResult) -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) {
        Task {
            do {
                let link: ExternalTransfer
                if ExternalTransfer.isLightningAddress(string: string) {
                    let payment = try await session.client.http.lightningPayment(url: string)
                    link = try ExternalTransfer(payment: payment)
                } else {
                    link = try ExternalTransfer(string: string)
                }
                
                let linkToken: MixinTokenItem
                switch link.tokenID {
                case .assetID(let id):
                    linkToken = try await syncToken(session: session, assetID: id)
                case .assetKey(let key):
                    if let localToken = try await session.client.tokenItem(chainID: link.chainID, assetKey: key) {
                        linkToken = localToken
                    } else {
                        throw ValidationError.unknownAssetKey
                    }
                }
                
                let amount = try await link.decimalAmount(precision: {
                    // Since the amount is decoded from the link, it should be calculated using the token specified in the link.
                    try await session.client.http.assetPrecision(assetID: linkToken.assetID)
                })
                if let amount, amount > 0 {
                    if amount < MixinToken.minimalAmount {
                        throw ValidationError.amountTooSmall
                    }
                    if let withdrawingToken, withdrawingToken.assetID != linkToken.assetID {
                        throw ValidationError.invalidFormat
                    }
                    // From now on, withdrawingToken is same as linkToken
                    let token = linkToken
                    let destination = try await validate(
                        session: session,
                        chainID: token.chainID,
                        assetID: token.assetID,
                        destination: link.destination,
                        tag: nil
                    )
                    let balanceSufficiency = try await checkBalanceSufficiency(
                        session: session,
                        withdrawingToken: token,
                        amount: amount,
                        destination: destination.withdrawable.destination
                    )
                    switch balanceSufficiency {
                    case let .insufficient(withdrawing, fee):
                        await MainActor.run {
                            onSuccess(.insufficientBalance(
                                withdrawing: withdrawing,
                                fee: fee,
                                destination: destination,
                            ))
                        }
                    case let .sufficient(feeItem):
                        let fiatMoneyAmount = amount * token.decimalUSDPrice * session.client.fiatCurrency.decimalRate
                        let payment = Payment(
                            traceID: UUID().uuidString.lowercased(),
                            token: token,
                            tokenAmount: amount,
                            fiatMoneyAmount: fiatMoneyAmount,
                            memo: link.memo ?? ""
                        )
                        await MainActor.run {
                            onSuccess(.withdrawPayment(payment, destination, feeItem))
                        }
                    }
                } else {
                    if let withdrawingToken, withdrawingToken.chainID != linkToken.chainID {
                        throw ValidationError.invalidFormat
                    }
                    let token = withdrawingToken ?? linkToken
                    let destination = try await validate(
                        session: session,
                        chainID: token.chainID,
                        assetID: token.assetID,
                        destination: link.destination,
                        tag: nil
                    )
                    await MainActor.run {
                        onSuccess(.addressVerified(token, destination))
                    }
                }
            } catch TransferLinkError.notTransferLink {
                await MainActor.run {
                    guard let token = withdrawingToken else {
                        onFailure(TransferLinkError.notTransferLink)
                        return
                    }
                    let tagInput: AddressInfoInputViewController? = .oneTimeWithdraw(
                        session: session,
                        token: token,
                        destination: string
                    )
                    if let tagInput {
                        validateSkippingTag(
                            session: session,
                            chainID: token.chainID,
                            assetID: token.assetID,
                            destination: string
                        ) {
                            onSuccess(.tagNeeded(tagInput))
                        } onFailure: { error in
                            onFailure(error)
                        }
                    } else {
                        validate(
                            session: session,
                            chainID: token.chainID,
                            assetID: token.assetID,
                            destination: string,
                            tag: nil
                        ) { destination in
                            onSuccess(.addressVerified(token, destination))
                        } onFailure: { error in
                            onFailure(error)
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    onFailure(error)
                }
            }
        }
    }
    
    static func validate(
        session: SignedInSession,
        chainID: String,
        assetID: String,
        destination: String,
        tag: String?,
        onSuccess: @escaping @MainActor (Payment.WithdrawalDestination) -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) {
        Task {
            do {
                let destination = try await validate(
                    session: session,
                    chainID: chainID,
                    assetID: assetID,
                    destination: destination,
                    tag: tag
                )
                await MainActor.run {
                    onSuccess(destination)
                }
            } catch {
                await MainActor.run {
                    onFailure(error)
                }
            }
        }
    }
    
    static func validateSkippingTag(
        session: SignedInSession,
        chainID: String,
        assetID: String,
        destination: String,
        onSuccess: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) {
        Task {
            do {
                let response = try await session.client.http.checkAddress(
                    chainID: chainID,
                    assetID: assetID,
                    destination: destination,
                    tag: nil,
                    skippingTag: true,
                )
                guard destination.lowercased() == response.destination.lowercased() else {
                    throw ValidationError.mismatchedDestination
                }
                await MainActor.run {
                    onSuccess()
                }
            } catch {
                await MainActor.run {
                    onFailure(error)
                }
            }
        }
    }
    
}

extension AddressValidator {
    
    private enum BalanceSufficiency {
        case sufficient(WithdrawFeeItem)
        case insufficient(withdrawing: BalanceRequirement, fee: BalanceRequirement)
    }
    
    private static func checkBalanceSufficiency(
        session: SignedInSession,
        withdrawingToken: MixinTokenItem,
        amount: Decimal,
        destination: String,
    ) async throws -> BalanceSufficiency {
        let fees = try await session.client.http.withdrawalFees(
            assetID: withdrawingToken.assetID,
            destination: destination
        )
        
        var feeItems: [WithdrawFeeItem] = []
        for fee in fees {
            let feeToken = try await syncToken(session: session, assetID: fee.assetID)
            let feeItem = WithdrawFeeItem(tokenItem: feeToken, amountString: fee.amount)
            if let feeItem {
                feeItems.append(feeItem)
            } else {
                session.client.logs.general.error(
                    category: "AddressValidator",
                    message: "Invalid fee amount: \(fee.amount), fee token: \(feeToken.assetID)"
                )
                throw HTTPClient.HTTPClientError.response(.internalServerError)
            }
        }
        guard let firstFeeItem = feeItems.first else {
            throw HTTPClient.HTTPClientError.response(.withdrawSuspended)
        }
        
        let withdrawRequirement = BalanceRequirement(
            token: withdrawingToken,
            amount: amount
        )
        let sufficientFeeItems = feeItems.lazy.compactMap { item in
            let feeRequirement = BalanceRequirement(
                token: item.token,
                amount: item.amount
            )
            let requirements = feeRequirement.merging(with: withdrawRequirement)
            if requirements.allSatisfy(\.isSufficient) {
                return item
            } else {
                return nil
            }
        }
        if let feeItem = sufficientFeeItems.first {
            return .sufficient(feeItem)
        } else {
            let feeRequirement = BalanceRequirement(
                token: firstFeeItem.token,
                amount: firstFeeItem.amount
            )
            return .insufficient(withdrawing: withdrawRequirement, fee: feeRequirement)
        }
    }
    
}

extension AddressValidator {
    
    static func syncToken(session: SignedInSession, assetID: String) async throws -> MixinTokenItem {
        let client = session.client
        let token: MixinTokenItem
        if let localToken = try await client.tokenItem(assetID: assetID) {
            token = localToken
        } else {
            let remoteToken = try await client.http.safeToken(id: assetID)
            try await client.tokens.save(remoteToken)
            token = MixinTokenItem(token: remoteToken, balance: "0", isHidden: false, chain: nil)
        }
        if token.chain == nil {
            let chain: Chain
            if let localChain = try await client.chains.fetch(id: token.chainID) {
                chain = localChain
            } else {
                let remoteChain = try await Chain(client.http.networkChains(id: token.chainID))
                try await client.chains.save(remoteChain)
                try await session.web3Store.chains.save([remoteChain])
                chain = remoteChain
            }
            return MixinTokenItem(token: token.token, balance: token.balance, isHidden: token.isHidden, chain: chain)
        } else {
            return token
        }
    }
    
    private static func validate(
        session: SignedInSession,
        chainID: String,
        assetID: String,
        destination: String,
        tag: String?,
    ) async throws -> Payment.WithdrawalDestination {
        let response = try await session.client.http.checkAddress(
            chainID: chainID,
            assetID: assetID,
            destination: destination,
            tag: tag,
            skippingTag: false,
        )
        guard destination.lowercased() == response.destination.lowercased() else {
            throw ValidationError.mismatchedDestination
        }
        guard (tag.isNilOrEmpty && response.tag.isNilOrEmpty) || tag == response.tag else {
            throw ValidationError.mismatchedTag
        }
        if let wallet = try await session.web3Store.wallets.wallet(destination: response.destination),
           let address = try await session.web3Store.addresses.address(walletID: wallet.walletID, chainID: chainID)
        {
            return .commonWallet(wallet, address)
        } else if let wallet = try await session.web3Store.safeWallets.wallet(safeAddress: response.destination) {
            return .safeWallet(wallet)
        } else if let address = try await session.client.withdrawalAddress(chainID: chainID, destination: response.destination, tag: response.tag ?? "") {
            return .address(address)
        } else  {
            let address = TemporaryAddress(destination: response.destination, tag: response.tag ?? "")
            return .temporary(address)
        }
    }
    
}
