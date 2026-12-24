import Foundation

public struct AckMessageRequest: Sendable, Equatable, Encodable {
    
    public let messageID: String
    public let status: String
    
    public init(
        messageID: String,
        status: String,
    ) {
        self.messageID = messageID
        self.status = status
    }
    
    private enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case status
    }
    
}

public struct ParticipantRequest: Sendable, Equatable, Encodable {
    
    public let userID: String
    public let role: String
    
    public init(
        userID: String,
        role: String,
    ) {
        self.userID = userID
        self.role = role
    }
    
    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case role
    }
    
}

public struct CreateConversationRequest: Sendable, Equatable, Encodable {
    
    public let conversationID: String
    public let name: String?
    public let category: String?
    public let participants: [ParticipantRequest]
    public let randomID: String?
    
    public init(
        conversationID: String,
        name: String?,
        category: String?,
        participants: [ParticipantRequest],
        randomID: String?,
    ) {
        self.conversationID = conversationID
        self.name = name
        self.category = category
        self.participants = participants
        self.randomID = randomID
    }
    
    private enum CodingKeys: String, CodingKey {
        case conversationID = "conversation_id"
        case name
        case category
        case participants
        case randomID = "random_id"
    }
    
}

public struct UserSessionResponse: Sendable, Equatable, Codable {
    
    public let userID: String
    public let sessionID: String
    public let platform: String?
    public let publicKey: String?
    
    public init(
        userID: String,
        sessionID: String,
        platform: String?,
        publicKey: String?,
    ) {
        self.userID = userID
        self.sessionID = sessionID
        self.platform = platform
        self.publicKey = publicKey
    }
    
    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case sessionID = "session_id"
        case platform
        case publicKey = "public_key"
    }
    
}

public struct ConversationResponse: Sendable, Equatable, Codable {
    
    public struct Participant: Sendable, Equatable, Codable {
        
        public let userID: String
        public let role: String
        public let createdAt: String
        
        public init(
            userID: String,
            role: String,
            createdAt: String,
        ) {
            self.userID = userID
            self.role = role
            self.createdAt = createdAt
        }
        
        private enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case role
            case createdAt = "created_at"
        }
        
    }
    
    public struct Circle: Sendable, Equatable, Codable {
        
        public let type: String
        public let circleID: String
        public let createdAt: String
        
        public init(
            type: String,
            circleID: String,
            createdAt: String,
        ) {
            self.type = type
            self.circleID = circleID
            self.createdAt = createdAt
        }
        
        private enum CodingKeys: String, CodingKey {
            case type
            case circleID = "circle_id"
            case createdAt = "created_at"
        }
        
    }
    
    public let conversationID: String
    public let name: String
    public let category: String
    public let iconURL: String
    public let announcement: String
    public let createdAt: String
    public let participants: [Participant]
    public let participantSessions: [UserSessionResponse]?
    public let codeURL: String
    public let creatorID: String
    public let muteUntil: String
    public let circles: [Circle]
    public let expireIn: Int64
    
    public init(
        conversationID: String,
        name: String,
        category: String,
        iconURL: String,
        announcement: String,
        createdAt: String,
        participants: [Participant],
        participantSessions: [UserSessionResponse]?,
        codeURL: String,
        creatorID: String,
        muteUntil: String,
        circles: [Circle],
        expireIn: Int64,
    ) {
        self.conversationID = conversationID
        self.name = name
        self.category = category
        self.iconURL = iconURL
        self.announcement = announcement
        self.createdAt = createdAt
        self.participants = participants
        self.participantSessions = participantSessions
        self.codeURL = codeURL
        self.creatorID = creatorID
        self.muteUntil = muteUntil
        self.circles = circles
        self.expireIn = expireIn
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.conversationID = try container.decode(String.self, forKey: .conversationID)
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.category = try container.decode(String.self, forKey: .category)
        self.iconURL = try container.decodeIfPresent(String.self, forKey: .iconURL) ?? ""
        self.announcement = try container.decodeIfPresent(String.self, forKey: .announcement) ?? ""
        self.createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        self.participants = try container.decode([Participant].self, forKey: .participants)
        self.participantSessions = try container.decodeIfPresent([UserSessionResponse].self, forKey: .participantSessions)
        self.codeURL = try container.decodeIfPresent(String.self, forKey: .codeURL) ?? ""
        self.creatorID = try container.decodeIfPresent(String.self, forKey: .creatorID) ?? ""
        self.muteUntil = try container.decodeIfPresent(String.self, forKey: .muteUntil) ?? ""
        self.circles = try container.decodeIfPresent([Circle].self, forKey: .circles) ?? []
        self.expireIn = try container.decode(Int64.self, forKey: .expireIn)
    }
    
    private enum CodingKeys: String, CodingKey {
        case conversationID = "conversation_id"
        case name
        case category
        case iconURL = "icon_url"
        case announcement
        case createdAt = "created_at"
        case participants
        case participantSessions = "participant_sessions"
        case codeURL = "code_url"
        case creatorID = "creator_id"
        case muteUntil = "mute_until"
        case circles
        case expireIn = "expire_in"
    }
    
}

