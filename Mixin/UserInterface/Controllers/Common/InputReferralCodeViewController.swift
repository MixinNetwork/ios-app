import UIKit
import MixinServices

final class InputReferralCodeViewController: UIViewController {
    
    enum Source {
        case manualSelection
        case deeplink
    }
    
    @IBOutlet weak var contentStackView: UIStackView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var inputSectionView: UIView!
    @IBOutlet weak var codeFieldTitleLabel: UILabel!
    @IBOutlet weak var codeField: UITextField!
    @IBOutlet weak var startInputButton: UIButton!
    @IBOutlet weak var benefitLabel: UILabel!
    @IBOutlet weak var errorDescriptionLabel: UILabel!
    @IBOutlet weak var confirmButton: ConfigurationBasedBusyButton!
    @IBOutlet weak var laterButton: UIButton!
    
    private let initialCode: String?
    private let source: Source
    private let codeCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
    private let codeCount = 6
    private let legacyCodeCount = 8
    
    private var isBusy = false {
        didSet {
            confirmButton.isBusy = isBusy
            laterButton.isEnabled = !isBusy
        }
    }
    
    init(code: String?, source: Source) {
        self.initialCode = code
        self.source = source
        let nib = R.nib.inputReferralCodeView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        presentationController?.delegate = self
        
        titleLabel.text = switch source {
        case .manualSelection:
            R.string.localizable.apply_referral_code()
        case .deeplink:
            R.string.localizable.referred_by_a_friend()
        }
        contentStackView.setCustomSpacing(32, after: titleLabel)
        
        inputSectionView.layer.cornerRadius = 8
        inputSectionView.layer.masksToBounds = true
        codeFieldTitleLabel.text = R.string.localizable.referral_code()
        codeFieldTitleLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        codeField.font = UIFontMetrics.default.scaledFont(
            for: .systemFont(ofSize: 16, weight: .semibold)
        )
        codeField.adjustsFontForContentSizeCategory = true
        if let initialCode, !initialCode.isEmpty {
            codeField.text = initialCode
            startInputButton.isHidden = true
        }
        codeField.delegate = self
        benefitLabel.text = R.string.localizable.apply_referral_code_benefit()
        startInputButton.configuration?.title = R.string.localizable.referral_code()
        
        confirmButton.configuration?.attributedTitle = {
            var attributes = AttributeContainer()
            attributes.font = UIFontMetrics.default.scaledFont(
                for: .systemFont(ofSize: 16, weight: .medium)
            )
            attributes.foregroundColor = .white
            return AttributedString(
                R.string.localizable.preview(),
                attributes: attributes
            )
        }()
        confirmButton.titleLabel?.adjustsFontForContentSizeCategory = true
        
        laterButton.configuration?.attributedTitle = {
            let text = switch source {
            case .manualSelection:
                R.string.localizable.later()
            case .deeplink:
                R.string.localizable.cancel()
            }
            var attributes = AttributeContainer()
            attributes.font = UIFontMetrics.default.scaledFont(
                for: .systemFont(ofSize: 16, weight: .medium)
            )
            attributes.foregroundColor = R.color.theme()
            return AttributedString(text, attributes: attributes)
        }()
        laterButton.titleLabel?.adjustsFontForContentSizeCategory = true
        
        detectCode()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(detectCode),
            name: UITextField.textDidChangeNotification,
            object: codeField
        )
        reporter.report(event: .referralInput)
    }
    
    @IBAction func startInput(_ sender: Any) {
        startInputButton.isHidden = true
        codeField.becomeFirstResponder()
    }
    
    @IBAction func confirm(_ sender: Any) {
        guard let code = codeField.text?.uppercased() else {
            return
        }
        errorDescriptionLabel.isHidden = true
        isBusy = true
        AppsFlyerService.shared.clearPendingReferralCode()
        Task { [weak self] in
            do {
                let info = try await ReferralAPI.referralCodeInfo(code: code)
                guard
                    let percent = Decimal(string: info.inviteePercent, locale: .enUSPOSIX),
                    let percentage = NumberFormatter.percentage.string(decimal: percent)
                else {
                    throw RequestError.invalidPercent
                }
                let inviter: UserItem
                if let user = UserDAO.shared.getUser(userId: info.inviterUserID) {
                    inviter = user
                } else {
                    let response = try await UserAPI.user(userID: info.inviterUserID)
                    UserDAO.shared.updateUsers(users: [response])
                    inviter = UserItem.createUser(from: response)
                }
                await MainActor.run {
                    guard let self, let presentingViewController = self.presentingViewController else {
                        return
                    }
                    self.isBusy = false
                    let apply = ApplyReferralCodeViewController(
                        code: info.code,
                        precentage: percentage,
                        inviter: inviter
                    )
                    presentingViewController.dismiss(animated: true) {
                        presentingViewController.present(apply, animated: true)
                    }
                }
            } catch {
                guard let self else {
                    return
                }
                self.isBusy = false
                self.errorDescriptionLabel.text = error.localizedDescription
                self.errorDescriptionLabel.isHidden = false
            }
        }
    }
    
    @IBAction func close(_ sender: Any) {
        presentingViewController?.dismiss(animated: true)
        AppsFlyerService.shared.clearPendingReferralCode()
        reporter.report(event: .referralEnd, tags: ["status": "cancel"])
    }
    
    @objc private func detectCode() {
        if let code = codeField.text,
           code.count == codeCount || code.count == legacyCodeCount,
           code.unicodeScalars.allSatisfy(codeCharacters.contains(_:))
        {
            confirmButton.isEnabled = true
        } else {
            confirmButton.isEnabled = false
        }
    }
    
}

extension InputReferralCodeViewController: UITextFieldDelegate {
    
    func textFieldDidEndEditing(_ textField: UITextField, reason: UITextField.DidEndEditingReason) {
        if textField.text?.isEmpty ?? true {
            startInputButton.isHidden = false
        }
        codeField.text = codeField.text?.uppercased()
    }
    
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        guard string.isEmpty || string.unicodeScalars.allSatisfy(codeCharacters.contains(_:)) else {
            return false
        }
        let text = (textField.text ?? "") as NSString
        let newText = text.replacingCharacters(in: range, with: string)
        return newText.count <= legacyCodeCount
    }
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }
    
}

extension InputReferralCodeViewController: UIAdaptivePresentationControllerDelegate {
    
    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        switch source {
        case .manualSelection:
            !isBusy
        case .deeplink:
            false
        }
    }
    
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        reporter.report(event: .referralEnd, tags: ["status": "cancel"])
    }
    
}

extension InputReferralCodeViewController {
    
    private enum RequestError: Error, LocalizedError {
        
        case invalidPercent
        
        var errorDescription: String? {
            R.string.localizable.data_parsing_error()
        }
        
    }
    
}
