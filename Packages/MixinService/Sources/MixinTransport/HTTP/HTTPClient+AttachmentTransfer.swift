import Foundation
import os

public enum AttachmentTransferError: Error, Sendable, Equatable {
    case cancelled
    case invalidURL
    case notFound
    case httpStatus(Int)
    case transportFailed(code: Int, description: String)
    case streamFailed(String)
    case fileIOFailed(String)
}

extension HTTPClient {
    
    public nonisolated func uploadAttachment(
        to uploadURL: URL,
        bodyStream: sending InputStream,
        contentLength: Int,
        onProgress: @escaping @Sendable (Double) -> Void,
    ) async throws(AttachmentTransferError) {
        guard lease.isActive, !Task.isCancelled else {
            throw .cancelled
        }
        guard contentLength > 0 else {
            throw .streamFailed("Attachment content length must be positive")
        }
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "PUT"
        request.cachePolicy = .reloadIgnoringCacheData
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("\(contentLength)", forHTTPHeaderField: "Content-Length")
        request.setValue("public-read", forHTTPHeaderField: "x-amz-acl")
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.httpBodyStream = bodyStream
        
        let streamBox = StreamErrorBox(stream: bodyStream)
        let delegate = UploadTaskDelegate(
            expectedBytes: Int64(contentLength),
            onProgress: onProgress,
        )
        let session = URLSession(
            configuration: Self.sessionConfiguration(timeout: 30),
            delegate: delegate,
            delegateQueue: nil,
        )
        let task = session.dataTask(with: request)
        defer {
            session.finishTasksAndInvalidate()
        }
        
        do {
            let statusCode = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, any Error>) in
                    delegate.start(task: task, continuation: continuation)
                }
            } onCancel: {
                delegate.cancel()
            }
            if let streamError = streamBox.streamError {
                throw AttachmentTransferError.streamFailed(streamError.localizedDescription)
            }
            if statusCode == 404 {
                throw AttachmentTransferError.notFound
            }
            guard (200...299).contains(statusCode) else {
                throw AttachmentTransferError.httpStatus(statusCode)
            }
        } catch let error as AttachmentTransferError {
            throw error
        } catch {
            throw Self.mapTransferError(error)
        }
    }
    
    public nonisolated func downloadAttachment(
        from viewURL: URL,
        to outputStream: sending OutputStream,
        onProgress: @escaping @Sendable (Double) -> Void,
    ) async throws(AttachmentTransferError) {
        guard lease.isActive, !Task.isCancelled else {
            throw .cancelled
        }
        var request = URLRequest(url: viewURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringCacheData
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        
        let delegate = DownloadStreamDelegate(
            outputStream: outputStream,
            onProgress: onProgress,
        )
        let session = URLSession(
            configuration: Self.sessionConfiguration(timeout: 30),
            delegate: delegate,
            delegateQueue: nil,
        )
        let task = session.dataTask(with: request)
        defer {
            session.finishTasksAndInvalidate()
        }
        
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    delegate.start(task: task, continuation: continuation)
                }
            } onCancel: {
                delegate.cancel()
            }
        } catch let error as AttachmentTransferError {
            throw error
        } catch {
            throw Self.mapTransferError(error)
        }
    }
    
    public nonisolated func downloadFile(
        from url: URL,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (Double) -> Void,
    ) async throws(AttachmentTransferError) {
        guard lease.isActive, !Task.isCancelled else {
            throw .cancelled
        }
        let fileManager = FileManager.default
        let directoryURL = destinationURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        } catch {
            throw .fileIOFailed(error.localizedDescription)
        }
        let temporaryURL = directoryURL.appendingPathComponent(".\(UUID().uuidString).tmp", isDirectory: false)
        guard let outputStream = OutputStream(url: temporaryURL, append: false) else {
            throw .fileIOFailed("Unable to open temporary output stream at \(temporaryURL.path)")
        }
        do {
            try await downloadAttachment(
                from: url,
                to: outputStream,
                onProgress: onProgress,
            )
            do {
                if fileManager.fileExists(atPath: destinationURL.path) {
                    _ = try fileManager.replaceItemAt(destinationURL, withItemAt: temporaryURL)
                } else {
                    try fileManager.moveItem(at: temporaryURL, to: destinationURL)
                }
            } catch {
                try? fileManager.removeItem(at: temporaryURL)
                throw AttachmentTransferError.fileIOFailed(error.localizedDescription)
            }
        } catch let error as AttachmentTransferError {
            try? fileManager.removeItem(at: temporaryURL)
            throw error
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw Self.mapTransferError(error)
        }
    }
    
    private static func mapTransferError(_ error: any Error) -> AttachmentTransferError {
        if error is CancellationError {
            return .cancelled
        }
        if let transferError = error as? AttachmentTransferError {
            return transferError
        }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled {
                return .cancelled
            }
            return .transportFailed(
                code: urlError.code.rawValue,
                description: urlError.localizedDescription,
            )
        }
        let nsError = error as NSError
        return .transportFailed(
            code: nsError.code,
            description: error.localizedDescription,
        )
    }
    
}

