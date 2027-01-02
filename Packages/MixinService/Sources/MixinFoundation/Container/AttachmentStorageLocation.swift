import Foundation
import UniformTypeIdentifiers

public enum AttachmentStorageDirectory: String, Sendable, Equatable, Hashable, CaseIterable {
    
    case photos = "Photos"
    case videos = "Videos"
    case audios = "Audios"
    case files = "Files"
    
    public init?(messageCategory: String) {
        if messageCategory.hasSuffix("_IMAGE") {
            self = .photos
        } else if messageCategory.hasSuffix("_VIDEO") {
            self = .videos
        } else if messageCategory.hasSuffix("_AUDIO") {
            self = .audios
        } else if messageCategory.hasSuffix("_DATA") {
            self = .files
        } else {
            return nil
        }
    }
    
    public var messageCategorySuffix: String {
        switch self {
        case .photos:
            "_IMAGE"
        case .videos:
            "_VIDEO"
        case .audios:
            "_AUDIO"
        case .files:
            "_DATA"
        }
    }
    
}

public struct AttachmentStorageLocation: Sendable, Equatable {
    
    public let chatDirectoryURL: URL
    
    public init(accountDirectoryURL: URL) {
        self.chatDirectoryURL = accountDirectoryURL.appendingPathComponent("Chat", isDirectory: true)
    }
    
    public init(container: AppGroupContainer, identityNumber: String) {
        self.chatDirectoryURL = container.chatDirectoryURL(identityNumber: identityNumber)
    }
    
    public static func isSafePathComponent(_ component: String) -> Bool {
        !component.isEmpty
            && component != "."
            && component != ".."
            && !component.contains("/")
            && !component.contains("\\")
            && !component.utf8.contains(0)
    }
    
    public func wallpaperURL(key: String) -> URL? {
        guard Self.isSafePathComponent(key) else {
            return nil
        }
        return chatDirectoryURL.appendingPathComponent("Wallpaper", isDirectory: true).appendingPathComponent(key)
    }
    
    public func directoryURL(for directory: AttachmentStorageDirectory) -> URL {
        chatDirectoryURL.appendingPathComponent(directory.rawValue, isDirectory: true)
    }
    
    public func fileURL(
        for directory: AttachmentStorageDirectory,
        filename: String,
    ) -> URL? {
        guard Self.isSafePathComponent(filename) else {
            return nil
        }
        return directoryURL(for: directory).appendingPathComponent(filename, isDirectory: false)
    }
    
    public func videoThumbnailURL(videoFilename: String) -> URL? {
        guard let thumbnailFilename = Self.videoThumbnailFilename(for: videoFilename) else {
            return nil
        }
        return fileURL(for: .videos, filename: thumbnailFilename)
    }
    
    public func transcriptDirectoryURL(transcriptID: String) -> URL? {
        guard Self.isSafePathComponent(transcriptID) else {
            return nil
        }
        return chatDirectoryURL
            .appendingPathComponent("Transcript", isDirectory: true)
            .appendingPathComponent(transcriptID, isDirectory: true)
    }
    
    public func transcriptFileURL(
        transcriptID: String,
        filename: String,
    ) -> URL? {
        guard Self.isSafePathComponent(filename),
              let directory = transcriptDirectoryURL(transcriptID: transcriptID)
        else {
            return nil
        }
        return directory.appendingPathComponent(filename, isDirectory: false)
    }
    
    public func transcriptVideoThumbnailURL(
        transcriptID: String,
        videoFilename: String,
    ) -> URL? {
        guard let thumbnailFilename = Self.videoThumbnailFilename(for: videoFilename) else {
            return nil
        }
        return transcriptFileURL(transcriptID: transcriptID, filename: thumbnailFilename)
    }
    
    public static func videoThumbnailFilename(for videoFilename: String) -> String? {
        guard isSafePathComponent(videoFilename) else {
            return nil
        }
        let stem: String
        if let dotIndex = videoFilename.lastIndex(of: ".") {
            stem = String(videoFilename[videoFilename.startIndex..<dotIndex])
        } else {
            stem = videoFilename
        }
        guard !stem.isEmpty else {
            return nil
        }
        return stem + ".jpg"
    }
    
    public static func pathExtension(forMIMEType mimeType: String?) -> String? {
        guard let raw = mimeType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty
        else {
            return nil
        }
        if let mapped = legacyMIMETypeExtensions[raw] {
            return mapped
        }
        if let ext = UTType(mimeType: raw)?.preferredFilenameExtension?.lowercased(), !ext.isEmpty {
            return ext.count <= 4 ? ext : String(ext.prefix(4))
        }
        return nil
    }
    
    private static let legacyMIMETypeExtensions: [String: String] = [
        "text/html": "html",
        "text/css": "css",
        "text/xml": "xml",
        "image/gif": "gif",
        "image/jpeg": "jpg",
        "application/javascript": "js",
        "application/atom+xml": "atom",
        "application/rss+xml": "rss",
        "text/mathml": "mml",
        "text/plain": "txt",
        "image/png": "png",
        "image/tiff": "tif",
        "image/x-icon": "ico",
        "image/x-ms-bmp": "bmp",
        "image/svg+xml": "svg",
        "image/webp": "webp",
        "application/json": "json",
        "application/msword": "doc",
        "application/pdf": "pdf",
        "application/postscript": "ps",
        "application/rtf": "rtf",
        "application/vnd.apple.mpegurl": "m3u8",
        "application/vnd.ms-excel": "xls",
        "application/vnd.ms-powerpoint": "ppt",
        "application/x-7z-compressed": "7z",
        "application/x-rar-compressed": "rar",
        "application/zip": "zip",
        "application/octet-stream": "bin",
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx",
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx",
        "application/vnd.openxmlformats-officedocument.presentationml.presentation": "pptx",
        "application/vnd.android.package-archive": "apk",
        "audio/midi": "mid",
        "audio/mpeg": "mp3",
        "audio/ogg": "ogg",
        "audio/x-m4a": "m4a",
        "video/3gpp": "3gp",
        "video/mp2t": "ts",
        "video/mp4": "mp4",
        "video/mpeg": "mpeg",
        "video/quicktime": "mov",
        "video/webm": "webm",
        "video/x-flv": "flv",
        "video/x-m4v": "m4v",
        "video/x-ms-wmv": "wmv",
        "video/x-msvideo": "avi",
    ]
    
}
