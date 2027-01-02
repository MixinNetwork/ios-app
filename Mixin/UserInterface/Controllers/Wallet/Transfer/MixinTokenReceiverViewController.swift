import UIKit
import MixinClient

final class MixinTokenReceiverViewController: TokenReceiverViewController {
    
    private enum Destination {
        case addressBook
        case cashAccount
        case myWallets
        case contact
    }
    
    private let token: MixinTokenItem
    
    private var destinations: [Destination] = []
    private var cashAccount: CashAccount?
    
    init(session: SignedInSession, token: MixinTokenItem) {
        self.token = token
        super.init(session: session)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        navigationItem.titleView = WalletIdentifyingNavigationTitleView(
            title: R.string.localizable.send(),
            wallet: .privacy
        )
        headerView.loadTokenSummaryView().load(token: token)
        layoutTableHeaderView()
        
        tableView.dataSource = self
        tableView.delegate = self
        
        var destinations: [Destination] = [.addressBook, .cashAccount, .contact]
        Task { [weak self, token, session] in
            do {
                let store = session.web3Store
                let hasWallet = try await store.wallets.hasWallet(chainID: token.chainID)
                let hasSafeWallet = try await store.safeWallets.hasSafeWallet(chainID: token.chainID)
                if hasWallet || hasSafeWallet {
                    destinations.append(.myWallets)
                }
                let cashAccount: CashAccount? = try await session.client.properties.jsonObject(forKey: .cashAccount)
                guard let self else {
                    return
                }
                self.destinations = destinations
                self.cashAccount = cashAccount
                self.tableView.reloadData()
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenReceiverViewController")
            }
        }
    }
    
    override func continueAction(inputAddress: String) {
        AddressValidator.validate(
            session: session,
            string: inputAddress,
            withdrawing: token,
        ) { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case let .tagNeeded(input):
                self.nextButton?.isBusy = false
                self.navigationController?.pushViewController(input, animated: true)
            case let .addressVerified(token, destination):
                self.nextButton?.isBusy = false
                let inputAmount = WithdrawInputAmountViewController(session: session, tokenItem: token, destination: destination)
                self.navigationController?.pushViewController(inputAmount, animated: true)
                EventReporting.report(event: .sendRecipient, tags: ["type": destination.reportingType])
            case let .insufficientBalance(withdrawing, fee, destination):
                self.nextButton?.isBusy = false
                let insufficient = InsufficientBalanceViewController(
                    session: session,
                    intent: .withdraw(withdrawing: withdrawing, fee: fee),
                    receiver: .withdrawal(destination),
                )
                self.present(insufficient, animated: true)
            case let .withdrawPayment(payment, destination, fee):
                payment.checkPreconditions(
                    session: session,
                    withdrawTo: destination,
                    fee: fee,
                    on: self
                ) { reason in
                    self.nextButton?.isBusy = false
                    switch reason {
                    case .userCancelled, .loggedOut:
                        break
                    case .description(let message):
                        self.showError(description: message)
                    }
                } onSuccess: { (operation, issues) in
                    EventReporting.report(event: .sendRecipient, tags: ["type": destination.reportingType])
                    self.nextButton?.isBusy = false
                    let preview = WithdrawPreviewViewController(
                        issues: issues,
                        operation: operation,
                        amountDisplay: .byToken,
                    )
                    self.present(preview, animated: true)
                }
            }
        } onFailure: { [weak self] (error) in
            self?.showError(description: error.localizedDescription)
        }
    }
    
}

