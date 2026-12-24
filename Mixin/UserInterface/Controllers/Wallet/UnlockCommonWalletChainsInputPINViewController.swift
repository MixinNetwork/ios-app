import UIKit
import MixinClient

final class UnlockCommonWalletChainsInputPINViewController: FullscreenPINValidationViewController {
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
    }
    
    override func continueAction(_ sender: Any) {
        isBusy = true
        let pin = pinField.text
        Task {
            do {
                try await session.tip.registerDefaultCommonWalletIfNeeded(
                    pin: pin,
                    session: session,
                )
                session.client.userDefaults.wallet[.lastPINVerifiedDate] = Date()
                session.client.logs.web3.info(category: "UnlockChainsInputPIN", message: "Finished")
                (navigationController as? UnlockCommonWalletChainsNavigationController)?.onSuccess?()
                navigationController?.presentingViewController?.dismiss(animated: true)
            } catch {
                session.client.logs.web3.error(category: "UnlockChainsInputPIN", message: "Failed: \(error)")
                pinField.clear()
                isBusy = false
                alert(await PINVerificationFailureHandler.handle(error: error, client: session.client))
            }
        }
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            session: session,
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "unlock_common_wallet_chain"],
        )
    }
    
}
