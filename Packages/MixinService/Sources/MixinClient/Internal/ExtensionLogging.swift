import Foundation

extension MixinLoggers {
    
    static func logLockContention(
        container: AppGroupContainer,
        profile: ProcessProfile,
        suiteName: String,
    ) async {
        // This snapshot can be stale. Use it only for routing this diagnostic, never for authentication.
        let defaults = AppGroupUserDefaults.open(suiteName: suiteName)
        let sink: FileLogSink?
        if let data = defaults.account.read(.serializedAccount),
           let account = try? JSONDecoder.default.decode(Account.self, from: data),
           !account.identityNumber.isEmpty,
           account.identityNumber.allSatisfy({ $0.isASCII && $0.isNumber }) {
            sink = FileLogSink(
                container: container,
                profile: profile,
                destination: .account(account.identityNumber),
            )
        } else {
            sink = nil
        }
        let logger = MixinLogger(domain: .general, fileLogSink: sink)
        logger.info(category: profile.rawValue, message: "Process lock busy")
        await sink?.flush()
    }
    
}
