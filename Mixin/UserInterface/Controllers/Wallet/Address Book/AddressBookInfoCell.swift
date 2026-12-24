import UIKit

final class AddressBookInfoCell: UICollectionViewCell {
    
    private weak var titleLabel: UILabel!
    private weak var valueLabel: UILabel!
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        let titleLabel = UILabel()
        titleLabel.textColor = R.color.text_quaternary()
        titleLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .vertical)
        
        let valueLabel = UILabel()
        valueLabel.textColor = R.color.text()
        valueLabel.setFont(scaledFor: .systemFont(ofSize: 16), adjustForContentSize: true)
        valueLabel.numberOfLines = 0
        valueLabel.lineBreakMode = .byWordWrapping
        
        let stackView = UIStackView(arrangedSubviews: [titleLabel, valueLabel])
        stackView.axis = .vertical
        stackView.spacing = 8
        contentView.addSubview(stackView)
        stackView.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(16)
            make.top.bottom.equalToSuperview().inset(10)
        }
        self.titleLabel = titleLabel
        self.valueLabel = valueLabel
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard/Xib not supported")
    }
    
    func configure(title: String, value: String) {
        titleLabel.text = title.localizedUppercase
        valueLabel.text = value
    }
    
}
