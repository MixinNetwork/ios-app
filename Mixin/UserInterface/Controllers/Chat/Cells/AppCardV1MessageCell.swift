import UIKit
import SDWebImage
import MixinClient

final class AppCardV1MessageCell: DetailInfoMessageCell {
    
    let cardContentView = CardContentView()
    
    weak var appButtonDelegate: AppButtonDelegate?
    
    private var buttonsView: AppButtonGroupView?
    
    private var contentLeadingConstraint: NSLayoutConstraint!
    private var contentTrailingConstraint: NSLayoutConstraint!
    private var buttonsLeadingConstraint: NSLayoutConstraint!
    private var buttonsTrailingConstraint: NSLayoutConstraint!
    private var buttonsHeightConstraint: NSLayoutConstraint!
    
    override func prepare() {
        super.prepare()
        messageContentView.addSubview(cardContentView)
        cardContentView.snp.makeConstraints { make in
            make.top.equalTo(backgroundImageView.snp.top).offset(AppCardV1MessageViewModel.contentTopOffset)
        }
        contentLeadingConstraint = cardContentView.leadingAnchor
            .constraint(equalTo: backgroundImageView.leadingAnchor)
        contentTrailingConstraint = cardContentView.trailingAnchor
            .constraint(equalTo: backgroundImageView.trailingAnchor)
        NSLayoutConstraint.activate([contentLeadingConstraint, contentTrailingConstraint])
    }
    
    override func prepareForReuse() {
        super.prepareForReuse()
        cardContentView.prepareForReuse()
    }
    
    override func render(viewModel: MessageViewModel) {
        super.render(viewModel: viewModel)
        if let viewModel = viewModel as? AppCardV1MessageViewModel {
            contentLeadingConstraint.constant = viewModel.leadingConstant
            contentTrailingConstraint.constant = viewModel.trailingConstant
            cardContentView.reloadData(
                with: viewModel.content,
                coverThumbnail: viewModel.thumbnail,
                fonts: viewModel.fonts,
            )
            if !viewModel.content.actions.isEmpty {
                let buttonsView: AppButtonGroupView
                if let view = self.buttonsView {
                    view.isHidden = false
                    buttonsView = view
                } else {
                    buttonsView = AppButtonGroupView()
                    messageContentView.addSubview(buttonsView)
                    buttonsView.snp.makeConstraints { make in
                        make.top.equalTo(backgroundImageView.snp.bottom)
                    }
                    buttonsLeadingConstraint = buttonsView.leadingAnchor.constraint(equalTo: backgroundImageView.leadingAnchor)
                    buttonsTrailingConstraint = buttonsView.trailingAnchor.constraint(equalTo: backgroundImageView.trailingAnchor)
                    buttonsHeightConstraint = buttonsView.heightAnchor.constraint(equalToConstant: 0)
                    NSLayoutConstraint.activate([buttonsLeadingConstraint, buttonsTrailingConstraint, buttonsHeightConstraint])
                    self.buttonsView = buttonsView
                }
                buttonsView.layoutButtons(viewModel: viewModel.buttonsViewModel)
                for (i, content) in viewModel.content.actions.enumerated() {
                    let buttonView = buttonsView.buttonViews[i]
                    let button = buttonView.button
                    buttonView.setTitle(content.label,
                                        colorHexString: content.color,
                                        disclosureIndicator: content.isActionExternal)
                    button.tag = i
                    button.removeTarget(self, action: nil, for: .touchUpInside)
                    button.addTarget(self, action: #selector(performButtonAction(_:)), for: .touchUpInside)
                    
                    // According to disassembly result of UIKitCore from iOS 13.4.1
                    // UITableView's context menu handler cancels any context menu interaction
                    // on UIControl subclasses, therefore we have to handle it here
                    let interaction = UIContextMenuInteraction(delegate: self)
                    button.addInteraction(interaction)
                }
                buttonsLeadingConstraint.constant = viewModel.leadingConstant - viewModel.buttonsLeadingMargin
                buttonsTrailingConstraint.constant = viewModel.trailingConstant + viewModel.buttonsTrailingMargin
                buttonsHeightConstraint.constant = viewModel.buttonsViewModel.buttonGroupFrame.height
            } else {
                buttonsView?.isHidden = true
                buttonsHeightConstraint?.constant = 0
            }
        }
    }
    
    @objc private func performButtonAction(_ sender: UIButton) {
        appButtonDelegate?.appButtonCell(self, didSelectActionAt: sender.tag)
    }
    
}

extension AppCardV1MessageCell: UIContextMenuInteractionDelegate {
    
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        appButtonDelegate?.contextMenuConfigurationForAppButtonGroupMessageCell(self)
    }
    
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        appButtonDelegate?.previewForHighlightingContextMenuOfAppButtonGroupMessageCell(self, with: configuration)
    }
    
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        appButtonDelegate?.previewForDismissingContextMenuOfAppButtonGroupMessageCell(self, with: configuration)
    }
    
}

