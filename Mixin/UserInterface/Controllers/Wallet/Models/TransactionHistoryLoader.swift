import UIKit
import MixinClient

@MainActor
final class TransactionHistoryLoader {
    
    @MainActor
    protocol Request {
        func load() async throws
    }
    
    private var requests: [Request] = []
    private var loader: Task<Void, Never>?
    
    func cancelRequests() {
        loader?.cancel()
        loader = nil
        requests.removeAll()
    }
    
    func enqueue(_ request: Request) {
        requests.append(request)
        guard loader == nil else {
            return
        }
        loader = Task { [weak self] in
            while !Task.isCancelled, let request = self?.requests.first {
                self?.requests.removeFirst()
                do {
                    do {
                        try await request.load()
                    } catch where MixinClientError.isLifecycleInterruption(error) && !Task.isCancelled {
                        // Interrupted by suspension. Reading again waits until the access is resumed.
                        try await request.load()
                    }
                } catch {
                    if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                        showAutoHiddenHud(style: .error, text: error.localizedDescription)
                    }
                }
            }
            if !Task.isCancelled {
                self?.loader = nil
            }
        }
    }
    
}
