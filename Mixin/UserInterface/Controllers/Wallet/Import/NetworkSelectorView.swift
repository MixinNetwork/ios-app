import UIKit

final class NetworkSelectorView: UIControl {
    
    var name: String? {
        didSet {
            nameLabel.text = name
            accessibilityValue = name
        }
    }
    
    override var isEnabled: Bool {
        didSet {
            disclosureImageView.isHidden = !isEnabled
            accessibilityTraits = isEnabled ? .button : .staticText
        }
    }
    
    private weak var nameLabel: UILabel!
    private weak var disclosureImageView: UIImageView!
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        loadSubviews()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        loadSubviews()
    }
    
    private func loadSubviews() {
        backgroundColor = R.color.background()
        layer.cornerRadius = 8
        layer.masksToBounds = true
        isAccessibilityElement = true
        accessibilityLabel = R.string.localizable.network()
        accessibilityTraits = .button
        
        let titleLabel = UILabel()
        titleLabel.text = accessibilityLabel
        titleLabel.font = .preferredFont(forTextStyle: .caption1)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = R.color.text_tertiary()
        
        let nameLabel = UILabel()
        nameLabel.font = .preferredFont(forTextStyle: .callout)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = R.color.text()
        
        let labels = UIStackView(arrangedSubviews: [titleLabel, nameLabel])
        labels.axis = .vertical
        labels.spacing = 6
        
        let disclosureImageView = UIImageView(image: R.image.ic_arrow_down())
        disclosureImageView.contentMode = .scaleAspectFit
        disclosureImageView.setContentHuggingPriority(.required, for: .horizontal)
        disclosureImageView.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let stack = UIStackView(arrangedSubviews: [labels, disclosureImageView])
        stack.isUserInteractionEnabled = false
        stack.alignment = .center
        stack.spacing = 20
        addSubview(stack)
        stack.snp.makeConstraints { make in
            make.top.bottom.equalToSuperview().inset(14)
            make.leading.equalToSuperview().inset(20)
            make.trailing.equalToSuperview().inset(12)
        }
        self.nameLabel = nameLabel
        self.disclosureImageView = disclosureImageView
    }
    
}
