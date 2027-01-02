import Foundation
import Testing
@testable import MixinAuth
@testable import MixinFoundation

struct AuthenticatorTests {

    @Test func failedSignOutKeepsAccount() async throws {
        let suiteName = "mixin-authenticator-tests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let userDefaults = AppGroupUserDefaults.open(suiteName: suiteName)
        let account = try JSONDecoder().decode(Account.self, from: Data("""
        {"user_id": "user", "session_id": "session", "identity_number": "7000"}
        """.utf8))
        let serializedAccount = Data("account".utf8)
        userDefaults.account.write(serializedAccount, for: .serializedAccount)
        userDefaults.signal.write(1, for: .registrationID)

        // Keychain items can't be removed with a revoked lease.
        let lease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
        lease.revoke()
        let authenticator = Authenticator(
            userDefaults: userDefaults,
            keychain: AppGroupKeychain(accessGroup: nil, lease: lease),
            session: Authenticator.Session(
                account: account,
                sessionPrivateKey: try Ed25519PrivateKey(),
                pinToken: nil,
            ),
        )

        await #expect(throws: AuthError.sessionInactive) {
            try await authenticator.signOut()
        }
        #expect(await authenticator.session?.account == account)
        #expect(userDefaults.account.read(.serializedAccount) == serializedAccount)
        #expect(userDefaults.signal.read(.registrationID) == 1)
    }

    @Test func restoresSessionFromReadableCredentials() throws {
        let key = try Ed25519PrivateKey()
        // Written by the versions before this package
        let serializedAccount = Data("""
        {"user_id": "user", "session_id": "session", "identity_number": "7000", "tip_key_base64": "+/8=",
        "membership": {"plan": "none", "expired_at": "2026-01-01T00:00:00.000Z"},
        "system": {"messenger": {"version": {"major": 1}}}}
        """.utf8)
        let session = try Authenticator.Session(
            serializedAccount: serializedAccount,
            sessionSecret: key.rawRepresentation,
            pinToken: nil,
        )
        #expect(session.account.userID == "user")
        #expect(session.account.tipKey == Data([0xfb, 0xff]))
        #expect(session.account.membership?.plan == nil)
        #expect(session.account.system == nil)
        #expect(session.sessionPrivateKey.rawRepresentation == key.rawRepresentation)
    }

    @Test func rejectsCorruptedCredentials() throws {
        let account = Data("""
        {"user_id": "user", "session_id": "session", "identity_number": "7000"}
        """.utf8)
        #expect(throws: AuthError.invalidSessionSecret) {
            try Authenticator.Session(serializedAccount: account, sessionSecret: Data([1, 2, 3]), pinToken: nil)
        }
        let error = #expect(throws: AuthError.self) {
            try Authenticator.Session(
                serializedAccount: Data("account".utf8),
                sessionSecret: try Ed25519PrivateKey().rawRepresentation,
                pinToken: nil,
            )
        }
        guard case .accountDecodingFailed = error else {
            Issue.record("Unexpected error: \(String(describing: error))")
            return
        }
    }

    /// Unreadable credentials must not be mistaken for signed out.
    @Test func throwsWhenKeychainIsUnreadable() throws {
        let suiteName = "mixin-authenticator-tests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let userDefaults = AppGroupUserDefaults.open(suiteName: suiteName)
        let lease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
        lease.revoke()
        #expect(throws: AuthError.sessionInactive) {
            try Authenticator(
                userDefaults: userDefaults,
                keychain: AppGroupKeychain(accessGroup: nil, lease: lease),
            )
        }
    }

}
