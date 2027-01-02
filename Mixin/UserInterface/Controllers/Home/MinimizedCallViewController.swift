import UIKit
import MixinClient

class MinimizedCallViewController: HomeOverlayViewController {
    
    @IBOutlet weak var imageView: UIImageView!
    @IBOutlet weak var statusLabel: UILabel!
    
    weak var callPresenter: CallPresenter?
    
    weak var call: Call? {
        didSet {
            let center = NotificationCenter.default
            if let old = oldValue {
                center.removeObserver(self,
                                      name: Call.stateDidChangeNotification,
                                      object: old)
            }
            if let call = call {
                center.addObserver(self,
                                   selector: #selector(callStateDidChange(_:)),
                                   name: Call.stateDidChangeNotification,
                                   object: call)
            }
            loadViewIfNeeded()
            updateUI(call: call)
        }
    }
    
    private weak var timer: Timer?
    
    deinit {
        timer?.invalidate()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
    }
    
    func setViewHidden(_ hidden: Bool) {
        view.alpha = hidden ? 0 : 1
    }
    
    @IBAction func maximizeAction(_ sender: Any) {
        callPresenter?.setInterfaceMinimized(false, animated: true, completion: nil)
    }
    
    @objc private func callStateDidChange(_ notification: Notification) {
        updateUI(call: call)
    }
    
    private func beginUpdatingDuration() {
        guard timer == nil else {
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            Task { @MainActor [weak self] in
                guard let self else {
                    timer.invalidate()
                    return
                }
                if let call = self.call {
                    self.statusLabel.text = call.briefLocalizedState
                }
                self.updateViewSize()
                self.panningController.stickViewToEdgeIfNotPanning(animated: true)
            }
        }
    }
    
    private func endUpdatingDuration() {
        timer?.invalidate()
    }
    
    private func updateUI(call: Call?) {
        defer {
            updateViewSize()
            panningController.stickViewToEdgeIfNotPanning(animated: true)
        }
        guard let call = call else {
            endUpdatingDuration()
            statusLabel.text = nil
            setViewHidden(true)
            callPresenter?.client.logs.call.warning(category: "MinimizedCallViewController", message: "Update label without a call")
            return
        }
        statusLabel.text = call.briefLocalizedState
        if call.state == .connected {
            beginUpdatingDuration()
            imageView.image = call.isMuted ? R.image.call.ic_minimized_call_muted() : R.image.call.ic_minimized_call_encrypted()
        } else {
            endUpdatingDuration()
        }
    }
    
}
