import Foundation
import MixinClient

extension MixinLoggers {
    
    func reportWalletError(_ error: any Error, category: String) {
        guard !MixinClientError.isLifecycleInterruption(error), !(error is CancellationError) else {
            return
        }
        general.error(category: category, message: String(describing: type(of: error)))
    }
    
}
