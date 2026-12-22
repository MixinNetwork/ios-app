import UIKit

class TransferMessageCell: CardMessageCell<UIImageView, CardMessageTitleView> {
    
    override func prepare() {
        super.prepare()
        leftView.layer.cornerRadius = TransferMessageViewModel.leftViewSideLength / 2
        leftView.clipsToBounds = true
        statusImageView.isHidden = true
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
        titleLabel.font = viewModel.fonts.transferAmount
        subtitleLabel.font = viewModel.fonts.cardSubtitle
        if let viewModel = viewModel as? TransferMessageViewModel {
            if let icon = viewModel.message.tokenIcon, let url = URL(string: icon) {
                leftView.sd_setImage(with: url,
                                     placeholderImage: R.image.ic_place_holder(),
                                     context: assetIconContext)
            }
            titleLabel.text = viewModel.snapshotAmount
            subtitleLabel.text = viewModel.message.tokenSymbol
        }
    }
    
}
