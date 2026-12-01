import UIKit

final class AddressBookNetworkSelectorViewController: PopupSearchableTableViewController {
    
    var onSelect: ((AddressBookNetwork) -> Void)?
    
    private let networks: [AddressBookNetwork]
    private let selectedChainID: String?
    
    private var searchResults: [AddressBookNetwork] = []
    
    private var networkModels: [AddressBookNetwork] {
        isSearching ? searchResults : networks
    }
    
    init(networks: [AddressBookNetwork], selectedChainID: String?) {
        self.networks = networks
        self.selectedChainID = selectedChainID
        let nib = R.nib.popupSearchableTableView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        searchBoxView.textField.placeholder = R.string.localizable.name()
        tableView.register(NetworkCell.self, forCellReuseIdentifier: NetworkCell.reuseIdentifier)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.reloadData()
    }
    
    override func updateSearchResults(keyword: String) {
        searchResults = networks.filter { network in
            network.name.lowercased().contains(keyword)
        }
    }
    
}

extension AddressBookNetworkSelectorViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        networkModels.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: NetworkCell.reuseIdentifier,
            for: indexPath,
        ) as! NetworkCell
        let network = networkModels[indexPath.row]
        cell.load(network: network, isChecked: network.chainID == selectedChainID)
        return cell
    }
    
}

extension AddressBookNetworkSelectorViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onSelect?(networkModels[indexPath.row])
    }
    
}

extension AddressBookNetworkSelectorViewController {
    
    private final class NetworkCell: UITableViewCell {
        
        static let reuseIdentifier = "AddressBookNetworkCell"
        
        private weak var iconView: PlainTokenIconView!
        private weak var nameLabel: UILabel!
        private weak var checkmarkView: UIImageView!
        
        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)
            backgroundColor = R.color.background()
            selectionStyle = .none
            
            let iconView = PlainTokenIconView(frame: .zero)
            iconView.contentMode = .scaleAspectFit
            let nameLabel = UILabel()
            nameLabel.font = .preferredFont(forTextStyle: .callout)
            nameLabel.adjustsFontForContentSizeCategory = true
            nameLabel.textColor = R.color.text()
            nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let checkmarkView = UIImageView(image: R.image.setting.ic_checkmark())
            checkmarkView.setContentHuggingPriority(.required, for: .horizontal)
            
            let stackView = UIStackView(arrangedSubviews: [iconView, nameLabel, checkmarkView])
            stackView.alignment = .center
            stackView.spacing = 16
            contentView.addSubview(stackView)
            stackView.snp.makeConstraints { make in
                make.leading.trailing.equalToSuperview().inset(20)
                make.top.bottom.equalToSuperview()
            }
            iconView.snp.makeConstraints { make in
                make.size.equalTo(42)
            }
            self.iconView = iconView
            self.nameLabel = nameLabel
            self.checkmarkView = checkmarkView
        }
        
        required init?(coder: NSCoder) {
            fatalError("Storyboard is not supported")
        }
        
        override func prepareForReuse() {
            super.prepareForReuse()
            iconView.prepareForReuse()
        }
        
        func load(network: AddressBookNetwork, isChecked: Bool) {
            if let iconURL = network.chain?.iconUrl, let url = URL(string: iconURL) {
                iconView.setIcon(tokenIconURL: url)
            } else {
                iconView.image = R.image.unknown_session()
            }
            nameLabel.text = network.name
            checkmarkView.isHidden = !isChecked
        }
        
    }
    
}
