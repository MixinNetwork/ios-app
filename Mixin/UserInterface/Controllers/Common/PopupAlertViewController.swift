import UIKit

final class PopupAlertViewController: UIViewController {
    
    private let alertTitle: String
    private let message: String
    private let buttonTitle: String
    private let presentationManager = PopupPresentationManager()
    private let scrollView = UIScrollView()
    private let descriptionLabel = UILabel()
    
    private var messageAlignment: NSTextAlignment = .center
    private var scrollViewHeightConstraint: NSLayoutConstraint?
    
    init(
        title: String,
        description: String,
        buttonTitle: String,
    ) {
        self.alertTitle = title
        self.message = description
        self.buttonTitle = buttonTitle
        super.init(nibName: nil, bundle: nil)
        transitioningDelegate = presentationManager
        modalPresentationStyle = .custom
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.backgroundColor = R.color.background()
        view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        view.layer.masksToBounds = true
        view.layer.cornerRadius = 13
        
        let titleLabel = UILabel()
        titleLabel.text = alertTitle
        titleLabel.font = UIFontMetrics.default.scaledFont(
            for: .systemFont(ofSize: 22, weight: .semibold),
            compatibleWith: traitCollection,
        )
        titleLabel.textColor = R.color.text()
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.accessibilityTraits.insert(.header)
        titleLabel.setContentHuggingPriority(.required, for: .vertical)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.5
        paragraph.alignment = messageAlignment
        descriptionLabel.attributedText = NSAttributedString(
            string: message,
            attributes: [
                .font: UIFontMetrics.default.scaledFont(
                    for: .systemFont(ofSize: 14),
                    compatibleWith: traitCollection,
                ),
                .foregroundColor: R.color.text_secondary()!,
                .paragraphStyle: paragraph,
            ]
        )
        descriptionLabel.numberOfLines = 0
        descriptionLabel.adjustsFontForContentSizeCategory = true
        descriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        descriptionLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        scrollView.addSubview(descriptionLabel)
        NSLayoutConstraint.activate([
            descriptionLabel.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            descriptionLabel.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            descriptionLabel.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            descriptionLabel.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            descriptionLabel.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
        
        var attributes = AttributeContainer()
        attributes.font = UIFontMetrics.default.scaledFont(
            for: .systemFont(ofSize: 16, weight: .medium),
            compatibleWith: traitCollection,
        )
        var configuration = UIButton.Configuration.filled()
        configuration.attributedTitle = AttributedString(buttonTitle, attributes: attributes)
        configuration.baseBackgroundColor = R.color.theme()
        configuration.baseForegroundColor = .white
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(
            top: 12,
            leading: 0,
            bottom: 11,
            trailing: 0,
        )
        let button = UIButton(configuration: configuration)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.setContentHuggingPriority(.required, for: .vertical)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
        button.addTarget(self, action: #selector(close(_:)), for: .touchUpInside)
        
        for subview in [titleLabel, scrollView, button] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        let safeArea = view.safeAreaLayoutGuide
        let scrollViewHeightConstraint = scrollView.heightAnchor.constraint(equalToConstant: 0)
        scrollViewHeightConstraint.priority = .defaultHigh
        self.scrollViewHeightConstraint = scrollViewHeightConstraint
        let buttonSpacing = button.topAnchor.constraint(
            equalTo: scrollView.bottomAnchor,
            constant: 68,
        )
        buttonSpacing.priority = .defaultLow
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: 42),
            titleLabel.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 30),
            titleLabel.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -30),
            scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            scrollViewHeightConstraint,
            button.topAnchor.constraint(greaterThanOrEqualTo: scrollView.bottomAnchor, constant: 10),
            buttonSpacing,
            button.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 36),
            button.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -36),
            button.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -30),
        ])
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updatePreferredContentSizeHeight()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePreferredContentSizeHeight()
    }
    
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updatePreferredContentSizeHeight()
    }
    
    @objc private func close(_ sender: UIButton) {
        dismiss(animated: true, completion: nil)
    }
    
    private func updatePreferredContentSizeHeight() {
        guard let superview = view.superview else {
            return
        }
        let contentWidth = if scrollView.bounds.width > 0 {
            scrollView.bounds.width
        } else {
            superview.bounds.width - superview.safeAreaInsets.left - superview.safeAreaInsets.right - 60
        }
        guard contentWidth > 0 else {
            return
        }
        let descriptionHeight = ceil(
            descriptionLabel.systemLayoutSizeFitting(
                CGSize(
                    width: contentWidth,
                    height: UIView.layoutFittingExpandedSize.height,
                ),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel,
            ).height
        )
        if scrollViewHeightConstraint?.constant != descriptionHeight {
            scrollViewHeightConstraint?.constant = descriptionHeight
        }
        let sizeToFit = CGSize(
            width: superview.bounds.width,
            height: UIView.layoutFittingExpandedSize.height,
        )
        let height = view.systemLayoutSizeFitting(
            sizeToFit,
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel,
        ).height
        let maxHeight = superview.bounds.height - superview.safeAreaInsets.top
        let preferredHeight = min(maxHeight, height)
        if preferredContentSize.height != preferredHeight {
            preferredContentSize.height = preferredHeight
        }
    }
    
}

extension PopupAlertViewController {
    
    enum NetworkFeeKind {
        case standard
        case sponsored
    }
    
    static func networkFee(
        chainName: String?,
        kind: NetworkFeeKind,
    ) -> PopupAlertViewController {
        var bullets: [String] = []
        switch kind {
        case .standard:
            if let chainName, !chainName.isEmpty {
                bullets.append(R.string.localizable.network_fee_charged_by(chainName))
            }
            bullets.append(R.string.localizable.network_fee_independent_of_amount())
        case .sponsored:
            bullets.append(R.string.localizable.network_fee_sponsored_description())
        }
        let message = R.string.localizable.network_fee_description() + "\n\n"
            + bullets.map { "• " + $0 }.joined(separator: "\n")
        let alert = PopupAlertViewController(
            title: R.string.localizable.network_fee(),
            description: message,
            buttonTitle: R.string.localizable.got_it(),
        )
        alert.messageAlignment = .natural
        return alert
    }
    
    static func perpsMargin() -> PopupAlertViewController {
        PopupAlertViewController(
            title: R.string.localizable.margin(),
            description: R.string.localizable.perps_margin_description(),
            buttonTitle: R.string.localizable.got_it(),
        )
    }
    
    static func perpsFundingPayments() -> PopupAlertViewController {
        PopupAlertViewController(
            title: R.string.localizable.perps_funding_payments(),
            description: R.string.localizable.perps_funding_payments_description(),
            buttonTitle: R.string.localizable.got_it(),
        )
    }
    
}