extension MixinTokenReceiverViewController: UITableViewDataSource {
        
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        destinations.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.sending_destination, for: indexPath)!
        let destination = destinations[indexPath.row]
        switch destination {
        case .addressBook:
            cell.iconImageView.image = R.image.token_receiver_address_book()
            cell.titleLabel.text = R.string.localizable.address_book()
            cell.titleTag = nil
            cell.descriptionLabel.text = R.string.localizable.send_to_address_description()
        case .cashAccount:
            cell.iconImageView.image = R.image.token_receiver_cash_account()
            cell.titleLabel.text = R.string.localizable.cash_account()
            if let account = cashAccount {
                cell.titleTag = .apy(account.displayAPY)
            } else {
                cell.titleTag = nil
            }
            cell.descriptionLabel.text = R.string.localizable.send_to_cash_account_description()
        case .myWallets:
            cell.iconImageView.image = R.image.token_receiver_wallet()
            cell.titleLabel.text = R.string.localizable.my_wallet()
            cell.titleTag = CrossWalletTransaction.isFeeWaived ? .free : nil
            cell.descriptionLabel.text = R.string.localizable.send_to_other_wallet_description()
        case .contact:
            cell.iconImageView.image = R.image.token_receiver_contact()
            cell.titleLabel.text = R.string.localizable.mixin_contact()
            cell.titleTag = .free
            cell.descriptionLabel.text = R.string.localizable.send_to_contact_description()
        }
        return cell
    }
    
}

extension MixinTokenReceiverViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch destinations[indexPath.row] {
        case .contact:
            let selector = TransferReceiverViewController(client: session.client)
            selector.onSelect = { [token] (user) in
                self.dismiss(animated: true) {
                    EventReporting.report(event: .sendRecipient, tags: ["type": "contact"])
                    let inputAmount = TransferInputAmountViewController(
                        session: self.session,
                        tokenItem: token,
                        receiver: .user(user)
                    )
                    self.navigationController?.pushViewController(inputAmount, animated: true)
                }
            }
            self.present(selector, animated: true)
        case .cashAccount:
            if let account = cashAccount {
                let input = AddCashInputAmountViewController(session: session, account: account, tokenItem: token)
                navigationController?.pushViewController(input, animated: true)
            } else {
                UIApplication.shared.homeNavigationController?.presentCashPage()
            }
        case .myWallets:
            EventReporting.report(event: .sendRecipient, tags: ["type": "wallet"])
            let selector = WalletSelectorViewController(
                session: session,
                intent: .pickReceiver,
                excluding: .privacy,
                supportingChainWith: token.chainID
            )
            selector.delegate = self
            present(selector, animated: true)
        case .addressBook:
            let book = AddressBookViewController(session: session, intent: .pickUp(token: token, onSelect: { [token] (address) in
                self.dismiss(animated: true) {
                    EventReporting.report(event: .sendRecipient, tags: ["type": "address_book"])
                    let inputAmount = WithdrawInputAmountViewController(
                        session: self.session,
                        tokenItem: token,
                        destination: .address(address)
                    )
                    self.navigationController?.pushViewController(inputAmount, animated: true)
                }
            }))
            present(book, animated: true)
        }
    }
}

extension MixinTokenReceiverViewController: WalletSelectorViewController.Delegate {
    
    func walletSelectorViewController(_ viewController: WalletSelectorViewController, didSelectWallet wallet: Wallet) {
        Task {
            do {
                switch wallet {
                case .privacy:
                    assertionFailure("Never transfer between Mixin Wallets through crypto network")
                case .common(let wallet):
                    let address = try await session.web3Store.addresses.address(
                        walletID: wallet.walletID,
                        chainID: token.chainID
                    )
                    guard let address else {
                        return
                    }
                    let inputAmount = WithdrawInputAmountViewController(
                        session: session,
                        tokenItem: token,
                        destination: .commonWallet(wallet, address)
                    )
                    navigationController?.pushViewController(inputAmount, animated: true)
                case .safe(let wallet):
                    let inputAmount = WithdrawInputAmountViewController(
                        session: session,
                        tokenItem: token,
                        destination: .safeWallet(wallet),
                    )
                    navigationController?.pushViewController(inputAmount, animated: true)
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenReceiverViewController")
            }
        }

    }
    
    func walletSelectorViewController(_ viewController: WalletSelectorViewController, didSelectMultipleWallets wallets: [Wallet]) {
        
    }
    
}
