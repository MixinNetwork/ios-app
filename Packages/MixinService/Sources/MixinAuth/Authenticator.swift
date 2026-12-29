import Foundation
import MixinFoundation

package actor Authenticator {
    
    /// Why persisted credentials were readable but unusable. The session is signed out in this case.
    package nonisolated let restorationError: AuthError?
    
    package private(set) var session: Session?
    
    private let userDefaults: AppGroupUserDefaults
    private let keychain: AppGroupKeychain
    
    /// Throws only if the credentials can't be read. Corrupted ones restore as signed out.
    package init(
        userDefaults: AppGroupUserDefaults,
        keychain: AppGroupKeychain,
    ) throws(AuthError) {
        self.userDefaults = userDefaults
        self.keychain = keychain
        
        let serializedAccount = userDefaults.account.read(.serializedAccount)
        let sessionSecret = try keychain.data(for: .sessionSecret)
        guard let serializedAccount, let sessionSecret else {
            self.restorationError = nil
            return
        }
        
        // Keychain is the only source of the PIN token. The legacy `pin_token` in UserDefaults
        // belonged to RSA sessions, which are no longer supported, so there is no fallback.
        let pinToken = try keychain.data(for: .pinToken)
        
        do throws(AuthError) {
            self.session = try Session(
                serializedAccount: serializedAccount,
                sessionSecret: sessionSecret,
                pinToken: pinToken,
            )
            self.restorationError = nil
        } catch {
            self.restorationError = error
        }
    }
    
    package init(
        userDefaults: AppGroupUserDefaults,
        keychain: AppGroupKeychain,
        session: Session?,
    ) {
        self.userDefaults = userDefaults
        self.keychain = keychain
        self.restorationError = nil
        self.session = session
    }
    
    package func signIn(
        account: Account,
        sessionPrivateKey: Ed25519PrivateKey,
        pinToken: Data?,
    ) throws(AuthError) {
        guard session == nil else {
            throw .alreadySignedIn
        }
        
        // Preserve pending sign-up entropy even when a previous credential write was interrupted.
        clearPersistedAccount()
        for key in AppGroupKeychain.Key.allCases {
            if key == .mnemonics && account.isAnonymous {
                continue
            }
            try keychain.removeData(for: key)
        }
        userDefaults.crypto.clearAll()
        let defaults = userDefaults.scoped(to: account.identityNumber)
        defaults.user.write(false, for: .loginPINValidated)
        defaults.wallet.write(false, for: .payWithBiometricAuthentication)
        defaults.wallet.remove(.lastPINVerifiedDate)
        
        // Save the account last so restoration only sees a completed login.
        try keychain.setData(sessionPrivateKey.rawRepresentation, for: .sessionSecret)
        if let pinToken {
            try keychain.setData(pinToken, for: .pinToken)
        }
        try saveAccount(account)
        session = Session(
            account: account,
            sessionPrivateKey: sessionPrivateKey,
            pinToken: pinToken,
        )
    }
    
    package func updateAccount(_ account: Account) throws(AuthError) {
        guard var session else {
            throw .missingCredentials
        }
        guard session.account.userID == account.userID,
              session.account.sessionID == account.sessionID
        else {
            throw .sessionMismatch
        }
        try saveAccount(account)
        session.account = account
        self.session = session
    }
    
    package func signOut() throws(AuthError) {
        // Remove the keychain items first. If it fails, the account remains signed in and can retry.
        try keychain.removeSessionItems()
        clearPersistedAccount()
        userDefaults.signal.clearAll()
        session = nil
    }
    
    /// Undoes `signIn` when the client can't be opened with the new credentials.
    package func rollBackSignIn() throws(AuthError) {
        // Remove the account first. The session can't be restored without it, even if the keychain fails.
        // The next sign-in removes the remaining items.
        clearPersistedAccount()
        userDefaults.signal.clearAll()
        session = nil
        // Mnemonics are saved before signing in. An account just created can't be recovered without them.
        for key in AppGroupKeychain.Key.allCases where key != .mnemonics {
            try keychain.removeData(for: key)
        }
    }
    
}

// MARK: - Account persistence

extension Authenticator {
    
    private func saveAccount(_ account: Account) throws(AuthError) {
        let data: Data
        do {
            data = try JSONEncoder.default.encode(account)
        } catch {
            throw .accountEncodingFailed(error.localizedDescription)
        }
        userDefaults.account.write(data, for: .serializedAccount)
    }
    
    private func clearPersistedAccount() {
        userDefaults.account.clearAll()
        userDefaults.crypto.remove(.statusOffset)
    }
    
}

// MARK: - Session

extension Authenticator {
    
    package struct Session: Sendable {
        
        package fileprivate(set) var account: Account
        package let sessionPrivateKey: Ed25519PrivateKey
        package let pinToken: Data?
        package let signer: RequestSigner
        
        package init(
            account: Account,
            sessionPrivateKey: Ed25519PrivateKey,
            pinToken: Data?,
        ) {
            self.account = account
            self.sessionPrivateKey = sessionPrivateKey
            self.pinToken = pinToken
            self.signer = RequestSigner(
                userID: account.userID,
                sessionID: account.sessionID,
                privateKey: sessionPrivateKey,
            )
        }
        
        init(
            serializedAccount: Data,
            sessionSecret: Data,
            pinToken: Data?,
        ) throws(AuthError) {
            let account: Account
            do {
                account = try JSONDecoder.default.decode(Account.self, from: serializedAccount)
            } catch {
                throw .accountDecodingFailed(error.localizedDescription)
            }
            let privateKey: Ed25519PrivateKey
            do {
                privateKey = try Ed25519PrivateKey(rawRepresentation: sessionSecret)
            } catch {
                throw .invalidSessionSecret
            }
            self.init(
                account: account,
                sessionPrivateKey: privateKey,
                pinToken: pinToken,
            )
        }
        
    }
    
}
