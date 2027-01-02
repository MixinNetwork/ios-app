import UIKit
import GRDB
import MixinClient
import MixinFoundation

enum PaymentPreconditionFailureReason {
    case userCancelled
    case loggedOut
    case description(String)
    
    var message: String? {
        switch self {
        case .loggedOut, .userCancelled:
            nil
        case .description(let message):
            message
        }
    }
    
}

enum OutputCollectingResult {
    case success(UTXOService.OutputCollection)
    case failure(PaymentPreconditionFailureReason)
}

enum PaymentPreconditionIssue {
    
    case duplication(previous: Date, amount: Decimal, symbol: String)
    case bigAmount(tokenAmount: Decimal, fiatMoneyAmount: Decimal, symbol: String, currency: FiatCurrency)
    case notContact(opponent: UserItem)
    case inactiveAddress(label: String, compactRepresentation: String, age: Int)
    
    var description: String {
        switch self {
        case let .duplication(previous, amount, symbol):
            let amount = CurrencyFormatter.localizedString(from: amount, format: .precision, sign: .never, symbol: .custom(symbol))
            let interval = previous.simpleTimeAgo()
            return R.string.localizable.duplication_reminder(amount, interval)
        case let .bigAmount(tokenAmount, fiatMoneyAmount, symbol, currency):
            let tokenValue = CurrencyFormatter.localizedString(from: tokenAmount, format: .precision, sign: .never, symbol: .custom(symbol))
            let fiatMoneyValue = CurrencyFormatter.localizedString(
                from: fiatMoneyAmount,
                format: .fiatMoneyPrecision,
                sign: .never,
                symbol: .currencySymbol(currency),
            )
            return R.string.localizable.large_amount_reminder(tokenValue, fiatMoneyValue)
        case let .notContact(user):
            return R.string.localizable.unfamiliar_person_reminder(user.fullName, user.identityNumber)
        case let .inactiveAddress(label, compactRepresentation, age):
            return R.string.localizable.address_validity_reminder(label, compactRepresentation, "\(age)")
        }
    }
    
}

enum PaymentPreconditionCheckingResult {
    case passed([PaymentPreconditionIssue])
    case failed(PaymentPreconditionFailureReason)
}

protocol PaymentPreconditionChecker {
    func check(session: SignedInSession, preconditions: [PaymentPrecondition]) async -> PaymentPreconditionCheckingResult
}

extension PaymentPreconditionChecker {
    
    func check(session: SignedInSession, preconditions: [PaymentPrecondition]) async -> PaymentPreconditionCheckingResult {
        var issues: [PaymentPreconditionIssue] = []
        for precondition in preconditions {
            let result: PaymentPreconditionCheckingResult
            do {
                result = try await precondition.check(session: session)
            } catch {
                return .failed(MixinClientError.isLifecycleInterruption(error) ? .loggedOut : .description(error.localizedDescription))
            }
            switch result {
            case .passed(let newIssues):
                issues.append(contentsOf: newIssues)
            case .failed(let reason):
                return .failed(reason)
            }
        }
        return .passed(issues)
    }
    
    func collectOutputs(
        session: SignedInSession,
        token: MixinTokenItem,
        amount: Decimal,
        on parent: UIViewController
    ) async -> OutputCollectingResult {
        repeat {
            let result: UTXOService.CollectingResult
            do {
                result = try await session.utxoService.collectAvailableOutputs(kernelAssetID: token.kernelAssetID, amount: amount)
            } catch {
                return .failure(MixinClientError.isLifecycleInterruption(error) ? .loggedOut : .description(error.localizedDescription))
            }
            switch result {
            case .insufficientBalance:
                return .failure(.description(R.string.localizable.insufficient_balance()))
            case .success(let outputCollection):
                return .success(outputCollection)
            case .maxSpendingCountExceeded:
                let consolidationResult = await withCheckedContinuation { continuation in
                    DispatchQueue.main.async {
                        let consolidation = ConsolidateOutputsViewController(session: session, token: token)
                        consolidation.onCompletion = { result in
                            continuation.resume(with: .success(result))
                        }
                        let auth = AuthenticationViewController(session: session, intent: consolidation)
                        parent.present(auth, animated: true)
                    }
                }
                switch consolidationResult {
                case .userCancelled:
                    return .failure(.userCancelled)
                case .success:
                    continue
                }
            }
        } while !Task.isCancelled
        return .failure(.loggedOut)
    }
    
}

