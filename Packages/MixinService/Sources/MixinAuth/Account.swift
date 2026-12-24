import Foundation
import MixinFoundation

public struct Account: Sendable, Equatable, Codable {
    
    public static let anonymousCallingCode = "XIN"
    
    public let userID: String
    public let sessionID: String
    public let type: String
    public let identityNumber: String
    public let fullName: String
    public let biography: String
    public let avatarURL: String
    public let phone: String?
    public let phoneVerifiedAt: String?
    // TODO: Restrict client access to authenticationToken and pinToken.
    public let authenticationToken: String
    public let codeID: String
    public let codeURL: String
    public let reputation: Int
    public let createdAt: String
    public let receiveMessageSource: String
    public let acceptConversationSource: String
    public let acceptSearchSource: String
    public let hasPIN: Bool
    public let saltExportedAt: String
    public var hasEmergencyContact: Bool
    public let pinToken: String
    public let fiatCurrency: String
    public let transferNotificationThreshold: Double
    public let transferConfirmationThreshold: Double
    public let tipKey: Data?
    public let tipCounter: UInt64
    public let features: [String]
    public var hasSafe: Bool
    public var salt: String?
    public let membership: Membership?
    public let system: System?
    
    public var isAnonymous: Bool {
        if let phone {
            return phone.hasPrefix("+" + Self.anonymousCallingCode)
        } else {
            return true
        }
    }
    
    public var hasSaltExported: Bool {
        if let date = DateFormatter.iso8601Full.date(from: saltExportedAt) {
            date.timeIntervalSince1970 >= 0
        } else {
            false
        }
    }
    
