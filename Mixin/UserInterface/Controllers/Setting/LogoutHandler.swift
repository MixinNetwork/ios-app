import UIKit

protocol LogoutHandler {
    
}

extension LogoutHandler where Self: UIViewController {
    
    func presentLogoutConfirmationAlert(session: SignedInSession) {
        let confirmation = UIAlertController(title: R.string.localizable.logout_confirmation(), message: nil, preferredStyle: .alert)
        confirmation.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        confirmation.addAction(UIAlertAction(title: R.string.localizable.log_out(), style: .destructive) { _ in
            Task { @MainActor in
                let options = AccountRecoveryOption.enabledOptions(account: await session.client.account)
                if options.isEmpty {
                    let context = PopupTip.RecoveryContext(
                        intent: .logoutConfirmation,
                        enabledOptions: options
                    )
                    let popup = PopupTipViewController(session: session, tip: .recovery(context))
                    self.present(popup, animated: true)
                } else {
                    let logout = LogoutValidationViewController(session: session)
                    let validation = AuthenticationViewController(session: session, intent: logout)
                    self.present(validation, animated: true)
                }
            }
        })
        present(confirmation, animated: true)
    }
    
}