public struct UserResponse: Sendable, Equatable, Codable {
    
    public struct Membership: Sendable, Equatable, Codable {
        
        public let plan: String?
        public let expiredAt: String
        
        public init(
            plan: String?,
            expiredAt: String,
        ) {
            self.plan = plan
            self.expiredAt = expiredAt
        }
        
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.plan = try container.decodeIfPresent(String.self, forKey: .plan)
            self.expiredAt = try container.decode(String.self, forKey: .expiredAt)
        }
        
        private enum CodingKeys: String, CodingKey {
            case plan
            case expiredAt = "expired_at"
        }
        
    }
    
    public struct App: Sendable, Equatable, Codable {
        
        public let appID: String
        public let appNumber: String
        public let redirectURI: String
        public let name: String
        public let category: String?
        public let iconURL: String
        public let capabilities: [String]?
        public let resourcePatterns: [String]?
        public let homeURI: String
        public let creatorID: String
        public let updatedAt: String?
        
        public init(
            appID: String,
            appNumber: String,
            redirectURI: String,
            name: String,
            category: String?,
            iconURL: String,
            capabilities: [String]?,
            resourcePatterns: [String]?,
            homeURI: String,
            creatorID: String,
            updatedAt: String?,
        ) {
            self.appID = appID
            self.appNumber = appNumber
            self.redirectURI = redirectURI
            self.name = name
            self.category = category
            self.iconURL = iconURL
            self.capabilities = capabilities
            self.resourcePatterns = resourcePatterns
            self.homeURI = homeURI
            self.creatorID = creatorID
            self.updatedAt = updatedAt
        }
        
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.appID = try container.decode(String.self, forKey: .appID)
            self.appNumber = try container.decodeIfPresent(String.self, forKey: .appNumber) ?? ""
            self.redirectURI = try container.decodeIfPresent(String.self, forKey: .redirectURI) ?? ""
            self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
            self.category = try container.decodeIfPresent(String.self, forKey: .category)
            self.iconURL = try container.decodeIfPresent(String.self, forKey: .iconURL) ?? ""
            self.capabilities = try container.decodeIfPresent([String].self, forKey: .capabilities)
                ?? container.decodeIfPresent([String].self, forKey: .legacyCapabilities)
            self.resourcePatterns = try container.decodeIfPresent([String].self, forKey: .resourcePatterns)
            self.homeURI = try container.decodeIfPresent(String.self, forKey: .homeURI) ?? ""
            self.creatorID = try container.decodeIfPresent(String.self, forKey: .creatorID) ?? ""
            self.updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
        }
        
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(appID, forKey: .appID)
            try container.encode(appNumber, forKey: .appNumber)
            try container.encode(redirectURI, forKey: .redirectURI)
            try container.encode(name, forKey: .name)
            try container.encodeIfPresent(category, forKey: .category)
            try container.encode(iconURL, forKey: .iconURL)
            try container.encodeIfPresent(capabilities, forKey: .capabilities)
            try container.encodeIfPresent(resourcePatterns, forKey: .resourcePatterns)
            try container.encode(homeURI, forKey: .homeURI)
            try container.encode(creatorID, forKey: .creatorID)
            try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
        }
        
        private enum CodingKeys: String, CodingKey {
            case appID = "app_id"
            case appNumber = "app_number"
            case redirectURI = "redirect_uri"
            case name
            case category
            case iconURL = "icon_url"
            case capabilities
            case legacyCapabilities = "capabilites"
            case resourcePatterns = "resource_patterns"
            case homeURI = "home_uri"
            case creatorID = "creator_id"
            case updatedAt = "updated_at"
        }
        
    }
    
    public let userID: String
    public let fullName: String
    public let biography: String
    public let relationship: String
    public let identityNumber: String
    public let avatarURL: String
    public let phone: String?
    public let isVerified: Bool
    public let muteUntil: String?
    public let createdAt: String
    public let app: App?
    public let isScam: Bool
    public let isDeactivated: Bool?
    public let membership: Membership?
    
    public init(
        userID: String,
        fullName: String,
        biography: String,
        relationship: String,
        identityNumber: String,
        avatarURL: String,
        phone: String?,
        isVerified: Bool,
        muteUntil: String?,
        createdAt: String,
        app: App?,
        isScam: Bool,
        isDeactivated: Bool?,
        membership: Membership?,
    ) {
        self.userID = userID
        self.fullName = fullName
        self.biography = biography
        self.relationship = relationship
        self.identityNumber = identityNumber
        self.avatarURL = avatarURL
        self.phone = phone
        self.isVerified = isVerified
        self.muteUntil = muteUntil
        self.createdAt = createdAt
        self.app = app
        self.isScam = isScam
        self.isDeactivated = isDeactivated
        self.membership = membership
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.userID = try container.decode(String.self, forKey: .userID)
        self.fullName = try container.decodeIfPresent(String.self, forKey: .fullName) ?? ""
        self.biography = try container.decodeIfPresent(String.self, forKey: .biography) ?? ""
        self.relationship = try container.decodeIfPresent(String.self, forKey: .relationship) ?? "STRANGER"
        self.identityNumber = try container.decodeIfPresent(String.self, forKey: .identityNumber) ?? "0"
        self.avatarURL = try container.decodeIfPresent(String.self, forKey: .avatarURL) ?? ""
        self.phone = try container.decodeIfPresent(String.self, forKey: .phone)
        self.isVerified = try container.decodeIfPresent(Bool.self, forKey: .isVerified) ?? false
        self.muteUntil = try container.decodeIfPresent(String.self, forKey: .muteUntil)
        self.createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        self.app = try container.decodeIfPresent(App.self, forKey: .app)
        self.isScam = try container.decodeIfPresent(Bool.self, forKey: .isScam) ?? false
        self.isDeactivated = try container.decodeIfPresent(Bool.self, forKey: .isDeactivated)
        self.membership = try container.decodeIfPresent(Membership.self, forKey: .membership)
    }
    
    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case fullName = "full_name"
        case biography
        case relationship
        case identityNumber = "identity_number"
        case avatarURL = "avatar_url"
        case phone
        case isVerified = "is_verified"
        case muteUntil = "mute_until"
        case createdAt = "created_at"
        case app
        case isScam = "is_scam"
        case isDeactivated = "is_deactivated"
        case membership
    }
    
}

