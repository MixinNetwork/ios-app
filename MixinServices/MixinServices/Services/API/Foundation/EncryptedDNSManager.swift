import UIKit
import Network

// Makes the whole app resolve names with Google's DNS, or Cloudflare's, over HTTPS, as the Android app does with its
// DNS servers. The system never falls back to its own DNS while an encrypted one is required: every request of
// the app would fail. So a server is only used after it answered on the current network.
public final class EncryptedDNSManager {
    
    private struct Server {
        let name: String
        let host: String
        let addresses: [NWEndpoint]
        
        init(name: String, host: String, addresses: [NWEndpoint.Host]) {
            self.name = name
            self.host = host
            self.addresses = addresses.map { .hostPort(host: $0, port: .https) }
        }
    }
    
    public static let shared = EncryptedDNSManager()
    
    private let servers = [
        Server(name: "Google", host: "dns.google", addresses: ["8.8.8.8", "8.8.4.4"]),
        Server(name: "Cloudflare", host: "cloudflare-dns.com", addresses: ["1.1.1.1", "1.0.0.1"]),
    ]
    private let probeTimeout: TimeInterval = 5
    private let queue = DispatchQueue(label: "one.mixin.services.EncryptedDNSManager")
    private let monitor = NWPathMonitor()
    
    private var path: NWPath?
    private var probe: NWConnection?
    private var isEnabled = false
    
    private init() {}
    
    public func start() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(applicationWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, path != self.path else {
                return
            }
            self.path = path
            self.reload()
        }
        monitor.start(queue: queue)
    }
    
    @objc private func applicationWillEnterForeground() {
        queue.async(execute: reload)
    }
    
    private func reload() {
        probe?.cancel()
        probe = nil
        if isEnabled {
            isEnabled = false
            NWParameters.PrivacyContext.default.requireEncryptedNameResolution(false, fallbackResolver: nil)
        }
        guard let path, path.status == .satisfied else {
            return
        }
        // On a VPN the names may only resolve, or be routed, with its own DNS. An IPv6-only network needs its DNS to
        // reach IPv4 servers.
        let isVPN = path.usesInterfaceType(.other)
        let isIPv6Only = path.supportsIPv6 && !path.supportsIPv4
        guard !isVPN, !isIPv6Only else {
            Logger.general.info(category: "EncryptedDNS", message: "Using the system's, VPN: \(isVPN), IPv6 only: \(isIPv6Only)")
            return
        }
        probe(servers[...])
    }
    
    private func probe(_ candidates: ArraySlice<Server>) {
        guard let server = candidates.first else {
            Logger.general.info(category: "EncryptedDNS", message: "No server answers, using the system's")
            return
        }
        // Asks the server itself, as the system will: at its address, by its name. A connection with a privacy context
        // of its own cannot tell, as it may be answered from a cache.
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, server.host)
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
        let connection = NWConnection(to: server.addresses[0], using: NWParameters(tls: tls))
        probe = connection
        
        let finish = { [weak self, weak connection] (answered: Bool) in
            guard let self, let connection, self.probe === connection else {
                return
            }
            self.probe = nil
            connection.cancel()
            if answered {
                self.isEnabled = true
                NWParameters.PrivacyContext.default.requireEncryptedNameResolution(
                    true,
                    fallbackResolver: .https(URL(string: "https://\(server.host)/dns-query")!, serverAddresses: server.addresses)
                )
                Logger.general.info(category: "EncryptedDNS", message: "Using \(server.name)")
            } else {
                self.probe(candidates.dropFirst())
            }
        }
        connection.stateUpdateHandler = { [weak connection] state in
            switch state {
            case .ready:
                // The query of RFC 8484's example, for www.example.com.
                let request = "GET /dns-query?dns=AAABAAABAAAAAAAAA3d3dwdleGFtcGxlA2NvbQAAAQAB HTTP/1.1\r\n"
                    + "Host: \(server.host)\r\nAccept: application/dns-message\r\nConnection: close\r\n\r\n"
                let success = Data("HTTP/1.1 200".utf8)
                connection?.send(content: Data(request.utf8), completion: .idempotent)
                connection?.receive(minimumIncompleteLength: success.count, maximumLength: 4096) { data, _, _, _ in
                    finish(data?.starts(with: success) ?? false)
                }
            case .waiting, .failed:
                finish(false)
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + probeTimeout) {
            finish(false)
        }
    }
    
}
