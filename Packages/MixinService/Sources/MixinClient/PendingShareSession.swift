import Foundation

/// Limited access for the Share Extension while another process owns the runtime.
///
/// Recipients are read from a read-only connection. Shares are staged as files, the main app sends
/// them. No Keychain, network or database write is involved.
public final class PendingShareSession: Sendable {
    
    public let account: Account
    public let container: AppGroupContainer
    
    private let userDefaults: AccountUserDefaults
    private let processLock: ProcessRuntimeLock
    private let suspensionGate: SuspensionGate
    
    /// Returns `nil` if there's no account, or this version must be updated.
    init?(
        container: AppGroupContainer,
        processLock: ProcessRuntimeLock,
        suspensionGate: SuspensionGate,
    ) {
        let defaults = AppGroupUserDefaults.open(
            suiteName: MixinClientConfiguration.appGroupIdentifier,
        )
        guard let data = defaults.account.read(.serializedAccount),
              let account = try? JSONDecoder.default.decode(Account.self, from: data),
              AttachmentStorageLocation.isSafePathComponent(account.identityNumber),
              defaults.global.read(.requiresUpdateVersion) != Bundle.main.fullVersion
        else {
            return nil
        }
        self.account = account
        self.container = container
        self.userDefaults = defaults.scoped(to: account.identityNumber)
        self.processLock = processLock
        self.suspensionGate = suspensionGate
    }
    
    /// Opens the user database for `operation` only, so that the extension holds neither
    /// a connection nor a lock while the user is picking a recipient.
    public func withReadOnlyUserStore<T: Sendable>(
        _ operation: @Sendable (UserStore) async throws -> T,
    ) async throws -> T {
        guard let lockHandle = try processLock.tryAcquireSharedStorage(owner: .shareExtension) else {
            throw MixinClientError.processLock(.timedOut)
        }
        defer {
            lockHandle.release()
        }
        let lease = ExclusiveLease(id: UUID(), profile: .shareExtension, storageMode: .shared)
        suspensionGate.setLease(lease)
        defer {
            lease.revoke()
        }
        let preemptionToken = DarwinNotificationCenter.shared.observe(.mainAppDidRequestExclusiveStorage) {
            lease.revoke()
        }
        defer {
            preemptionToken.cancel()
        }
        let store = try UserStore.openReadOnly(
            container: container,
            identityNumber: account.identityNumber,
            lease: lease,
            userDefaults: userDefaults,
        )
        defer {
            try? store.close()
        }
        return try await operation(store)
    }
    
    /// Prepares the items in a shared folder. Nothing is sent until the share is delivered or enqueued.
    public func stage(
        _ items: [SharedMediaInput],
        conversationID: String,
        recipientID: String?,
    ) async throws(MessagingEngineError) -> StagedShare {
        let store = PendingShareStore(
            accountDirectoryURL: container.accountURL(identityNumber: account.identityNumber),
        )
        let id = try await store.stage(
            items,
            conversationID: conversationID,
            recipientID: recipientID,
        )
        return StagedShare(id: id, store: store)
    }
    
}
