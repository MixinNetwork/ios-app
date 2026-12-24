import MixinFoundation
import UIKit
import MessagingEngine
import MixinClient

class AudioMessageViewModel: CardMessageViewModel, AttachmentLoadingViewModel {
    
    override class var supportsQuoting: Bool {
        true
    }
    
    override class var isContentWidthLimited: Bool {
        false
    }
    
    let length: String
    let waveform: Waveform
    
    var transcriptId: String?
    var progress: Double?
    var showPlayIconOnMediaStatusDone: Bool = true
    var operationButtonStyle: NetworkOperationButton.Style = .expired
    var operationButtonIsHidden = false
    var playbackStateIsHidden = true
    
    var isUnread: Bool {
        transcriptId == nil
            && message.userId != client?.userID
            && mediaStatus != MediaStatus.read.rawValue
    }
    
    var mediaStatus: String? {
        get {
            return message.mediaStatus
        }
        set {
            message.mediaStatus = newValue
            if newValue != MediaStatus.pending.rawValue {
                progress = nil
            }
            updateOperationButtonStyle()
            updateButtonsHidden()
        }
    }
    
    private let waveformWidth: CGFloat
    
    override init(message: MessageItem, fonts: MessageFontSet.Snapshot) {
        let duration = Int(message.mediaDuration ?? 0)
        let seconds = Int(round(Double(duration) / millisecondsPerSecond))
        length = mediaDurationFormatter.string(from: TimeInterval(seconds)) ?? ""
        waveformWidth = WaveformView.estimatedWidth(forDurationInSeconds: seconds)
        self.waveform = Waveform(data: message.mediaWaveform, durationInSeconds: seconds)
        super.init(message: message, fonts: fonts)
        updateOperationButtonStyle()
        updateButtonsHidden()
    }
    
    override func layout(width: CGFloat, style: MessageViewModel.Style) {
        contentWidth = Self.leftViewSideLength
            + Self.spacing
            + waveformWidth
        super.layout(width: width, style: style)
    }
    
    
    private func updateButtonsHidden() {
        if case .finished = operationButtonStyle {
            operationButtonIsHidden = true
            playbackStateIsHidden = false
        } else {
            operationButtonIsHidden = false
            playbackStateIsHidden = true
        }
    }
    
}