private final class StreamErrorBox: @unchecked Sendable {
    
    private let stream: InputStream
    
    init(stream: InputStream) {
        self.stream = stream
    }
    
    var streamError: (any Error)? {
        stream.streamError
    }
    
}

private final class UploadTaskDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    
    private struct State {
        var task: URLSessionDataTask?
        var continuation: CheckedContinuation<Int, any Error>?
        var cancelled = false
    }
    
    private let expectedBytes: Int64
    private let onProgress: @Sendable (Double) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())
    
    init(
        expectedBytes: Int64,
        onProgress: @escaping @Sendable (Double) -> Void,
    ) {
        self.expectedBytes = expectedBytes
        self.onProgress = onProgress
    }
    
    func start(
        task: URLSessionDataTask,
        continuation: CheckedContinuation<Int, any Error>,
    ) {
        let shouldCancel: Bool = state.withLock { state in
            if state.cancelled {
                return true
            }
            state.task = task
            state.continuation = continuation
            return false
        }
        if shouldCancel {
            task.cancel()
            continuation.resume(throwing: AttachmentTransferError.cancelled)
        } else {
            task.resume()
        }
    }
    
    func cancel() {
        let task: URLSessionDataTask? = state.withLock { state in
            state.cancelled = true
            return state.task
        }
        task?.cancel()
    }
    
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64,
    ) {
        let denominator = totalBytesExpectedToSend > 0 ? totalBytesExpectedToSend : expectedBytes
        guard denominator > 0 else {
            return
        }
        let progress = min(1, max(0, Double(totalBytesSent) / Double(denominator)))
        onProgress(progress)
    }
    
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?,
    ) {
        let (continuation, cancelled): (CheckedContinuation<Int, any Error>?, Bool) = state.withLock { state in
            let cont = state.continuation
            state.continuation = nil
            state.task = nil
            return (cont, state.cancelled)
        }
        guard let continuation else {
            return
        }
        if cancelled {
            continuation.resume(throwing: AttachmentTransferError.cancelled)
            return
        }
        if let error {
            continuation.resume(throwing: error)
            return
        }
        guard let httpResponse = task.response as? HTTPURLResponse else {
            continuation.resume(
                throwing: AttachmentTransferError.transportFailed(
                    code: URLError.badServerResponse.rawValue,
                    description: "Expected HTTPURLResponse",
                ),
            )
            return
        }
        continuation.resume(returning: httpResponse.statusCode)
    }
    
}

