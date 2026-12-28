import Foundation
import MixinServices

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
        string: String,
        withdrawing withdrawingToken: MixinTokenItem?,
        onSuccess: @escaping @MainActor (WithdrawalValidationResult) -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) {
        Task {
            do {
                let link: ExternalTransfer
                if ExternalTransfer.isLightningAddress(string: string) {
                    let payment = try await PaymentAPI.payments(lightningPayment: string)
                    link = try ExternalTransfer(payment: payment)
                } else {
                    link = try ExternalTransfer(string: string)
                }
                
                let linkToken: MixinTokenItem
                switch link.tokenID {
                case .assetID(let id):
                    linkToken = try await syncToken(assetID: id)
                case .assetKey(let key):
                    if let localToken = TokenDAO.shared.tokenItem(chainID: link.chainID, assetKey: key) {
                        if link.chainID == ChainID.tron {
                            guard localToken.assetID != AssetID.trx,
                                  localToken.chainID == ChainID.tron,
                                  localToken.tronTokenType == .trc20
                            else {
                                throw ValidationError.invalidFormat
                            }
                        }
                        linkToken = localToken
                    } else {
                        throw ValidationError.unknownAssetKey
                    }
                }
                
                let amount = try await link.decimalAmount(precision: {
                    // Since the amount is decoded from the link, it should be calculated using the token specified in the link.
                    let response = try await AssetAPI.assetPrecision(assetID: linkToken.assetID)
                    if link.chainID == ChainID.tron, response.chainId != ChainID.tron {
                        throw ValidationError.invalidFormat
                    }
                    return response.precision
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
                        chainID: token.chainID,
                        assetID: token.assetID,
                        destination: link.destination,
                        tag: nil
                    )
                    let balanceSufficiency = try await checkBalanceSufficiency(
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
                        let fiatMoneyAmount = amount * token.decimalUSDPrice * Decimal(Currency.current.rate)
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
                    if let withdrawingToken {
                        if withdrawingToken.chainID != linkToken.chainID {
                            throw ValidationError.invalidFormat
                        }
                        if link.chainID == ChainID.tron,
                           withdrawingToken.assetID != linkToken.assetID
                        {
                            throw ValidationError.invalidFormat
                        }
                    }
                    let token = withdrawingToken ?? linkToken
                    let destination = try await validate(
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
                        token: token,
                        destination: string
                    )
                    if let tagInput {
                        validateSkippingTag(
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
        chainID: String,
        assetID: String,
        destination: String,
        onSuccess: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) {
        Task {
            do {
                let response = try await ExternalAPI.checkAddressSkippingTag(
                    chainID: chainID,
                    assetID: assetID,
                    destination: destination
                )
                let matchesDestination = if chainID == ChainID.tron {
                    destination == response.destination
                } else {
                    destination.lowercased() == response.destination.lowercased()
                }
                guard matchesDestination else {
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
        withdrawingToken: MixinTokenItem,
        amount: Decimal,
        destination: String,
    ) async throws -> BalanceSufficiency {
        let fees = try await SafeAPI.fees(
            assetID: withdrawingToken.assetID,
            destination: destination
        )
        
        var feeItems: [WithdrawFeeItem] = []
        for fee in fees {
            let feeToken = try await syncToken(assetID: fee.assetID)
            let feeItem = WithdrawFeeItem(tokenItem: feeToken, amountString: fee.amount)
            if let feeItem {
                feeItems.append(feeItem)
            } else {
                Logger.general.error(
                    category: "AddressValidator",
                    message: "Invalid fee amount: \(fee.amount), fee token: \(feeToken.assetID)"
                )
                throw MixinAPIResponseError.internalServerError
            }
        }
        guard let firstFeeItem = feeItems.first else {
            throw MixinAPIResponseError.withdrawSuspended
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
    
    private static func validate(
        chainID: String,
        assetID: String,
        destination: String,
        tag: String?,
    ) async throws -> Payment.WithdrawalDestination {
        let response = try await ExternalAPI.checkAddress(
            chainID: chainID,
            assetID: assetID,
            destination: destination,
            tag: tag
        )
        let matchesDestination = if chainID == ChainID.tron {
            destination == response.destination
        } else {
            destination.lowercased() == response.destination.lowercased()
        }
        guard matchesDestination else {
            throw ValidationError.mismatchedDestination
        }
        guard (tag.isNilOrEmpty && response.tag.isNilOrEmpty) || tag == response.tag else {
            throw ValidationError.mismatchedTag
        }
        if let wallet = Web3WalletDAO.shared.wallet(destination: response.destination),
           let address = Web3AddressDAO.shared.address(walletID: wallet.walletID, chainID: chainID),
           chainID != ChainID.tron || address.destination == response.destination
        {
            return .commonWallet(wallet, address)
        } else if let wallet = SafeWalletDAO.shared.wallet(safeAddress: response.destination) {
            return .safeWallet(wallet)
        } else if let address = AddressDAO.shared.address(chainID: chainID, destination: response.destination, tag: response.tag ?? "") {
            return .address(address)
        } else  {
            let address = TemporaryAddress(destination: response.destination, tag: response.tag ?? "")
            return .temporary(address)
        }
    }
    
    private static func syncToken(assetID: String) async throws -> MixinTokenItem {
        let token: MixinTokenItem
        if let localToken = TokenDAO.shared.tokenItem(assetID: assetID) {
            token = localToken
        } else {
            let remoteToken = try await SafeAPI.assets(id: assetID)
            TokenDAO.shared.save(token: remoteToken)
            token = MixinTokenItem(token: remoteToken, balance: "0", isHidden: false, chain: nil)
        }
        if token.chain == nil {
            let chain: Chain
            if let localChain = ChainDAO.shared.chain(chainId: token.chainID) {
                chain = localChain
            } else {
                let remoteChain = try await NetworkAPI.chain(id: token.chainID)
                ChainDAO.shared.save([remoteChain])
                Web3ChainDAO.shared.save([remoteChain])
                chain = remoteChain
            }
            return MixinTokenItem(token: token, balance: token.balance, isHidden: token.isHidden, chain: chain)
        } else {
            return token
        }
    }
    
}
