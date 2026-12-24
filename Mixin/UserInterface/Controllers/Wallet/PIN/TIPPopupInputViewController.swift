import UIKit
import MixinClient
import MixinReporting

final class TIPPopupInputViewController: PINValidationViewController {
    
    typealias ContinueActionSuccess = @MainActor @Sendable (_ pin: String) -> Void
    
    enum Action {
        case migrate((_ pin: String) -> Void)
        case `continue`(
            _ context: TIP.InterruptionContext,
            _ onSuccess: ContinueActionSuccess,
        )
    }
    
    struct ReportingError: Error, CustomNSError {
        
        let underlying: Error
        let location: String
        
        var errorUserInfo: [String : Any] {
            ["underlying": "\(underlying)", "location": location]
        }
        
    }
    
    private let action: Action
    
    private var oldPIN: String?
    
    init(session: SignedInSession, action: Action) {
        self.action = action
        super.init(session: session)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        switch action {
        case .migrate:
            titleLabel.text = R.string.localizable.enter_your_pin()
        case let .continue(context, _):
            switch context.action {
            case .change:
                if oldPIN == nil {
                    titleLabel.text = R.string.localizable.enter_your_old_pin()
                } else {
                    titleLabel.text = R.string.localizable.enter_your_new_pin()
                }
            case .create:
                titleLabel.text = R.string.localizable.enter_your_pin()
            case .migrate:
                if oldPIN == nil {
                    titleLabel.text = R.string.localizable.enter_your_old_pin()
                } else {
                    titleLabel.text = R.string.localizable.enter_your_new_pin()
                }
            }
        }
        descriptionLabel.text = nil
    }
    
    override func validate(pin: String) {
        switch action {
        case .migrate(let completion):
            Task { [session] in
                do {
                    try await session.tip.verifyPIN(pin)
                    self.presentingViewController?.dismiss(animated: true) {
                        completion(pin)
                    }
                } catch {
                    await showFailure(error)
                }
            }
        case let .continue(context, onSuccess):
            switch context.action {
            case .create:
                switch context.situation {
                case .pendingSign(let failedSigners):
                    continueCreate(with: pin, failedSigners: failedSigners, onSuccess: onSuccess)
                case .pendingUpdate:
                    continueCreate(with: pin, failedSigners: [], onSuccess: onSuccess)
                }
            case .change:
                if let old = oldPIN {
                    switch context.situation {
                    case .pendingSign(let failedSigners):
                        continueChange(old: old, isOldPINLegacy: false, new: pin, failedSigners: failedSigners, onSuccess: onSuccess)
                    case .pendingUpdate:
                        continueChange(old: old, isOldPINLegacy: false, new: pin, failedSigners: [], onSuccess: onSuccess)
                    }
                } else {
                    loadingIndicator.stopAnimating()
                    titleLabel.text = R.string.localizable.enter_your_new_pin()
                    descriptionLabel.text = nil
                    pinField.clear()
                    pinField.isHidden = false
                    pinField.receivesInput = true
                    self.oldPIN = pin
                }
            case .migrate:
                if let old = oldPIN {
                    let failedSigners: [TIPSigner]
                    switch context.situation {
                    case .pendingSign(let signers):
                        failedSigners = signers
                    case .pendingUpdate:
                        failedSigners = []
                    }
                    continueChange(old: old, isOldPINLegacy: true, new: pin, failedSigners: failedSigners, onSuccess: onSuccess)
                } else {
                    loadingIndicator.stopAnimating()
                    titleLabel.text = R.string.localizable.enter_your_new_pin()
                    descriptionLabel.text = nil
                    pinField.clear()
                    pinField.isHidden = false
                    pinField.receivesInput = true
                    self.oldPIN = pin
                }
            }
        }
    }
    
