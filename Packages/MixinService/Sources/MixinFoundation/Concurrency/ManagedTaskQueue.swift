import Foundation
import os

public actor ManagedTaskQueue {
    
    public struct Configuration: Sendable, Equatable {
        
        public static let standard = Configuration(
            maxConcurrentTasks: 4,
            baseRetryDelay: .milliseconds(500),
            maxRetryDelay: .seconds(30),
        )
        
        public let maxConcurrentTasks: Int
        public let baseRetryDelay: Duration
        public let maxRetryDelay: Duration
        
        public init(
            maxConcurrentTasks: Int,
            baseRetryDelay: Duration,
            maxRetryDelay: Duration,
        ) {
            self.maxConcurrentTasks = max(1, maxConcurrentTasks)
            self.baseRetryDelay = baseRetryDelay
            self.maxRetryDelay = maxRetryDelay >= baseRetryDelay ? maxRetryDelay : baseRetryDelay
        }
        
    }
    
    public struct RetryPolicy: Sendable {
        
        public static let none = RetryPolicy(
            maxAttempts: 1,
            shouldRetry: nil,
        )
        
        /// nil retries until success, cancellation, or a non-retryable error.
        public let maxAttempts: Int?
        public let shouldRetry: (@Sendable (any Error) -> Bool)?
        
        public init(
            maxAttempts: Int?,
            shouldRetry: (@Sendable (any Error) -> Bool)?,
        ) {
            self.maxAttempts = maxAttempts.map { max(1, $0) }
            self.shouldRetry = shouldRetry
        }
        
    }
    
    public enum State: Sendable, Equatable {
        case running
        case suspended
        case stopped
    }
    
    public enum QueueError: Error, Sendable, Equatable {
        case stopped
        case typeMismatch
    }
    
    private struct Operation<Value: Sendable>: Sendable {
        
        let isContextAlive: @Sendable () -> Bool
        let run: @Sendable () async throws -> Value
        
        init(_ run: @escaping @Sendable () async throws -> Value) {
            self.isContextAlive = { true }
            self.run = run
        }
        
        init<T: ManagedTask>(_ task: T, in context: T.Context) where T.Context: AnyObject, T.Output == Value {
            self.isContextAlive = { [weak context] in context != nil }
            self.run = { [weak context] in
                guard let context else {
                    throw CancellationError()
                }
                return try await task.run(in: context)
            }
        }
        
    }
    
    private protocol AnyFlight: Sendable {
        var token: UUID { get }
        var isContextAlive: Bool { get }
        func start(on queue: ManagedTaskQueue, key: String, priority: TaskPriority) -> Task<Void, Never>
        func cancel()
    }
    
    private final class SharedFlight<Value: Sendable>: AnyFlight {
        
        private struct Storage {
            var result: Result<Value, any Error>?
            var waiters: [UUID: CheckedContinuation<Value, any Error>] = [:]
        }
        
        let token = UUID()
        
        private let storage = OSAllocatedUnfairLock(initialState: Storage())
        
        private let operation: Operation<Value>
        
        var isContextAlive: Bool {
            operation.isContextAlive()
        }
        
        init(operation: Operation<Value>) {
            self.operation = operation
        }
        
        func start(on queue: ManagedTaskQueue, key: String, priority: TaskPriority) -> Task<Void, Never> {
            Task(priority: priority) { [weak queue] in
                let result: Result<Value, any Error>
                do {
                    try Task.checkCancellation()
                    result = .success(try await operation.run())
                } catch {
                    result = .failure(error)
                }
                await queue?.complete(key: key, flight: self, result: result)
            }
        }
        
        func finish(with result: Result<Value, any Error>) {
            let waiters: [CheckedContinuation<Value, any Error>] = storage.withLock { state in
                guard state.result == nil else {
                    return []
                }
                state.result = result
                let pending = Array(state.waiters.values)
                state.waiters.removeAll()
                return pending
            }
            for waiter in waiters {
                waiter.resume(with: result)
            }
        }
        
        func cancel() {
            finish(with: .failure(CancellationError()))
        }
        
        func awaitValue() async throws -> Value {
            let waiterID = UUID()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let immediateResult: Result<Value, any Error>? = storage.withLock { state in
                        if let result = state.result {
                            return result
                        }
                        if Task.isCancelled {
                            return .failure(CancellationError())
                        }
                        state.waiters[waiterID] = continuation
                        return nil
                    }
                    if let immediateResult {
                        continuation.resume(with: immediateResult)
                    }
                }
            } onCancel: {
                let continuation: CheckedContinuation<Value, any Error>? = storage.withLock { state in
                    state.waiters.removeValue(forKey: waiterID)
                }
                continuation?.resume(throwing: CancellationError())
            }
        }
        
    }
    
    private struct Entry: Sendable {
        
        let flight: any AnyFlight
        let priority: TaskPriority
        let requirements: TaskRequirements
        let retryPolicy: RetryPolicy
        
        var failures = 0
        
    }
    
    private struct Attempt: Sendable {
        
        let task: Task<Void, Never>
        var interrupted = false
        
    }
    
    public private(set) var state: State = .running
    public private(set) var availableResources: TaskRequirements = []
    
    public var inFlightCount: Int {
        entries.count
    }
    
    private let configuration: Configuration
    
    private var entries: [String: Entry] = [:]
    private var pending: [String] = []
    private var running: [String: Attempt] = [:]
    private var retryTimers: [String: Task<Void, Never>] = [:]
    
    public init(configuration: Configuration) {
        self.configuration = configuration
    }
    
    deinit {
        for attempt in running.values {
            attempt.task.cancel()
        }
        for timer in retryTimers.values {
            timer.cancel()
        }
        for entry in entries.values {
            entry.flight.cancel()
        }
    }
    
    public func contains(key: String) -> Bool {
        activeEntry(for: key) != nil
    }
    
    /// Enqueues an idempotent task identified by `key`.
    /// Returns `false` if a task with the same `key` is already queued/running or if the queue is stopped.
    @discardableResult
    public func enqueue(
        key: String,
        priority: TaskPriority,
        retryPolicy: RetryPolicy,
        operation: @escaping @Sendable () async throws -> Void,
    ) -> Bool {
        guard state != .stopped, activeEntry(for: key) == nil else {
            return false
        }
        _ = startFlight(
            key: key,
            priority: priority,
            requirements: [],
            retryPolicy: retryPolicy,
            operation: Operation(operation),
        )
        return true
    }
    
    /// Holds the context weakly between attempts.
    /// Preserves `T.Output` as the underlying flight type so concurrent `run(_:in:)` calls coalesce cleanly.
    @discardableResult
    public func enqueue<T: ManagedTask>(
        _ task: T,
        in context: T.Context,
    ) -> Bool where T.Context: AnyObject {
        enqueue(task, operation: Operation(task, in: context))
    }
    
    private func enqueue<T: ManagedTask>(
        _ task: T,
        operation: Operation<T.Output>,
    ) -> Bool {
        guard state != .stopped, activeEntry(for: task.key) == nil, operation.isContextAlive() else {
            return false
        }
        _ = startFlight(
            key: task.key,
            priority: task.priority,
            requirements: task.requirements,
            retryPolicy: task.retryPolicy,
            operation: operation,
        )
        return true
    }
    
    /// Enqueues a context-free `ManagedTask` (`Context == Void`).
    @discardableResult
    public func enqueue<T: ManagedTask>(
        _ task: T,
    ) -> Bool where T.Context == Void {
        enqueue(task, operation: Operation { try await task.run(in: ()) })
    }
    
    /// Runs or coalesces onto an existing in-flight task with the same `key`.
    /// Cancelling the caller's task stops awaiting without cancelling the underlying session-scoped task.
    @discardableResult
    public func run<Value: Sendable>(
        key: String,
        priority: TaskPriority,
        retryPolicy: RetryPolicy,
        operation: @escaping @Sendable () async throws -> Value,
    ) async throws -> Value {
        let result = try enqueueOrJoin(
            key: key,
            priority: priority,
            retryPolicy: retryPolicy,
            operation: operation,
        )
        return try await result()
    }
    
    /// Registers work now. The returned waiter can be awaited after releasing the caller's permit,
    /// even when the shared operation has already completed.
    package func enqueueOrJoin<Value: Sendable>(
        key: String,
        priority: TaskPriority,
        retryPolicy: RetryPolicy,
        operation: @escaping @Sendable () async throws -> Value,
    ) throws -> @Sendable () async throws -> Value {
        try enqueueOrJoin(
            key: key,
            priority: priority,
            requirements: [],
            retryPolicy: retryPolicy,
            operation: Operation(operation),
        )
    }
    
    private func enqueueOrJoin<Value: Sendable>(
        key: String,
        priority: TaskPriority,
        requirements: TaskRequirements,
        retryPolicy: RetryPolicy,
        operation: Operation<Value>,
    ) throws -> @Sendable () async throws -> Value {
        try Task.checkCancellation()
        guard state != .stopped else {
            throw QueueError.stopped
        }
        let flight: SharedFlight<Value>
        if let existing = activeEntry(for: key) {
            guard let typed = existing.flight as? SharedFlight<Value> else {
                throw QueueError.typeMismatch
            }
            flight = typed
        } else {
            flight = startFlight(
                key: key,
                priority: priority,
                requirements: requirements,
                retryPolicy: retryPolicy,
                operation: operation,
            )
        }
        return { try await flight.awaitValue() }
    }
    
    /// Runs or coalesces onto an existing in-flight `ManagedTask` with the same `key`.
    @discardableResult
    public func run<T: ManagedTask>(
        _ task: T,
        in context: consuming T.Context,
    ) async throws -> T.Output where T.Context: AnyObject {
        // Release the argument before suspending on the shared result.
        try await run(task, operation: Operation(task, in: consume context))
    }
    
    private func run<T: ManagedTask>(
        _ task: T,
        operation: Operation<T.Output>,
    ) async throws -> T.Output {
        let result = try enqueueOrJoin(
            key: task.key,
            priority: task.priority,
            requirements: task.requirements,
            retryPolicy: task.retryPolicy,
            operation: operation,
        )
        return try await result()
    }
    
    /// Runs or coalesces onto an existing in-flight context-free `ManagedTask` (`Context == Void`).
    @discardableResult
    public func run<T: ManagedTask>(
        _ task: T,
    ) async throws -> T.Output where T.Context == Void {
        try await run(task, operation: Operation { try await task.run(in: ()) })
    }
    
    /// Fire-and-forget convenience entry point for synchronous call sites (e.g., UIKit / Timer callbacks).
    public nonisolated func submit<T: ManagedTask>(
        _ task: T,
        in context: T.Context,
    ) where T.Context: AnyObject {
        let operation = Operation(task, in: context)
        Task(priority: task.priority) {
            _ = await self.enqueue(task, operation: operation)
        }
    }
    
    /// Fire-and-forget convenience entry point for context-free tasks from synchronous call sites.
    public nonisolated func submit<T: ManagedTask>(
        _ task: T,
    ) where T.Context == Void {
        Task(priority: task.priority) {
            await self.enqueue(task)
        }
    }
    
    public func setAvailability(_ available: Bool, for resources: TaskRequirements) {
        let previous = availableResources
        if available {
            availableResources.formUnion(resources)
        } else {
            availableResources.subtract(resources)
        }
        guard previous != availableResources, state == .running else {
            return
        }
        interruptUnavailableTasks()
        schedule()
    }
    
    public func suspend() {
        guard state == .running else {
            return
        }
        state = .suspended
        interruptUnavailableTasks()
    }
    
    public func resume() {
        guard state == .suspended else {
            return
        }
        state = .running
        schedule()
    }
    
    public func cancel(key: String) {
        guard let entry = entries.removeValue(forKey: key) else {
            return
        }
        pending.removeAll { $0 == key }
        retryTimers.removeValue(forKey: key)?.cancel()
        running[key]?.task.cancel()
        entry.flight.cancel()
    }
    
    package func cancelAndWait(keysWithPrefix prefix: String) async {
        let attempts = running.filter { $0.key.hasPrefix(prefix) }
        for key in entries.keys where key.hasPrefix(prefix) {
            cancel(key: key)
        }
        for attempt in attempts.values {
            await attempt.task.value
        }
    }
    
    public func cancelAll() {
        for key in entries.keys {
            cancel(key: key)
        }
    }
    
    public func stop() {
        state = .stopped
        cancelAll()
    }
    
    private func activeEntry(for key: String) -> Entry? {
        guard let entry = entries[key] else {
            return nil
        }
        guard entry.flight.isContextAlive else {
            cancel(key: key)
            return nil
        }
        return entry
    }
    
    private func startFlight<Value: Sendable>(
        key: String,
        priority: TaskPriority,
        requirements: TaskRequirements,
        retryPolicy: RetryPolicy,
        operation: Operation<Value>,
    ) -> SharedFlight<Value> {
        let flight = SharedFlight(operation: operation)
        entries[key] = Entry(
            flight: flight,
            priority: priority,
            requirements: requirements,
            retryPolicy: retryPolicy,
        )
        queueForExecution(key, afterDelay: false)
        return flight
    }
    
    private func queueForExecution(_ key: String, afterDelay: Bool) {
        if afterDelay {
            guard !Task.isCancelled else {
                return
            }
            retryTimers[key] = nil
        }
        guard let entry = activeEntry(for: key) else {
            return
        }
        let index = pending.firstIndex { other in
            guard let other = entries[other] else {
                return false
            }
            return other.priority.rawValue < entry.priority.rawValue
        }
        pending.insert(key, at: index ?? pending.endIndex)
        schedule()
    }
    
    private func interruptUnavailableTasks() {
        for (key, entry) in entries where state == .suspended || !availableResources.isSuperset(of: entry.requirements) {
            // Retain the slot and key until cooperative cancellation has actually completed.
            running[key]?.interrupted = true
            running[key]?.task.cancel()
            if let timer = retryTimers.removeValue(forKey: key) {
                timer.cancel()
                queueForExecution(key, afterDelay: false)
            }
        }
    }
    
    private func schedule() {
        guard state == .running else {
            return
        }
        while running.count < configuration.maxConcurrentTasks {
            let index = pending.firstIndex { key in
                guard running[key] == nil, let entry = entries[key] else {
                    return false
                }
                return availableResources.isSuperset(of: entry.requirements)
            }
            guard let index else {
                break
            }
            let key = pending.remove(at: index)
            guard let entry = activeEntry(for: key) else {
                continue
            }
            let task = entry.flight.start(on: self, key: key, priority: entry.priority)
            running[key] = Attempt(task: task)
        }
    }
    
    private func complete<Value: Sendable>(
        key: String,
        flight: SharedFlight<Value>,
        result: Result<Value, any Error>,
    ) {
        let interrupted = running.removeValue(forKey: key)?.interrupted == true
        defer { schedule() }
        guard var entry = entries[key], entry.flight.token == flight.token else {
            return
        }
        switch result {
        case .success:
            break
        case let .failure(error):
            // A lost context is terminal even for interrupted or indefinitely retryable tasks.
            guard flight.isContextAlive else {
                cancel(key: key)
                return
            }
            if interrupted {
                queueForExecution(key, afterDelay: false)
                return
            }
            entry.failures += 1
            let policy = entry.retryPolicy
            let exhausted = policy.maxAttempts.map { entry.failures >= $0 } ?? false
            if !exhausted, policy.shouldRetry?(error) ?? !(error is CancellationError) {
                entries[key] = entry
                let multiplier = 1 << min(entry.failures - 1, 10)
                let delay = min(configuration.baseRetryDelay * multiplier, configuration.maxRetryDelay)
                retryTimers[key] = Task { [weak self] in
                    do {
                        try await Task.sleep(for: delay)
                    } catch {
                        return
                    }
                    await self?.queueForExecution(key, afterDelay: true)
                }
                return
            }
        }
        entries[key] = nil
        flight.finish(with: result)
    }
    
}
