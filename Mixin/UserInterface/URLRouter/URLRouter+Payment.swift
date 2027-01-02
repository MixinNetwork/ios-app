import UIKit
import MixinClient

extension URLRouter {
    
    typealias Completion = @MainActor (String?) -> Void
    
    enum Order {
        case swap(Payment.TradeContext)
        case perps(Payment.PerpsContext)
    }
    
    func open(
        _ link: String,
        order: Order,
        on presenter: UIViewController,
        completion: @escaping Completion,
    ) {
        guard let url = URL(string: link) else {
            completion(R.string.localizable.invalid_payment_link())
            return
        }
        open(url, from: .order(order, presenter: presenter, completion: completion))
    }
    
    func openPayment(_ link: SafePaymentURL, from source: Source) {
        let presenter: UIViewController
        let completion: Completion
        switch source {
        case .order(_, let controller, let callback):
            presenter = controller
            completion = callback
        default:
            guard let controller = home?.topPresentedViewController else {
                return
            }
            presenter = controller
            let hud = Hud()
            hud.show(style: .busy, text: "")
            completion = { message in
                if let message {
                    hud.set(style: .error, text: message)
                    hud.scheduleAutoHidden()
                } else {
                    hud.hide()
                }
            }
        }
        Task {
            do {
                let destination: Payment.TransferDestination
                switch link.address {
                case .user(let id):
                    destination = .user(try await session.client.localOrRemoteUser(id: id))
                case let .multisig(threshold, ids):
                    let users = try await resolveUsers(ids)
                    destination = users.count == 1 ? .user(users[0]) : .multisig(threshold: threshold, users: users)
                case let .mainnet(threshold, address):
                    destination = .mainnet(threshold: threshold, address: address)
                }
                guard home != nil else {
                    completion(nil)
                    return
                }
                let paymentReview = PaymentReview(
                    session: session,
                    link: link,
                    source: source,
                    destination: destination,
                    presenter: presenter,
                    completion: completion,
                )
                switch link.request {
                case let .prefilled(assetID, amount):
                    try await paymentReview.reviewTransfer(assetID: assetID, amount: amount)
                case let .notDetermined(assetID, amount):
                    guard amount == nil else {
                        throw RouteError(R.string.localizable.invalid_payment_link())
                    }
                    try await paymentReview.requestAmount(assetID: assetID)
                case .invoice(let invoice):
                    try await paymentReview.review(invoice)
                case .inscription(let hash):
                    let payment = try await inscriptionPayment(hash: hash, link: link, destination: destination)
                    paymentReview.review(payment)
                case .inscriptionCollection(let hash):
                    guard case let .user(receiver) = destination else {
                        throw RouteError(R.string.localizable.invalid_payment_link())
                    }
                    completion(nil)
                    let selector = PaymentCollectibleSelectorViewController(
                        session: session,
                        receiver: receiver,
                        collectionHash: hash,
                    )
                    navigationController?.present(selector, animated: true)
                }
            } catch {
                completion(MixinClientError.isLifecycleInterruption(error) ? nil : error.localizedDescription)
            }
        }
    }
    
    func resolveUsers(_ ids: [String]) async throws -> [UserItem] {
        var users: [UserItem] = []
        for id in ids {
            users.append(try await session.client.localOrRemoteUser(id: id))
        }
        return users
    }
    
}

extension URLRouter {
    
    @MainActor
    private struct PaymentReview {
        
        let session: SignedInSession
        let link: SafePaymentURL
        let source: Source
        let destination: Payment.TransferDestination
        let presenter: UIViewController
        let completion: Completion
        
        func requestAmount(assetID: String?) async throws {
            let input = { [session, link, destination, source] (token: MixinTokenItem) in
                EventReporting.report(event: .sendRecipient, tags: ["type": "contact"])
                let controller = TransferInputAmountViewController(
                    session: session,
                    traceID: link.trace,
                    tokenItem: token,
                    receiver: destination,
                    note: link.memo,
                )
                controller.reference = link.reference
                controller.redirection = link.redirection
                if assetID == nil {
                    controller.popToWebViewControllerOnTransferFinished = source.webContext != nil
                }
                session.urlRouter.navigationController?.pushViewController(controller, animated: true)
            }
            if let assetID {
                let token = try await AddressValidator.syncToken(session: session, assetID: assetID)
                completion(nil)
                EventReporting.report(event: .sendStart, tags: ["wallet": "main", "source": "schema"])
                input(token)
            } else {
                completion(nil)
                EventReporting.report(event: .sendStart, tags: ["wallet": "main", "source": "schema"])
                let selector = MixinTokenSelectorViewController(session: session, intent: .send)
                selector.onSelected = { token, location in
                    EventReporting.report(event: .sendTokenSelect, tags: ["method": location.asEventMethod])
                    input(token)
                }
                presenter.present(selector, animated: true)
            }
        }
        
