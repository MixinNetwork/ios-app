import MixinFoundation

extension AttachmentStorageDirectory {
    
    public var messageCategories: [MessageCategory] {
        switch self {
        case .photos:
            [.signalImage, .plainImage, .encryptedImage]
        case .videos:
            [.signalVideo, .plainVideo, .encryptedVideo]
        case .audios:
            [.signalAudio, .plainAudio, .encryptedAudio]
        case .files:
            [.signalData, .plainData, .encryptedData]
        }
    }
    
}