public struct SignalKeyCountResponse: Sendable, Equatable, Codable {
    
    public let oneTimePreKeysCount: Int
    
    public init(oneTimePreKeysCount: Int) {
        self.oneTimePreKeysCount = oneTimePreKeysCount
    }
    
    private enum CodingKeys: String, CodingKey {
        case oneTimePreKeysCount = "one_time_pre_keys_count"
    }
    
}

public struct SignalKeyUploadRequest: Sendable, Equatable, Codable {
    
    public struct OneTimePreKey: Sendable, Equatable, Codable {
        
        public let keyID: UInt32
        public let publicKey: String?
        
        public init(
            keyID: UInt32,
            publicKey: String?,
        ) {
            self.keyID = keyID
            self.publicKey = publicKey
        }
        
        private enum CodingKeys: String, CodingKey {
            case keyID = "key_id"
            case publicKey = "pub_key"
        }
        
    }
    
    public struct SignedPreKey: Sendable, Equatable, Codable {
        
        public let keyID: UInt32
        public let publicKey: String
        public let signature: String
        
        public init(
            keyID: UInt32,
            publicKey: String,
            signature: String,
        ) {
            self.keyID = keyID
            self.publicKey = publicKey
            self.signature = signature
        }
        
        private enum CodingKeys: String, CodingKey {
            case keyID = "key_id"
            case publicKey = "pub_key"
            case signature
        }
        
    }
    
