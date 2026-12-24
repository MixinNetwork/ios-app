import MixinClient

extension MixinClient {
    
    /// Use for UI actions that only need to log failures. Keep user-facing error handling at the call site.
    @discardableResult
    nonisolated func runTaskIgnoringLifecycleInterruption(
        category: String,
        _ operation: @escaping @MainActor () async throws -> Void,
    ) -> Task<Void, Never> {
        Task { @MainActor [logs] in
            do {
                try await operation()
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    logs.general.error(category: category, message: String(describing: error))
                }
            }
        }
    }
    
}
