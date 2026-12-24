import MixinStorage
import MixinTransport

extension UserStore.UsersTable {
    
    public func upsertProfiles(_ responses: [UserResponse]) async throws(Executor.DatabaseFailure) {
        guard !responses.isEmpty else {
            return
        }
        let apps = responses.compactMap(\.app).map { app in
            UserApp(
                appID: app.appID,
                appNumber: app.appNumber,
                redirectURI: app.redirectURI,
                name: app.name,
                category: app.category,
                iconURL: app.iconURL,
                capabilities: app.capabilities,
                resourcePatterns: app.resourcePatterns,
                homeURI: app.homeURI,
                creatorID: app.creatorID,
                updatedAt: app.updatedAt,
            )
        }
        let users = responses.map { response in
            let membership = response.membership.map { membership in
                User.Membership(
                    plan: membership.plan.flatMap(User.Membership.Plan.init(rawValue:)),
                    expiredAt: membership.expiredAt,
                )
            }
            return User(
                userID: response.userID,
                fullName: response.fullName,
                biography: response.biography,
                identityNumber: response.identityNumber,
                avatarURL: response.avatarURL,
                phone: response.phone,
                isVerified: response.isVerified,
                muteUntil: response.muteUntil,
                appID: response.app?.appID,
                relationship: response.relationship,
                createdAt: response.createdAt,
                isScam: response.isScam,
                isDeactivated: response.isDeactivated ?? false,
                membership: membership,
            )
        }
        try await upsertProfiles(users: users, apps: apps)
    }
    
}
