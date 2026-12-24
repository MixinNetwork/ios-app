import Foundation
import Network
import MixinFoundation

class LocalNetworkAuthorization: NSObject {
    
    private let logger: MixinLogger
    
    private var browser: NWBrowser?
    private var netService: NetService?
    private var completion: ((Bool) -> Void)?
    
    init(logger: MixinLogger) {
        self.logger = logger
        super.init()
    }
    
    public func requestAuthorization(completion: @escaping (Bool) -> Void) {
        logger.info(category: "LocalNetworkAuthorization", message: "RequestAuthorization")
        assert(self.completion == nil && self.browser == nil && self.netService == nil, "Previous request is still pending")
        self.completion = completion
        
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        
        let browser = NWBrowser(for: .bonjour(type: "_bonjour._tcp", domain: nil), using: parameters)
        browser.stateUpdateHandler = { [logger] newState in
            switch newState {
            case .failed(let error):
                logger.info(category: "LocalNetworkAuthorization", message: "Browser failed: \(error)")
            case .ready, .cancelled:
                break
            case .waiting:
                logger.info(category: "LocalNetworkAuthorization", message: "Denied")
                self.completion?(false)
                self.tearDown()
            default:
                break
            }
        }
        self.browser = browser
        
        let netService = NetService(domain: "local.", type: "_lnp._tcp.", name: "LocalNetworkAuthorization", port: 39393)
        netService.delegate = self
        self.netService = netService
        
        browser.start(queue: .main)
        netService.publish()
    }
    
    private func tearDown() {
        browser?.cancel()
        browser = nil
        netService?.stop()
        netService = nil
        completion = nil
    }
    
}

extension LocalNetworkAuthorization: NetServiceDelegate {
    
    func netServiceDidPublish(_ sender: NetService) {
        logger.info(category: "LocalNetworkAuthorization", message: "Granted")
        completion?(true)
        tearDown()
    }
    
}
