import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import MixinFoundation
import MixinStorage
import UniformTypeIdentifiers

public enum SharedMediaInput: Sendable, Equatable {
    case text(String)
    case url(URL)
    case post(String)
    case imageFile(URL, mimeType: String?)
    case imageData(Data, mimeType: String?)
    case videoFile(URL, mimeType: String?)
    case audioFile(URL, mimeType: String?, duration: Int64?, waveform: Data?)
    case file(URL, filename: String?, mimeType: String?)
}

struct ShareMediaPreparer: Sendable {
    
    struct PreparedMessage: Sendable {
        let request: OutgoingMessageRequest
        let requiresUpload: Bool
        let createdFileURLs: [URL]
    }
    
    private static let maxSanitizedImageDimension = 1920
    private static let maxVideoDimension = 1280
    private static let blurHashThumbnailDimension = 48
    private static let highJPEGCompressionQuality: CGFloat = 0.85
    private static let maxJPEGCompressionQuality: CGFloat = 1.0
    
    private let storageLocation: AttachmentStorageLocation
    
    init(storageLocation: AttachmentStorageLocation) {
        self.storageLocation = storageLocation
    }
    
    func prepare(
        messageID: String,
        input: SharedMediaInput,
        conversationID: String,
        recipientID: String?,
        security: OutgoingTransportSecurity,
        expireIn: Int64,
    ) async throws(MessagingEngineError) -> PreparedMessage {
        switch input {
        case let .text(content):
            return PreparedMessage(
                request: OutgoingMessageRequest(
                    messageID: messageID,
                    conversationID: conversationID,
                    recipientID: recipientID,
                    payload: .text(content, security: security),
                    quoteMessageID: nil,
                    expireIn: expireIn,
                ),
                requiresUpload: false,
                createdFileURLs: [],
            )
            
        case let .url(url):
            return PreparedMessage(
                request: OutgoingMessageRequest(
                    messageID: messageID,
                    conversationID: conversationID,
                    recipientID: recipientID,
                    payload: .text(url.absoluteString, security: security),
                    quoteMessageID: nil,
                    expireIn: expireIn,
                ),
                requiresUpload: false,
                createdFileURLs: [],
            )
            
        case let .post(content):
            return PreparedMessage(
                request: OutgoingMessageRequest(
                    messageID: messageID,
                    conversationID: conversationID,
                    recipientID: recipientID,
                    payload: .post(content, security: security),
                    quoteMessageID: nil,
                    expireIn: expireIn,
                ),
                requiresUpload: false,
                createdFileURLs: [],
            )
            
        case let .imageFile(sourceURL, mimeType):
            do {
                let (draft, fileURL) = try prepareImage(
                    sourceURL: sourceURL,
                    rawData: nil,
                    mimeType: mimeType,
                    messageID: messageID,
                )
                return PreparedMessage(
                    request: OutgoingMessageRequest(
                        messageID: messageID,
                        conversationID: conversationID,
                        recipientID: recipientID,
                        payload: .image(draft, security: security),
                        quoteMessageID: nil,
                        expireIn: expireIn,
                    ),
                    requiresUpload: true,
                    createdFileURLs: [fileURL],
                )
            } catch {
                throw MessagingEngineError.map(error)
            }
            
        case let .imageData(data, mimeType):
            do {
                let (draft, fileURL) = try prepareImage(
                    sourceURL: nil,
                    rawData: data,
                    mimeType: mimeType,
                    messageID: messageID,
                )
                return PreparedMessage(
                    request: OutgoingMessageRequest(
                        messageID: messageID,
                        conversationID: conversationID,
                        recipientID: recipientID,
                        payload: .image(draft, security: security),
                        quoteMessageID: nil,
                        expireIn: expireIn,
                    ),
                    requiresUpload: true,
                    createdFileURLs: [fileURL],
                )
            } catch {
                throw MessagingEngineError.map(error)
            }
            
        case let .videoFile(sourceURL, _):
            do {
                try Task.checkCancellation()
                let directoryURL = storageLocation.directoryURL(for: .videos)
                try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                
                let videoFilename = "\(messageID).mp4"
                guard let videoURL = storageLocation.fileURL(for: .videos, filename: videoFilename) else {
                    throw MessagingEngineError.invalidMessage("Invalid video destination filename")
                }
                if FileManager.default.fileExists(atPath: videoURL.path) {
                    try FileManager.default.removeItem(at: videoURL)
                }
                
                let sourceAsset = AVURLAsset(url: sourceURL)
                let sourceVideoTracks = try await sourceAsset.loadTracks(withMediaType: .video)
                guard let sourceTrack = sourceVideoTracks.first else {
                    throw MessagingEngineError.invalidMessage("Shared video has no video track")
                }
                let sourceNaturalSize = try await sourceTrack.load(.naturalSize)
                let sourceTransform = try await sourceTrack.load(.preferredTransform)
                let orientedSourceSize = sourceNaturalSize.applying(sourceTransform)
                let maxSourceSide = max(abs(orientedSourceSize.width), abs(orientedSourceSize.height))
                let isSourceMP4 = sourceURL.pathExtension.lowercased() == "mp4"
                
                let preferredPreset: String
                if maxSourceSide > Double(Self.maxVideoDimension) || !isSourceMP4 {
                    preferredPreset = AVAssetExportPreset1280x720
                } else {
                    preferredPreset = AVAssetExportPresetPassthrough
                }
                let candidatePresets = [
                    preferredPreset,
                    AVAssetExportPresetMediumQuality,
                    AVAssetExportPresetPassthrough,
                ]
                var exported = false
                for preset in candidatePresets {
                    guard let session = AVAssetExportSession(asset: sourceAsset, presetName: preset) else {
                        continue
                    }
                    session.shouldOptimizeForNetworkUse = true
                    do {
                        if #available(iOS 18, *) {
                            try await session.export(to: videoURL, as: .mp4)
                        } else {
                            session.outputURL = videoURL
                            session.outputFileType = .mp4
                            await session.export()
                            if session.status == .cancelled {
                                throw CancellationError()
                            }
                            guard session.status == .completed else {
                                throw session.error ?? MessagingEngineError.invalidMessage("Video export failed")
                            }
                        }
                        exported = true
                        break
                    } catch is CancellationError {
                        try? FileManager.default.removeItem(at: videoURL)
                        throw CancellationError()
                    } catch {
                        try? FileManager.default.removeItem(at: videoURL)
                        continue
                    }
                }
                if !exported {
                    if isSourceMP4 {
                        try FileManager.default.copyItem(at: sourceURL, to: videoURL)
                    } else {
                        throw MessagingEngineError.invalidMessage("Failed to export shared video to MP4")
                    }
                }
                
                try Task.checkCancellation()
                let exportedAsset = AVURLAsset(url: videoURL)
                let durationTime = try await exportedAsset.load(.duration)
                let tracks = try await exportedAsset.loadTracks(withMediaType: .video)
                guard durationTime.isValid, !durationTime.seconds.isNaN, let track = tracks.first else {
                    try? FileManager.default.removeItem(at: videoURL)
                    throw MessagingEngineError.invalidMessage("Exported video metadata is invalid")
                }
                let naturalSize = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let orientedSize = naturalSize.applying(transform)
                let width = Int(round(abs(orientedSize.width)))
                let height = Int(round(abs(orientedSize.height)))
                guard width > 0, height > 0 else {
                    try? FileManager.default.removeItem(at: videoURL)
                    throw MessagingEngineError.invalidMessage("Exported video has invalid dimensions")
                }
                let fileSize = Int64((try? videoURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard fileSize > 0 else {
                    try? FileManager.default.removeItem(at: videoURL)
                    throw MessagingEngineError.invalidMessage("Exported video file is empty")
                }
                
                var createdURLs: [URL] = [videoURL]
                let blurHash: String?
                if let thumbnailURL = storageLocation.videoThumbnailURL(videoFilename: videoFilename) {
                    let thumbnailImage = await VideoThumbnailGenerator.generateJPEGThumbnail(
                        forVideoAt: videoURL,
                        savingTo: thumbnailURL,
                    )
                    if FileManager.default.fileExists(atPath: thumbnailURL.path) {
                        createdURLs.append(thumbnailURL)
                    }
                    if let thumbnailImage {
                        blurHash = BlurHashEncoder.encode(cgImage: thumbnailImage, components: (x: 4, y: 3))
                    } else {
                        blurHash = nil
                    }
                } else {
                    blurHash = nil
                }
                
                let durationMS = Int64(max(0, durationTime.seconds) * 1000)
                let draft = OutgoingAttachmentDraft(
                    mediaURL: videoFilename,
                    mimeType: "video/mp4",
                    size: fileSize,
                    width: width,
                    height: height,
                    duration: durationMS,
                    waveform: nil,
                    thumbnail: blurHash,
                    name: nil,
                    caption: nil,
                    existingAttachment: nil,
                    existingMediaKey: nil,
                    existingMediaDigest: nil,
                )
                return PreparedMessage(
                    request: OutgoingMessageRequest(
                        messageID: messageID,
                        conversationID: conversationID,
                        recipientID: recipientID,
                        payload: .video(draft, security: security),
                        quoteMessageID: nil,
                        expireIn: expireIn,
                    ),
                    requiresUpload: true,
                    createdFileURLs: createdURLs,
                )
            } catch {
                throw MessagingEngineError.map(error)
            }
            
        case let .audioFile(sourceURL, mimeType, duration, waveform):
            do {
                let sourceSize = Int64((try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard sourceSize > 0 else {
                    throw MessagingEngineError.invalidMessage("Shared audio file is empty")
                }
                let directoryURL = storageLocation.directoryURL(for: .audios)
                try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                
                let rawExt = sourceURL.pathExtension.lowercased()
                let resolvedExt = rawExt.isEmpty
                    ? (AttachmentStorageLocation.pathExtension(forMIMEType: mimeType) ?? "ogg")
                    : rawExt
                let filename = "\(messageID).\(resolvedExt)"
                guard let destinationURL = storageLocation.fileURL(for: .audios, filename: filename) else {
                    throw MessagingEngineError.invalidMessage("Invalid audio destination filename")
                }
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try FileManager.default.removeItem(at: destinationURL)
                }
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                
                let resolvedMIMEType = resolveMIMEType(explicit: mimeType, pathExtension: resolvedExt)
                let resolvedDuration: Int64?
                if let duration {
                    resolvedDuration = duration
                } else {
                    let asset = AVURLAsset(url: destinationURL)
                    if let assetDuration = try? await asset.load(.duration),
                       assetDuration.isValid,
                       !assetDuration.seconds.isNaN
                    {
                        resolvedDuration = Int64(max(0, assetDuration.seconds) * 1000)
                    } else {
                        resolvedDuration = nil
                    }
                }
                
                let draft = OutgoingAttachmentDraft(
                    mediaURL: filename,
                    mimeType: resolvedMIMEType,
                    size: sourceSize,
                    width: nil,
                    height: nil,
                    duration: resolvedDuration,
                    waveform: waveform,
                    thumbnail: nil,
                    name: nil,
                    caption: nil,
                    existingAttachment: nil,
                    existingMediaKey: nil,
                    existingMediaDigest: nil,
                )
                return PreparedMessage(
                    request: OutgoingMessageRequest(
                        messageID: messageID,
                        conversationID: conversationID,
                        recipientID: recipientID,
                        payload: .audio(draft, security: security),
                        quoteMessageID: nil,
                        expireIn: expireIn,
                    ),
                    requiresUpload: true,
                    createdFileURLs: [destinationURL],
                )
            } catch {
                throw MessagingEngineError.map(error)
            }
            
        case let .file(sourceURL, filename, mimeType):
            do {
                let sourceSize = Int64((try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard sourceSize > 0 else {
                    throw MessagingEngineError.invalidMessage("Shared file is empty")
                }
                let directoryURL = storageLocation.directoryURL(for: .files)
                try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                
                let displayName: String
                if let filename, !filename.isEmpty {
                    displayName = (filename as NSString).lastPathComponent
                } else {
                    displayName = sourceURL.lastPathComponent
                }
                let pathExt = (displayName as NSString).pathExtension.lowercased()
                let storedFilename = pathExt.isEmpty ? messageID : "\(messageID).\(pathExt)"
                guard let destinationURL = storageLocation.fileURL(for: .files, filename: storedFilename) else {
                    throw MessagingEngineError.invalidMessage("Invalid file destination filename")
                }
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try FileManager.default.removeItem(at: destinationURL)
                }
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                
                let resolvedMIMEType = resolveMIMEType(explicit: mimeType, pathExtension: pathExt)
                let draft = OutgoingAttachmentDraft(
                    mediaURL: storedFilename,
                    mimeType: resolvedMIMEType,
                    size: sourceSize,
                    width: nil,
                    height: nil,
                    duration: nil,
                    waveform: nil,
                    thumbnail: nil,
                    name: displayName,
                    caption: nil,
                    existingAttachment: nil,
                    existingMediaKey: nil,
                    existingMediaDigest: nil,
                )
                return PreparedMessage(
                    request: OutgoingMessageRequest(
                        messageID: messageID,
                        conversationID: conversationID,
                        recipientID: recipientID,
                        payload: .data(draft, security: security),
                        quoteMessageID: nil,
                        expireIn: expireIn,
                    ),
                    requiresUpload: true,
                    createdFileURLs: [destinationURL],
                )
            } catch {
                throw MessagingEngineError.map(error)
            }
        }
    }
    
    static func resolveOutgoingSecurity(
        conversation: Conversation?,
        recipientID: String?,
        userStore: UserStore,
    ) async throws -> OutgoingTransportSecurity {
        if let conversation {
            if conversation.category == ConversationCategory.group.rawValue {
                return .signal
            }
            let targetUserID = conversation.ownerID ?? recipientID
            if let targetUserID, !targetUserID.isEmpty,
               let profile = try await userStore.users.fetchContactEncryptionSupport(userID: targetUserID),
               profile.isBot
            {
                return profile.supportsEncryption ? .encrypted : .plain
            }
            return .signal
        }
        if let recipientID, !recipientID.isEmpty,
           let profile = try await userStore.users.fetchContactEncryptionSupport(userID: recipientID),
           profile.isBot
        {
            return profile.supportsEncryption ? .encrypted : .plain
        }
        return .signal
    }
    
    private func prepareImage(
        sourceURL: URL?,
        rawData: Data?,
        mimeType: String?,
        messageID: String,
    ) throws -> (OutgoingAttachmentDraft, URL) {
        let imageSource: CGImageSource?
        if let sourceURL {
            imageSource = CGImageSourceCreateWithURL(sourceURL as CFURL, nil)
        } else if let rawData {
            imageSource = CGImageSourceCreateWithData(rawData as CFData, nil)
        } else {
            imageSource = nil
        }
        guard let imageSource, CGImageSourceGetCount(imageSource) > 0 else {
            throw MessagingEngineError.invalidMessage("Unable to decode shared image")
        }
        
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        var pixelWidth = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        var pixelHeight = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if (5...8).contains(orientation) {
            swap(&pixelWidth, &pixelHeight)
        }
        
        let sourceUTType: UTType?
        if let typeID = CGImageSourceGetType(imageSource) as String? {
            sourceUTType = UTType(typeID)
        } else if let mimeType, !mimeType.isEmpty {
            sourceUTType = UTType(mimeType: mimeType)
        } else {
            sourceUTType = nil
        }
        let isGIF = sourceUTType?.conforms(to: .gif) == true
        let isJPEG = sourceUTType?.conforms(to: .jpeg) == true
        let isArticleAspectRatio = pixelWidth > 0 && Double(pixelHeight) / Double(pixelWidth) > 3.0
        
        let directoryURL = storageLocation.directoryURL(for: .photos)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        
        let filename: String
        let resolvedMIMEType: String
        let destinationURL: URL
        let outputWidth: Int
        let outputHeight: Int
        
        if isGIF || (isJPEG && isArticleAspectRatio) {
            let ext = isGIF ? "gif" : "jpg"
            filename = "\(messageID).\(ext)"
            resolvedMIMEType = isGIF ? "image/gif" : "image/jpeg"
            guard let url = storageLocation.fileURL(for: .photos, filename: filename) else {
                throw MessagingEngineError.invalidMessage("Invalid image destination filename")
            }
            destinationURL = url
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            if let sourceURL {
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            } else if let rawData {
                try rawData.write(to: destinationURL, options: [.atomic])
            }
            outputWidth = pixelWidth
            outputHeight = pixelHeight
        } else {
            filename = "\(messageID).jpg"
            resolvedMIMEType = "image/jpeg"
            guard let url = storageLocation.fileURL(for: .photos, filename: filename) else {
                throw MessagingEngineError.invalidMessage("Invalid image destination filename")
            }
            destinationURL = url
            let renderedImage: CGImage
            if isArticleAspectRatio || max(pixelWidth, pixelHeight) <= Self.maxSanitizedImageDimension {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
                else {
                    throw MessagingEngineError.invalidMessage("Unable to render shared image")
                }
                renderedImage = image
            } else {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: Self.maxSanitizedImageDimension,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
                    throw MessagingEngineError.invalidMessage("Unable to resize shared image")
                }
                renderedImage = image
            }
            guard let destination = CGImageDestinationCreateWithURL(
                destinationURL as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil,
            ) else {
                throw MessagingEngineError.invalidMessage("Unable to create JPEG destination")
            }
            let compressionQuality = isArticleAspectRatio
                ? Self.maxJPEGCompressionQuality
                : Self.highJPEGCompressionQuality
            let destinationProperties: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: compressionQuality,
            ]
            CGImageDestinationAddImage(destination, renderedImage, destinationProperties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                try? FileManager.default.removeItem(at: destinationURL)
                throw MessagingEngineError.invalidMessage("Failed to finalize JPEG image")
            }
            outputWidth = renderedImage.width
            outputHeight = renderedImage.height
        }
        
        guard outputWidth > 0, outputHeight > 0 else {
            try? FileManager.default.removeItem(at: destinationURL)
            throw MessagingEngineError.invalidMessage("Shared image has invalid dimensions")
        }
        let fileSize = Int64((try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard fileSize > 0 else {
            try? FileManager.default.removeItem(at: destinationURL)
            throw MessagingEngineError.invalidMessage("Shared image file is empty")
        }
        
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.blurHashThumbnailDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let blurHash: String?
        if let thumbCGImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbnailOptions as CFDictionary) {
            blurHash = BlurHashEncoder.encode(cgImage: thumbCGImage, components: (x: 4, y: 3))
        } else {
            blurHash = nil
        }
        
        let draft = OutgoingAttachmentDraft(
            mediaURL: filename,
            mimeType: resolvedMIMEType,
            size: fileSize,
            width: outputWidth,
            height: outputHeight,
            duration: nil,
            waveform: nil,
            thumbnail: blurHash,
            name: nil,
            caption: nil,
            existingAttachment: nil,
            existingMediaKey: nil,
            existingMediaDigest: nil,
        )
        return (draft, destinationURL)
    }
    
    private func resolveMIMEType(explicit: String?, pathExtension: String) -> String {
        if let explicit, !explicit.isEmpty {
            return explicit
        }
        if !pathExtension.isEmpty,
           let utType = UTType(filenameExtension: pathExtension),
           let preferred = utType.preferredMIMEType,
           !preferred.isEmpty
        {
            return preferred
        }
        return "application/octet-stream"
    }
    
}
