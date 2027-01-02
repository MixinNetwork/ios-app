import UIKit
import MixinClient

final class CurrencySelectorViewController: PopupSearchableTableViewController, UITableViewDataSource, UITableViewDelegate {
    
    private let currencies: [FiatCurrency]
    private let selectedCurrencyCode: String?
    private let onSelectedChange: (FiatCurrency) -> Void
    
    private var searchResults = [FiatCurrency]()
    
    init(
        currencies: [FiatCurrency],
        selectedCurrencyCode: String?,
        onSelectedChange: @escaping (FiatCurrency) -> Void,
    ) {
        self.currencies = currencies
        self.selectedCurrencyCode = selectedCurrencyCode
        self.onSelectedChange = onSelectedChange
        let nib = R.nib.popupSearchableTableView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        searchBoxView.textField.placeholder = R.string.localizable.currency_code()
        tableView.register(R.nib.currencyCell)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.reloadData()
    }
    
    override func updateSearchResults(keyword: String) {
        searchResults = currencies.filter { (currency) -> Bool in
            currency.code.lowercased().contains(keyword)
        }
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return isSearching ? searchResults.count : currencies.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.currency, for: indexPath)!
        let currency = isSearching ? searchResults[indexPath.row] : currencies[indexPath.row]
        cell.render(currency: currency)
        let isSelected = currency.code == selectedCurrencyCode
        cell.checkmarkImageView.isHidden = !isSelected
        return cell
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let currency = isSearching ? searchResults[indexPath.row] : currencies[indexPath.row]
        onSelectedChange(currency)
    }
    
}
