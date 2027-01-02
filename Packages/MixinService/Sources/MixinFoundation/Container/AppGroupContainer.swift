import Foundation

public enum AppGroupContainerError: Error, Equatable, Sendable {
    case containerUnavailable(groupIdentifier: String)
}

public struct AppGroupContainer: Sendable, Equatable {
    
    public let rootURL: URL
    
    public init(rootURL: URL) {
        self.rootURL = rootURL
    }
    
    public static func resolve(
        groupIdentifier: String
    ) throws(AppGroupContainerError) -> AppGroupContainer {
        guard let url = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: groupIdentifier,
        ) else {
            throw .containerUnavailable(groupIdentifier: groupIdentifier)
        }
        return AppGroupContainer(rootURL: url)
    }
    
}

extension AppGroupContainer {
    
    public var documentsURL: URL {
        rootURL.appendingPathComponent("Documents", isDirectory: true)
    }
    
    public var signalDatabaseURL: URL {
        documentsURL.appendingPathComponent("signal.db", isDirectory: false)
    }
    
    public var loginLogURL: URL {
        documentsURL.appendingPathComponent("login.log", isDirectory: false)
    }
    
    public var locksDirectoryURL: URL {
        documentsURL.appendingPathComponent("Locks", isDirectory: true)
    }
    
    public var storageAccessLockURL: URL {
        locksDirectoryURL.appendingPathComponent("storage-access.lock", isDirectory: false)
    }
    
    public var runtimeLockURL: URL {
        locksDirectoryURL.appendingPathComponent("runtime-owner.lock", isDirectory: false)
    }
    
    public var processLockURL: URL {
        runtimeLockURL
    }
    
    public func accountURL(identityNumber: String) -> URL {
        documentsURL.appendingPathComponent(identityNumber, isDirectory: true)
    }
    
    public func userDatabaseURL(identityNumber: String) -> URL {
        accountURL(identityNumber: identityNumber)
            .appendingPathComponent("mixin.db", isDirectory: false)
    }
    
    public func taskDatabaseURL(identityNumber: String) -> URL {
        accountURL(identityNumber: identityNumber)
            .appendingPathComponent("task.db", isDirectory: false)
    }
    
    public func logURL(identityNumber: String) -> URL {
        accountURL(identityNumber: identityNumber)
            .appendingPathComponent("Log", isDirectory: true)
    }
    
    public func webRTCLogURL(identityNumber: String) -> URL {
        logURL(identityNumber: identityNumber)
            .appendingPathComponent("webrtc", isDirectory: true)
    }
    
    public func groupIconsURL(identityNumber: String) -> URL {
        accountURL(identityNumber: identityNumber)
            .appendingPathComponent("Group", isDirectory: true)
            .appendingPathComponent("Icons", isDirectory: true)
    }
    
    public func chatDirectoryURL(identityNumber: String) -> URL {
        accountURL(identityNumber: identityNumber)
            .appendingPathComponent("Chat", isDirectory: true)
    }
    
    public func lockFileURL(name: String) -> URL {
        locksDirectoryURL.appendingPathComponent(name, isDirectory: false)
    }
    
}