protocol PaymentPrecondition {
    func check(session: SignedInSession) async throws -> PaymentPreconditionCheckingResult
}

struct AddressDustPrecondition: PaymentPrecondition {
    
    let token: MixinTokenItem
    let amount: Decimal
    let address: Address
    
    func check(session: SignedInSession) async throws -> PaymentPreconditionCheckingResult {
        if amount < address.decimalDust {
            let dust = CurrencyFormatter.localizedString(from: address.decimalDust, format: .precision, sign: .never)
            return .failed(.description(R.string.localizable.withdrawal_minimum_amount(dust, token.symbol)))
        } else {
            return .passed([])
        }
    }
    
}

struct AlreadyPaidPrecondition: PaymentPrecondition {
    
    let traceIDs: [String]
    
    init(traceID: String) {
        self.traceIDs = [traceID]
    }
    
    init(traceIDs: [String]) {
        self.traceIDs = traceIDs
    }
    
    func check(session: SignedInSession) async throws -> PaymentPreconditionCheckingResult {
        do {
            let transactions = try await session.client.http.transactions(ids: traceIDs)
            return if transactions.isEmpty {
                .passed([])
            } else {
                .failed(.description(R.string.localizable.pay_paid()))
            }
        } catch HTTPClient.HTTPClientError.response(.notFound) {
            return .passed([])
        } catch where MixinClientError.isLifecycleInterruption(error) {
            throw error
        } catch {
            return .failed(.description(error.localizedDescription))
        }
    }
    
}

struct DuplicationPrecondition: PaymentPrecondition {
    
    enum Operation {
        case transfer(UserItem)
        case withdraw(WithdrawableAddress)
    }
    
    let operation: Operation
    let token: MixinTokenItem
    let tokenAmount: Decimal
    let fiatMoneyAmount: Decimal
    let memo: String
    
    func check(session: SignedInSession) async throws -> PaymentPreconditionCheckingResult {
        guard session.client.userDefaults.user[.duplicateTransferConfirmation] else {
            return .passed([])
        }
        
        let createdAt = Date().addingTimeInterval(-6 * .hour).rfc3339String()
        let trace: Trace? = switch self.operation {
        case .transfer(let opponent):
            try await session.client.recentTrace(
                assetID: token.assetID,
                amount: TokenAmountFormatter.string(from: tokenAmount),
                opponentID: opponent.userId,
                destination: nil,
                tag: nil,
                since: createdAt,
            )
        case .withdraw(let address):
            try await session.client.recentTrace(
                assetID: token.assetID,
                amount: TokenAmountFormatter.string(from: tokenAmount),
                opponentID: nil,
                destination: address.destination,
                tag: address.tag,
                since: createdAt,
            )
        }
        guard let trace else {
            return .passed([])
        }
        
        // The duplication warning must be shown even if the date is unreadable
        let traceCreatedAt: Date
        if let id = trace.snapshotId, !id.isEmpty {
            traceCreatedAt = Date(rfc3339: trace.createdAt) ?? Date()
        } else {
            do {
                let response = try await session.client.http.transaction(id: trace.traceId)
                try await session.client.updateTrace(id: trace.traceId, snapshotID: response.snapshotID)
                traceCreatedAt = Date(rfc3339: response.createdAt) ?? Date()
            } catch HTTPClient.HTTPClientError.response(.notFound) {
                return .passed([])
            } catch where MixinClientError.isLifecycleInterruption(error) {
                throw error
            } catch {
                return .failed(.description(error.localizedDescription))
            }
        }
        
        return .passed([.duplication(previous: traceCreatedAt, amount: tokenAmount, symbol: token.symbol)])
    }
    
}

