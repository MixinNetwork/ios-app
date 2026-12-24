import UIKit
import MixinClient

final class UsernameViewController: LoginInfoInputViewController, CheckSessionEnvironmentChild {
    
    private let client: MixinClient
    
    init(client: MixinClient) {
        self.client = client
        super.init(style: .secondary)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
        titleLabel.text = R.string.localizable.what_should_friends_call_you()
        textField.placeholder = R.string.localizable.username_placeholder()
        textField.delegate = self
        descriptionLabel.text = R.string.localizable.username_description()
        editingChangedAction(self)
        textField.becomeFirstResponder()
        EventReporting.report(event: .signUpFullname)
        if let name = makeDefaultUsername() {
            textField.text = name
            textField.selectAll(nil)
        }
    }
    
    override func continueToNext(_ sender: Any) {
        guard !continueButton.isBusy else {
            return
        }
        continueButton.isBusy = true
        let name = trimmedText
        Task {
            defer {
                continueButton.isBusy = false
            }
            do {
                let account = try await client.http.me(fullName: name, biography: nil, avatarBase64: nil)
                try await client.updateAccount(account)
                sessionEnvironmentChecker?.check(pin: nil)
            } catch {
                client.logs.login.error(category: "Set Username", message: "Failed: \(error)")
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
    @objc func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "username"],
        )
    }
    
    private func makeDefaultUsername() -> String? {
        let name = UIDevice.current.name
        let deviceName: String
        if name.range(of: "iPhone") != nil {
            deviceName = "iPhone"
        } else if name.range(of: "iPad") != nil {
            deviceName = "iPad"
        } else if name.range(of: "iPod") != nil {
            deviceName = "iPod"
        } else {
            return nil
        }
        let deviceNamePatterns = [String(format: "'s %@", deviceName),
                                  String(format: "’s %@", deviceName),
                                  String(format: "′s %@", deviceName),
                                  String(format: "的 %@", deviceName),
                                  String(format: "の%@", deviceName),
                                  String(format: "%@ of ", deviceName),
                                  String(format: "%@ de ", deviceName)]
        let forbiddenNames = ["administrator"]
        for deviceNamePattern in deviceNamePatterns {
            if name.contains(deviceNamePattern), let defaultUsername = name.components(separatedBy: deviceNamePattern).first {
                for forbiddenName in forbiddenNames {
                    if defaultUsername.lowercased().contains(forbiddenName) {
                        return nil
                    }
                }
                return defaultUsername
            }
        }
        return nil
    }
    
}

extension UsernameViewController: UITextFieldDelegate {
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        continueToNext(textField)
        return false
    }
    
}
