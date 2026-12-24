import MixinClient

struct CheckTIPCounterTask: ManagedTask {
    
    let key = "check-tip-counter"
    let priority: TaskPriority = .high
    let requirements: TaskRequirements = [.network, .database, .keychain]
    let retryPolicy = ManagedTaskQueue.RetryPolicy(
        maxAttempts: nil,
        shouldRetry: { error in
            guard !(error is CancellationError) else {
                return false
            }
            return switch error as? MixinClientError {
            case .clientInvalidated, .notSignedIn:
                false
            default:
                true
            }
        },
    )
    
    func run(in session: SignedInSession) async throws -> TIP.InterruptionContext? {
        let tip = session.tip
        // A PIN flow may have completed the check while this task was waiting.
        guard !(await tip.isCounterChecked) else {
            return nil
        }
        do {
            return try await tip.checkCounter(with: nil, timeoutInterval: 15)
        } catch {
            if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                session.client.logs.tip.warning(category: "Home", message: "TIP counter check failed: \(error)")
            }
            throw error
        }
    }
    
}
