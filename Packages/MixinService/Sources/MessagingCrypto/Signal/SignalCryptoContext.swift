import Foundation
import MixinFoundation
import MixinStorage
import libsignal_protocol_c

final class SignalCryptoContext: @unchecked Sendable {
    
    final class CallbackBridge {
        
        let store: SignalKeyStore
        let globalContext: OpaquePointer
        var isSendingIdentityCheck = false
        var lastStorageError: StorageError?
        
        init(store: SignalKeyStore, globalContext: OpaquePointer) {
            self.store = store
            self.globalContext = globalContext
        }
        
    }
    
    // libsignal passes the same user data to the locking and logging callbacks.
    private final class GlobalUserData {
        
        let lock = NSRecursiveLock()
        let logger: MixinLogger
        
        init(logger: MixinLogger) {
            self.logger = logger
        }
        
    }
    
    let globalContext: OpaquePointer
    let storeContext: OpaquePointer
    let store: SignalKeyStore
    
    private let globalUserData: GlobalUserData
    private let bridge: CallbackBridge
    
    init(store: SignalKeyStore, logger: MixinLogger) throws(SignalProtocolError) {
        let globalUserData = GlobalUserData(logger: logger)
        
        var rawGlobalContext: OpaquePointer?
        var status = signal_context_create(
            &rawGlobalContext,
            Unmanaged.passUnretained(globalUserData).toOpaque(),
        )
        guard status == SG_SUCCESS, let globalContext = rawGlobalContext else {
            throw SignalProtocolError(code: status)
        }
        
        status = signal_context_set_locking_functions(
            globalContext,
            Self.lockCallback,
            Self.unlockCallback,
        )
        guard status == SG_SUCCESS else {
            signal_context_destroy(globalContext)
            throw SignalProtocolError(code: status)
        }
        
        status = signal_context_set_log_function(globalContext, Self.logCallback)
        guard status == SG_SUCCESS else {
            signal_context_destroy(globalContext)
            throw SignalProtocolError(code: status)
        }
        
        var cryptoProvider = Self.makeCryptoProvider()
        status = signal_context_set_crypto_provider(globalContext, &cryptoProvider)
        guard status == SG_SUCCESS else {
            signal_context_destroy(globalContext)
            throw SignalProtocolError(code: status)
        }
        
        var rawStoreContext: OpaquePointer?
        status = signal_protocol_store_context_create(&rawStoreContext, globalContext)
        guard status == SG_SUCCESS, let storeContext = rawStoreContext else {
            signal_context_destroy(globalContext)
            throw SignalProtocolError(code: status)
        }
        
        let bridge = CallbackBridge(store: store, globalContext: globalContext)
        let storeUserData = Unmanaged.passUnretained(bridge).toOpaque()
        do throws(SignalProtocolError) {
            try Self.registerStores(in: storeContext, userData: storeUserData)
        } catch {
            signal_protocol_store_context_destroy(storeContext)
            signal_context_destroy(globalContext)
            throw error
        }
        
        self.globalUserData = globalUserData
        self.bridge = bridge
        self.store = store
        self.globalContext = globalContext
        self.storeContext = storeContext
    }
    
    deinit {
        signal_protocol_store_context_destroy(storeContext)
        signal_context_destroy(globalContext)
    }
    
    func setSendingIdentityCheck(_ enabled: Bool) {
        bridge.isSendingIdentityCheck = enabled
    }
    
    func checkStoreCall(_ operation: () -> Int32) throws(SignalProtocolError) {
        let previousError = bridge.lastStorageError
        bridge.lastStorageError = nil
        defer {
            bridge.lastStorageError = previousError
        }
        let status = operation()
        if let error = bridge.lastStorageError {
            throw .storageFailed(error)
        }
        guard status == SG_SUCCESS else {
            throw SignalProtocolError(code: status)
        }
    }
    
    // MARK: - Locking Callbacks
    
    private static let lockCallback: @convention(c) (UnsafeMutableRawPointer?) -> Void = { userData in
        guard let userData else {
            return
        }
        let globalUserData = Unmanaged<GlobalUserData>.fromOpaque(userData).takeUnretainedValue()
        globalUserData.lock.lock()
    }
    
    private static let unlockCallback: @convention(c) (UnsafeMutableRawPointer?) -> Void = { userData in
        guard let userData else {
            return
        }
        let globalUserData = Unmanaged<GlobalUserData>.fromOpaque(userData).takeUnretainedValue()
        globalUserData.lock.unlock()
    }
    
    // MARK: - Logging Callback
    
    private static let logCallback: @convention(c) (
        Int32,
        UnsafePointer<CChar>?,
        Int,
        UnsafeMutableRawPointer?,
    ) -> Void = { level, message, _, userData in
        guard let message, let userData else {
            return
        }
        let text = String(cString: message)
        var logger = Unmanaged<GlobalUserData>.fromOpaque(userData).takeUnretainedValue().logger
        // group_cipher_decrypt logs "No sender key for: <group ID>::<sender>::<device>"
        let missingSenderKeyPrefix = "No sender key for: "
        if text.hasPrefix(missingSenderKeyPrefix),
           let separator = text.range(of: "::")
        {
            let conversationID = text[..<separator.lowerBound].dropFirst(missingSenderKeyPrefix.count)
            logger = logger.withDomain(.conversation(id: String(conversationID)))
        }
        switch level {
        case SG_LOG_ERROR:
            logger.error(category: "Signal", message: text)
        case SG_LOG_WARNING:
            logger.warning(category: "Signal", message: text)
        default:
            logger.info(category: "Signal", message: text)
        }
    }
    
}
