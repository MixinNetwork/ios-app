import UIKit
import MixinFoundation
import DeviceCheck
import MixinClient

final class SessionReporter {
    
    private let client: MixinClient
    private let interval: TimeInterval = 6 * .hour
    
    private var lastReportDate: Date?
    
    init(client: MixinClient) {
        self.client = client
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reportIfOutdated),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    @objc func reportIfOutdated() {
        DispatchQueue.main.async { [interval, client] in
            let isOutdated = if let date = self.lastReportDate {
                -date.timeIntervalSinceNow > interval
            } else {
                true
            }
            guard isOutdated else {
                return
            }
            self.lastReportDate = Date()
            DCDevice.current.generateToken { (data, error) in
                if let error {
                    client.logs.general.error(category: "SessionReporter", message: "\(error)")
                }
                guard let token = data?.base64EncodedString() else {
                    client.logs.general.error(category: "SessionReporter", message: "Missing data")
                    return
                }
                Task {
                    do {
                        _ = try await client.http.updateSession(
                            notificationToken: nil,
                            voipToken: nil,
                            deviceCheckToken: token,
                        )
                    } catch {
                        client.logs.general.error(category: "SessionReporter", message: "Update session: \(error)")
                    }
                }
            }
        }
    }
    
}