struct LargeAmountPrecondition: PaymentPrecondition {
    
    let token: MixinTokenItem
    let tokenAmount: Decimal
    let fiatMoneyAmount: Decimal
    
    func check(session: SignedInSession) async throws -> PaymentPreconditionCheckingResult {
        let threshold = Decimal(await session.client.account.transferConfirmationThreshold)
        if threshold != 0 && fiatMoneyAmount >= threshold {
            return .passed([.bigAmount(
                tokenAmount: tokenAmount,
                fiatMoneyAmount: fiatMoneyAmount,
                symbol: token.symbol,
                currency: session.client.fiatCurrency,
            )])
        } else {
            return .passed([])
        }
    }
    
}

struct KnownOpponentPrecondition: PaymentPrecondition {
    
    let opponent: UserItem
    
    func check(session: SignedInSession) async throws -> PaymentPreconditionCheckingResult {
        let isKnown = try await session.client.read { [id = opponent.userId] db in
            try Bool.fetchOne(
                db,
                sql: "SELECT 1 FROM users WHERE user_id = ? AND relationship IN ('FRIEND', 'ME')",
                arguments: [id],
            ) ?? false
        }
        if isKnown {
            return .passed([])
        } else {
            return .passed([.notContact(opponent: opponent)])
        }
    }
    
}

struct NoPendingTransactionPrecondition: PaymentPrecondition {
    
    func check(session: SignedInSession) async throws -> PaymentPreconditionCheckingResult {
        if try await !session.client.pendingPayment().isEmpty {
            session.managedTasks.submit(RecoverRawTransactionTask())
            let delegation = WalletHintViewController.UserRealizedDelegation()
            // The hint holds its delegate weakly while the payment check is suspended.
            defer { withExtendedLifetime(delegation) {} }
            return await withCheckedContinuation { continuation in
                Task { @MainActor in
                    guard let presenter = UIApplication.shared.homeContainerViewController else {
                        continuation.resume(returning: .failed(.userCancelled))
                        return
                    }
                    delegation.onRealize = {
                        continuation.resume(returning: .failed(.userCancelled))
                    }
                    let hint = WalletHintViewController(content: .waitingTransaction)
                    hint.delegate = delegation
                    presenter.present(hint, animated: true)
                }
            }
        } else {
            return .passed([])
        }
    }
    
}

struct InactiveAddressPrecondition: PaymentPrecondition {
    
    let address: Address
    let maxNumberOfDays = 30
    
    func check(session: SignedInSession) async throws -> PaymentPreconditionCheckingResult {
        let createdAt = try await session.client.latestPaymentDate(receiverID: address.fullRepresentation)
        guard let date = createdAt.flatMap(Date.init(rfc3339:)) else {
            return .passed([])
        }
        let isInactive = -date.timeIntervalSinceNow > TimeInterval(maxNumberOfDays) * .day
        return if isInactive {
            .passed([.inactiveAddress(
                label: address.label,
                compactRepresentation: address.compactRepresentation,
                age: maxNumberOfDays
            )])
        } else {
            .passed([])
        }
    }
    
}

struct ReferenceValidityPrecondition: PaymentPrecondition {
    
    let reference: String?
    
    func check(session: SignedInSession) async throws -> PaymentPreconditionCheckingResult {
        if let reference {
            if let data = Data(hexEncodedString: reference), data.count == 32 {
                return .passed([])
            } else {
                return .failed(.description(R.string.localizable.invalid_payment_link()))
            }
        } else {
            return .passed([])
        }
    }
    
}
