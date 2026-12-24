import Foundation
import AVFoundation
import CallKit
import WebRTC

@MainActor
final class GeneralAdapter {
    
    private let callObserver = CXCallObserver()
    private let ringtonePlayer = RingtonePlayer()
    
    private unowned let service: CallService
    
    private var displayAwakeningToken: DisplayAwakener.Token?
    
    init(service: CallService) {
        self.service = service
    }
    
    func invalidate() {
        ringtonePlayer.stop()
        if let token = displayAwakeningToken {
            DisplayAwakener.shared.release(token: token)
            displayAwakeningToken = nil
        }
    }
    
}

extension GeneralAdapter: CallAdapter {
    
    func requestStartCall(_ call: Call, completion: @escaping Call.Completion) {
        let hasOtherCall = service.activeCall != nil
            || service.calls.keys.contains { $0 != call.uuid }
        guard !hasOtherCall && callObserver.calls.isEmpty else {
            completion(CallError.busy)
            return
        }
        completion(nil)
        service.performStartCall(uuid: call.uuid) { [weak service] error in
            guard error == nil else {
                return
            }
            RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
                let audioSession = RTCAudioSession.sharedInstance()
                try? audioSession.setActive(true)
                let avSession = audioSession.session
                DispatchQueue.main.async {
                    service?.audioSessionDidActivated(avSession)
                }
            }
        }
    }
    
    func requestAnswerCall(_ call: Call, completion: @escaping Call.Completion) {
        ringtonePlayer.stop()
        if let token = displayAwakeningToken {
            DisplayAwakener.shared.release(token: token)
            displayAwakeningToken = nil
        }
        completion(nil)
        service.performAnswerCall(uuid: call.uuid) { _ in }
    }
    
    func requestEndCall(_ call: Call, completion: @escaping Call.Completion) {
        ringtonePlayer.stop()
        if let token = displayAwakeningToken {
            DisplayAwakener.shared.release(token: token)
            displayAwakeningToken = nil
        }
        completion(nil)
        service.performEndCall(uuid: call.uuid) { _ in }
    }
    
    func requestSetMute(_ call: Call, muted: Bool, completion: @escaping Call.Completion) {
        let error = service.performSetMute(uuid: call.uuid, muted: muted)
        completion(error)
    }
    
    func reportNewIncomingCall(_ call: Call, completion: @escaping Call.Completion) {
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] isGranted in
            DispatchQueue.main.async {
                guard let self else {
                    completion(CallError.missingCall(uuid: call.uuid))
                    return
                }
                if isGranted {
                    if self.service.activeCall == nil && self.service.calls.count == 1 && self.service.calls[call.uuid] != nil {
                        self.ringtonePlayer.play(ringtone: .incoming)
                        if let sceneDelegate = UIApplication.shared.firstWindowScene?.delegate as? SceneDelegate {
                            sceneDelegate.galleryWindow?.galleryViewController.dismiss(
                                transitionViewInitialOffsetY: 0,
                                completion: nil,
                            )
                        }
                        self.service.showCallingInterface(call: call, animated: true)
                        self.displayAwakeningToken = DisplayAwakener.shared.retain()
                        completion(nil)
                    } else {
                        completion(CallError.busy)
                    }
                } else {
                    if UIApplication.shared.applicationState == .active {
                        self.service.alert(error: CallError.microphonePermissionDenied)
                    } else {
                        if let peerCall = call as? PeerCall {
                            NotificationManager.shared.requestDeclinedCallNotification(
                                username: peerCall.remoteUsername,
                                messageId: peerCall.uuidString,
                            )
                        } else if call is GroupCall {
                            NotificationManager.shared.requestDeclinedGroupCallNotification(
                                localizedName: call.localizedName,
                                messageId: call.uuidString,
                            )
                        }
                    }
                    completion(CallError.microphonePermissionDenied)
                }
            }
        }
    }
    
    func reportCall(_ call: Call, callerNameUpdatedWith name: String) {
        
    }
    
    func reportOutgoingCallStartedConnecting(_ call: Call) {
        
    }
    
    func reportOutgoingCallConnected(_ call: Call) {
        
    }
    
    func reportCall(_ call: Call, endedByReason reason: Call.EndedReason, side: Call.EndedSide) {
        ringtonePlayer.stop()
        if let token = displayAwakeningToken {
            DisplayAwakener.shared.release(token: token)
            displayAwakeningToken = nil
        }
    }
    
}