        func reviewTransfer(assetID: String, amount: Decimal) async throws {
            let context: Payment.Context?
            switch source {
            case .order(.swap(let trade), _, _):
                guard case .user = destination, assetID == trade.sendToken.assetID, amount == trade.sendAmount else {
                    completion(R.string.localizable.invalid_payment_link())
                    return
                }
                context = .trade(trade)
            case .order(.perps(let position), _, _):
                context = .perps(position)
            default:
                context = nil
            }
            let token = try await AddressValidator.syncToken(session: session, assetID: assetID)
            guard token.decimalBalance >= amount else {
                presentInsufficientBalance(BalanceRequirement(token: token, amount: amount))
                return
            }
            let payment = Payment(
                traceID: link.trace,
                token: token,
                tokenAmount: amount,
                fiatMoneyAmount: amount * token.decimalUSDPrice * session.client.fiatCurrency.decimalRate,
                memo: link.memo,
                context: context,
            )
            review(payment)
        }
        
        func review(_ invoice: Invoice) async throws {
            let assetIDs = Set(invoice.entries.map(\.assetID))
            let items = try await session.client.tokenItems(with: assetIDs)
            let tokens = Dictionary(uniqueKeysWithValues: items.map { ($0.assetID, $0) })
            switch await invoice.checkBalanceSufficiency(session: session, tokens: tokens) {
            case .sufficient:
                let sender = try await session.client.localOrRemoteUser(id: session.client.userID)
                invoice.checkPreconditions(
                    session: session,
                    transferTo: destination,
                    tokens: tokens,
                    on: presenter,
                ) { reason in
                    completion(reason.message)
                } onSuccess: { operation, issues in
                    completion(nil)
                    let preview = InvoicePreviewViewController(
                        sender: sender,
                        issues: issues,
                        operation: operation,
                        redirection: source.isExternal ? link.redirection : nil,
                    )
                    presenter.present(preview, animated: true)
                }
            case .insufficient(let requirement):
                presentInsufficientBalance(requirement)
            case .failure(let error):
                completion(error.localizedDescription)
            }
        }
        
        func review(_ payment: Payment) {
            payment.checkPreconditions(
                session: session,
                transferTo: destination,
                reference: link.reference,
                on: presenter,
            ) { reason in
                completion(reason.message)
            } onSuccess: { operation, issues in
                completion(nil)
                let preview: UIViewController
                switch source {
                case .order(.swap(let trade), _, _):
                    guard case let .user(receiver) = destination else {
                        return
                    }
                    preview = TradeSpotPreviewViewController(
                        session: session,
                        wallet: .privacy,
                        mode: trade.mode,
                        operation: .mixin(operation),
                        sendToken: trade.sendToken,
                        sendAmount: trade.sendAmount,
                        receiveToken: trade.receiveToken,
                        receiveAmount: trade.receiveAmount,
                        receiver: receiver,
                        warnings: issues.map(\.description),
                    )
                case .order(.perps(let position), _, _):
                    preview = OpenPerpetualPositionPreviewViewController(
                        session: session,
                        context: position,
                        operation: operation,
                        warnings: issues.map(\.description),
                    )
                default:
                    let transfer = TransferPreviewViewController(
                        issues: issues,
                        operation: operation,
                        amountDisplay: .byToken,
                        redirection: source.isExternal ? link.redirection : nil,
                    )
                    transfer.navigationStackManipulationOnFinished = nil
                    preview = transfer
                }
                presenter.present(preview, animated: true)
            }
        }
        
        private func presentInsufficientBalance(_ requirement: BalanceRequirement) {
            completion(nil)
            let controller = InsufficientBalanceViewController(
                session: session,
                intent: .privacyWalletTransfer(requirement),
                receiver: .transfer(destination),
            )
            presenter.present(controller, animated: true)
        }
        
    }
    
}
