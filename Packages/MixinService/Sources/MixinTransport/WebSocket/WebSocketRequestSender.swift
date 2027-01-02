import Foundation
import os

final class WebSocketRequestSender: Sendable {
    
    private typealias Response = Result<BlazeMessage, WebSocketClient.RequestError>
    
    private struct PendingRequest {
        let continuation: CheckedContinuation<Response, Never>
        let timeoutTask: Task<Void, Never>
        let sendTask: Task<Void, Never>
    }
    
    private struct State {
        var isClosed = false
        var pendingRequests: [String: PendingRequest] = [:]
    }
    
    private let state = OSAllocatedUnfairLock(initialState: State())
    
    deinit {
        close()
    }
    
    func request(
        _ request: BlazeMessage,
        timeout: Duration,
        send: @escaping @Sendable (Data) async throws -> Void,
    ) async throws(WebSocketClient.RequestError) -> BlazeMessage {
        // Always assign a fresh outer Blaze RPC ID per attempt so a late response from a
        // timed-out attempt cannot resolve a subsequent retry carrying the same payload.
        let requestID = UUID().uuidString.lowercased()
        var wireRequest = request
        wireRequest.id = requestID
        let frame: Data
        do throws(BlazeFramingError) {
            frame = try BlazeMessageFramer.encodeAndCompress(wireRequest)
        } catch {
            throw .framing(error)
        }
        
        let response = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Response, Never>) in
                let failure: WebSocketClient.RequestError? = state.withLock { state in
                    guard !state.isClosed else {
                        return .disconnected
                    }
                    // A task is marked as cancelled before `onCancel` is called. If it isn't yet,
                    // `onCancel` will find the pending request.
                    guard !Task.isCancelled else {
                        return .cancelled
                    }
                    state.pendingRequests[requestID] = PendingRequest(
                        continuation: continuation,
                        timeoutTask: Task { [weak self] in
                            do {
                                try await Task.sleep(for: timeout)
                            } catch {
                                return
                            }
                            self?.finish(requestID: requestID, with: .failure(.timedOut))
                        },
                        sendTask: Task { [weak self] in
                            guard !Task.isCancelled else {
                                return
                            }
                            do {
                                try await send(frame)
                            } catch is CancellationError {
                                self?.finish(requestID: requestID, with: .failure(.cancelled))
                            } catch let error as URLError where error.code == .cancelled {
                                self?.finish(requestID: requestID, with: .failure(.disconnected))
                            } catch {
                                self?.finish(
                                    requestID: requestID,
                                    with: .failure(.sendFailed(error.localizedDescription)),
                                )
                            }
                        },
                    )
                    return nil
                }
                if let failure {
                    continuation.resume(returning: .failure(failure))
                }
            }
        } onCancel: {
            finish(requestID: requestID, with: .failure(.cancelled))
        }
        return try response.get()
    }
    
    /// Resolves any pending request matching `message.id`.
    /// Returns `true` if a pending request was matched and resolved.
    @discardableResult
    func resolve(with message: BlazeMessage) -> Bool {
        if let error = message.error {
            finish(requestID: message.id, with: .failure(.response(error)))
        } else {
            finish(requestID: message.id, with: .success(message))
        }
    }
    
    /// Permanently closes this sender for its connection and fails all pending and future requests.
    func close() {
        let requestIDs = state.withLock { state in
            state.isClosed = true
            return Array(state.pendingRequests.keys)
        }
        for requestID in requestIDs {
            finish(requestID: requestID, with: .failure(.disconnected))
        }
    }
    
    @discardableResult
    private func finish(requestID: String, with response: Response) -> Bool {
        let pending = state.withLock { state in
            state.pendingRequests.removeValue(forKey: requestID)
        }
        guard let pending else {
            return false
        }
        pending.timeoutTask.cancel()
        pending.sendTask.cancel()
        pending.continuation.resume(returning: response)
        return true
    }
    
}
