import MessagingEngine
import MixinClient

@MainActor
protocol StaticAudioMessagePlayingManagerDelegate: AnyObject {
    func staticAudioMessagePlayingManager(_ manager: StaticAudioMessagePlayingManager, playableMessageNextTo message: MessageItem) -> MessageItem?
}

final class StaticAudioMessagePlayingManager: AudioMessagePlayingManager {
    
    weak var delegate: StaticAudioMessagePlayingManagerDelegate?
    
    private let parentID: String?
    
    override var transcriptID: String? {
        parentID
    }
    
    init(client: MixinClient, transcriptID: String?) {
        self.parentID = transcriptID
        super.init(client: client)
    }
    
    override func playableMessage(nextTo message: MessageItem) async -> MessageItem? {
        return delegate?.staticAudioMessagePlayingManager(self, playableMessageNextTo: message)
    }
    
    override func attachmentToPreload(nextTo message: MessageItem) async -> AttachmentID? {
        let next = await playableMessage(nextTo: message)
        return next?.audioAttachmentToPreload(transcriptID: transcriptID)
    }
    
}
