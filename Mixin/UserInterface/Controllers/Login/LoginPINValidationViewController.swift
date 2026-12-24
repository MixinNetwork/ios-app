import UIKit
import MixinClient

final class LoginPINValidationViewController: FullscreenPINValidationViewController, CheckSessionEnvironmentChild {
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItems = [
            .tintedIcon(
                image: R.image.ic_title_more(),
                target: self,
                action: #selector(presentMoreActions(_:))
            ),
            .customerService(
                target: self,
                action: #selector(presentCustomerService(_:))
            ),
        ]
        EventReporting.report(event: .loginPINVerify, tags: ["type": "pin_verify"])
    }
    
    override func continueAction(_ sender: Any) {
        guard !isBusy else {
            return
        }
        isBusy = true
        let pin = pinField.text
        let client = session.client
        let logger = client.logs.login
        Task {
            do {
                try await session.tip.encrypt(pin: pin, body: .verify) { encryptedPIN, timestamp in
                    try await client.http.verifyPIN(encryptedPIN: encryptedPIN, timestamp: timestamp)
                }
                client.userDefaults.wallet[.lastPINVerifiedDate] = Date()
                logger.info(category: "LoginPINValidation", message: "Validated")
                client.userDefaults.user[.loginPINValidated] = true
                sessionEnvironmentChecker?.check(pin: pin)
            } catch HTTPClient.HTTPClientError.response(.malformedPin) {
                let account = await client.account
                logger.error(
                    category: "LoginPINValidation",
                    message: "malformedPin...hasPIN:\(account.hasPIN)...hasSafe:\(account.hasSafe)",
                )
                view.window?.rootViewController = LegacyPINViewController()
            } catch {
                logger.error(category: "LoginPINValidation", message: "Failed: \(error)")
                pinField.clear()
                defer {
                    isBusy = false
                }
                switch error {
                case HTTPClient.HTTPClientError.response(.tooManyRequests):
                    alert(R.string.localizable.error_pin_check_too_many_request())
                case HTTPClient.HTTPClientError.response(.incorrectPIN):
                    client.userDefaults.wallet[.lastPINVerifiedDate] = nil
                    do {
                        let logs: [AccountLog] = try await client.http.request(
                            method: .get,
                            path: "/logs?category=PIN_INCORRECT&limit=5",
                        )
                        let attempts = logs.compactMap {
                            DateFormatter.iso8601Full.date(from: $0.createdAt)
                        }.filter { -$0.timeIntervalSinceNow < 86400 }.count
                        if attempts >= 5 {
                            alert(R.string.localizable.error_pin_check_too_many_request())
                        } else {
                            alert(R.string.localizable.transfer_error_pin_incorrect_with_times("\(5 - attempts)"))
                        }
                    } catch {
                        alert(R.string.localizable.error_pin_incorrect())
                    }
                default:
                    alert(error.localizedDescription)
                }
            }
        }
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "login_pin_verify"],
        )
    }
    
    @objc private func presentMoreActions(_ sender: Any) {
        let sheet = UIAlertController(title: R.string.localizable.help(), message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.logs(), style: .default, handler: { _ in
            let logs = LogViewController(client: self.session.client, category: .all)
            let navigationController = GeneralAppearanceNavigationController(rootViewController: logs)
            self.present(navigationController, animated: true)
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.forget_pin(), style: .default, handler: { _ in
            let document = PopupTitledWebViewController(
                title: R.string.localizable.forget_pin(),
                subtitle: R.string.localizable.url_forget_pin(),
                url: .forgetPIN
            )
            self.present(document, animated: true)
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.switch_account(), style: .default, handler: { _ in
            Task {
                do {
                    try await self.session.client.signOut(reason: .userInitiated)
                } catch {
                    self.alert(error.localizedDescription)
                }
            }
        }))
        if #available(iOS 26.0, *), let source = sender as? UIBarButtonItem {
            sheet.popoverPresentationController?.sourceItem = source
        } else {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel))
        }
        present(sheet, animated: true)
    }
    
}
