import Bugsnag
import FirebaseCore
import FirebaseCrashlytics
import Foundation
import MixinFoundation

@MainActor
public enum ErrorReporting {
    
    private nonisolated static let reporter = MixinErrorReporter { error in
        Bugsnag.notifyError(error)
        Crashlytics.crashlytics().record(error: error)
    }
    
    private static var started = false
    
    public nonisolated static func report(error: any Error) {
        reporter.report(error: error)
    }
    
    /// Starts reporting for this process. Subsequent calls return the same reporter.
    public static func start(process: ProcessProfile) -> MixinErrorReporter {
        if started {
            return reporter
        }
        
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
        let configuration = BugsnagConfiguration(MixinKeys.bugsnag)
        configuration.appType = process.rawValue
        if process.isAppExtension {
            configuration.autoTrackSessions = false
            configuration.sendLaunchCrashesSynchronously = false
            configuration.persistUser = false
            configuration.enabledBreadcrumbTypes = []
            configuration.sendThreads = .unhandledOnly
        }
        Bugsnag.start(with: configuration)
        
        started = true
        return reporter
    }
    
    public static func registerUser(
        userIDHash: String,
        identityNumber: String,
        fullName: String,
    ) {
        Bugsnag.setUser(
            userIDHash,
            withEmail: "\(identityNumber)@mixin.id",
            andName: fullName,
        )
        let crashlytics = Crashlytics.crashlytics()
        crashlytics.setUserID(userIDHash)
        crashlytics.setCustomKeysAndValues([
            "FullName": fullName,
            "IdentityNumber": identityNumber,
        ])
    }
    
    public static func clearUser() {
        Bugsnag.setUser(nil, withEmail: nil, andName: nil)
        let crashlytics = Crashlytics.crashlytics()
        crashlytics.setUserID("")
        crashlytics.setCustomKeysAndValues([
            "FullName": "",
            "IdentityNumber": "",
        ])
    }
    
}
