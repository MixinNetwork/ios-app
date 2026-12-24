import UIKit
import MixinClient

final class HiddenWeb3TokensViewController: HiddenTokensViewController {
    
    private let wallet: Web3Wallet
    private let availability: Web3Wallet.Availability
    
    private var tokens: [Web3TokenItem] = []
    
    init(session: SignedInSession, wallet: Web3Wallet, availability: Web3Wallet.Availability) {
        self.wallet = wallet
        self.availability = availability
        super.init(session: session)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.titleView = WalletIdentifyingNavigationTitleView(
            title: R.string.localizable.hidden_assets(),
            wallet: .common(wallet)
        )
        tableView.dataSource = self
        tableView.delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadData),
            name: Web3TokenExtraDAO.tokenVisibilityDidChangeNotification,
            object: nil
        )
        reloadData()
    }
    
    @objc private func reloadData() {
        let walletID = wallet.walletID
        Task { [weak self, session] in
            do {
                let tokens = try await session.web3Store.tokens.hiddenTokens(walletID: walletID)
                guard let self else {
                    return
                }
                self.tokens = tokens
                self.tableView.reloadData()
                self.tableView.checkEmpty(
                    dataCount: tokens.count,
                    text: R.string.localizable.no_hidden_assets(),
                    photo: R.image.emptyIndicator.ic_hidden_assets()!
                )
            } catch {
                session.client.logs.reportWalletError(error, category: "HiddenWeb3TokensViewController")
            }
        }
    }
    
}

extension HiddenWeb3TokensViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tokens.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let token = tokens[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.asset, for: indexPath)!
        cell.render(web3Token: token, currency: session.client.fiatCurrency)
        return cell
    }
    
}

extension HiddenWeb3TokensViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let token = tokens[indexPath.row]
        let viewController = Web3TokenViewController(
            session: session,
            wallet: wallet,
            token: token,
            availability: availability
        )
        navigationController?.pushViewController(viewController, animated: true)
    }
    
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let action = UIContextualAction(
            style: .destructive,
            title: R.string.localizable.show()
        ) { [weak self, walletID=wallet.walletID] (action, _, completion) in
            guard let self = self else {
                return
            }
            let token = self.tokens.remove(at: indexPath.row)
            self.tableView.deleteRows(at: [indexPath], with: .fade)
            Task { [session] in
                do {
                    EventReporting.report(event: .showAsset, tags: ["wallet": "web3", "source": "hidden_token_list"])
                    try await session.web3Store.tokens.unhide(walletID: walletID, assetID: token.assetID)
                } catch {
                    session.client.logs.reportWalletError(error, category: "HiddenWeb3TokensViewController")
                }
            }
            completion(true)
        }
        action.backgroundColor = .theme
        return UISwipeActionsConfiguration(actions: [action])
    }
    
}