extension AppCardV1MessageCell {
    
    class CardContentView: UIStackView {
        
        struct LayoutMetrics {
            let height: CGFloat
            let lastTextLineWidth: CGFloat?
        }
        
        static let labelLayoutMargins = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        
        private static let coverBottomSpacing: CGFloat = 10
        private static let otherSpacing: CGFloat = 8
        private static let descriptionLineSpacing: CGFloat = 3
        
        private var coverImageView: SDAnimatedImageView?
        private var titleContainerView: UIStackView?
        private var titleLabel: TextLabel?
        private var descriptionContainerView: UIStackView?
        private(set) var descriptionLabel: TextLabel?
        
        static func layoutMetrics(
            for content: AppCardData.V1Content,
            width: CGFloat,
            fonts: MessageFontSet.Snapshot,
        ) -> LayoutMetrics {
            let hasCover = content.cover != nil
            let hasTitle = !(content.title?.isEmpty ?? true)
            let hasDescription = !(content.description?.isEmpty ?? true)
            let labelFittingSize = CGSize(
                width: width - labelLayoutMargins.horizontal,
                height: UIView.layoutFittingExpandedSize.height
            )
            
            var height: CGFloat = 0
            var lastTextLineWidth: CGFloat?
            if !hasCover && (hasTitle || hasDescription) {
                height += otherSpacing
            }
            if let cover = content.cover {
                let ratio = cover.ratio.isFinite && cover.ratio > 0 ? cover.ratio : 1
                height += ceil(width / ratio)
                if hasTitle || hasDescription {
                    height += coverBottomSpacing
                }
            }
            if let title = content.title, !title.isEmpty {
                let titleMetrics = TextLabel.layoutMetrics(
                    text: title,
                    font: fonts.appCardV1Title,
                    textAlignment: .left,
                    fittingSize: labelFittingSize
                )
                height += titleMetrics.size.height
                lastTextLineWidth = titleMetrics.lastLineWidth
                if hasDescription {
                    height += otherSpacing
                }
            }
            if let description = content.description, !description.isEmpty {
                let descriptionMetrics = TextLabel.layoutMetrics(
                    text: description,
                    font: fonts.cardSubtitle,
                    textAlignment: .left,
                    lineSpacing: descriptionLineSpacing,
                    fittingSize: labelFittingSize
                )
                height += descriptionMetrics.size.height
                lastTextLineWidth = descriptionMetrics.lastLineWidth
            }
            return LayoutMetrics(height: height, lastTextLineWidth: lastTextLineWidth)
        }
        
        init() {
            super.init(frame: .zero)
            axis = .vertical
        }
        
        required init(coder: NSCoder) {
            fatalError("Not supported")
        }
        
        func prepareForReuse() {
            coverImageView?.sd_cancelCurrentImageLoad()
        }
        
