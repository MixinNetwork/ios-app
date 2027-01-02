import Foundation
import os

/// Verbose builds log every level to both console and file.
/// Other builds log to file only, without debug level.
public struct MixinLogger: Sendable {
    
    public static let subsystem = "one.mixin.messenger"
    
#if DEBUG
    static let isVerbose = true
#else
    // Change to true locally to see all logs in Console.app with an Ad Hoc build.
    // Logs are public in the system log. Never commit or upload to App Store Connect with true.
    static let isVerbose = false
#endif
    
    public let domain: MixinLogDomain
    
    private let sink: FileLogSink?
    
    package init(domain: MixinLogDomain, fileLogSink: FileLogSink?) {
        self.domain = domain
        self.sink = fileLogSink
    }
    
    public static func debug(category: String, message: @autoclosure () -> String) {
        guard isVerbose else {
            return
        }
        MixinLogger(domain: .general, fileLogSink: nil).debug(category: category, message: message())
    }
    
    package func flushSynchronously() {
        sink?.flushSynchronously()
    }
    
    package func withDomain(_ domain: MixinLogDomain) -> MixinLogger {
        MixinLogger(domain: domain, fileLogSink: sink)
    }
    
    public func log(
        level: MixinLogLevel,
        category: String,
        message: String,
        metadata: [String: String],
    ) {
        guard Self.isVerbose || level > .debug else {
            return
        }
        let entry = MixinLogEntry(
            timestamp: Date(),
            domain: domain,
            level: level,
            category: category,
            message: message,
            metadata: metadata,
        )
        if Self.isVerbose {
            let logger = os.Logger(subsystem: Self.subsystem, category: entry.category)
            let text = entry.formattedConsoleLine()
            switch entry.level {
            case .debug:
                logger.debug("\(text, privacy: .public)")
            case .info:
                logger.info("\(text, privacy: .public)")
            case .warning:
                logger.warning("\(text, privacy: .public)")
            case .error:
                logger.error("\(text, privacy: .public)")
            }
        }
        sink?.record(entry)
    }
    
    public func debug(category: String, message: @autoclosure () -> String) {
        guard Self.isVerbose else {
            return
        }
        log(level: .debug, category: category, message: message(), metadata: [:])
    }
    
    public func debug(
        category: String,
        message: @autoclosure () -> String,
        metadata: @autoclosure () -> [String: String],
    ) {
        guard Self.isVerbose else {
            return
        }
        log(level: .debug, category: category, message: message(), metadata: metadata())
    }
    
    public func info(category: String, message: String) {
        log(level: .info, category: category, message: message, metadata: [:])
    }
    
    public func info(
        category: String,
        message: String,
        metadata: [String: String],
    ) {
        log(level: .info, category: category, message: message, metadata: metadata)
    }
    
    public func warning(category: String, message: String) {
        log(level: .warning, category: category, message: message, metadata: [:])
    }
    
    public func warning(
        category: String,
        message: String,
        metadata: [String: String],
    ) {
        log(level: .warning, category: category, message: message, metadata: metadata)
    }
    
    public func error(category: String, message: String) {
        log(level: .error, category: category, message: message, metadata: [:])
    }
    
    public func error(
        category: String,
        message: String,
        metadata: [String: String],
    ) {
        log(level: .error, category: category, message: message, metadata: metadata)
    }
    
}
