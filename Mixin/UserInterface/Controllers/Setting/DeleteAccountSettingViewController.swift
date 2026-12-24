import UIKit
import MixinClient

final class DeleteAccountSettingViewController: SettingsTableViewController, LogoutHandler {
    
    private let tableHeaderView = R.nib.deleteAccountTableHeaderView(withOwner: nil)!
    private let dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [
            SettingsRow(title: R.string.localizable.delete_my_account(), titleStyle: .destructive)
        ]),
        SettingsSection(rows: [
            SettingsRow(title: R.string.localizable.log_out_instead()),
            SettingsRow(title: R.string.localizable.change_number_instead()),
        ])
    ])
    
    private lazy var captcha = Captcha(viewController: self, logger: session.client.logs.login)
    
    private let session: SignedInSession
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.delete_my_account()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        updateTableHeaderView()
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if view.bounds.width != tableHeaderView.frame.width {
            updateTableHeaderView()
        }
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory {
            updateTableHeaderView()
        }
    }
    
}

extension DeleteAccountSettingViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch indexPath.section {
        case 0:
            verifyPIN()
        default:
            switch indexPath.row {
            case 0:
                presentLogoutConfirmationAlert(session: session)
            default:
                changeNumber()
            }
        }
    }
    
}

extension DeleteAccountSettingViewController {
    
    private func updateTableHeaderView() {
        let sizeToFit = CGSize(width: view.bounds.width, height: UIView.layoutFittingExpandedSize.height)
        let headerHeight = tableHeaderView.sizeThatFits(sizeToFit).height
        tableHeaderView.frame.size = CGSize(width: view.bounds.width, height: headerHeight)
        tableView.tableHeaderView = tableHeaderView
    }
    
    private func checkAvailableAssets() {
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            do {
                let assets = try await session.client.tokens.positiveBalancedTokens()
                hud.hide()
                if assets.isEmpty {
                    presentVerificationConfirmation(account: await session.client.account)
                } else {
                    presentDeleteAccountHintWindow(assets: assets)
                }
            } catch {
                hud.hide()
                alert(error.localizedDescription)
            }
        }
    }
    
    private func changeNumber() {
        let verify = VerifyMobileNumberPINValidationViewController(session: session, intent: .changeMobileNumber)
        navigationController?.pushViewController(verify, animated: true)
    }
    
    private func presentVerificationConfirmation(account: Account) {
        let message: String?
        let phoneNumber: String?
        if let phone = account.phone, !account.isAnonymous {
            message = R.string.localizable.setting_delete_account_send(phone)
            phoneNumber = phone
        } else {
            message = nil
            phoneNumber = nil
        }
        let controller = UIAlertController(title: R.string.localizable.delete_my_account(), message: message, preferredStyle: .alert)
        controller.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .default, handler: nil))
        if let phoneNumber {
            controller.addAction(UIAlertAction(title: R.string.localizable.continue(), style: .default, handler: { _ in
                self.requestVerificationCode(for: phoneNumber, captchaToken: nil, displayingHUD: nil)
            }))
        } else {
            controller.addAction(UIAlertAction(title: R.string.localizable.delete(), style: .destructive, handler: { _ in
                let window = DeleteAccountConfirmWindow(session: self.session, verificationID: nil)
                self.present(window, animated: true)
            }))
        }
        present(controller, animated: true, completion: nil)
    }
    
    private func verifyPIN() {
        let window = DeleteAccountVerifyPinWindow(session: session, onSuccess: checkAvailableAssets)
        present(window, animated: true)
    }
    
    private func presentDeleteAccountHintWindow(assets: [MixinTokenItem]) {
        let window = DeleteAccountHintWindow(currency: session.client.fiatCurrency, assets: assets)
        window.onViewWallet = { [weak self] in
            self?.presentWallet()
        }
        window.onContinue = { [weak self] in
            guard let self else { return }
            Task { self.presentVerificationConfirmation(account: await self.session.client.account) }
        }
        present(window, animated: true)
    }
    
    private func presentWallet() {
        UIApplication.shared.homeNavigationController?.popToRootViewController(animated: false)
        if let tabBarController = UIApplication.shared.homeContainerViewController?.homeTabBarController {
            tabBarController.showWallet()
            let navigationController = tabBarController.selectedNavigationController
            if let container = navigationController.viewControllers.first as? WalletContainerViewController {
                navigationController.popToRootViewController(animated: false)
                container.switchToWalletSummary(animated: false)
            }
        }
    }
    
    private func requestVerificationCode(
        for phone: String,
        captchaToken token: CaptchaToken?,
        displayingHUD: Hud?
    ) {
        let hud: Hud
        if let displayingHUD {
            hud = displayingHUD
            hud.set(style: .busy, text: "")
        } else {
            hud = Hud()
            hud.show(style: .busy, text: "")
        }
        Task {
            do {
                let verification = try await session.client.http.requestPhoneVerification(
                    phone: phone,
                    purpose: VerificationPurpose.deactivate.rawValue,
                    salt: nil,
                    captchaParameters: token?.asVerificationParameters(),
                )
                hud.hide()
                let context = DeleteAccountContext(phoneNumber: phone, verificationID: verification.id)
                let vc = DeleteAccountVerifyCodeViewController(session: session, context: context)
                self.navigationController?.pushViewController(vc, animated: true)
            } catch let HTTPClient.HTTPClientError.response(error) where error == .requiresCaptcha {
                self.captcha.validate(errorDescription: error.description) { [weak self] (result) in
                    switch result {
                    case .success(let token):
                        self?.requestVerificationCode(for: phone, captchaToken: token, displayingHUD: hud)
                    case .cancel, .timedOut:
                        hud.hide()
                    }
                }
            } catch {
                hud.hide()
                self.alert(error.localizedDescription)
            }
        }
    }
    
}
