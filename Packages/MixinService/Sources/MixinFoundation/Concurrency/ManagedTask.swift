import Foundation

public struct TaskRequirements: OptionSet, Sendable {
    
    public static let network = Self(rawValue: 1 << 0)
    public static let database = Self(rawValue: 1 << 1)
    public static let keychain = Self(rawValue: 1 << 2)
    
    public let rawValue: UInt8
    
    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }
    
}

/// Each attempt starts at the beginning. Tasks own idempotency and must resolve
/// lease-scoped resources from their context again on each invocation.
public protocol ManagedTask: Sendable {
    
    associatedtype Context: Sendable = Void
    associatedtype Output: Sendable = Void
    
    var key: String { get }
    var priority: TaskPriority { get }
    var requirements: TaskRequirements { get }
    var retryPolicy: ManagedTaskQueue.RetryPolicy { get }
    
    func run(in context: Context) async throws -> Output
    
}
