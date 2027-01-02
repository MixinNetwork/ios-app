import UIKit

final class AllMarketAlertsViewController: MarketAlertViewController {
    
    @IBOutlet weak var assetFilterView: TransactionHistoryAssetFilterView!
    @IBOutlet weak var addAlertButton: BusyButton!
    
    private var coins: [MarketAlertCoin]
    
    init(session: SignedInSession, initialCoin: MarketAlertCoin?) {
        self.coins = if let initialCoin {
            [initialCoin]
        } else {
            []
        }
        super.init(session: session)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func loadView() {
        super.loadView()
        let topActionsView = R.nib.allAlertsTopActionView(withOwner: self)!
        view.addSubview(topActionsView)
        topActionsView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.leading.equalTo(view.safeAreaLayoutGuide.snp.leading).offset(20)
            make.trailing.equalTo(view.safeAreaLayoutGuide.snp.trailing).offset(-20)
            make.height.equalTo(40)
        }
        tableView.snp.makeConstraints { make in
            make.top.equalTo(topActionsView.snp.bottom).offset(4)
            make.leading.trailing.bottom.equalToSuperview()
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.price_alerts()
        assetFilterView.reloadData(coins: coins)
        assetFilterView.button.addTarget(self, action: #selector(pickTokens(_:)), for: .touchUpInside)
        addAlertButton.setTitle(R.string.localizable.add_alert(), for: .normal)
        addAlertButton.titleLabel?.setFont(scaledFor: .systemFont(ofSize: 14, weight: .medium), adjustForContentSize: true)
        EventReporting.report(event: .marketPriceAlerts, tags: ["type": "all"])
    }
    
    override func reloadFromLocal() {
        let ids = coins.map(\.coinID)
        Task { [weak self, client = session.client] in
            do {
                let alerts = if ids.isEmpty {
                    try await client.allMarketAlerts()
                } else {
                    try await client.marketAlerts(coinIDs: ids)
                }
                self?.reloadData(alerts: alerts)
            } catch {
                client.logs.reportWalletError(error, category: "AllMarketAlertsViewController")
            }
        }
    }
    
    @IBAction func addAlert(_ sender: BusyButton) {
        if coins.count == 1, let firstCoin = coins.first {
            let addAlert = AddMarketAlertViewController(
                session: session,
                coin: firstCoin,
                type: .priceReached,
                frequency: .every,
                reportingSource: "price_alert_list",
            )
            navigationController?.pushViewController(addAlert, animated: true)
        } else {
            let picker = MarketAlertCoinPickerViewController(client: session.client)
            picker.delegate = self
            present(picker, animated: true)
        }
    }
    
    @objc private func pickTokens(_ sender: Any) {
        let picker = MarketAlertCoinPickerViewController(
            client: session.client,
            selectedCoins: coins,
        )
        picker.delegate = self
        present(picker, animated: true)
    }
    
}

extension AllMarketAlertsViewController: MarketAlertCoinPickerViewController.Delegate {
    
    func marketAlertCoinPickerViewController(
        _ controller: MarketAlertCoinPickerViewController,
        didPickCoin coin: MarketAlertCoin
    ) {
        dismiss(animated: true) {
            let addAlert = AddMarketAlertViewController(
                session: self.session,
                coin: coin,
                type: .priceReached,
                frequency: .every,
                reportingSource: "price_alert_list",
            )
            self.navigationController?.pushViewController(addAlert, animated: true)
        }
    }
    
    func marketAlertCoinPickerViewController(
        _ controller: MarketAlertCoinPickerViewController,
        didPickCoins coins: [MarketAlertCoin]
    ) {
        assetFilterView.reloadData(coins: coins)
        self.coins = coins
        reloadFromLocal()
    }
    
}
