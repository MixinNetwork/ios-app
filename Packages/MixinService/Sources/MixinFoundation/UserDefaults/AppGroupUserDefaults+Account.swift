import Foundation

extension AppGroupUserDefaults {
    
    public enum Account: Sendable {}
    
    public var account: ScopeAccessor<Account> {
        ScopeAccessor(userDefaults: userDefaults, namespace: .account)
    }
    
}

extension AppGroupUserDefaults.Key where Scope == AppGroupUserDefaults.Account {
    
    package static var serializedAccount: AppGroupUserDefaults.Key<AppGroupUserDefaults.Account, Data?> {
        .init("account", defaultValue: nil)
    }
    
    public static var canRestoreFromPhone: AppGroupUserDefaults.Key<AppGroupUserDefaults.Account, Bool> {
        .init("can_restore_from_phone", defaultValue: false)
    }
    
    public static var canRestoreMedia: AppGroupUserDefaults.Key<AppGroupUserDefaults.Account, Bool> {
        .init("can_restore_media", defaultValue: false)
    }
    
    public static var hasUnfinishedBackup: AppGroupUserDefaults.Key<AppGroupUserDefaults.Account, Bool> {
        .init("has_unfinished_backup", defaultValue: false)
    }
    
    public static var extensionSession: AppGroupUserDefaults.Key<AppGroupUserDefaults.Account, String?> {
        .init("extension_session", defaultValue: nil)
    }
    
    public static var lastDesktopLoginDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Account, Date?> {
        .init("last_desktop_login_date", defaultValue: nil)
    }
    
}

extension AppGroupUserDefaults.ScopeAccessor where Scope == AppGroupUserDefaults.Account {
    
    public var isDesktopLoggedIn: Bool {
        read(.extensionSession)?.isEmpty == false
    }
    
    package func clearAll() {
        remove(.canRestoreFromPhone)
        remove(.canRestoreMedia)
        remove(.hasUnfinishedBackup)
        remove(.extensionSession)
        remove(.lastDesktopLoginDate)
        remove(.serializedAccount)
    }
    
}
