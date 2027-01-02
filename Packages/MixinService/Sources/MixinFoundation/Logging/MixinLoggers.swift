public struct MixinLoggers: Sendable {
    
    public let general: MixinLogger
    public let database: MixinLogger
    public let call: MixinLogger
    public let tip: MixinLogger
    public let web3: MixinLogger
    public let route: MixinLogger
    public let login: MixinLogger
    
    package init(fileLogSink: FileLogSink?) {
        self.general = MixinLogger(domain: .general, fileLogSink: fileLogSink)
        self.database = MixinLogger(domain: .database, fileLogSink: fileLogSink)
        self.call = MixinLogger(domain: .call, fileLogSink: fileLogSink)
        self.tip = MixinLogger(domain: .tip, fileLogSink: fileLogSink)
        self.web3 = MixinLogger(domain: .web3, fileLogSink: fileLogSink)
        self.route = MixinLogger(domain: .route, fileLogSink: fileLogSink)
        self.login = MixinLogger(domain: .login, fileLogSink: fileLogSink)
    }
    
    public func conversation(id: String) -> MixinLogger {
        general.withDomain(.conversation(id: id))
    }
    
}