        func reloadData(
            with content: AppCardData.V1Content,
            coverThumbnail: UIImage?,
            fonts: MessageFontSet.Snapshot,
        ) {
            let hasCoverImage: Bool
            if let cover = content.cover {
                let imageView: SDAnimatedImageView
                if let view = coverImageView {
                    view.isHidden = false
                    imageView = view
                } else {
                    imageView = SDAnimatedImageView()
                    imageView.clipsToBounds = true
                    imageView.layer.masksToBounds = true
                    imageView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                    imageView.layer.cornerRadius = 5
                    imageView.contentMode = .scaleAspectFill
                    insertArrangedSubview(imageView, at: 0)
                    setCustomSpacing(Self.coverBottomSpacing, after: imageView)
                    self.coverImageView = imageView
                }
                let ratio = cover.ratio.isFinite && cover.ratio > 0 ? cover.ratio : 1
                imageView.snp.remakeConstraints { make in
                    make.width.equalTo(imageView.snp.height).multipliedBy(ratio)
                }
                switch cover {
                case .plain(let string):
                    imageView.sd_setImage(with: URL(string: string), placeholderImage: nil)
                case .rich(let cover):
                    imageView.sd_setImage(with: cover.url, placeholderImage: coverThumbnail)
                }
                hasCoverImage = true
            } else {
                coverImageView?.isHidden = true
                hasCoverImage = false
            }
            
            let hasTitle: Bool
            if let title = content.title, !title.isEmpty {
                let titleLabel: TextLabel
                let containerView: UIStackView
                if let label = self.titleLabel, let container = self.titleContainerView {
                    container.isHidden = false
                    titleLabel = label
                    containerView = container
                } else {
                    titleLabel = TextLabel()
                    titleLabel.backgroundColor = .clear
                    titleLabel.textAlignment = .left
                    titleLabel.detectLinks = false
                    titleLabel.isUserInteractionEnabled = false
                    titleLabel.textColor = R.color.text()!
                    let marginStackView = UIStackView(arrangedSubviews: [titleLabel])
                    marginStackView.axis = .horizontal
                    marginStackView.layoutMargins = Self.labelLayoutMargins
                    marginStackView.insetsLayoutMarginsFromSafeArea = false
                    marginStackView.isLayoutMarginsRelativeArrangement = true
                    insertArrangedSubview(marginStackView, at: coverImageView == nil ? 0 : 1)
                    setCustomSpacing(Self.otherSpacing, after: marginStackView)
                    self.titleContainerView = marginStackView
                    self.titleLabel = titleLabel
                    containerView = marginStackView
                }
                containerView.layoutMargins.top = hasCoverImage ? 0 : Self.otherSpacing
                titleLabel.font = fonts.appCardV1Title
                titleLabel.text = title
                hasTitle = true
            } else {
                titleContainerView?.isHidden = true
                hasTitle = false
            }
            
            if let description = content.description, !description.isEmpty {
                let descriptionLabel: TextLabel
                let containerView: UIStackView
                if let label = self.descriptionLabel, let container = self.descriptionContainerView {
                    container.isHidden = false
                    descriptionLabel = label
                    containerView = container
                } else {
                    descriptionLabel = TextLabel()
                    descriptionLabel.backgroundColor = .clear
                    descriptionLabel.textAlignment = .left
                    descriptionLabel.lineSpacing = Self.descriptionLineSpacing
                    descriptionLabel.textColor = R.color.text()!
                    let marginStackView = UIStackView(arrangedSubviews: [descriptionLabel])
                    marginStackView.axis = .horizontal
                    marginStackView.layoutMargins = Self.labelLayoutMargins
                    marginStackView.insetsLayoutMarginsFromSafeArea = false
                    marginStackView.isLayoutMarginsRelativeArrangement = true
                    addArrangedSubview(marginStackView)
                    self.descriptionContainerView = marginStackView
                    self.descriptionLabel = descriptionLabel
                    containerView = marginStackView
                }
                containerView.layoutMargins.top = (!hasCoverImage && !hasTitle) ? Self.otherSpacing : 0
                descriptionLabel.font = fonts.cardSubtitle
                descriptionLabel.setText(description, additionalLinks: content.descriptionLinks)
            } else {
                descriptionContainerView?.isHidden = true
            }
        }
    }
    
}
