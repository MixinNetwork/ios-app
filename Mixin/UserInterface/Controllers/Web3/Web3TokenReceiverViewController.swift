import UIKit
import MixinClient

final class Web3TokenReceiverViewController: TokenReceiverViewController {
    
    private enum Receiver {
        case addressBook
        case contact
        case myWallets
    }
    
    private let payment: Web3SendingTokenPayment
    private let receivers: [Receiver] = [.addressBook, .contact, .myWallets]
    
    init(session: SignedInSession, payment: Web3SendingTokenPayment) {
        self.payment = payment
        super.init(session: session)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        navigationItem.titleView = WalletIdentifyingNavigationTitleView(
            title: R.string.localizable.send(),
            wallet: .common(payment.wallet)
        )
        headerView.loadTokenSummaryView().load(web3Token: payment.token)
        layoutTableHeaderView()
        
        tableView.dataSource = self
        tableView.delegate = self
        tableView.reloadData()
    }
    
    override func continueAction(inputAddress: String) {
        Web3AddressValidator.validate(
            session: session,
            string: inputAddress,
            payment: payment
        ) { [weak self] result in
            guard let self else {
                return
            }
            self.nextButton?.isBusy = false
            switch result {
            case let .address(address, label):
                let addressPayment = Web3SendingTokenToAddressPayment(
                    payment: payment,
                    toAddress: address,
                    toAddressLabel: label
                )
                let input = Web3TransferInputAmountViewController(session: session, payment: addressPayment)
                self.navigationController?.pushViewController(input, animated: true)
            case let .insufficientBalance(transferring, fee, address, label):
                let insufficient = InsufficientBalanceViewController(
                    session: session,
                    intent: .commonWalletTransfer(
                        wallet: payment.wallet,
                        transferring: transferring,
                        fee: fee,
                    ),
                    receiver: .address(address, label: label),
                )
                self.present(insufficient, animated: true)
            case let .transfer(operation, label):
                let transfer = Web3TransferPreviewViewController(
                    session: session,
                    operation: operation,
                    proposer: .user(toAddressLabel: label)
                )
                transfer.manipulateNavigationStackOnFinished = true
                Web3PopupCoordinator.enqueue(popup: .request(transfer))
            case let .rentExemptionFailed(reason):
                self.showError(description: reason.localizedDescription)
            }
        } onFailure: { [weak self] error in
            self?.showError(description: error.localizedDescription)
        }
    }
    
}

extension Web3TokenReceiverViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        receivers.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.sending_destination, for: indexPath)!
        switch receivers[indexPath.row] {
        case .addressBook:
            cell.iconImageView.image = R.image.token_receiver_address_book()
            cell.titleLabel.text = R.string.localizable.address_book()
            cell.titleTag = nil
            cell.descriptionLabel.text = R.string.localizable.send_to_address_description()
        case .contact:
            cell.iconImageView.image = R.image.token_receiver_contact()
            cell.titleLabel.text = R.string.localizable.mixin_contact()
            cell.titleTag = CrossWalletTransaction.isFeeWaived ? .free : nil
            cell.descriptionLabel.text = R.string.localizable.send_to_contact_common_wallet_description()
        case .myWallets:
            cell.iconImageView.image = R.image.token_receiver_wallet()
            cell.titleLabel.text = R.string.localizable.my_wallet()
            cell.titleTag = CrossWalletTransaction.isFeeWaived ? .free : nil
            cell.descriptionLabel.text = R.string.localizable.send_to_other_wallet_description()
        }
        return cell
    }
    
}

