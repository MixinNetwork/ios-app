import Foundation
import MixinFoundation
import MixinStorage

public struct TransferStickerData: Sendable, Equatable, Codable {
    
    public let stickerID: String
    
    public init(stickerID: String) {
        self.stickerID = stickerID
    }
    
    private enum CodingKeys: String, CodingKey {
        case stickerID = "sticker_id"
    }
    
}

public struct TransferContactData: Sendable, Equatable, Codable {
    
    public let userID: String
    
    public init(userID: String) {
        self.userID = userID
    }
    
    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
    }
    
}

public struct LocationPayload: Sendable, Equatable, Codable {
    
    public let latitude: Double
    public let longitude: Double
    public let name: String?
    public let address: String?
    public let venueType: String?
    
    public init(
        latitude: Double,
        longitude: Double,
        name: String?,
        address: String?,
        venueType: String?,
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.name = name
        self.address = address
        self.venueType = venueType
    }
    
    private enum CodingKeys: String, CodingKey {
        case latitude
        case longitude
        case name
        case address
        case venueType = "venue_type"
    }
    
}

public struct AppButtonPayload: Sendable, Equatable, Codable {
    
    public let action: String
    public let label: String
    public let color: String
    
    public init(
        action: String,
        label: String,
        color: String,
    ) {
        self.action = action
        self.label = label
        self.color = color
    }
    
}

public enum AppCardPayload: Sendable, Equatable, Codable {
    
    case v0(V0Content)
    case v1(V1Content)
    
    private static let urlAllowedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=",
    )
    
    public var appID: String? {
        switch self {
        case let .v0(content):
            content.appID
        case let .v1(content):
            content.appID
        }
    }
    
    public var updatedAt: String? {
        switch self {
        case let .v0(content):
            content.updatedAt
        case let .v1(content):
            content.updatedAt
        }
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: V0Content.CodingKeys.self)
        let action = try container.decodeIfPresent(String.self, forKey: .action)
        if action?.isEmpty ?? true {
            self = .v1(try V1Content(from: decoder))
        } else {
            self = .v0(try V0Content(from: decoder))
        }
    }
    
    public func encode(to encoder: any Encoder) throws {
        switch self {
        case let .v0(content):
            try content.encode(to: encoder)
        case let .v1(content):
            try content.encode(to: encoder)
        }
    }
    
    fileprivate static func decodeURL(
        from string: String,
        codingPath: [any CodingKey],
        key: any CodingKey,
    ) throws -> URL {
        let percentEncoded = string.addingPercentEncoding(withAllowedCharacters: urlAllowedCharacters) ?? string
        guard let url = URL(string: percentEncoded) else {
            let context = DecodingError.Context(
                codingPath: codingPath,
                debugDescription: "Invalid URL string for key: \(key)",
            )
            throw DecodingError.dataCorrupted(context)
        }
        return url
    }
    
}

extension AppCardPayload {
    
    public struct V0Content: Sendable, Equatable, Codable {
        
        public let appID: String?
        public let iconURL: URL
        public let title: String
        public let description: String
        public let action: URL
        public let updatedAt: String?
        public let isShareable: Bool?
        
        public init(
            appID: String?,
            iconURL: URL,
            title: String,
            description: String,
            action: URL,
            updatedAt: String?,
            isShareable: Bool?,
        ) {
            self.appID = appID
            self.iconURL = iconURL
            self.title = title
            self.description = description
            self.action = action
            self.updatedAt = updatedAt
            self.isShareable = isShareable
        }
        
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.appID = try container.decodeIfPresent(String.self, forKey: .appID)
            let rawIconURL = try container.decode(String.self, forKey: .iconURL)
            self.iconURL = try AppCardPayload.decodeURL(
                from: rawIconURL,
                codingPath: container.codingPath,
                key: CodingKeys.iconURL,
            )
            self.title = try container.decode(String.self, forKey: .title)
            self.description = try container.decode(String.self, forKey: .description)
            let rawAction = try container.decode(String.self, forKey: .action)
            self.action = try AppCardPayload.decodeURL(
                from: rawAction,
                codingPath: container.codingPath,
                key: CodingKeys.action,
            )
            self.updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
            self.isShareable = try container.decodeIfPresent(Bool.self, forKey: .isShareable)
        }
        
