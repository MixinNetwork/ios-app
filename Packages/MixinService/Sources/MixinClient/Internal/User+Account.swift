extension Account {
    
    public var userMembership: User.Membership? {
        membership.map { membership in
            User.Membership(
                plan: membership.plan.flatMap { User.Membership.Plan(rawValue: $0.rawValue) },
                expiredAt: membership.expiredAt,
            )
        }
    }
    
}

extension User {
    
    init(account: Account) {
        self.init(
            userID: account.userID,
            fullName: account.fullName,
            biography: account.biography,
            identityNumber: account.identityNumber,
            avatarURL: account.avatarURL,
            phone: account.phone,
            isVerified: false,
            muteUntil: nil,
            appID: nil,
            relationship: "ME",
            createdAt: account.createdAt,
            isScam: false,
            isDeactivated: false,
            membership: account.userMembership,
        )
    }
    
}