    private func continueCreate(
        with pin: String,
        failedSigners: [TIPSigner],
        onSuccess: @escaping ContinueActionSuccess,
    ) {
#if DEBUG
        if TIPDiagnostic.uiTestOnly {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                onSuccess("")
            }
            return
        }
#endif
        session.client.logs.tip.info(category: "TIPPopupInput", message: "Continue create with failed signers: \(failedSigners.map(\.index))")
        Task {
            do {
                let tip = session.tip
                _ = try await tip.createTIPPriv(
                    pin: pin,
                    failedSigners: failedSigners,
                    legacyPIN: nil,
                    forRecover: false,
                    progressHandler: nil,
                )
                tip.client.userDefaults.wallet[.lastPINVerifiedDate] = Date()
                tip.client.userDefaults.user[.loginPINValidated] = true
                presentingViewController?.dismiss(animated: true)
                onSuccess(pin)
            } catch {
                let reportingError = ReportingError(underlying: error, location: "ContinueCreate")
                ErrorReporting.report(error: reportingError)
                session.client.logs.tip.error(category: "TIPPopupInput", message: "Failed to create: \(error)")
                await showFailure(error)
            }
        }
    }
    
    private func continueChange(
        old: String,
        isOldPINLegacy: Bool,
        new: String,
        failedSigners: [TIPSigner],
        onSuccess: @escaping ContinueActionSuccess,
    ) {
#if DEBUG
        if TIPDiagnostic.uiTestOnly {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                onSuccess("")
            }
            return
        }
#endif
        session.client.logs.tip.info(category: "TIPPopupInput", message: "Continue change with failed signers: \(failedSigners.map(\.index))")
        Task {
            do {
                let tip = session.tip
                if isOldPINLegacy {
                    _ = try await tip.createTIPPriv(
                        pin: new,
                        failedSigners: failedSigners,
                        legacyPIN: old,
                        forRecover: false,
                        progressHandler: nil,
                    )
                } else {
                    let isCounterBalanced: Bool
                    switch action {
                    case .continue(let context, _):
                        isCounterBalanced = context.maxNodeCounter == context.accountTIPCounter
                    case .migrate:
                        isCounterBalanced = true
                    }
                    try await tip.updateTIPPriv(
                        oldPIN: old,
                        newPIN: new,
                        isCounterBalanced: isCounterBalanced,
                        failedSigners: failedSigners,
                        progressHandler: nil,
                    )
                }
                if tip.client.userDefaults.wallet[.payWithBiometricAuthentication] {
                    Keychain.shared.storePIN(pin: new)
                }
                tip.client.userDefaults.wallet[.periodicPINVerificationInterval] = PeriodicPINVerificationInterval.min
                tip.client.userDefaults.wallet[.lastPINVerifiedDate] = Date()
                tip.client.userDefaults.user[.loginPINValidated] = true
                session.client.logs.tip.info(category: "TIPPopupInput", message: "Changed successfully")
                presentingViewController?.dismiss(animated: true)
                onSuccess(new)
            } catch let error as TIPNode.Error {
                let reportingError = ReportingError(underlying: error, location: "ContinueChange.Node")
                ErrorReporting.report(error: reportingError)
                session.client.logs.tip.error(category: "TIPPopupInput", message: "Failed to change: \(error)")
                loadingIndicator.stopAnimating()
                titleLabel.text = R.string.localizable.enter_your_old_pin()
                descriptionLabel.textColor = .mixinRed
                descriptionLabel.text = error.localizedDescription
                pinField.isHidden = false
                pinField.clear()
                pinField.receivesInput = true
                oldPIN = nil
            } catch {
                let reportingError = ReportingError(underlying: error, location: "ContinueChange")
                ErrorReporting.report(error: reportingError)
                session.client.logs.tip.error(category: "TIPPopupInput", message: "Failed to change: \(error)")
                await showFailure(error)
                titleLabel.text = R.string.localizable.enter_your_old_pin()
                oldPIN = nil
            }
        }
    }
    
}
