import Foundation
import os

public enum ExclusiveLeaseError: Error, Equatable, Sendable {
    case revoked
}

public final class ExclusiveLease: Sendable {
    
    public enum State: Sendable, Equatable {
        case active
        case revoking
        case revoked
    }
    
    private struct Storage {
        var state: State
        var storageMode: ProcessLockMode
    }
    
    public let id: UUID
    public let profile: ProcessProfile
    
    private let storage: OSAllocatedUnfairLock<Storage>
    
    public var state: State {
        storage.withLock { $0.state }
    }
    
    public var isActive: Bool {
        storage.withLock { $0.state == .active }
    }
    
    public var storageMode: ProcessLockMode {
        storage.withLock { $0.storageMode }
    }
    
    package init(
        id: UUID,
        profile: ProcessProfile,
        storageMode: ProcessLockMode,
    ) {
        self.id = id
        self.profile = profile
        self.storage = OSAllocatedUnfairLock(
            initialState: Storage(state: .active, storageMode: storageMode),
        )
    }
    
    package func setStorageMode(_ mode: ProcessLockMode) {
        storage.withLock { current in
            if current.state == .active {
                current.storageMode = mode
            }
        }
    }
    
    package func beginRevoking() {
        storage.withLock { current in
            if current.state == .active {
                current.state = .revoking
            }
        }
    }
    
    package func revoke() {
        storage.withLock { current in
            current.state = .revoked
        }
    }
    
    // Order short submissions to a queue with respect to lease revocation.
    package func performIfActive(_ submit: @Sendable () -> Void) -> Bool {
        storage.withLock { current in
            guard current.state == .active else {
                return false
            }
            submit()
            return true
        }
    }
    
    public func validate() throws(ExclusiveLeaseError) {
        let active = storage.withLock { $0.state == .active }
        guard active else {
            throw .revoked
        }
    }
    
}