private final class DownloadStreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    
    private struct State {
        var task: URLSessionDataTask?
        var continuation: CheckedContinuation<Void, any Error>?
        var cancelled = false
        var terminalError: AttachmentTransferError?
        var streamOpened = false
        var expectedBytes: Int64 = -1
        var receivedBytes: Int64 = 0
    }
    
    private let outputStream: OutputStream
    private let onProgress: @Sendable (Double) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())
    
    init(
        outputStream: OutputStream,
        onProgress: @escaping @Sendable (Double) -> Void,
    ) {
        self.outputStream = outputStream
        self.onProgress = onProgress
    }
    
    func start(
        task: URLSessionDataTask,
        continuation: CheckedContinuation<Void, any Error>,
    ) {
        let shouldCancel: Bool = state.withLock { state in
            if state.cancelled {
                return true
            }
            state.task = task
            state.continuation = continuation
            return false
        }
        if shouldCancel {
            task.cancel()
            continuation.resume(throwing: AttachmentTransferError.cancelled)
        } else {
            task.resume()
        }
    }
    
    func cancel() {
        let task: URLSessionDataTask? = state.withLock { state in
            state.cancelled = true
            return state.task
        }
        task?.cancel()
    }
    
    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void,
    ) {
        guard let httpResponse = response as? HTTPURLResponse else {
            state.withLock { state in
                state.terminalError = .transportFailed(
                    code: URLError.badServerResponse.rawValue,
                    description: "Expected HTTPURLResponse",
                )
            }
            completionHandler(.cancel)
            return
        }
        if httpResponse.statusCode == 404 {
            state.withLock { state in
                state.terminalError = .notFound
            }
            completionHandler(.cancel)
            return
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            state.withLock { state in
                state.terminalError = .httpStatus(httpResponse.statusCode)
            }
            completionHandler(.cancel)
            return
        }
        outputStream.open()
        if let streamError = outputStream.streamError {
            state.withLock { state in
                state.terminalError = .streamFailed(streamError.localizedDescription)
            }
            completionHandler(.cancel)
            return
        }
        state.withLock { state in
            state.streamOpened = true
            state.expectedBytes = response.expectedContentLength
        }
        completionHandler(.allow)
    }
    
    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data,
    ) {
        guard !data.isEmpty else {
            return
        }
        let shouldWrite: Bool = state.withLock { state in
            state.streamOpened && !state.cancelled && state.terminalError == nil
        }
        guard shouldWrite else {
            return
        }
        let writeError: AttachmentTransferError? = data.withUnsafeBytes { rawBuffer -> AttachmentTransferError? in
            guard let baseAddress = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                return nil
            }
            var offset = 0
            while offset < rawBuffer.count {
                let written = outputStream.write(
                    baseAddress.advanced(by: offset),
                    maxLength: rawBuffer.count - offset,
                )
                if written <= 0 {
                    let message = outputStream.streamError?.localizedDescription ?? "Failed writing downloaded attachment bytes"
                    return .streamFailed(message)
                }
                offset += written
            }
            return nil
        }
        if let writeError {
            let task: URLSessionDataTask? = state.withLock { state in
                if state.terminalError == nil {
                    state.terminalError = writeError
                }
                return state.task
            }
            task?.cancel()
            return
        }
        let progress: Double? = state.withLock { state in
            state.receivedBytes += Int64(data.count)
            guard state.expectedBytes > 0 else {
                return nil
            }
            return min(1, max(0, Double(state.receivedBytes) / Double(state.expectedBytes)))
        }
        if let progress {
            onProgress(progress)
        }
    }
    
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?,
    ) {
        let snapshot: (
            continuation: CheckedContinuation<Void, any Error>?,
            cancelled: Bool,
            terminalError: AttachmentTransferError?,
            streamOpened: Bool,
        ) = state.withLock { state in
            let result = (
                state.continuation,
                state.cancelled,
                state.terminalError,
                state.streamOpened,
            )
            state.continuation = nil
            state.task = nil
            return result
        }
        guard let continuation = snapshot.continuation else {
            return
        }
        if let terminalError = snapshot.terminalError {
            if snapshot.streamOpened {
                outputStream.close()
            }
            continuation.resume(throwing: terminalError)
            return
        }
        if snapshot.cancelled {
            if snapshot.streamOpened {
                outputStream.close()
            }
            continuation.resume(throwing: AttachmentTransferError.cancelled)
            return
        }
        if let error {
            if snapshot.streamOpened {
                outputStream.close()
            }
            continuation.resume(throwing: error)
            return
        }
        if snapshot.streamOpened {
            outputStream.close()
            if let streamError = outputStream.streamError {
                continuation.resume(throwing: AttachmentTransferError.streamFailed(streamError.localizedDescription))
                return
            }
        }
        continuation.resume(returning: ())
    }
    
}
