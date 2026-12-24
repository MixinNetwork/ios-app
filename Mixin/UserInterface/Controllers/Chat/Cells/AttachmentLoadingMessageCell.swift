import UIKit
import MixinClient
import MessagingEngine

protocol AttachmentLoadingMessageCell: AnyObject {
    var viewModel: MessageViewModel? { get }
    var operationButton: NetworkOperationButton! { get }
    var transferObservation: AttachmentTransferObservation? { get set }
    func updateProgress()
    func updateOperationButtonStyle()
}

extension AttachmentLoadingMessageCell {
    
    @MainActor
    func observeAttachment() {
        transferObservation = nil
        guard let model = viewModel as? MessageViewModel & AttachmentLoadingViewModel,
              let client = model.client, let request = model.transferRequest,
              request.status == .pending || request.status == .canceled else {
            return
        }
        transferObservation = client.attachmentTransfers.observe(
            request,
            automatic: true,
        ) { [weak self, weak model] state in
            guard let self, let model, self.viewModel === model else {
                return
            }
            switch state {
            case .queued:
                model.progress = 0
            case let .uploading(progress), let .downloading(progress):
                model.progress = progress
            case .idle, .failed:
                model.progress = nil
            case .expired, .cancelled, .completed:
                // The media status event also carries the persisted filename.
                model.progress = nil
                return
            }
            model.updateOperationButtonStyle()
            self.updateOperationButtonStyle()
            if model.progress != nil {
                self.updateProgress()
            }
        }
    }
    
    @MainActor
    func toggleAttachmentTransfer() {
        guard let model = viewModel as? MessageViewModel & AttachmentLoadingViewModel else {
            return
        }
        switch model.operationButtonStyle {
        case .download, .upload:
            model.beginAttachmentLoading()
        case .busy:
            model.cancelAttachmentLoading()
        case .expired, .finished:
            return
        }
        updateOperationButtonStyle()
    }
    
    func updateProgress() {
        guard let viewModel = viewModel as? AttachmentLoadingViewModel else {
            return
        }
        operationButton.style = .busy(progress: viewModel.progress ?? 0)
    }
    
    func updateOperationButtonStyle() {
        guard let viewModel = viewModel as? AttachmentLoadingViewModel else {
            return
        }
        operationButton.style = viewModel.operationButtonStyle
    }
    
}
