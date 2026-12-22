import UIKit

final class AppCardV0MessageCell: CardMessageCell<UIImageView, CardMessageTitleView> {
    
    override func prepare() {
        super.prepare()
        leftView.layer.cornerRadius = 5
        leftView.clipsToBounds = true
        titleLabel.textColor = .text
        titleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = R.color.text_tertiary()!
        subtitleLabel.adjustsFontForContentSizeCategory = true
    }
    
    override func prepareForReuse() {
        super.prepareForReuse()
        leftView.sd_cancelCurrentImageLoad()
    }
    
    override func render(viewModel: MessageViewModel) {
        super.render(viewModel: viewModel)
        titleLabel.font = viewModel.fonts.cardTitle
        subtitleLabel.font = viewModel.fonts.cardSubtitle
        if let viewModel = viewModel as? AppCardV0MessageViewModel {
            leftView.sd_setImage(with: viewModel.content?.iconUrl)
            titleLabel.text = viewModel.content?.title
            subtitleLabel.text = viewModel.content?.description
        }
    }
    
}
