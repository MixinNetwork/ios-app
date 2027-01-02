import MixinFoundation
import MixinStorage

enum FatalDatabaseError {
    
    /// Crashes on unrecoverable storage errors so wallet state cannot diverge.
    /// Callers must set `needsRebuildDatabase` beforehand when `error.requiresDatabaseRebuild` is true.
    static func handle(
        _ error: StorageError,
        reporter: MixinErrorReporter,
        logger: MixinLogger,
    ) {
        reporter.report(error: error)
        logger.error(category: "Database", message: "Fatal error: \(error)")
        switch error {
        case .tableLost(let message):
            logger.flushSynchronously()
            fatalError("Database table lost: \(message)")
        case .databaseCorrupted(let code):
            logger.flushSynchronously()
            fatalError("Database corrupted: \(code)")
        case .diskFull:
            logger.flushSynchronously()
            fatalError("Database disk full")
        default:
            break
        }
    }
    
}
