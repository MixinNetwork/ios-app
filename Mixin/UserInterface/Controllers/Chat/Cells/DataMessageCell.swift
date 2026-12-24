import MixinClient
import UIKit
import MessagingEngine

class DataMessageCell: CardMessageCell<DataMessageExtensionIconView, CardMessageTitleView>, AttachmentLoadingMessageCell, AudioCell {
    
    var transferObservation: AttachmentTransferObservation?
    
    var operationButton: NetworkOperationButton! {
        leftView.operationButton
    }
    
    var style: AudioCellStyle = .stopped {
        didSet {
            guard let mediaStatus = (viewModel as? DataMessageViewModel)?.mediaStatus else {
                return
            }
            guard mediaStatus == MediaStatus.done.rawValue || mediaStatus == MediaStatus.read.rawValue else {
                return
            }
            switch style {
            case .playing:
                operationButton.setImage(R.image.ic_pause(), for: .normal)
            case .stopped, .paused:
                operationButton.setImage(R.image.ic_play(), for: .normal)
            }
        }
    }
    
    deinit {
        if let viewModel = viewModel as? DataMessageViewModel, viewModel.isListPlayable && viewModel.transcriptId == nil {
            PlaylistManager.shared.unregister(cell: self, for: viewModel.message.messageId)
        }
    }
    
    override func prepareForReuse() {
        super.prepareForReuse()
        style = .stopped
        if let viewModel = viewModel as? DataMessageViewModel, viewModel.isListPlayable && viewModel.transcriptId == nil {
            PlaylistManager.shared.unregister(cell: self, for: viewModel.message.messageId)
        }
    }
    
    override func prepare() {
        super.prepare()
        leftView.extensionNameWrapperView.layer.cornerRadius = DataMessageViewModel.leftViewSideLength / 2
        leftView.extensionNameWrapperView.clipsToBounds = true
        operationButton.addTarget(self,
                                  action: #selector(operationAction(_:)),
                                  for: .touchUpInside)
        titleLabel.textColor = .text
        titleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = R.color.text_tertiary()!
        subtitleLabel.adjustsFontForContentSizeCategory = true
    }
    
    override func render(viewModel: MessageViewModel) {
        super.render(viewModel: viewModel)
        titleLabel.font = viewModel.fonts.cardTitle
        subtitleLabel.font = viewModel.fonts.cardSubtitle
        if let viewModel = viewModel as? DataMessageViewModel {
            updateOperationButtonStyle()
            if let mime = viewModel.message.mediaMimeType, let name = FileManager.default.pathExtension(mimeType: mime) {
                leftView.extensionNameLabel.text = name
            } else {
                leftView.extensionNameLabel.text = "FILE"
            }
            titleLabel.text = viewModel.message.name ?? " "
            let mediaExpired = viewModel.mediaStatus == MediaStatus.expired.rawValue
            subtitleLabel.text =  mediaExpired ? R.string.localizable.expired() : viewModel.sizeRepresentation
            if viewModel.isListPlayable && viewModel.transcriptId == nil {
                PlaylistManager.shared.register(cell: self, for: viewModel.message.messageId)
            }
        }
    }
    
    @objc func operationAction(_ sender: Any) {
        toggleAttachmentTransfer()
    }
    
    func updateProgress() {
        guard let viewModel = viewModel as? AttachmentLoadingViewModel else {
            return
        }
        operationButton.style = .busy(progress: viewModel.progress ?? 0)
        subtitleLabel.text = viewModel.sizeRepresentation
    }
    
}
