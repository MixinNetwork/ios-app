import UIKit
import AudioToolbox

@MainActor
final class Vibrator {
    
    private var isVibrating = false
    private var backgroundTaskIdentifier: UIBackgroundTaskIdentifier = .invalid
    
    private weak var timer: Timer?
    
    @inlinable nonisolated static func vibrateOnce() {
        AudioServicesPlaySystemSoundWithCompletion(kSystemSoundID_Vibrate, nil)
    }
    
    func start() {
        performStart()
    }
    
    func stop() {
        performStop()
    }
    
    private func performStart() {
        guard !isVibrating else {
            return
        }
        isVibrating = true
        backgroundTaskIdentifier = UIApplication.shared.beginBackgroundTask(withName: "Vibrator") { [weak self] in
            Task { @MainActor in
                self?.performStop()
            }
        }
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Self.vibrateOnce()
        }
        timer.fire()
        self.timer = timer
    }
    
    private func performStop() {
        guard isVibrating else {
            return
        }
        if backgroundTaskIdentifier != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskIdentifier)
        }
        backgroundTaskIdentifier = .invalid
        timer?.invalidate()
        isVibrating = false
    }
    
}