extension Web3TokenReceiverViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch receivers[indexPath.row] {
        case .addressBook:
            EventReporting.report(event: .sendRecipient, tags: ["type": "address_book"])
            let token = payment.token
            let book = AddressBookViewController(session: session, intent: .pickUp(token: token, onSelect: { [payment] (address) in
                self.dismiss(animated: true) {
                    let payment = Web3SendingTokenToAddressPayment(
                        payment: payment,
                        toAddress: address.destination,
                        toAddressLabel: .addressBook(address.label)
                    )
                    let inputAmount = Web3TransferInputAmountViewController(session: self.session, payment: payment)
                    self.navigationController?.pushViewController(inputAmount, animated: true)
                }
            }))
            present(book, animated: true)
        case .contact:
            EventReporting.report(event: .sendRecipient, tags: ["type": "contact"])
            let selector = TransferReceiverViewController(client: session.client)
            selector.onSelect = { [payment] user in
                self.dismiss(animated: true) {
                    let loader = LoadContactCommonWalletAddressViewController(
                        session: self.session,
                        payment: payment,
                        user: user,
                        chainID: payment.chain.chainID,
                    )
                    self.navigationController?.pushViewController(loader, animated: true)
                }
            }
            present(selector, animated: true)
        case .myWallets:
            EventReporting.report(event: .sendRecipient, tags: ["type": "wallet"])
            let selector = WalletSelectorViewController(
                session: session,
                intent: .pickReceiver,
                excluding: .common(payment.wallet),
                supportingChainWith: payment.token.chainID
            )
            selector.delegate = self
            present(selector, animated: true)
        }
    }
    
}

extension Web3TokenReceiverViewController: WalletSelectorViewController.Delegate {
    
    func walletSelectorViewController(_ viewController: WalletSelectorViewController, didSelectWallet wallet: Wallet) {
        switch wallet {
        case .privacy:
            sendToPrivacyWallet()
        case .common(let wallet):
            send(to: wallet)
        case .safe(let wallet):
            send(to: wallet)
        }
    }
    
    func walletSelectorViewController(_ viewController: WalletSelectorViewController, didSelectMultipleWallets wallets: [Wallet]) {
        
    }
    
}

extension Web3TokenReceiverViewController {
    
    private enum PaymentError: Error {
        case noValidEntry
    }
    
    private func sendToPrivacyWallet() {
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task { [session, payment, weak self] in
            do {
                let chainID = payment.chain.chainID
                let entries = try await session.client.http.depositEntries(
                    assetID: payment.token.assetID,
                    chainID: chainID,
                    amount: nil,
                )
                try await session.client.replaceDepositEntries(entries, chainID: chainID)
                if let entry = entries.first(where: { $0.chainID == chainID && $0.isPrimary }) {
                    let payment = Web3SendingTokenToAddressPayment(
                        payment: payment,
                        toAddress: entry.destination,
                        toAddressLabel: .wallet(.privacy)
                    )
                    await MainActor.run {
                        guard let self else {
                            return
                        }
                        hud.hide()
                        let input = Web3TransferInputAmountViewController(session: session, payment: payment)
                        self.navigationController?.pushViewController(input, animated: true)
                    }
                } else {
                    throw PaymentError.noValidEntry
                }
            } catch {
                await MainActor.run {
                    hud.set(style: .error, text: error.localizedDescription)
                    hud.scheduleAutoHidden()
                }
            }
        }
    }
    
    private func send(to wallet: Web3Wallet) {
        Task {
            let address = try await session.web3Store.addresses.address(
                walletID: wallet.walletID,
                chainID: payment.chain.chainID
            )
            guard let destination = address?.destination else {
                return
            }
            let payment = Web3SendingTokenToAddressPayment(
                payment: payment,
                toAddress: destination,
                toAddressLabel: try await .receivingWallet(wallet, client: session.client)
            )
            let input = Web3TransferInputAmountViewController(session: session, payment: payment)
            navigationController?.pushViewController(input, animated: true)
        }
    }
    
    private func send(to wallet: SafeWallet) {
        let payment = Web3SendingTokenToAddressPayment(
            payment: payment,
            toAddress: wallet.address,
            toAddressLabel: .wallet(.safe(wallet))
        )
        let input = Web3TransferInputAmountViewController(session: session, payment: payment)
        navigationController?.pushViewController(input, animated: true)
    }
    
}
