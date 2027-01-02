import UIKit
import MixinClient

final class HiddenMixinTokensViewController: HiddenTokensViewController {
    
    private var tokens: [MixinTokenItem] = []
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.titleView = WalletIdentifyingNavigationTitleView(
            title: R.string.localizable.hidden_assets(),
            wallet: .privacy
        )
        tableView.dataSource = self
        tableView.delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadData),
            name: UserStore.Tokens.visibilityDidChangeNotification,
            object: nil
        )
        reloadData()
    }
    
    @objc private func reloadData() {
        Task { [weak self, session] in
            do {
                let tokens = try await session.client.tokenItems(hidden: true, includesZeroBalanceItems: true, limit: nil)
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
                session.client.logs.reportWalletError(error, category: "HiddenMixinTokensViewController")
            }
        }
    }
    
}

extension HiddenMixinTokensViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tokens.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let token = tokens[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.asset, for: indexPath)!
        cell.render(token: token, attributedSymbol: nil, currency: session.client.fiatCurrency)
        return cell
    }
    
}

extension HiddenMixinTokensViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let token = tokens[indexPath.row]
        let viewController = MixinTokenViewController(session: session, token: token)
        navigationController?.pushViewController(viewController, animated: true)
        EventReporting.report(event: .assetDetail, tags: ["wallet": "main", "source": "hidden_assets"])
    }
    
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let action = UIContextualAction(style: .destructive, title: R.string.localizable.show()) { [weak self] (action, _, completion) in
            guard let self = self else {
                return
            }
            let token = self.tokens.remove(at: indexPath.row)
            self.tableView.deleteRows(at: [indexPath], with: .fade)
            Task { [session] in
                do {
                    EventReporting.report(event: .showAsset, tags: ["wallet": "main", "source": "hidden_token_list"])
                    let extra = TokenExtra(
                        assetID: token.assetID,
                        kernelAssetID: token.kernelAssetID,
                        isHidden: false,
                        balance: token.balance,
                        updatedAt: Date().rfc3339String()
                    )
                    try await session.client.setTokenHidden(extra)
                } catch {
                    session.client.logs.reportWalletError(error, category: "HiddenMixinTokensViewController")
                }
            }
            completion(true)
        }
        action.backgroundColor = .theme
        return UISwipeActionsConfiguration(actions: [action])
    }
    
}
