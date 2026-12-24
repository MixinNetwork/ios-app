import UIKit
import Combine
import MixinClient

class TransferToPhoneQRCodeViewController: UIViewController {
    
    @IBOutlet weak var imageView: UIImageView!
    @IBOutlet weak var instructionsLabel: UILabel!
    @IBOutlet weak var imageViewHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var imageViewWidthConstraint: NSLayoutConstraint!
    
    private let session: SignedInSession
    
    private var observers: Set<AnyCancellable> = []
    private var server: DeviceTransferServer?
    private var sessionRevocationDeferral: MixinClient.SessionRevocationDeferral?
    private var hasTrasferStarted = false
    private var isListening = false
    
    init(session: SignedInSession) {
        self.session = session
        let nib = R.nib.transferToPhoneQRCodeView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.waiting_for_other_device()
        navigationItem.leftBarButtonItem = .tintedIcon(
            image: R.image.navigation_back(),
            target: self,
            action: #selector(goBack(_:))
        )
        instructionsLabel.attributedText = makeInstructions()
        sessionRevocationDeferral = session.client.deferSessionRevocation()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if sessionRevocationDeferral == nil {
            sessionRevocationDeferral = session.client.deferSessionRevocation()
        }
        restartServer()
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isListening {
            server?.stopListening()
        }
        let isLeavingHierarchy = isMovingFromParent
            || isBeingDismissed
            || navigationController == nil
        if !hasTrasferStarted, isLeavingHierarchy {
            checkLogout(isBackAction: false)
        }
    }
    
    @objc private func goBack(_ sender: Any) {
        checkLogout(isBackAction: true)
    }
    
}

extension TransferToPhoneQRCodeViewController {
    
    private func restartServer() {
        hasTrasferStarted = false
        isListening = false
        observers.forEach { $0.cancel() }
        observers.removeAll()
        let server: DeviceTransferServer
        do {
            server = try DeviceTransferServer(client: session.client)
        } catch {
            presentRestartServerAlert(message: error.localizedDescription)
            return
        }
        server.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.server(server, didChangeToState: state)
            }
            .store(in: &observers)
        server.$lastConnectionRejectedReason
            .sink { [weak self] reason in
                if let self, let reason {
                    self.server(server, didBlockConnection: reason)
                }
            }
            .store(in: &observers)
        self.server = server
        server.startListening() { [weak self, logger = session.client.logs.general] error in
            logger.info(category: "TransferToPhoneQRCode", message: "Failed to start listening: \(error)")
            DispatchQueue.main.async {
                self?.presentRestartServerAlert(message: error.localizedDescription)
            }
        }
    }
    
    private func presentRestartServerAlert(message: String?) {
        let controller = UIAlertController(title: R.string.localizable.connection_establishment_failed(), message: message, preferredStyle: .alert)
        controller.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: { (_) in
            self.session.client.logs.general.info(category: "TransferToPhoneQRCode", message: "Cancelled on failure")
            self.checkLogout(isBackAction: true)
        }))
        controller.addAction(UIAlertAction(title: R.string.localizable.retry(), style: .default, handler: { (_) in
            self.session.client.logs.general.info(category: "TransferToPhoneQRCode", message: "Restart server on failure")
            self.restartServer()
        }))
        present(controller, animated: true, completion: nil)
    }
    
    private func server(_ server: DeviceTransferServer, didChangeToState state: DeviceTransferServer.State) {
        assert(Thread.isMainThread)
        switch state {
        case .idle:
            isListening = false
            break
        case let .listening(hostname, port):
            isListening = true
            let context = DeviceTransferCommand.PushContext(hostname: hostname,
                                                            port: port,
                                                            code: server.code,
                                                            key: server.key,
                                                            userID: session.client.userID)
            let push = DeviceTransferCommand(action: .push(context))
            do {
                let jsonData = try JSONEncoder.default.encode(push)
                let data = jsonData.base64RawURLEncodedString()
                let content = "mixin://device-transfer?data=\(data)"
                let size = CGSize(width: imageViewWidthConstraint.constant,
                                  height: imageViewHeightConstraint.constant)
                imageView.image = UIImage(qrcode: content, size: size, foregroundColor: .black)
                session.client.logs.general.info(category: "TransferToPhoneQRCode", message: "Push command: \(push)")
            } catch {
                session.client.logs.general.error(category: "TransferToPhoneQRCode", message: "Unable to encode: \(error)")
            }
        case .transfer:
            isListening = false
            hasTrasferStarted = true
            observers.forEach { $0.cancel() }
            let progress = DeviceTransferProgressViewController(
                session: session,
                connection: .server(server, .phone),
            )
            navigationController?.pushViewController(progress, animated: true)
        case let .closed(reason):
            isListening = false
            switch reason {
            case .finished:
                break
            case .exception(let error):
                presentRestartServerAlert(message: error.localizedDescription)
            }
        }
    }
    
    private func server(_ server: DeviceTransferServer, didBlockConnection reason: DeviceTransferServer.ConnectionRejectedReason) {
        switch reason {
        case .mismatchedUser:
            alert(R.string.localizable.unable_synced_between_different_account(), message: nil)
        case .mismatchedCode:
            alert(R.string.localizable.connection_establishment_failed(), message: nil)
        }
        server.consumeLastConnectionBlockedReason()
    }
    
    private func makeInstructions() -> NSAttributedString {
        let indentation: CGFloat = 10
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.tabStops = [NSTextTab(textAlignment: .left, location: indentation)]
        paragraphStyle.defaultTabInterval = indentation
        paragraphStyle.lineSpacing = 2
        paragraphStyle.paragraphSpacing = 6
        paragraphStyle.headIndent = indentation
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.scaledFont(ofSize: 14, weight: .regular),
            .foregroundColor: R.color.text()!,
            .paragraphStyle: paragraphStyle
        ]
        let bulletAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.scaledFont(ofSize: 14, weight: .regular),
            .foregroundColor: R.color.text_tertiary()!
        ]
        let bullet = "• "
        let strings = [
            R.string.localizable.waiting_for_other_device_login(),
            R.string.localizable.waiting_for_other_device_scan(),
            R.string.localizable.keep_running_foreground()
        ]
        let bulletListString = NSMutableAttributedString()
        for string in strings {
            let formattedString: String
            if string == strings.last {
                formattedString = bullet + string
            } else {
                formattedString = bullet + string + "\n"
            }
            let attributedString = NSMutableAttributedString(string: formattedString, attributes: textAttributes)
            let rangeForBullet = NSString(string: formattedString).range(of: bullet)
            attributedString.addAttributes(bulletAttributes, range: rangeForBullet)
            bulletListString.append(attributedString)
        }
        return bulletListString
    }
    
    private func checkLogout(isBackAction: Bool) {
        session.client.logs.general.info(category: "TransferToPhoneQRCode", message: "Check logout: \(isBackAction)")
        let deferral = sessionRevocationDeferral
        sessionRevocationDeferral = nil
        let didTriggerSignOut = deferral?.release() ?? false
        if isBackAction, !didTriggerSignOut {
            navigationController?.popViewController(animated: true)
        }
    }
    
}
