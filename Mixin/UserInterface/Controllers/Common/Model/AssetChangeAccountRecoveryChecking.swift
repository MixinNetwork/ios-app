import UIKit
import MixinClient

protocol AssetChangeAccountRecoveryChecking {
    var session: SignedInSession { get }
    var accountRecoverCheckingResponder: UIViewController? { get }
}

extension AssetChangeAccountRecoveryChecking where Self: UIViewController {
    
    var accountRecoverCheckingResponder: UIViewController? {
        self
    }
    
}

extension AssetChangeAccountRecoveryChecking {
    
    func withAccountRecoveryChecked(session: SignedInSession, onNext: @escaping () -> Void) {
        Task { @MainActor in
            guard let accountRecoverCheckingResponder else {
                return
            }
            let account = await session.client.account
            let enabledOptions = AccountRecoveryOption.enabledOptions(account: account)
            if enabledOptions.isEmpty {
                let context = PopupTip.RecoveryContext(
                    intent: .assetChangingConfirmation(onCancel: onNext),
                    enabledOptions: enabledOptions
                )
                let popup = PopupTipViewController(session: session, tip: .recovery(context))
                accountRecoverCheckingResponder.present(popup, animated: true)
            } else {
                onNext()
            }
        }
    }
    
}
