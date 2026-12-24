import Foundation
import MixinClient

struct DeviceTransferUser {
    
    let userId: String
    let fullName: String?
    let biography: String?
    let identityNumber: String
    let avatarUrl: String?
    let phone: String?
    let isVerified: Bool?
    let muteUntil: String?
    let appId: String?
    let createdAt: String?
    let relationship: String
    let isScam: Bool?
    let isDeactivated: Bool?
    let membership: User.Membership?
    
    init(user: User) {
        userId = user.userID
        fullName = user.fullName
        biography = user.biography ?? ""
        identityNumber = user.identityNumber
        avatarUrl = user.avatarURL
        phone = user.phone
        isVerified = user.isVerified
        muteUntil = user.muteUntil
        appId = user.appID
        createdAt = user.createdAt
        relationship = user.relationship
        isScam = user.isScam
        isDeactivated = user.isDeactivated
        membership = user.membership
    }
    
    func toUser() -> User {
        User(
            userID: userId,
            fullName: fullName,
            biography: biography,
            identityNumber: identityNumber,
            avatarURL: avatarUrl,
            phone: phone,
            isVerified: isVerified ?? false,
            muteUntil: muteUntil,
            appID: appId,
            relationship: relationship,
            createdAt: createdAt,
            isScam: isScam ?? false,
            isDeactivated: isDeactivated ?? false,
            membership: membership,
        )
    }
    
}

extension DeviceTransferUser: DeviceTransferRecord {
    
    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case fullName = "full_name"
        case biography = "biography"
        case identityNumber = "identity_number"
        case avatarUrl = "avatar_url"
        case phone
        case isVerified = "is_verified"
        case muteUntil = "mute_until"
        case appId = "app_id"
        case relationship
        case createdAt = "created_at"
        case isScam = "is_scam"
        case isDeactivated = "is_deactivated"
        case membership
    }
    
}
