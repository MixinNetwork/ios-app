import UIKit
import Combine
import MixinClient

final class Web3SignViewController: WalletIdentifyingAuthenticationPreviewViewController {
    
    enum SignRequestError: Error {
        case mismatchedAddress
    }
    
    private let operation: Web3SignOperation
    
    private var stateObserver: AnyCancellable?
    
    init(session: SignedInSession, operation: Web3SignOperation) {
        self.operation = operation
        super.init(session: session, wallet: .common(operation.wallet), warnings: [])
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        stateObserver = operation.$state.sink { [weak self] state in
            self?.reloadData(state: state)
        }
        reloadData(state: operation.state)
    }
    
    override func close(_ sender: Any) {
        super.close(sender)
        operation.rejectRequestIfSignatureNotSent()
    }
    
    override func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        super.presentationControllerDidDismiss(presentationController)
        operation.rejectRequestIfSignatureNotSent()
    }
    
    override func tableView(_ tableView: UITableView, didSelectRow row: Row) {
        switch row {
        case let .web3Message(_, message):
            guard presentedViewController == nil, transitionCoordinator == nil else {
                return
            }
            let preview = TextPreviewViewController(client: session.client, text: .plain(message))
            present(preview, animated: true)
        default:
            break
        }
    }
    
    override func performAction(with pin: String) {
        operation.start(session: session, with: pin)
    }
    
    private func reloadData(state: Web3SignOperation.State) {
        switch state {
        case .pending:
            tableHeaderView.setIcon { imageView in
                if let operation = operation as? Web3SignWithWalletConnectOperation {
                    imageView.sd_setImage(with: operation.session.iconURL)
                } else {
                    imageView.image = R.image.web3_sign_transfer()
                }
            }
            layoutTableHeaderView(title: R.string.localizable.web3_message_request(),
                                  subtitle: R.string.localizable.web3_ensure_trust())
            let feeTokenValue = CurrencyFormatter.localizedString(from: Decimal(0), format: .precision, sign: .never)
            let feeFiatMoneyValue = CurrencyFormatter.localizedString(
                from: Decimal(0),
                format: .fiatMoneyPrecision,
                sign: .never,
                symbol: .currencySymbol(session.client.fiatCurrency),
            )
            reloadData(with: [
                .web3Message(caption: R.string.localizable.unsigned_message(), message: operation.humanReadableMessage),
                .amount(caption: .fee, token: feeTokenValue, fiatMoney: feeFiatMoneyValue, display: .byToken, boldPrimaryAmount: false),
                .doubleLineInfo(
                    caption: .from,
                    primary: operation.proposer.name,
                    secondary: .plain(operation.proposer.host),
                    infoAction: nil,
                ),
                .address(caption: .wallet, address: operation.address.destination, label: .wallet(.common(operation.wallet))),
                .info(caption: .network, content: operation.chain.name, action: nil)
            ])
        case .signing:
            canDismissInteractively = false
            tableHeaderView.setIcon(progress: .busy)
            layoutTableHeaderView(title: R.string.localizable.web3_signing(),
                                  subtitle: R.string.localizable.web3_ensure_trust())
            replaceTrayView(with: nil, animation: .vertical)
        case .signingFailed(let error):
            canDismissInteractively = true
            tableHeaderView.setIcon(progress: .failure)
            layoutTableHeaderView(title: R.string.localizable.web3_signing_failed(),
                                  subtitle: error.localizedDescription,
                                  style: .destructive)
            tableView.setContentOffset(.zero, animated: true)
            loadDoubleButtonTrayView(leftTitle: R.string.localizable.cancel(),
                                     leftAction: #selector(close(_:)),
                                     rightTitle: R.string.localizable.retry(),
                                     rightAction: #selector(confirm(_:)),
                                     animation: .vertical)
        case .sending:
            layoutTableHeaderView(title: R.string.localizable.sending(),
                                  subtitle: R.string.localizable.web3_ensure_trust())
        case .sendingFailed(let error):
            canDismissInteractively = true
            tableHeaderView.setIcon(progress: .failure)
            layoutTableHeaderView(title: R.string.localizable.sending_failed(),
                                  subtitle: error.localizedDescription,
                                  style: .destructive)
            tableView.setContentOffset(.zero, animated: true)
            loadDoubleButtonTrayView(leftTitle: R.string.localizable.cancel(),
                                     leftAction: #selector(close(_:)),
                                     rightTitle: R.string.localizable.retry(),
                                     rightAction: #selector(operation.resendSignature(_:)),
                                     animation: .vertical)
        case .success:
            canDismissInteractively = true
            tableHeaderView.setIcon(progress: .success)
            layoutTableHeaderView(title: R.string.localizable.sending_success(),
                                  subtitle: R.string.localizable.web3_signing_message_success())
            tableView.setContentOffset(.zero, animated: true)
            loadSingleButtonTrayView(title: R.string.localizable.done(),
                                     action:  #selector(close(_:)))
        }
    }
    
}

extension Web3SignViewController: Web3PopupViewController {
    
    func reject() {
        operation.reject()
    }
    
}
