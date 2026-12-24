import Foundation

public enum StorageError: Error, Equatable, Sendable {
    case parentDirectoryCreationFailed(String)
    case fileCoordinationFailed(String)
    case protectedDataUnavailable
    case databaseOpenFailed(String)
    case migrationFailed(String)
    case migrationRequiredInMainApp
    case exclusiveStorageRequired
    case databaseCorrupted(code: Int32)
    case tableLost(String)
    case diskFull
    case databaseSuspended
    case sessionClosed
    case queryFailed(String)
    case closeFailed(String)
    
    public var requiresDatabaseRebuild: Bool {
        switch self {
        case .databaseCorrupted, .tableLost:
            true
        default:
            false
        }
    }
}
