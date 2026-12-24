import UIKit
import MixinClient

final class ClockSkewViewController: UIViewController, CheckSessionEnvironmentChild {
    
    @IBOutlet weak var continueButton: RoundedButton!
    @IBOutlet weak var tipsLabel: UILabel!
    
    private let client: MixinClient
    
    init(client: MixinClient) {
        self.client = client
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        client.logs.general.info(category: "ClockSkew", message: "View did load")
    }
    
    @IBAction func continueAction(_ sender: Any) {
        guard !continueButton.isBusy else {
            return
        }
        let logger = client.logs.general
        continueButton.isBusy = true
        Task {
            defer {
                continueButton.isBusy = false
            }
            do {
                try await client.resumeFromClockSkew()
                logger.info(category: "ClockSkew", message: "Clock fixed")
                sessionEnvironmentChecker?.check(pin: nil)
            } catch HTTPClient.HTTPClientError.clockSkewDetected {
                logger.error(category: "ClockSkew", message: "Still skewed")
                tipsLabel.layer.addShakeAnimation()
            } catch {
                logger.error(category: "ClockSkew", message: "\(error)")
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
}