        enum CodingKeys: String, CodingKey {
            case appID = "app_id"
            case iconURL = "icon_url"
            case title
            case description
            case action
            case updatedAt = "updated_at"
            case isShareable = "shareable"
        }
        
    }
    
    public struct V1Content: Sendable, Equatable, Codable {
        
        public enum Cover: Sendable, Equatable {
            case plain(String)
            case rich(RichCover)
        }
        
        public struct RichCover: Sendable, Equatable, Codable {
            
            public let url: URL?
            public let mimeType: String
            public let width: Int
            public let height: Int
            public let thumbnail: String
            
            public init(
                url: URL?,
                mimeType: String,
                width: Int,
                height: Int,
                thumbnail: String,
            ) {
                self.url = url
                self.mimeType = mimeType
                self.width = max(1, width)
                self.height = max(1, height)
                self.thumbnail = thumbnail
            }
            
            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let urlString = try container.decode(String.self, forKey: .url)
                let width = max(1, try container.decode(Int.self, forKey: .width))
                let height = max(1, try container.decode(Int.self, forKey: .height))
                self.url = URL(string: urlString)
                self.mimeType = try container.decode(String.self, forKey: .mimeType)
                self.width = width
                self.height = height
                self.thumbnail = try container.decode(String.self, forKey: .thumbnail)
            }
            
            public func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeIfPresent(url, forKey: .url)
                try container.encode(mimeType, forKey: .mimeType)
                try container.encode(width, forKey: .width)
                try container.encode(height, forKey: .height)
                try container.encode(thumbnail, forKey: .thumbnail)
            }
            
            private enum CodingKeys: String, CodingKey {
                case url
                case mimeType = "mime_type"
                case width
                case height
                case thumbnail
            }
            
        }
        
        public struct Action: Sendable, Equatable, Codable {
            
            public let action: String
            public let color: String
            public let label: String
            
            public init(
                action: String,
                color: String,
                label: String,
            ) {
                self.action = action
                self.color = color
                self.label = label
            }
            
        }
        
        public let appID: String
        public let cover: Cover?
        public let title: String?
        public let description: String?
        public let actions: [Action]
        public let updatedAt: String?
        public let isShareable: Bool
        
        public init(
            appID: String,
            cover: Cover?,
            title: String?,
            description: String?,
            actions: [Action],
            updatedAt: String?,
            isShareable: Bool,
        ) {
            self.appID = appID
            self.cover = cover
            self.title = title
            self.description = description
            self.actions = actions
            self.updatedAt = updatedAt
            self.isShareable = isShareable
        }
        
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.appID = try container.decode(String.self, forKey: .appID)
            if let cover = try container.decodeIfPresent(RichCover.self, forKey: .cover), cover.url != nil {
                self.cover = .rich(cover)
            } else if let coverURL = try container.decodeIfPresent(String.self, forKey: .coverURL), !coverURL.isEmpty {
                self.cover = .plain(coverURL)
            } else {
                self.cover = nil
            }
            self.title = try container.decodeIfPresent(String.self, forKey: .title)
            self.description = try container.decodeIfPresent(String.self, forKey: .description)
            self.actions = try container.decodeIfPresent([Action].self, forKey: .actions) ?? []
            self.updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
            self.isShareable = try container.decode(Bool.self, forKey: .shareable)
        }
        
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(appID, forKey: .appID)
            switch cover {
            case let .plain(coverURL):
                try container.encode(coverURL, forKey: .coverURL)
            case let .rich(richCover):
                try container.encode(richCover, forKey: .cover)
            case .none:
                break
            }
            try container.encodeIfPresent(title, forKey: .title)
            try container.encodeIfPresent(description, forKey: .description)
            if !actions.isEmpty {
                try container.encode(actions, forKey: .actions)
            }
            try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
            try container.encode(isShareable, forKey: .shareable)
        }
        
        private enum CodingKeys: String, CodingKey {
            case appID = "app_id"
            case cover
            case coverURL = "cover_url"
            case title
            case description
            case actions
            case updatedAt = "updated_at"
            case shareable
        }
        
    }
    
}

struct SafeSnapshotMessagePayload: Decodable, Sendable {
    
    let snapshot: SafeSnapshot
    let depositHash: String?
    
    init(from decoder: any Decoder) throws {
        enum CodingKeys: String, CodingKey {
            case depositHash = "deposit_hash"
        }
        
        var snapshot = try SafeSnapshot(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hash = try container.decodeIfPresent(String.self, forKey: .depositHash)
        // A nonempty top-level hash overrides the nested hash on incoming messages.
        if let hash, !hash.isEmpty {
            snapshot.deposit = .init(hash: hash, sender: snapshot.deposit?.sender ?? "")
        }
        self.snapshot = snapshot
        self.depositHash = hash ?? snapshot.deposit?.hash
    }
    
}

public struct InscriptionMessageContent: Sendable, Equatable, Codable {
    
    public let collectionHash: String
    public let collectionName: String
    public let collectionIconURL: String
    public let inscriptionHash: String
    public let sequence: UInt64
    public let contentType: String
    public let contentURL: String
    public let traits: String?
    public let owner: String?
    
    public init(
        collection: InscriptionCollection,
        inscription: Inscription,
    ) {
        self.collectionHash = collection.collectionHash
        self.collectionName = collection.name
        self.collectionIconURL = collection.iconURL
        self.inscriptionHash = inscription.inscriptionHash
        self.sequence = inscription.sequence
        self.contentType = inscription.contentType
        self.contentURL = inscription.contentURL
        self.traits = inscription.traits
        self.owner = inscription.owner
    }
    
