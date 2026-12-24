import MixinClient

protocol WalletTask: ManagedTask where Context == SignedInSession, Output == Void {}

extension WalletTask {
    
    var priority: TaskPriority { .utility }
    var requirements: TaskRequirements { [.network, .database, .keychain] }
    var retryPolicy: ManagedTaskQueue.RetryPolicy { .none }
    
}
