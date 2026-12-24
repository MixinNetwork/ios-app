import Foundation
import MixinFoundation
import MixinClient

enum PopupTip {
    
    struct RecoveryContext {
        
        enum Intent {
            case homePageInspection
            case logoutConfirmation
            case assetChangingConfirmation(onCancel: () -> Void)
        }
        
        let intent: Intent
        let enabledOptions: [AccountRecoveryOption]
        
    }
    
    enum AddMobileNumberIntent {
        case buyToken
        case setRecoveryContact
    }
    
    case appUpdate
    case recovery(RecoveryContext)
    case notification
    case verifyMobileNumber
    case appRating
    case importPrivateKey(Web3Wallet, Web3Chain.Kind)
    case importMnemonics(Web3Wallet)
    case addMobileNumber(AddMobileNumberIntent)
    
    private var detectInterval: TimeInterval {
        switch self {
        case .appUpdate:
                .day
        case .recovery:
            7 * .day
        case .notification:
            2 * .day
        case .verifyMobileNumber:
            7 * .day
        case .appRating:
            2 * .week
        case .importPrivateKey, .importMnemonics, .addMobileNumber:
                .greatestFiniteMagnitude
        }
    }
    
}

extension PopupTip {
    
    static func inspect(client: MixinClient) async -> PopupTip? {
        let defaults = client.userDefaults
        guard let firstLaunchDate = defaults.global[.firstLaunchDate] else {
            defaults.global[.firstLaunchDate] = Date()
            return nil
        }
        guard -firstLaunchDate.timeIntervalSinceNow > .hour else {
            return nil
        }
        
        let account = await client.account
        
        if userDismissalOutdates(tip: .appUpdate, dismissalDate: defaults.global[.appUpdateTipDismissalDate]),
           let version = account.system?.messenger.version,
           let latestVersion = SemanticVersion(string: version),
           let currentVersion = Bundle.main.shortVersion,
           currentVersion < latestVersion
        {
            return .appUpdate
        }
        
        let enabledOptions = AccountRecoveryOption.enabledOptions(account: account)
        let context = RecoveryContext(intent: .homePageInspection, enabledOptions: enabledOptions)
        if enabledOptions.count < 2,
           userDismissalOutdates(tip: .recovery(context), dismissalDate: defaults.user[.recoveryKitTipDismissalDate])
        {
            return .recovery(context)
        }
        
        if userDismissalOutdates(tip: .notification, dismissalDate: defaults.global[.notificationTipDismissalDate]),
           await !NotificationManager.shared.getAuthorized()
        {
            return .notification
        }
        
        if defaults.user[.hasPerformedTransfer],
           userDismissalOutdates(tip: .appRating, dismissalDate: defaults.global[.appRatingRequestDate]),
           -firstLaunchDate.timeIntervalSinceNow > 7 * .day
        {
            return .appRating
        }
        
        let verifiedAt = account.phoneVerifiedAt.flatMap { DateFormatter.iso8601Full.date(from: $0) }
        let isPhoneVerificationValid = verifiedAt.map { -$0.timeIntervalSinceNow <= 60 * .day } ?? false
        if !account.isAnonymous,
           let number = account.phone,
           !number.isEmpty,
           !isPhoneVerificationValid,
           userDismissalOutdates(tip: .verifyMobileNumber, dismissalDate: defaults.user[.verifyPhoneTipDismissalDate])
        {
            return .verifyMobileNumber
        }
        
        return nil
    }
    
    static func userDismissalOutdates(tip: PopupTip, dismissalDate: Date?) -> Bool {
        if let date = dismissalDate {
            -date.timeIntervalSinceNow > tip.detectInterval
        } else {
            true
        }
    }
    
}
