import Foundation

extension AppGroupUserDefaults {
    
    public enum User: Sendable {
        public enum AutoDownload: Int, Sendable, Equatable, Codable {
            case never = 0
            case wifi = 1
            case wifiAndCellular = 2
            
            public func allowsDownload(isWiFi: Bool) -> Bool {
                switch self {
                case .never:
                    false
                case .wifi:
                    isWiFi
                case .wifiAndCellular:
                    true
                }
            }
        }
        
        public static let currentVersion = 34
        public static let didChangeUserInterfaceStyleNotification = Notification.Name("one.mixin.services.DidChangeUserInterfaceStyle")
        public static let marketChangePeriodDidChangeNotification = Notification.Name("one.mixin.services.MarketChangePeriodChange")
        public static let marketColorAppearanceDidChangeNotification = Notification.Name("one.mixin.services.MarketColorAppearanceChange")
        public static let recentSearchesDidChangeNotification = Notification.Name("one.mixin.services.RecentSearchesChange")
        public static let recentMarketSearchesDidChangeNotification = Notification.Name("one.mixin.services.RecentMarketSearchesChange")
    }
    
}

extension AppGroupUserDefaults.Key where Scope == AppGroupUserDefaults.User {
    
    public static var localVersion: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("local_version", defaultValue: AppGroupUserDefaults.User.currentVersion)
    }
    
    public static var needsRebuildDatabase: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("needs_rebuild_database", defaultValue: false)
    }
    
    public static var lastUpdateOrInstallDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Date?> {
        .init("last_update_or_install_date", defaultValue: nil)
    }
    
    public static var lastUpdateOrInstallVersion: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, String> {
        .init("last_update_or_install_version", defaultValue: "")
    }
    
    public static var loginPINValidated: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("tip_initialized", defaultValue: false)
    }
    
    public static var hasShownRecallTips: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("session_secret", defaultValue: false)
    }
    
    public static var hasPerformedTransfer: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("has_performed_transfer", defaultValue: false)
    }
    
    public static var autoBackupRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, String> {
        .init("auto_backup", defaultValue: "off")
    }
    
    public static var backupVideos: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("backup_videos", defaultValue: false)
    }
    
    public static var backupFiles: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("backup_files", defaultValue: false)
    }
    
    public static var lastBackupDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Date?> {
        .init("last_backup_date", defaultValue: nil)
    }
    
    public static var lastBackupSize: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int64?> {
        .init("last_backup_size", defaultValue: nil)
    }
    
    public static var showMessagePreviewInNotification: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("show_message_preview_in_notification", defaultValue: true)
    }
    
    public static var duplicateTransferConfirmation: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("duplicate_transfer_confirmation", defaultValue: true)
    }
    
    public static var conversationDraft: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [String: String]> {
        .init("conversation_draft", defaultValue: [:])
    }
    
    public static var currentConversationID: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, String?> {
        .init("current_conversation_id", defaultValue: nil)
    }
    
    public static var reloadConversation: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("reload_conversation", defaultValue: false)
    }
    
    public static var hasUnreadAnnouncement: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [String: Bool]> {
        .init("has_unread_announcement", defaultValue: [:])
    }
    
    // Key is user ID
    public static var closeScamAnnouncementDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [String: Date]> {
        .init("close_scam_announcement_date", defaultValue: [:])
    }
    
    public static var recentlyUsedAppIDs: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [String]> {
        .init("recently_used_app_ids", defaultValue: [])
    }
    
    public static var autoUploadsContacts: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("auto_uploads_contacts", defaultValue: false)
    }
    
    public static var autoDownloadPhotosRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("auto_download_photos", defaultValue: AppGroupUserDefaults.User.AutoDownload.wifiAndCellular.rawValue)
    }
    
    public static var autoDownloadVideosRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("auto_download_videos", defaultValue: AppGroupUserDefaults.User.AutoDownload.never.rawValue)
    }
    
    public static var autoDownloadFilesRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("auto_download_files", defaultValue: AppGroupUserDefaults.User.AutoDownload.never.rawValue)
    }
    
    public static var hasRecoverMedia: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("has_recover_media", defaultValue: false)
    }
    
    public static var hasRestoreUploadAttachment: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("has_restore_upload_attachment", defaultValue: false)
    }
    
    public static var circleID: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, String?> {
        .init("circle_id", defaultValue: nil)
    }
    
    public static var circleName: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, String?> {
        .init("circle_name", defaultValue: nil)
    }
    
    public static var isCircleSynchronized: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("is_circle_synchronized", defaultValue: false)
    }
    
    public static var clips: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [Data]> {
        .init("clips", defaultValue: [])
    }
    
    public static var recentSearchItems: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [Data]> {
        .init("recent_searches", defaultValue: [])
    }
    
    public static var recentMarketSearchItems: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [Data]> {
        .init("recent_market_searches", defaultValue: [])
    }
    
    public static var recoveryKitTipDismissalDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Date?> {
        .init("emergency_contact_bulletin_dismissal_date", defaultValue: nil)
    }
    
    public static var verifyPhoneTipDismissalDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Date?> {
        .init("verify_phone_tip_dismissal_date", defaultValue: nil)
    }
    
    public static var lockScreenTimeoutInterval: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, TimeInterval> {
        .init("lock_screen_timeout_interval", defaultValue: 60 * 5)
    }
    
    public static var lockScreenWithBiometricAuthentication: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("lock_screen_with_biometric_authentication", defaultValue: false)
    }
    
    public static var lastLockScreenBiometricVerifiedDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Date?> {
        .init("last_lock_screen_biometric_verified_date", defaultValue: nil)
    }
    
    public static var userInterfaceStyleRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("ui_style", defaultValue: 0)
    }
    
    public static var pinMessageBanners: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [String: String]> {
        .init("pin_message_banners", defaultValue: [:])
    }
    
    public static var stickerRefreshDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Date?> {
        .init("sticker_refresh_date", defaultValue: nil)
    }
    
    public static var hasNewStickers: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("has_new_stickers", defaultValue: false)
    }
    
    public static var externalSchemes: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [String]> {
        .init("external_schemes", defaultValue: [])
    }
    
    public static var wallpapers: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [String: String]> {
        .init("wallpapers", defaultValue: [:])
    }
    
    public static var chatFontSizeRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("chat_font_size", defaultValue: 3)
    }
    
    public static var useSystemFont: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Bool> {
        .init("use_system_font", defaultValue: true)
    }
    
    public static var exploreSegmentIndex: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("explore_segment_index", defaultValue: 0)
    }
    
    public static var collectibleContentRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("collectible_content", defaultValue: 0)
    }
    
    public static var collectibleOrderingRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("collectible_order", defaultValue: 0)
    }
    
    public static var marketCategory: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, String?> {
        .init("market_category", defaultValue: nil)
    }
    
    public static var marketSubCategoryIndices: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, [String: Int]> {
        .init("market_sub_category", defaultValue: [:])
    }
    
    public static var cryptoMarketChangePeriodRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("market_change_period", defaultValue: 1)
    }
    
    public static var marketColorAppearanceRawValue: AppGroupUserDefaults.Key<AppGroupUserDefaults.User, Int> {
        .init("color_appearance", defaultValue: 0)
    }
    
}
