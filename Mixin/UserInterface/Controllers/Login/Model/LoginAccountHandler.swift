import UIKit
import WebKit
import MixinClient

@MainActor
protocol LoginAccountHandler {
    var client: OnboardingClient { get }
}

extension LoginAccountHandler {
    
    func completeLogin(
        account: Account,
        intent: AccountVerificationIntent,
        sessionKey: Ed25519PrivateKey,
        entropy: Data?,
    ) async throws {
        let logger = client.logs.login
        let pinToken: Data
        do {
            guard let remoteKey = Data(base64URLEncoded: account.pinToken) else {
                throw AuthError.invalidSessionSecret
            }
            pinToken = try sessionKey.sharedSecret(with: remoteKey)
        } catch {
            logger.error(category: "Login", message: "Invalid Server PIN Token")
            throw error
        }
        let intent: AccountVerificationIntent = switch intent {
        case let .signIn(method) where account.hasEmptyName:
            .signUp(method)
        default:
            intent
        }
        try Task.checkCancellation()
        logger.info(
            category: "Login",
            message: "Got account: \(account.userID), method: \(intent.debugDescription), has_pin: \(account.hasPIN), has_safe: \(account.hasSafe), tip_key: \(account.tipKey?.count ?? -1)",
        )
        try await client.setMnemonicsEntropy(account.isAnonymous ? entropy : nil)
        if account.isAnonymous && entropy != nil {
            logger.info(category: "MnemonicLogin", message: "Mnemonics saved to Keychain")
        } else {
            logger.info(category: "Login", message: "Keychain mnemonics cleared")
        }
        let signedIn = try await client.signIn(
            account: account,
            sessionPrivateKey: sessionKey,
            pinToken: pinToken,
        )
        let loginLogger = signedIn.logs.login
        loginLogger.info(category: "Login", message: "TIP Secrets cleared")
        let defaults = signedIn.userDefaults
        defaults.global.accountVerificationIntent = intent
        defaults.account[.canRestoreFromPhone] = !account.hasEmptyName
        
        WKWebsiteDataStore.default().removeAuthenticationRelatedData()
        AppDelegate.current.sessionHost.didSignIn(signedIn)
        AppsFlyerService.shared.startIfReady()
        
        Task.detached(priority: .utility) { [identityNumber = account.identityNumber] in
            let manager = FileManager.default
            guard let root = manager.url(forUbiquityContainerIdentifier: nil) else {
                return
            }
            let directory = root.appendingPathComponent(identityNumber).appendingPathComponent("Backup")
            let backup = directory.appendingPathComponent(backupDatabaseName)
            let files = try? manager.contentsOfDirectory(atPath: directory.path)
            loginLogger.info(
                category: "LoginRestore",
                message: "[iCloud][\(backupDatabaseName)] backupExist:\(backup.isStoredCloud), fileSize:\(backup.fileSize), child files:\(files?.count ?? 0)",
            )
        }
    }
    
}
