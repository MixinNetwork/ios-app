import WebKit
import MixinClient

final class WebViewMessageHandler: NSObject, WKScriptMessageHandler {
    
    protocol Delegate: AnyObject {
        func webViewMessageHander(_ handler: WebViewMessageHandler, didReceiveMessage message: Message)
        func webViewMessageHander(_ handler: WebViewMessageHandler, allowsSignBotWith appID: String) -> Bool
        func webViewMessageHanderGetCurrentURL(_ handler: WebViewMessageHandler) -> URL?
    }
    
    enum Name: String, CaseIterable {
        case mixinContext = "MixinContext"
        case reloadTheme = "reloadTheme"
        case playlist = "playlist"
        case close = "close"
        case getTIPAddress = "getTipAddress"
        case tipSign = "tipSign"
        case getAssets = "getAssets"
        case web3Bridge = "_mw_"
        case signBotSignature = "signBotSignature"
        case openInBrowser = "openInBrowser"
    }
    
    enum Message {
        case reloadTheme
        case close
        case getTIPAddress(callback: String)
        case tipSign(callback: String)
        case getAssets(assetIDs: [String], callback: String)
        case web3Bridge([String: Any], host: String)
        case signBotSignature(callback: String)
        case openInBrowser(URL)
    }
    
    private enum AppSigningError: Error {
        case noSuchApp
        case unauthorizedResource
    }
    
    weak var delegate: Delegate?
    
    private let session: SignedInSession?
    
    convenience init(delegate: Delegate) {
        self.init(delegate: delegate, session: nil)
    }
    
    init(delegate: Delegate, session: SignedInSession?) {
        self.session = session
        self.delegate = delegate
        super.init()
    }
    
    deinit {
        MixinLogger.debug(category: "WebViewMessageHandler", message: "Deinited")
    }
    
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else {
            return
        }
        guard let handlerName = Name(rawValue: message.name) else {
            return
        }
        switch handlerName {
        case .mixinContext:
            break
        case .reloadTheme:
            delegate?.webViewMessageHander(self, didReceiveMessage: .reloadTheme)
        case .playlist:
            if let body = message.body as? [String] {
                let playlist = body.compactMap(PlaylistItem.init)
                if !playlist.isEmpty {
                    PlaylistManager.shared.play(index: 0, in: playlist, source: .remote)
                }
            }
        case .close:
            delegate?.webViewMessageHander(self, didReceiveMessage: .close)
        case .getTIPAddress:
            if let body = message.body as? [String], body.count == 2 {
                // let chainId = body[0]
                let callback = body[1]
                let address = "" // Empty address as rejection
                let result = "\(callback)('\(address)');"
                delegate?.webViewMessageHander(self, didReceiveMessage: .getTIPAddress(callback: result))
            }
        case .tipSign:
            if let body = message.body as? [String], body.count == 3 {
                // let chainId = body[0]
                // let message = body[1]
                let callback = body[2]
                let signature = "" // Empty signature as rejection
                let result = "\(callback)('\(signature)');"
                delegate?.webViewMessageHander(self, didReceiveMessage: .tipSign(callback: result))
            }
        case .getAssets:
            if let body = message.body as? [Any],
               body.count == 2,
               let assetIDs = body[0] as? [String],
               let callback = body[1] as? String
            {
                delegate?.webViewMessageHander(self, didReceiveMessage: .getAssets(assetIDs: assetIDs, callback: callback))
            }
        case .web3Bridge:
            let origin = message.frameInfo.securityOrigin
            let originProtocol = origin.protocol.lowercased()
            guard !origin.host.isEmpty, ["http", "https"].contains(originProtocol) else {
                return
            }
            let body: [String: Any]
            if let string = message.body as? String,
               let data = string.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data, options: []),
               let dict = object as? [String: Any]
            {
                body = dict
            } else if let object = message.body as? [String: Any] {
                body = object
            } else {
                return
            }
            delegate?.webViewMessageHander(self, didReceiveMessage: .web3Bridge(body, host: origin.host))
        case .signBotSignature:
            guard
                let messageBody = message.body as? [Any],
                messageBody.count >= 6,
                let appID = messageBody[0] as? String,
                let reloadPublicKey = messageBody[1] as? Bool,
                let method = messageBody[2] as? String,
                let path = messageBody[3] as? String,
                let body = messageBody[4] as? String,
                let callback = messageBody[5] as? String,
                let delegate
            else {
                return
            }
            let failureCallback = "\(callback)([]);"
            guard
                let session,
                let url = delegate.webViewMessageHanderGetCurrentURL(self),
                delegate.webViewMessageHander(self, allowsSignBotWith: appID)
            else {
                delegate.webViewMessageHander(self, didReceiveMessage: .signBotSignature(callback: failureCallback))
                return
            }
            Task { @MainActor [weak delegate] in
                do {
                    guard let app = try await session.client.webApp(id: appID, matching: url) else {
                        throw AppSigningError.noSuchApp
                    }
                    guard app.resourcePatterns(accepts: url) else {
                        throw AppSigningError.unauthorizedResource
                    }
                    guard delegate?.webViewMessageHanderGetCurrentURL(self) == url,
                          delegate?.webViewMessageHander(self, allowsSignBotWith: appID) == true
                    else {
                        return
                    }
                    let signature = try await session.botSigner.sign(
                        appID: appID,
                        reloadPublicKey: reloadPublicKey,
                        method: method,
                        path: path,
                        body: body.data(using: .utf8),
                    )
                    guard delegate?.webViewMessageHanderGetCurrentURL(self) == url else {
                        return
                    }
                    let result = "\(callback)('\(signature.timestamp)', '\(signature.signature)');"
                    delegate?.webViewMessageHander(self, didReceiveMessage: .signBotSignature(callback: result))
                } catch {
                    if delegate?.webViewMessageHanderGetCurrentURL(self) == url {
                        delegate?.webViewMessageHander(self, didReceiveMessage: .signBotSignature(callback: failureCallback))
                    }
                }
            }
        case .openInBrowser:
            guard let urlString = message.body as? String,
                  let url = Self.openInBrowserURL(from: urlString)
            else {
                return
            }
            delegate?.webViewMessageHander(self, didReceiveMessage: .openInBrowser(url))
        }
    }

}

extension WebViewMessageHandler {

    static func openInBrowserURL(from value: String) -> URL? {
        let urlString = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlString.isEmpty,
              !["undefined", "null"].contains(urlString.lowercased())
        else {
            return nil
        }

        guard let url = URL(string: urlString),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false
        else {
            return nil
        }
        return url
    }

}
