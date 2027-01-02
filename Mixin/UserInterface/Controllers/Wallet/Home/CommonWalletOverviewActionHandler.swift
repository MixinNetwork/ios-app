import UIKit
import MixinClient

final class CommonWalletOverviewActionHandler {
    
    let session: SignedInSession
    
    private let wallet: Web3Wallet
    private let availability: Web3Wallet.Availability
    private let supportedChainIDs: Set<String>
    private let watchingAddresses: WatchingAddresses?
    private let tradeSource: UserOperationAnalytics.TradeSource
    
    private weak var responder: UIViewController?
    
    init(
        session: SignedInSession,
        wallet: Web3Wallet,
        availability: Web3Wallet.Availability,
        supportedChainIDs: Set<String>,
        watchingAddresses: WatchingAddresses?,
        tradeSource: UserOperationAnalytics.TradeSource,
        responder: UIViewController?,
    ) {
        self.wallet = wallet
        self.availability = availability
        self.supportedChainIDs = supportedChainIDs
        self.watchingAddresses = watchingAddresses
        self.tradeSource = tradeSource
        self.session = session
        self.responder = responder
    }
    
}

extension CommonWalletOverviewActionHandler: AssetChangeAccountRecoveryChecking {
    
    var accountRecoverCheckingResponder: UIViewController? {
        responder
    }
    
}

extension CommonWalletOverviewActionHandler: WalletActionHandler {
    
    func buy() {
        let buy = BuyTokenInputAmountViewController(session: session, wallet: .common(wallet))
        responder?.navigationController?.pushViewController(buy, animated: true)
        EventReporting.report(event: .buyStart, tags: ["wallet": "web3", "source": tradeSource.rawValue])
    }
    
    func receive() {
        EventReporting.report(event: .receiveStart, tags: ["wallet": "web3", "source": tradeSource.rawValue])
        let selector = Web3TokenSelectorViewController(
            session: session,
            wallet: wallet,
            supportedChainIDs: supportedChainIDs,
            intent: .receive,
        )
        selector.onSelected = { [wallet, weak responder, session] token in
            EventReporting.report(event: .receiveTokenSelect)
            let selector = Web3TokenSenderSelectorViewController(
                session: session,
                receivingWallet: wallet,
                receivingToken: token
            )
            responder?.navigationController?.pushViewController(selector, animated: true)
        }
        withAccountRecoveryChecked(session: session) { [weak responder] in
            responder?.present(selector, animated: true, completion: nil)
        }
    }
    
}

extension CommonWalletOverviewActionHandler: WalletOverviewCell.Delegate {
    
    func walletOverviewCell(_ cell: WalletOverviewCell, didSelectTokenAction action: TokenAction) {
        switch action {
        case .buy:
            session.badges.markViewed(.buy)
            buy()
        case .send:
            let selector = Web3TokenSelectorViewController(
                session: session,
                wallet: wallet,
                supportedChainIDs: supportedChainIDs,
                intent: .send,
            )
            selector.onSelected = { [session, wallet, weak responder] token in
                Task { @MainActor [weak responder] in
                    do {
                        guard
                            let chain = Web3Chain.chain(chainID: token.chainID),
                            let address = try await session.web3Store.addresses.address(walletID: wallet.walletID, chainID: chain.chainID)
                        else {
                            return
                        }
                        let payment = Web3SendingTokenPayment(
                            wallet: wallet,
                            chain: chain,
                            token: token,
                            fromAddress: address
                        )
                        let selector = Web3TokenReceiverViewController(session: session, payment: payment)
                        responder?.navigationController?.pushViewController(selector, animated: true)
                    } catch {
                        session.client.logs.reportWalletError(error, category: "CommonWalletOverviewActionHandler")
                    }
                }
            }
            withAccountRecoveryChecked(session: session) { [weak responder] in
                responder?.present(selector, animated: true, completion: nil)
            }
        case .receive:
            receive()
        case .trade:
            session.badges.markViewed(.trade)
            UserOperationAnalytics.tradeSource = .walletHome
            let trade = TradeViewController(
                session: session,
                wallet: .common(wallet),
                supportedChainIDs: supportedChainIDs,
                trading: nil,
                sendAssetID: nil,
                receiveAssetID: nil,
                referral: nil
            )
            guard let trade else {
                return
            }
            withAccountRecoveryChecked(session: session) { [weak responder] in
                responder?.navigationController?.pushViewController(trade, animated: true)
            }
        }
    }
    
    func walletOverviewCell(_ cell: WalletOverviewCell, didSelectImportAction action: WalletOverview.ImportSecretAction) {
        switch action {
        case .importPrivateKey:
            if let kind = Web3Chain.Kind.singleKindWallet(chainIDs: supportedChainIDs) {
                let validation = AddWalletPINValidationViewController(
                    session: session,
                    action: .reimportPrivateKey(wallet, kind)
                )
                responder?.navigationController?.pushViewController(validation, animated: true)
            }
        case .importMnemonics:
            let validation = AddWalletPINValidationViewController(session: session, action: .reimportMnemonics(wallet))
            responder?.navigationController?.pushViewController(validation, animated: true)
        }
    }
    
    func walletOverviewCellDidSelectPendingDeposits(_ cell: WalletOverviewCell) {
        
    }
    
    func walletOverviewCellDidSelectPendingTransactions(_ cell: WalletOverviewCell) {
        let transactionHistory = Web3TransactionHistoryViewController(
            session: session,
            wallet: wallet,
            type: .pending,
            availability: availability,
        )
        responder?.navigationController?.pushViewController(transactionHistory, animated: true)
    }
    
    func walletOverviewCellDidSelectWatchingAddresses(_ cell: WalletOverviewCell) {
        guard let addresses = watchingAddresses?.addresses, !addresses.isEmpty else {
            return
        }
        let description = WatchWalletAddressesViewController(session: session, addresses: addresses)
        responder?.navigationController?.pushViewController(description, animated: true)
    }
    
}
