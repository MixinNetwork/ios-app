import UIKit
import MixinClient

final class LoginLogViewController: UIViewController {
    
    @IBOutlet weak var titleView: PopupTitleView!
    @IBOutlet weak var textView: UITextView!
    
    override func viewDidLoad() {
        super.viewDidLoad()
        titleView.titleLabel.text = R.string.localizable.mixin_logs()
        titleView.closeButton.addTarget(self, action: #selector(close(_:)), for: .touchUpInside)
        let trayView = R.nib.authenticationPreviewDoubleButtonTrayView(withOwner: nil)!
        UIView.performWithoutAnimation {
            trayView.leftButton.setTitle(R.string.localizable.save(), for: .normal)
            trayView.leftButton.layoutIfNeeded()
            trayView.rightButton.setTitle(R.string.localizable.copy(), for: .normal)
            trayView.rightButton.layoutIfNeeded()
        }
        view.addSubview(trayView)
        trayView.snp.makeConstraints { make in
            make.top.equalTo(textView.snp.bottom)
            make.leading.trailing.bottom.equalTo(view.safeAreaLayoutGuide)
        }
        trayView.leftButton.addTarget(self, action: #selector(saveLog(_:)), for: .touchUpInside)
        trayView.rightButton.addTarget(self, action: #selector(copyLog(_:)), for: .touchUpInside)
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        textView.textContainer.lineFragmentPadding = 0
        trayView.leftButton.isEnabled = false
        Task {
            do {
                switch AppDelegate.current.sessionHost.sessionState {
                case let .onboarding(client):
                    textView.text = try await client.loginLog()
                case let .signedIn(session):
                    textView.text = try await session.client.loginLog()
                case .launching, .failed, .protectedDataUnavailable, .requiresUpdate:
                    throw MixinClientError.clientInactive
                }
                trayView.leftButton.isEnabled = true
            } catch {
                textView.text = error.localizedDescription
            }
        }
    }
    
    @objc private func close(_ sender: Any) {
        presentingViewController?.dismiss(animated: true)
    }
    
    @objc private func saveLog(_ sender: Any) {
        do {
            let container = try AppGroupContainer.resolve(
                groupIdentifier: MixinClientConfiguration.appGroupIdentifier,
            )
            let share = UIActivityViewController(
                activityItems: [container.loginLogURL],
                applicationActivities: nil,
            )
            share.popoverPresentationController?.sourceView = sender as? UIView
            present(share, animated: true)
        } catch {
            alert(error.localizedDescription)
        }
    }
    
    @objc private func copyLog(_ sender: Any) {
        UIPasteboard.general.string = textView.text
            .components(separatedBy: "\n")
            .suffix(256)
            .joined(separator: "\n")
        showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
    }
    
}
