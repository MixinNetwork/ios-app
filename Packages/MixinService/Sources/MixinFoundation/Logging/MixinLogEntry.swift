import Foundation

struct MixinLogEntry: Sendable {
    
    private static let consoleDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ssZ"
        return formatter
    }()
    
    let timestamp: Date
    let domain: MixinLogDomain
    let level: MixinLogLevel
    let category: String
    let message: String
    let metadata: [String: String]
    
    private var formattedMetadata: String {
        metadata.sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)" }
            .joined(separator: ", ")
    }
    
    func formattedConsoleLine() -> String {
        let icon = switch level {
        case .debug: "🛠"
        case .info: "ℹ️"
        case .warning: "⚠️"
        case .error: "❌"
        }
        let date = Self.consoleDateFormatter.string(from: timestamp)
        var text = "\(date) \(icon)[\(category)] \(message)"
        if !metadata.isEmpty {
            text += ", userInfo: {\(formattedMetadata)}"
        }
        return text
    }
    
    func formattedLine(processTag: String) -> String {
        let timestampString = ISO8601DateFormatter.string(
            from: timestamp,
            timeZone: .current,
            formatOptions: [.withInternetDateTime, .withFractionalSeconds],
        )
        let prefix = processTag.isEmpty ? "" : "[\(processTag)]"
        let domainTag = switch domain {
        case .conversation: "conversation"
        default: String(describing: domain)
        }
        let metadataSuffix: String
        if metadata.isEmpty {
            metadataSuffix = ""
        } else {
            metadataSuffix = ", metadata: {\(formattedMetadata)}"
        }
        return "\(timestampString) \(prefix)\(level.label)[\(domainTag)][\(category)] \(message)\(metadataSuffix)\n"
    }
    
}
