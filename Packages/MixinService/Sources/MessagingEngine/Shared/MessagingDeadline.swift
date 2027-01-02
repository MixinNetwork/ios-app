import Foundation

enum MessagingDeadline {
    
    static func remainingTimeout(
        defaultTimeout: Duration,
        deadline: ContinuousClock.Instant?,
    ) throws -> Duration {
        guard let deadline else {
            return defaultTimeout
        }
        let remaining = ContinuousClock().now.duration(to: deadline)
        guard remaining > .zero else {
            throw CancellationError()
        }
        return remaining < defaultTimeout ? remaining : defaultTimeout
    }
    
    static func run<T: Sendable>(
        until deadline: ContinuousClock.Instant,
        operation: @escaping @Sendable () async throws -> T,
    ) async throws -> T {
        guard ContinuousClock().now < deadline else {
            throw CancellationError()
        }
        return try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(until: deadline, clock: .continuous)
                return nil
            }
            defer {
                group.cancelAll()
            }
            guard let first = try await group.next(), let value = first else {
                throw CancellationError()
            }
            return value
        }
    }
    
}