    public func encodedMessageContent() -> String? {
        guard let data = try? JSONEncoder.default.encode(self) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
    private enum CodingKeys: String, CodingKey {
        case collectionHash = "collection_hash"
        case collectionName = "name"
        case collectionIconURL = "icon_url"
        case inscriptionHash = "inscription_hash"
        case sequence
        case contentType = "content_type"
        case contentURL = "content_url"
        case traits
        case owner
    }
    
}

public struct AttachmentExtra: Sendable, Equatable, Codable {
    
    public let attachmentID: String
    public let createdAt: String?
    public let isShareable: Bool?
    
    public init(
        attachmentID: String,
        createdAt: String?,
        isShareable: Bool?,
    ) {
        self.attachmentID = attachmentID
        self.createdAt = createdAt
        self.isShareable = isShareable
    }
    
    public static func decode(from string: String) -> AttachmentExtra? {
        if let data = Data(base64Encoded: string),
           let extra = try? JSONDecoder.default.decode(AttachmentExtra.self, from: data)
        {
            return extra
        }
        if let data = string.data(using: .utf8),
           let extra = try? JSONDecoder.default.decode(AttachmentExtra.self, from: data)
        {
            return extra
        }
        return nil
    }
    
    public func encodedJSONString() -> String? {
        guard let data = try? JSONEncoder.default.encode(self) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
    private enum CodingKeys: String, CodingKey {
        case attachmentID = "attachment_id"
        case createdAt = "created_at"
        case isShareable = "shareable"
    }
    
}

public struct TransferAttachmentData: Sendable, Equatable, Codable {
    
    public var key: Data?
    public var digest: Data?
    public let attachmentID: String
    public let mimeType: String?
    public let width: Int?
    public let height: Int?
    public let size: Int64
    public let thumbnail: String?
    public let name: String?
    public let duration: Int64?
    public let waveform: Data?
    public let caption: String?
    public let createdAt: String?
    public let isShareable: Bool?
    
    public init(
        key: Data?,
        digest: Data?,
        attachmentID: String,
        mimeType: String?,
        width: Int?,
        height: Int?,
        size: Int64,
        thumbnail: String?,
        name: String?,
        duration: Int64?,
        waveform: Data?,
        caption: String?,
        createdAt: String?,
        isShareable: Bool?,
    ) {
        self.key = key
        self.digest = digest
        self.attachmentID = attachmentID
        self.mimeType = mimeType
        self.width = width
        self.height = height
        self.size = size
        self.thumbnail = thumbnail
        self.name = name
        self.duration = duration
        self.waveform = waveform
        self.caption = caption
        self.createdAt = createdAt
        self.isShareable = isShareable
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try container.decodeIfPresent(Data.self, forKey: .key)
        self.digest = try container.decodeIfPresent(Data.self, forKey: .digest)
        self.attachmentID = try container.decode(String.self, forKey: .attachmentID)
        self.mimeType = try container.decodeIfPresent(String.self, forKey: .mimeType)
        if let width = try? container.decode(Int.self, forKey: .width),
           let height = try? container.decode(Int.self, forKey: .height)
        {
            self.width = width
            self.height = height
        } else {
            self.width = 128
            self.height = 128
        }
        self.size = try container.decode(Int64.self, forKey: .size)
        self.thumbnail = try container.decodeIfPresent(String.self, forKey: .thumbnail)
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.duration = (try? container.decode(Int64.self, forKey: .duration)) ?? 0
        self.waveform = try container.decodeIfPresent(Data.self, forKey: .waveform)
        self.caption = try container.decodeIfPresent(String.self, forKey: .caption)
        self.createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        self.isShareable = try container.decodeIfPresent(Bool.self, forKey: .isShareable)
    }
    
    private enum CodingKeys: String, CodingKey {
        case key
        case digest
        case attachmentID = "attachment_id"
        case mimeType = "mime_type"
        case width
        case height
        case size
        case thumbnail
        case name
        case duration
        case waveform
        case caption
        case createdAt = "created_at"
        case isShareable = "shareable"
    }
    
}

public struct TransferLiveData: Sendable, Equatable, Codable {
    
    public let width: Int
    public let height: Int
    public let thumbURL: String
    public let url: String
    public let isShareable: Bool?
    
    public init(
        width: Int,
        height: Int,
        thumbURL: String,
        url: String,
        isShareable: Bool?,
    ) {
        self.width = width
        self.height = height
        self.thumbURL = thumbURL
        self.url = url
        self.isShareable = isShareable
    }
    
    private enum CodingKeys: String, CodingKey {
        case width
        case height
        case thumbURL = "thumb_url"
        case url
        case isShareable = "shareable"
    }
    
}

public struct TranscriptLocalContent: Sendable, Equatable, Codable {
    
    public let name: String?
    public let category: String
    public let content: String?
    
    public init(
        name: String?,
        category: String,
        content: String?,
    ) {
        self.name = name
        self.category = category
        self.content = content
    }
    
    public init(transcriptMessage: TranscriptMessage) {
        self.name = transcriptMessage.userFullName
        self.category = transcriptMessage.category
        self.content = transcriptMessage.content
    }
    
}