    public let identityKey: String
    public let signedPreKey: SignedPreKey
    public let oneTimePreKeys: [OneTimePreKey]?
    
    public init(
        identityKey: String,
        signedPreKey: SignedPreKey,
        oneTimePreKeys: [OneTimePreKey]?,
    ) {
        self.identityKey = identityKey
        self.signedPreKey = signedPreKey
        self.oneTimePreKeys = oneTimePreKeys
    }
    
    private enum CodingKeys: String, CodingKey {
        case identityKey = "identity_key"
        case signedPreKey = "signed_pre_key"
        case oneTimePreKeys = "one_time_pre_keys"
    }
    
}

public struct CircleResponse: Sendable, Equatable, Codable {
    
    public let type: String
    public let circleID: String
    public let name: String
    public let createdAt: String
    
    public init(
        type: String,
        circleID: String,
        name: String,
        createdAt: String,
    ) {
        self.type = type
        self.circleID = circleID
        self.name = name
        self.createdAt = createdAt
    }
    
    private enum CodingKeys: String, CodingKey {
        case type
        case circleID = "circle_id"
        case name
        case createdAt = "created_at"
    }
    
}

public struct StickerResponse: Sendable, Equatable, Codable {
    
    public let stickerID: String
    public let name: String
    public let assetURL: String
    public let assetType: String
    public let assetWidth: Int
    public let assetHeight: Int
    public let createdAt: String
    public let albumID: String?
    
    public init(
        stickerID: String,
        name: String,
        assetURL: String,
        assetType: String,
        assetWidth: Int,
        assetHeight: Int,
        createdAt: String,
        albumID: String?,
    ) {
        self.stickerID = stickerID
        self.name = name
        self.assetURL = assetURL
        self.assetType = assetType
        self.assetWidth = assetWidth
        self.assetHeight = assetHeight
        self.createdAt = createdAt
        self.albumID = albumID
    }
    
    private enum CodingKeys: String, CodingKey {
        case stickerID = "sticker_id"
        case name
        case assetURL = "asset_url"
        case assetType = "asset_type"
        case assetWidth = "asset_width"
        case assetHeight = "asset_height"
        case createdAt = "created_at"
        case albumID = "album_id"
    }
    
}

public struct SafeAssetResponse: Sendable, Equatable, Codable {
    
    public let assetID: String
    public let kernelAssetID: String
    public let displaySymbol: String
    public let displayName: String
    public let iconURL: String
    public let btcPrice: String
    public let usdPrice: String
    public let chainID: String
    public let usdChange: String
    public let btcChange: String
    public let dust: String
    public let confirmations: Int
    public let assetKey: String
    public let precision: Int16
    public let collectionHash: String?
    public let primitiveAssetID: String?
    
    public init(
        assetID: String,
        kernelAssetID: String,
        displaySymbol: String,
        displayName: String,
        iconURL: String,
        btcPrice: String,
        usdPrice: String,
        chainID: String,
        usdChange: String,
        btcChange: String,
        dust: String,
        confirmations: Int,
        assetKey: String,
        precision: Int16,
        collectionHash: String?,
        primitiveAssetID: String?,
    ) {
        self.assetID = assetID
        self.kernelAssetID = kernelAssetID
        self.displaySymbol = displaySymbol
        self.displayName = displayName
        self.iconURL = iconURL
        self.btcPrice = btcPrice
        self.usdPrice = usdPrice
        self.chainID = chainID
        self.usdChange = usdChange
        self.btcChange = btcChange
        self.dust = dust
        self.confirmations = confirmations
        self.assetKey = assetKey
        self.precision = precision
        self.collectionHash = collectionHash
        self.primitiveAssetID = primitiveAssetID
    }
    
    private enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case kernelAssetID = "kernel_asset_id"
        case displaySymbol = "display_symbol"
        case displayName = "display_name"
        case iconURL = "icon_url"
        case btcPrice = "price_btc"
        case usdPrice = "price_usd"
        case chainID = "chain_id"
        case usdChange = "change_usd"
        case btcChange = "change_btc"
        case dust
        case confirmations
        case assetKey = "asset_key"
        case precision
        case collectionHash = "collection_hash"
        case primitiveAssetID = "primitive_asset_id"
    }
    
}

