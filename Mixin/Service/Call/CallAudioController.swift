import Foundation
import AVFoundation
import AudioToolbox
import WebRTC
import MixinClient

enum CallAudioOutput: Equatable, Sendable {
    case builtInReceiver
    case builtInSpeaker
    case other
}

@MainActor
final class CallAudioController: NSObject {
    
    var onAudioOutputChanged: (@MainActor () -> Void)?
    
    private(set) var audioOutput: CallAudioOutput = .builtInReceiver {
        didSet {
            if audioOutput != oldValue {
                onAudioOutputChanged?()
            }
        }
    }
    
    private let ringtonePlayer = RingtonePlayer()
    private let loggerProvider: @MainActor () -> MixinLogger
    
    private var displayAwakeningToken: DisplayAwakener.Token?
    
    init(loggerProvider: @escaping @MainActor () -> MixinLogger) {
        self.loggerProvider = loggerProvider
        super.init()
        RTCAudioSession.sharedInstance().add(self)
    }
    
    deinit {
        RTCAudioSession.sharedInstance().remove(self)
    }
    
    func setManualAudioEnabled(_ enabled: Bool) {
        RTCAudioSession.sharedInstance().useManualAudio = enabled
    }
    
    func activateAudioSession() {
        try? AudioSession.shared.activate(client: self)
    }
    
    func deactivateAudioSession() {
        ringtonePlayer.stop()
        releaseDisplayAwakening()
        try? AudioSession.shared.deactivate(client: self, notifyOthersOnDeactivation: false)
    }
    
    func playOutgoingRingtone() {
        ringtonePlayer.play(ringtone: .outgoing)
    }
    
    func playIncomingRingtone() {
        ringtonePlayer.play(ringtone: .incoming)
    }
    
    func stopRingtone() {
        ringtonePlayer.stop()
    }
    
    func vibrateOnce() {
        AudioServicesPlaySystemSoundWithCompletion(kSystemSoundID_Vibrate, nil)
    }
    
    func retainDisplayAwakening() {
        guard displayAwakeningToken == nil else {
            return
        }
        displayAwakeningToken = DisplayAwakener.shared.retain()
    }
    
    func releaseDisplayAwakening() {
        if let token = displayAwakeningToken {
            DisplayAwakener.shared.release(token: token)
            displayAwakeningToken = nil
        }
    }
    
    func handleProviderActivatedAudioSession(_ audioSession: AVAudioSession) {
        RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
            let session = RTCAudioSession.sharedInstance()
            session.audioSessionDidActivate(audioSession)
            session.isAudioEnabled = true
        }
    }
    
    func handleProviderDeactivatedAudioSession(_ audioSession: AVAudioSession) {
        RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
            let session = RTCAudioSession.sharedInstance()
            session.audioSessionDidDeactivate(audioSession)
            session.isAudioEnabled = false
        }
    }
    
    func activateInAppAudioSession() async {
        await withCheckedContinuation { continuation in
            RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
                let session = RTCAudioSession.sharedInstance()
                try? session.setActive(true)
                continuation.resume()
            }
        }
    }
    
    func configureForCallKitAnswer() async {
        // Speaker button is not working in system provided interface without this.
        // See https://stackoverflow.com/a/48806266/4014369
        await withCheckedContinuation { continuation in
            RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
                let session = RTCAudioSession.sharedInstance()
                session.lockForConfiguration()
                let config: RTCAudioSessionConfiguration = .webRTC()
                config.categoryOptions = [.allowBluetoothA2DP, .allowBluetoothHFP, .allowAirPlay]
                try? session.setConfiguration(config)
                session.unlockForConfiguration()
                continuation.resume()
            }
        }
    }
    
    func disableRTCAudioForCallSwap() async {
        // Disabling RTCAudioSession when ending the active call avoids a routing bug where
        // picking up a second call leaves local playback silent.
        await withCheckedContinuation { continuation in
            RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
                RTCAudioSession.sharedInstance().isAudioEnabled = false
                continuation.resume()
            }
        }
    }
    
    func setAudioOutput(_ output: CallAudioOutput) {
        let logger = loggerProvider()
        RTCDispatcher.dispatchAsync(on: .typeAudioSession) { [weak self] in
            let session = RTCAudioSession.sharedInstance()
            guard session.isActive else {
                return
            }
            session.lockForConfiguration()
            defer {
                session.unlockForConfiguration()
            }
            do {
                switch output {
                case .builtInReceiver, .other:
                    try session.overrideOutputAudioPort(.none)
                case .builtInSpeaker:
                    try session.overrideOutputAudioPort(.speaker)
                }
                Task { @MainActor [weak self] in
                    self?.audioOutput = output
                }
            } catch {
                logger.error(category: "CallAudioController", message: "RTCAudioSession failed to update config: \(error)")
            }
        }
    }
    
}

// MARK: - AudioSessionClient
extension CallAudioController: AudioSessionClient {
    
    nonisolated var priority: AudioSessionClientPriority {
        .voiceCall
    }
    
}

// MARK: - RTCAudioSessionDelegate
extension CallAudioController: RTCAudioSessionDelegate {
    
    nonisolated func audioSessionDidChangeRoute(
        _ session: RTCAudioSession,
        reason: AVAudioSession.RouteChangeReason,
        previousRoute: AVAudioSessionRouteDescription,
    ) {
        let currentPorts = session.currentRoute.outputs.map(\.portType)
        let newOutput: CallAudioOutput
        if currentPorts.contains(.builtInSpeaker) {
            newOutput = .builtInSpeaker
        } else if currentPorts.contains(.builtInReceiver) {
            newOutput = .builtInReceiver
        } else {
            newOutput = .other
        }
        Task { @MainActor [weak self] in
            self?.audioOutput = newOutput
        }
    }
    
}
