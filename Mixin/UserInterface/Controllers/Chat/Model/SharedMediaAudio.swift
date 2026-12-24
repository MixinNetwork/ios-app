import MixinFoundation
import Foundation
import MessagingEngine
import MixinClient

class SharedMediaAudio {
    
    let message: MessageItem
    let duration: Int
    let mediaWaveform: Waveform
    let length: String
    let isSentByMe: Bool
    
    var progress: Double?
    var mediaStatus: MediaStatus {
        get {
            if let status = message.mediaStatus {
                return MediaStatus(rawValue: status) ?? .pending
            } else {
                return .pending
            }
        }
        set {
            message.mediaStatus = newValue.rawValue
        }
    }
    
    init(message: MessageItem, userID: String) {
        self.message = message
        duration = Int(round(Double(message.mediaDuration ?? 0) / millisecondsPerSecond))
        self.mediaWaveform = Waveform(data: message.mediaWaveform, durationInSeconds: duration)
        self.length = mediaDurationFormatter.string(from: TimeInterval(duration)) ?? ""
        self.isSentByMe = message.userId == userID
    }
    
}

extension SharedMediaAudio: SharedMediaItem {
    
    var messageId: String {
        return message.messageId
    }
    
    var createdAt: String {
        return message.createdAt
    }
    
}
