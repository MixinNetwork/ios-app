import UIKit
import MixinClient

final class PrivacyWalletOverviewActionHandler {
    
    let session: SignedInSession
    
    private let tradeSource: UserOperationAnalytics.TradeSource
    
    private weak var responder: UIViewController?
    
    init(
        session: SignedInSession,
        tradeSource: UserOperationAnalytics.TradeSource,
        responder: UIViewController?,
    ) {
        self.tradeSource = tradeSource
        self.session = session
        self.responder = responder
    }
    
}

extension PrivacyWalletOverviewActionHandler: AssetChangeAccountRecoveryChecking {
    
    var accountRecoverCheckingResponder: UIViewController? {
        responder
    }
    
}

extension PrivacyWalletOverviewActionHandler: WalletActionHandler {
    
    func buy() {
        let buy = BuyTokenInputAmountViewController(session: session, wallet: .privacy)
        responder?.navigationController?.pushViewController(buy, animated: true)
        EventReporting.report(event: .buyStart, tags: ["wallet": "main", "source": tradeSource.rawValue])
    }
    
    func receive() {
        EventReporting.report(event: .receiveStart, tags: ["wallet": "main", "source": tradeSource.rawValue])
        let selector = MixinTokenSelectorViewController(session: session, intent: .receive)
        selector.onSelected = { [weak responder] (token, location) in
            EventReporting.report(event: .receiveTokenSelect, tags: ["method": location.asEventMethod])
            let deposit = DepositViewController(session: self.session, token: token, switchingBetweenNetworks: true)
            responder?.navigationController?.pushViewController(deposit, animated: true)
        }
        withAccountRecoveryChecked(session: session) { [weak responder] in
            responder?.present(selector, animated: true, completion: nil)
        }
    }
    
}

extension PrivacyWalletOverviewActionHandler: WalletOverviewCell.Delegate {
    
    func walletOverviewCell(_ cell: WalletOverviewCell, didSelectTokenAction action: TokenAction) {
        switch action {
        case .buy:
            session.badges.markViewed(.buy)
            buy()
        case .send:
            EventReporting.report(event: .sendStart, tags: ["wallet": "main", "source": tradeSource.rawValue])
            let selector = MixinTokenSelectorViewController(session: session, intent: .send)
            selector.onSelected = { [session, weak responder] (token, location) in
                EventReporting.report(event: .sendTokenSelect, tags: ["method": location.asEventMethod])
                let receiver = MixinTokenReceiverViewController(session: session, token: token)
                responder?.navigationController?.pushViewController(receiver, animated: true)
            }
            withAccountRecoveryChecked(session: session) { [weak responder] in
                responder?.present(selector, animated: true, completion: nil)
            }
        case .receive:
            receive()
        case .trade:
            session.badges.markViewed(.trade)
            UserOperationAnalytics.tradeSource = tradeSource
            let trade = TradeViewController(
                session: session,
                wallet: .privacy,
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
        assertionFailure("No importing in privacy wallet")
    }
    
    func walletOverviewCellDidSelectPendingDeposits(_ cell: WalletOverviewCell) {
        let transactionHistory = MixinTransactionHistoryViewController(session: session, type: .pending)
        responder?.navigationController?.pushViewController(transactionHistory, animated: true)
        EventReporting.report(event: .allTransactions, tags: ["source": tradeSource.rawValue])
    }
    
    func walletOverviewCellDidSelectPendingTransactions(_ cell: WalletOverviewCell) {
        assertionFailure("No pending tx in privacy wallet")
    }
    
    func walletOverviewCellDidSelectWatchingAddresses(_ cell: WalletOverviewCell) {
        assertionFailure("No watching address in privacy wallet")
    }
    
}
