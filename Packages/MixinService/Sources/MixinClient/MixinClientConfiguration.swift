import Foundation

public struct MixinClientConfiguration: Sendable, Equatable {
    
    public static let appGroupIdentifier = "group.one.mixin.messenger"
    
    public let lockAcquisitionTimeout: Duration
    public let lockPollInterval: Duration
    public let backgroundGracePeriod: Duration
    public let backgroundDrainTimeout: Duration
    public let teardownTimeout: Duration
    public let managedTasks: ManagedTaskQueue.Configuration
    
    public init(
        lockAcquisitionTimeout: Duration,
        lockPollInterval: Duration,
        backgroundGracePeriod: Duration,
        backgroundDrainTimeout: Duration,
        teardownTimeout: Duration,
        managedTasks: ManagedTaskQueue.Configuration,
    ) {
        self.lockAcquisitionTimeout = lockAcquisitionTimeout
        self.lockPollInterval = lockPollInterval
        self.backgroundGracePeriod = backgroundGracePeriod
        self.backgroundDrainTimeout = backgroundDrainTimeout
        self.teardownTimeout = teardownTimeout
        self.managedTasks = managedTasks
    }
    
    public static func mainApp() -> MixinClientConfiguration {
        MixinClientConfiguration(
            lockAcquisitionTimeout: .seconds(5),
            lockPollInterval: .milliseconds(50),
            backgroundGracePeriod: .seconds(10),
            backgroundDrainTimeout: .seconds(15),
            teardownTimeout: .seconds(5),
            managedTasks: .standard,
        )
    }
    
    public static func notificationService() -> MixinClientConfiguration {
        MixinClientConfiguration(
            lockAcquisitionTimeout: .zero,
            lockPollInterval: .milliseconds(50),
            backgroundGracePeriod: .zero,
            backgroundDrainTimeout: .zero,
            teardownTimeout: .seconds(2),
            managedTasks: ManagedTaskQueue.Configuration(
                maxConcurrentTasks: 2,
                baseRetryDelay: .milliseconds(250),
                maxRetryDelay: .seconds(2),
            ),
        )
    }
    
    public static func shareExtension() -> MixinClientConfiguration {
        MixinClientConfiguration(
            lockAcquisitionTimeout: .milliseconds(1500),
            lockPollInterval: .milliseconds(50),
            backgroundGracePeriod: .zero,
            backgroundDrainTimeout: .zero,
            teardownTimeout: .seconds(3),
            managedTasks: ManagedTaskQueue.Configuration(
                maxConcurrentTasks: 2,
                baseRetryDelay: .milliseconds(250),
                maxRetryDelay: .seconds(5),
            ),
        )
    }
    
}

extension MixinClientConfiguration {
    
    func resolveContainer() throws(MixinClientError) -> AppGroupContainer {
        do {
            return try AppGroupContainer.resolve(groupIdentifier: Self.appGroupIdentifier)
        } catch {
            throw .containerUnavailable(error)
        }
    }
    
}

extension MixinLoggers {
    
    public static let startup: MixinLoggers = {
        let container = try? AppGroupContainer.resolve(
            groupIdentifier: MixinClientConfiguration.appGroupIdentifier,
        )
        let sink = container.map {
            FileLogSink(container: $0, profile: .mainApp, destination: .login)
        }
        return MixinLoggers(fileLogSink: sink)
    }()
    
}
