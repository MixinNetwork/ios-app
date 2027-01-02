import Foundation
import os

package final class FileLogSink: Sendable {
    
    package enum Destination: Sendable {
        case login
        case account(String)
    }
    
    // All clients in this process share one writer, including late work from an earlier session.
    private static let queue = DispatchQueue(label: "one.mixin.service.log", qos: .utility)
    private static let maxFileSize: UInt64 = 2 * 1024 * 1024
    private static let preservedTrailingSize: UInt64 = 1 * 1024 * 1024
    
    private let container: AppGroupContainer
    private let profile: ProcessProfile
    private let destination: OSAllocatedUnfairLock<Destination>
    
    package init(
        container: AppGroupContainer,
        profile: ProcessProfile,
        destination: Destination,
    ) {
        self.container = container
        self.profile = profile
        self.destination = OSAllocatedUnfairLock(initialState: destination)
    }
    
    package func useAccount(_ identityNumber: String) {
        destination.withLock { $0 = .account(identityNumber) }
    }
    
    func record(_ entry: MixinLogEntry) {
        let destination = destination.withLock { $0 }
        Self.queue.async { [container, profile] in
            let fileURL: URL
            let directory: URL
            switch destination {
            case .login:
                directory = container.documentsURL
            case let .account(identityNumber):
                directory = container.logURL(identityNumber: identityNumber)
            }
            switch profile {
            case .app:
                if case .account = destination, entry.domain != .login {
                    let filename = entry.domain.filename
                    guard !filename.contains("/"),
                          filename != "notification.log",
                          filename != "share.log"
                    else {
                        return
                    }
                    fileURL = directory.appendingPathComponent(filename)
                } else {
                    fileURL = container.loginLogURL
                }
            case .notificationServiceExtension:
                fileURL = directory.appendingPathComponent("notification.log")
            case .shareExtension:
                fileURL = directory.appendingPathComponent("share.log")
            }
            let directoryURL = fileURL.deletingLastPathComponent()
            let fileManager = FileManager.default
            if !fileManager.fileExists(atPath: directoryURL.path) {
                try? fileManager.createDirectory(
                    at: directoryURL,
                    withIntermediateDirectories: true,
                    attributes: nil,
                )
            }
            if !fileManager.fileExists(atPath: fileURL.path) {
                fileManager.createFile(atPath: fileURL.path, contents: nil, attributes: nil)
            }
            guard let lineData = entry.formattedLine(processTag: profile.rawValue).data(using: .utf8) else {
                return
            }
            guard let handle = try? FileHandle(forUpdating: fileURL) else {
                return
            }
            defer {
                try? handle.close()
            }
            let currentSize = (try? handle.seekToEnd()) ?? 0
            if currentSize > Self.maxFileSize {
                let preserved = min(Self.preservedTrailingSize, currentSize)
                let trailingOffset = currentSize - preserved
                do {
                    try handle.seek(toOffset: trailingOffset)
                    var trailingData = try handle.readToEnd() ?? Data()
                    // The offset may split a line or a multibyte character. Resume from the next whole line.
                    if let newlineIndex = trailingData.firstIndex(of: UInt8(ascii: "\n")) {
                        trailingData = trailingData.suffix(from: trailingData.index(after: newlineIndex))
                    } else {
                        trailingData = Data()
                    }
                    var rotated = Data(capacity: trailingData.count + lineData.count)
                    rotated.append(trailingData)
                    rotated.append(lineData)
                    try handle.truncate(atOffset: 0)
                    try handle.seek(toOffset: 0)
                    try handle.write(contentsOf: rotated)
                } catch {
                    return
                }
            } else {
                try? handle.write(contentsOf: lineData)
            }
        }
    }
    
    package func loginLog() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async { [container] in
                continuation.resume(with: Result {
                    // Stay readable even if the file contains bytes truncated by earlier versions.
                    String(decoding: try Data(contentsOf: container.loginLogURL), as: UTF8.self)
                })
            }
        }
    }
    
    package func flush() async {
        await withCheckedContinuation { continuation in
            Self.queue.async { continuation.resume() }
        }
    }
    
    package func flushSynchronously() {
        Self.queue.sync {}
    }
    
}