public struct ChainResponse: Sendable, Equatable, Codable {
    
    public let chainID: String
    public let name: String
    public let symbol: String
    public let iconURL: String
    public let threshold: Int
    public let withdrawalMemoPossibility: String
    
    public init(
        chainID: String,
        name: String,
        symbol: String,
        iconURL: String,
        threshold: Int,
        withdrawalMemoPossibility: String,
    ) {
        self.chainID = chainID
        self.name = name
        self.symbol = symbol
        self.iconURL = iconURL
        self.threshold = threshold
        self.withdrawalMemoPossibility = withdrawalMemoPossibility
    }
    
    private enum CodingKeys: String, CodingKey {
        case chainID = "chain_id"
        case name
        case symbol
        case iconURL = "icon_url"
        case threshold
        case withdrawalMemoPossibility = "withdrawal_memo_possibility"
    }
    
}

public struct InscriptionResponse: Sendable, Equatable, Codable {
    
    public let inscriptionHash: String
    public let collectionHash: String
    public let sequence: UInt64
    public let contentType: String
    public let contentURL: String
    public let occupiedBy: String?
    public let occupiedAt: String?
    public let createdAt: String
    public let updatedAt: String
    public let traits: String?
    public let owner: String?
    
    public init(
        inscriptionHash: String,
        collectionHash: String,
        sequence: UInt64,
        contentType: String,
        contentURL: String,
        occupiedBy: String?,
        occupiedAt: String?,
        createdAt: String,
        updatedAt: String,
        traits: String?,
        owner: String?,
    ) {
        self.inscriptionHash = inscriptionHash
        self.collectionHash = collectionHash
        self.sequence = sequence
        self.contentType = contentType
        self.contentURL = contentURL
        self.occupiedBy = occupiedBy
        self.occupiedAt = occupiedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.traits = traits
        self.owner = owner
    }
    
    private enum CodingKeys: String, CodingKey {
        case inscriptionHash = "inscription_hash"
        case collectionHash = "collection_hash"
        case sequence
        case contentType = "content_type"
        case contentURL = "content_url"
        case occupiedBy = "occupied_by"
        case occupiedAt = "occupied_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case traits
        case owner
    }
    
}

public struct InscriptionCollectionResponse: Sendable, Equatable, Codable {
    
    public let collectionHash: String
    public let supply: String
    public let unit: String
    public let symbol: String
    public let name: String
    public let iconURL: String
    public let createdAt: String
    public let updatedAt: String
    public let description: String?
    
    public init(
        collectionHash: String,
        supply: String,
        unit: String,
        symbol: String,
        name: String,
        iconURL: String,
        createdAt: String,
        updatedAt: String,
        description: String?,
    ) {
        self.collectionHash = collectionHash
        self.supply = supply
        self.unit = unit
        self.symbol = symbol
        self.name = name
        self.iconURL = iconURL
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.description = description
    }
    
    private enum CodingKeys: String, CodingKey {
        case collectionHash = "collection_hash"
        case supply
        case unit
        case symbol
        case name
        case iconURL = "icon_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case description
    }
    
}

public struct AttachmentResponse: Sendable, Equatable, Codable {
    
    public let attachmentID: String
    public let uploadURL: String?
    public let viewURL: String?
    public let createdAt: String
    
    public init(
        attachmentID: String,
        uploadURL: String?,
        viewURL: String?,
        createdAt: String,
    ) {
        self.attachmentID = attachmentID
        self.uploadURL = uploadURL
        self.viewURL = viewURL
        self.createdAt = createdAt
    }
    
    private enum CodingKeys: String, CodingKey {
        case attachmentID = "attachment_id"
        case uploadURL = "upload_url"
        case viewURL = "view_url"
        case createdAt = "created_at"
    }
    
}

public struct TURNServerResponse: Sendable, Equatable, Codable {
    
    public let url: String
    public let username: String
    public let credential: String
    
    public init(
        url: String,
        username: String,
        credential: String,
    ) {
        self.url = url
        self.username = username
        self.credential = credential
    }
    
}
