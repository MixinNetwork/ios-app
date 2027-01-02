import UIKit
import MixinClient

final class EditAddressPreviewViewController: AuthenticationPreviewViewController {
    
    enum Action {
        case add
        case update
        case delete(id: String)
    }
    
    
    var onSavingSuccess: (() -> Void)?
    
    private let token: any OnChainToken
    private let label: String
    private let destination: String
    private let tag: String
    private let action: Action
    
    private var savedAddress: Address?
    
    init(session: SignedInSession, token: any OnChainToken, label: String, destination: String, tag: String, action: Action) {
        self.token = token
        self.label = label
        self.destination = destination
        self.tag = tag
        self.action = action
        super.init(session: session, warnings: [])
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        if let chain = token.chain {
            tableHeaderView.setIcon(chain: chain)
        }
        switch action {
        case .add:
            EventReporting.report(event: .addAddressPreview)
            tableHeaderView.titleLabel.text = R.string.localizable.confirm_adding_address()
            tableHeaderView.subtitleTextView.text = R.string.localizable.review_address_hint()
        case .update:
            tableHeaderView.titleLabel.text = R.string.localizable.confirm_editing_address()
            tableHeaderView.subtitleTextView.text = R.string.localizable.review_address_hint()
        case .delete:
            tableHeaderView.titleLabel.text = R.string.localizable.confirm_deleting_address()
            tableHeaderView.subtitleTextView.text = R.string.localizable.delete_address_description()
        }
        
        var rows: [Row] = [
            .info(caption: .label, content: label, action: nil),
            .info(caption: .address, content: destination, action: nil),
        ]
        if !tag.isEmpty {
            let caption: Caption = token.usesTag ? .tag : .memo
            rows.append(.info(caption: caption, content: tag, action: nil))
        }
        rows.append(.info(caption: .network, content: token.depositNetworkName ?? "", action: nil))
        reloadData(with: rows)
    }
    
    override func performAction(with pin: String) {
        canDismissInteractively = false
        tableHeaderView.setIcon(progress: .busy)
        switch action {
        case .add:
            layoutTableHeaderView(title: R.string.localizable.adding_address(),
                                  subtitle: R.string.localizable.address_adding_description())
        case .update:
            layoutTableHeaderView(title: R.string.localizable.editing_address(),
                                  subtitle: R.string.localizable.address_editing_description())
        case .delete:
            layoutTableHeaderView(title: R.string.localizable.deleting_address(),
                                  subtitle: nil)
        }
        replaceTrayView(with: nil, animation: .vertical)
        Task {
            defer {
                canDismissInteractively = true
            }
            do {
                switch action {
                case .add, .update:
                    let body = try TIPBody.addAddress(
                        assetID: token.assetID,
                        publicKey: destination,
                        keyTag: tag,
                        name: label,
                    )
                    let encryptedPIN = try await session.tip.encryptTIPPIN(pin: pin, body: body)
                    let address = try await session.client.http.saveWithdrawalAddress(
                        chainID: token.chainID,
                        assetID: token.assetID,
                        destination: destination,
                        tag: tag,
                        label: label,
                        encryptedPIN: encryptedPIN,
                    )
                    do {
                        try await session.client.saveWithdrawalAddresses([address])
                    } catch {
                        // Already saved on the server. The address book syncs it later.
                        session.client.logs.reportWalletError(error, category: "EditAddressPreview")
                    }
                    savedAddress = address
                    loadSuccessViews()
                    onSavingSuccess?()
                case .delete(let id):
                    let body = try TIPBody.removeAddress(addressID: id)
                    let encryptedPIN = try await session.tip.encryptTIPPIN(pin: pin, body: body)
                    try await session.client.http.deleteWithdrawalAddress(id: id, encryptedPIN: encryptedPIN)
                    do {
                        try await session.client.deleteWithdrawalAddress(id: id)
                    } catch {
                        // Already deleted on the server
                        session.client.logs.reportWalletError(error, category: "EditAddressPreview")
                    }
                    savedAddress = nil
                    loadSuccessViews()
                }
            } catch {
                savedAddress = nil
                let description: String
                switch error {
                case HTTPClient.HTTPClientError.response(.malformedAddress):
                    if token.isEOSChain {
                        description = R.string.localizable.invalid_malformed_address_eos_hint()
                    } else if token.isERC20 {
                        description = R.string.localizable.invalid_malformed_address_hint("Ethereum(ERC20) \(token.symbol)")
                    } else {
                        description = R.string.localizable.invalid_malformed_address_hint(token.symbol)
                    }
                default:
                    description = error.localizedDescription
                }
                loadFailureViews(errorDescription: description)
            }
        }
    }
    
    private func loadSuccessViews() {
        tableHeaderView.setIcon(progress: .success)
        switch action {
        case .add:
            layoutTableHeaderView(title: R.string.localizable.address_added(),
                                  subtitle: R.string.localizable.address_added_description())
        case .update:
            layoutTableHeaderView(title: R.string.localizable.address_edited(),
                                  subtitle: R.string.localizable.address_edited_description())
        case .delete:
            layoutTableHeaderView(title: R.string.localizable.address_deleted(), subtitle: nil)
        }
        tableView.setContentOffset(.zero, animated: true)
        loadSingleButtonTrayView(title: R.string.localizable.done(), action:  #selector(close(_:)))
    }
    
    private func loadFailureViews(errorDescription: String) {
        tableHeaderView.setIcon(progress: .failure)
        let title = switch action {
        case .add:
            R.string.localizable.adding_address_failed()
        case .update:
            R.string.localizable.editing_address_failed()
        case .delete:
            R.string.localizable.deleting_address_failed()
        }
        layoutTableHeaderView(title: title, subtitle: errorDescription, style: .destructive)
        tableView.setContentOffset(.zero, animated: true)
        loadDoubleButtonTrayView(leftTitle: R.string.localizable.cancel(),
                                 leftAction: #selector(self.close(_:)),
                                 rightTitle: R.string.localizable.retry(),
                                 rightAction: #selector(self.confirm(_:)),
                                 animation: .vertical)
    }
    
}
