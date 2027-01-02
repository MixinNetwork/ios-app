import UIKit
import MixinClient

final class AddressBookCell: UICollectionViewListCell {
    
    static let reuseIdentifier = "address_book"
    
    private weak var nameLabel: UILabel!
    private weak var networkIconView: PlainTokenIconView!
    private weak var networkLabel: UILabel!
    private weak var addressLabel: UILabel!
    private weak var dateLabel: UILabel!
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        let nameLabel = UILabel()
        nameLabel.textColor = R.color.text()
        nameLabel.setFont(scaledFor: .systemFont(ofSize: 16), adjustForContentSize: true)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        let networkLabel = UILabel()
        networkLabel.textColor = R.color.text_tertiary()
        networkLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        networkLabel.setContentHuggingPriority(.required, for: .horizontal)
        networkLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let networkIconView = PlainTokenIconView(frame: .zero)
        let networkStackView = UIStackView(arrangedSubviews: [networkIconView, networkLabel])
        networkIconView.snp.makeConstraints { make in
            make.width.height.equalTo(18)
        }
        networkStackView.axis = .horizontal
        networkStackView.alignment = .center
        networkStackView.spacing = 4
        
        let titleStackView = UIStackView(arrangedSubviews: [nameLabel, networkStackView])
        titleStackView.axis = .horizontal
        titleStackView.alignment = .center
        titleStackView.spacing = 8
        
        let addressLabel = UILabel()
        addressLabel.textColor = R.color.text_tertiary()
        addressLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        addressLabel.numberOfLines = 0
        addressLabel.lineBreakMode = .byCharWrapping
        
        let dateLabel = UILabel()
        dateLabel.textColor = R.color.text_quaternary()
        dateLabel.setFont(scaledFor: .systemFont(ofSize: 12), adjustForContentSize: true)
        
        let contentStackView = UIStackView(arrangedSubviews: [titleStackView, addressLabel, dateLabel])
        contentStackView.axis = .vertical
        contentStackView.spacing = 6
        contentView.addSubview(contentStackView)
        contentStackView.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(16)
        }
        self.nameLabel = nameLabel
        self.networkIconView = networkIconView
        self.networkLabel = networkLabel
        self.addressLabel = addressLabel
        self.dateLabel = dateLabel
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard/Xib not supported")
    }
    
    override func prepareForReuse() {
        super.prepareForReuse()
        networkIconView.prepareForReuse()
    }
    
    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        var background = UIBackgroundConfiguration.clear()
        background.backgroundColor = state.isHighlighted ? .selectionBackground : R.color.background()
        background.cornerRadius = 8
        backgroundConfiguration = background
    }
    
    func load(address: Address, network: AddressBookNetwork?) {
        nameLabel.text = address.label
        if let chain = network?.chain {
            networkIconView.setIcon(urlString: chain.iconURL)
        } else {
            networkIconView.image = R.image.unknown_session()
        }
        networkLabel.text = network?.name ?? AddressBookNetwork.name(chainID: address.chainId, chain: nil)
        addressLabel.text = address.fullRepresentation
        if let lastUsedAt = address.lastUsedAt, let date = DateFormatter.dateFull.string(fromRFC3339: lastUsedAt) {
            dateLabel.text = R.string.localizable.last_used_at(date)
            dateLabel.isHidden = false
        } else {
            dateLabel.text = nil
            dateLabel.isHidden = true
        }
    }
    
}
