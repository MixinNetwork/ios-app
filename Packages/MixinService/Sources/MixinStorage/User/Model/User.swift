import Foundation
import GRDB
import MixinFoundation

public struct User: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public enum Relationship: String, Sendable, Codable {
        case me = "ME"
        case friend = "FRIEND"
        case stranger = "STRANGER"
        case blocking = "BLOCKING"
    }
    
    public static let databaseTableName = "users"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let userID: String
    public var fullName: String?
    public var biography: String?
    public var identityNumber: String
    public var avatarURL: String?
    public var phone: String?
    public var isVerified: Bool
    public var muteUntil: String?
    public var appID: String?
    public var relationship: String
    public var createdAt: String?
    public var isScam: Bool
    public var isDeactivated: Bool
    public var membership: Membership?
    
    public var isBot: Bool {
        Self.isBot(identityNumber: identityNumber)
    }
    
    public static func isBot(identityNumber: String) -> Bool {
        guard let number = Int(identityNumber) else {
            return false
        }
        return (number > 7000000000 && number < 8000000000) || number == 7000
    }
    
    public init(
        userID: String,
        fullName: String?,
        biography: String?,
        identityNumber: String,
        avatarURL: String?,
        phone: String?,
        isVerified: Bool,
        muteUntil: String?,
        appID: String?,
        relationship: String,
        createdAt: String?,
        isScam: Bool,
        isDeactivated: Bool,
        membership: Membership?,
    ) {
        self.userID = userID
        self.fullName = fullName
        self.biography = biography
        self.identityNumber = identityNumber
        self.avatarURL = avatarURL
        self.phone = phone
        self.isVerified = isVerified
        self.muteUntil = muteUntil
        self.appID = appID
        self.relationship = relationship
        self.createdAt = createdAt
        self.isScam = isScam
        self.isDeactivated = isDeactivated
        self.membership = membership
    }
    
    public enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case fullName = "full_name"
        case biography
        case identityNumber = "identity_number"
        case avatarURL = "avatar_url"
        case phone
        case isVerified = "is_verified"
        case muteUntil = "mute_until"
        case appID = "app_id"
        case relationship
        case createdAt = "created_at"
        case isScam = "is_scam"
        case isDeactivated = "is_deactivated"
        case membership
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.userID = try container.decode(String.self, forKey: .userID)
        self.fullName = try container.decodeIfPresent(String.self, forKey: .fullName)
        self.biography = try container.decodeIfPresent(String.self, forKey: .biography)
        self.identityNumber = try container.decodeIfPresent(String.self, forKey: .identityNumber) ?? "0"
        self.avatarURL = try container.decodeIfPresent(String.self, forKey: .avatarURL)
        self.phone = try container.decodeIfPresent(String.self, forKey: .phone)
        self.isVerified = try container.decodeIfPresent(Bool.self, forKey: .isVerified) ?? false
        self.muteUntil = try container.decodeIfPresent(String.self, forKey: .muteUntil)
        self.appID = try container.decodeIfPresent(String.self, forKey: .appID)
        self.relationship = try container.decodeIfPresent(String.self, forKey: .relationship) ?? Relationship.stranger.rawValue
        self.createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        self.isScam = try container.decodeIfPresent(Bool.self, forKey: .isScam) ?? false
        self.isDeactivated = try container.decodeIfPresent(Bool.self, forKey: .isDeactivated) ?? false
        self.membership = try container.decodeIfPresent(Membership.self, forKey: .membership)
    }
    
}

extension User {
    
    public struct Membership: Sendable, Equatable, Codable, DatabaseValueConvertible {
        
        public enum Plan: String, Sendable, Equatable, Codable, CaseIterable {
            case advance
            case elite
            case prosperity
        }
        
        public enum CodingKeys: String, CodingKey {
            case plan
            case expiredAt = "expired_at"
        }
        
        public static let renewalInterval: TimeInterval = 14 * .day
        
#if DEBUG
        public static let prosperity = Membership(plan: .prosperity, expiredAt: .distantFuture)
#endif
        
        public let plan: Plan?
        public let expiredAt: Date
        
        public var unexpiredPlan: Plan? {
            expiredAt.timeIntervalSinceNow > 0 ? plan : nil
        }
        
        public var databaseValue: DatabaseValue {
            if let data = try? JSONEncoder.default.encode(self),
               let string = String(data: data, encoding: .utf8)
            {
                return string.databaseValue
            } else {
                return .null
            }
        }
        
        public init(plan: Plan?, expiredAt: Date) {
            self.plan = plan
            self.expiredAt = expiredAt
        }
        
        public init(plan: Plan?, expiredAt: String) {
            // Account and profile responses may omit fractional seconds.
            let expiration = DateFormatter.iso8601Full.date(from: expiredAt)
                ?? (try? Date(expiredAt, strategy: .iso8601))
            self.init(plan: plan, expiredAt: expiration ?? .distantPast)
        }
        
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let expiredAt = try container.decode(String.self, forKey: .expiredAt)
            self.plan = try? container.decode(Plan.self, forKey: .plan)
            self.expiredAt = DateFormatter.iso8601Full.date(from: expiredAt) ?? .distantPast
        }
        
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(plan?.rawValue ?? "none", forKey: .plan)
            try container.encode(DateFormatter.iso8601Full.string(from: expiredAt), forKey: .expiredAt)
        }
        
        public static func fromDatabaseValue(_ dbValue: DatabaseValue) -> Membership? {
            guard
                let string = String.fromDatabaseValue(dbValue),
                let data = string.data(using: .utf8),
                let membership = try? JSONDecoder.default.decode(Self.self, from: data)
            else {
                return nil
            }
            return membership
        }
        
    }
    
}
