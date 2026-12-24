import os

final class SuspensionGate: Sendable {
    
    private struct State {
        var lease: ExclusiveLease?
        var interrupted = false
    }
    
    private let state = OSAllocatedUnfairLock(initialState: State())
    
    var isInterrupted: Bool {
        state.withLock { $0.interrupted }
    }
    
    func setLease(_ lease: ExclusiveLease) {
        state.withLock { state in
            state.lease = lease
            if state.interrupted {
                lease.revoke()
            }
        }
    }
    
    func interrupt() {
        let shouldPostSuspendNotification: Bool = state.withLock { state in
            state.interrupted = true
            guard let lease = state.lease else {
                return false
            }
            lease.revoke()
            return true
        }
        if shouldPostSuspendNotification {
            StorageCluster.postSuspendNotification()
        }
    }
    
    func reset() {
        state.withLock { $0 = State() }
    }
    
}
