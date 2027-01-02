import UIKit
import MixinClient

protocol TradeOrderTokenFilterPickerViewControllerDelegate: AnyObject {
    
    func tradeOrderTokenFilterPickerViewController(
        _ controller: TradeOrderTokenFilterPickerViewController,
        didPickTokens tokens: [TradeOrder.Token]
    )
    
}

final class TradeOrderTokenFilterPickerViewController: TransactionHistoryTokenFilterPickerViewController<TradeOrder.Token> {
    
    weak var delegate: TradeOrderTokenFilterPickerViewControllerDelegate?
    
    private let wallets: [Wallet]
    
    init(session: SignedInSession, wallets: [Wallet], selectedTokens: [TradeOrder.Token]) {
        self.wallets = wallets
        super.init(session: session, selectedTokens: selectedTokens)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.dataSource = self
        collectionView.dataSource = self
        Task { [session] in
            do {
                let walletIDs = wallets.map { $0.tradingWalletID(userID: session.client.userID) }
                let assetIDs = try await session.web3Store.orders.assetIDs(walletIDs: walletIDs)
                let tokens = try await TradeOrderTokenLoader(session: session).tradeOrderTokens(assetIDs: Set(assetIDs))
                self.tokens = assetIDs.compactMap { tokens[$0] }
                tableView.reloadData()
                reloadTableViewSelections()
            } catch {
                session.client.logs.reportWalletError(error, category: "TradeOrderTokenFilterPickerViewController")
            }
        }
    }
    
    override func reset(_ sender: Any) {
        presentingViewController?.dismiss(animated: true)
        delegate?.tradeOrderTokenFilterPickerViewController(self, didPickTokens: [])
    }
    
    override func apply(_ sender: Any) {
        presentingViewController?.dismiss(animated: true)
        delegate?.tradeOrderTokenFilterPickerViewController(self, didPickTokens: selectedTokens)
    }
    
}

extension TradeOrderTokenFilterPickerViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tokenModels.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.checkmark_token, for: indexPath)!
        let token = tokenModels[indexPath.row]
        cell.load(token: token)
        return cell
    }
    
}

extension TradeOrderTokenFilterPickerViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        selectedTokens.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: selectedTokenReuseIdentifier, for: indexPath) as! SelectedTokenCell
        let token = selectedTokens[indexPath.row]
        cell.load(token: token)
        cell.delegate = self
        return cell
    }
    
}