    public var hasEmptyName: Bool {
        fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    public init(
        userID: String,
        sessionID: String,
        type: String,
        identityNumber: String,
        fullName: String,
        biography: String,
        avatarURL: String,
        phone: String?,
        phoneVerifiedAt: String?,
        authenticationToken: String,
        codeID: String,
        codeURL: String,
        reputation: Int,
        createdAt: String,
        receiveMessageSource: String,
        acceptConversationSource: String,
        acceptSearchSource: String,
        hasPIN: Bool,
        saltExportedAt: String,
        hasEmergencyContact: Bool,
        pinToken: String,
        fiatCurrency: String,
        transferNotificationThreshold: Double,
        transferConfirmationThreshold: Double,
        tipKey: Data?,
        tipCounter: UInt64,
        features: [String],
        hasSafe: Bool,
        salt: String?,
        membership: Membership?,
        system: System?,
    ) {
        self.userID = userID
        self.sessionID = sessionID
        self.type = type
        self.identityNumber = identityNumber
        self.fullName = fullName
        self.biography = biography
        self.avatarURL = avatarURL
        self.phone = phone
        self.phoneVerifiedAt = phoneVerifiedAt
        self.authenticationToken = authenticationToken
        self.codeID = codeID
        self.codeURL = codeURL
        self.reputation = reputation
        self.createdAt = createdAt
        self.receiveMessageSource = receiveMessageSource
        self.acceptConversationSource = acceptConversationSource
        self.acceptSearchSource = acceptSearchSource
        self.hasPIN = hasPIN
        self.saltExportedAt = saltExportedAt
        self.hasEmergencyContact = hasEmergencyContact
        self.pinToken = pinToken
        self.fiatCurrency = fiatCurrency
        self.transferNotificationThreshold = transferNotificationThreshold
        self.transferConfirmationThreshold = transferConfirmationThreshold
        self.tipKey = tipKey
        self.tipCounter = tipCounter
        self.features = features
        self.hasSafe = hasSafe
        self.salt = salt
        self.membership = membership
        self.system = system
    }
    
    public enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case sessionID = "session_id"
        case type
        case identityNumber = "identity_number"
        case fullName = "full_name"
        case biography
        case avatarURL = "avatar_url"
        case phone
        case phoneVerifiedAt = "phone_verified_at"
        case authenticationToken = "authentication_token"
        case codeID = "code_id"
        case codeURL = "code_url"
        case reputation
        case createdAt = "created_at"
        case receiveMessageSource = "receive_message_source"
        case acceptConversationSource = "accept_conversation_source"
        case acceptSearchSource = "accept_search_source"
        case hasPIN = "has_pin"
        case saltExportedAt = "salt_exported_at"
        case hasEmergencyContact = "has_emergency_contact"
        case pinToken = "pin_token_base64"
        case fiatCurrency = "fiat_currency"
        case transferNotificationThreshold = "transfer_notification_threshold"
        case transferConfirmationThreshold = "transfer_confirmation_threshold"
        case tipKey = "tip_key_base64"
        case tipCounter = "tip_counter"
        case features
        case hasSafe = "has_safe"
        case salt = "salt_base64"
        case membership
        case system
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.userID = try container.decode(String.self, forKey: .userID)
        self.sessionID = try container.decode(String.self, forKey: .sessionID)
        self.identityNumber = try container.decode(String.self, forKey: .identityNumber)
        self.type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        self.fullName = try container.decodeIfPresent(String.self, forKey: .fullName) ?? ""
        self.biography = try container.decodeIfPresent(String.self, forKey: .biography) ?? ""
        self.avatarURL = try container.decodeIfPresent(String.self, forKey: .avatarURL) ?? ""
        self.phone = try container.decodeIfPresent(String.self, forKey: .phone)
        self.phoneVerifiedAt = try container.decodeIfPresent(String.self, forKey: .phoneVerifiedAt)
        self.authenticationToken = try container.decodeIfPresent(String.self, forKey: .authenticationToken) ?? ""
        self.codeID = try container.decodeIfPresent(String.self, forKey: .codeID) ?? ""
        self.codeURL = try container.decodeIfPresent(String.self, forKey: .codeURL) ?? ""
        self.reputation = try container.decodeIfPresent(Int.self, forKey: .reputation) ?? 0
        self.createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        self.receiveMessageSource = try container.decodeIfPresent(String.self, forKey: .receiveMessageSource) ?? ""
        self.acceptConversationSource = try container.decodeIfPresent(String.self, forKey: .acceptConversationSource) ?? ""
        self.acceptSearchSource = try container.decodeIfPresent(String.self, forKey: .acceptSearchSource) ?? ""
        self.hasPIN = try container.decodeIfPresent(Bool.self, forKey: .hasPIN) ?? false
        self.saltExportedAt = try container.decodeIfPresent(String.self, forKey: .saltExportedAt) ?? ""
        self.hasEmergencyContact = try container.decodeIfPresent(Bool.self, forKey: .hasEmergencyContact) ?? false
        self.pinToken = try container.decodeIfPresent(String.self, forKey: .pinToken) ?? ""
        self.fiatCurrency = try container.decodeIfPresent(String.self, forKey: .fiatCurrency) ?? ""
        self.transferNotificationThreshold = try container.decodeIfPresent(Double.self, forKey: .transferNotificationThreshold) ?? 0
        self.transferConfirmationThreshold = try container.decodeIfPresent(Double.self, forKey: .transferConfirmationThreshold) ?? 0
        if let encoded = try container.decodeIfPresent(String.self, forKey: .tipKey),
           let key = Data(base64URLEncoded: encoded),
           !key.isEmpty
        {
            self.tipKey = key
        } else if let key = try container.decodeIfPresent(Data.self, forKey: .tipKey), !key.isEmpty {
            self.tipKey = key
        } else {
            self.tipKey = nil
        }
        self.tipCounter = try container.decodeIfPresent(UInt64.self, forKey: .tipCounter) ?? 0
        self.features = try container.decodeIfPresent([String].self, forKey: .features) ?? []
        self.hasSafe = try container.decodeIfPresent(Bool.self, forKey: .hasSafe) ?? false
        self.salt = try container.decodeIfPresent(String.self, forKey: .salt)
        self.membership = try container.decodeIfPresent(Membership.self, forKey: .membership)
        self.system = try? container.decodeIfPresent(System.self, forKey: .system)
    }
    
}

extension Account {
    
    public struct Membership: Sendable, Equatable, Codable {
        
        public enum Plan: String, Sendable, Equatable, Codable, CaseIterable {
            case advance
            case elite
            case prosperity
        }
        
        public enum CodingKeys: String, CodingKey {
            case plan
            case expiredAt = "expired_at"
        }
        
        public let plan: Plan?
        public let expiredAt: String
        
        public init(plan: Plan?, expiredAt: String) {
            self.plan = plan
            self.expiredAt = expiredAt
        }
        
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.plan = try? container.decode(Plan.self, forKey: .plan)
            self.expiredAt = try container.decode(String.self, forKey: .expiredAt)
        }
        
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(plan?.rawValue ?? "none", forKey: .plan)
            try container.encode(expiredAt, forKey: .expiredAt)
        }
        
    }
    
    public struct System: Sendable, Equatable, Codable {
        
        public struct Messenger: Sendable, Equatable, Codable {
            public let version: String
        }
        
        public let messenger: Messenger
        
    }
    
}
