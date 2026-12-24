import Foundation
import AVFoundation
import CallKit
import WebRTC

@MainActor
final class CallKitAdapter {
    
    private unowned let service: CallService
    private let provider: CXProvider
    private let callController: CXCallController
    
    init(service: CallService, provider: CXProvider) {
        self.service = service
        self.provider = provider
        self.callController = CXCallController(queue: .main)
    }
    
    func reportDuplicateIncomingCall(_ call: Call, completion: @escaping () -> Void) {
        let update = makeCallUpdate(for: call)
        provider.reportNewIncomingCall(with: call.uuid, update: update) { _ in
            completion()
        }
    }
    
    func perform(startAction action: CXStartCallAction) {
        service.performStartCall(uuid: action.callUUID) { error in
            if error == nil {
                action.fulfill()
            } else {
                action.fail()
            }
        }
    }
    
    func perform(answerAction action: CXAnswerCallAction) {
        service.performAnswerCall(uuid: action.callUUID) { error in
            guard error == nil else {
                action.fail()
                return
            }
            // Speaker button is not working in system provided interface without this
            // See https://stackoverflow.com/a/48806266/4014369
            RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
                let session = RTCAudioSession.sharedInstance()
                session.lockForConfiguration()
                let config: RTCAudioSessionConfiguration = .webRTC()
                config.categoryOptions = [.allowBluetoothA2DP, .allowBluetoothHFP, .allowAirPlay]
                try? session.setConfiguration(config)
                session.unlockForConfiguration()
                action.fulfill()
            }
        }
    }
    
    func perform(endAction action: CXEndCallAction) {
        let isEndingActiveCall = service.activeCall?.uuid == action.callUUID
        service.performEndCall(uuid: action.callUUID) { error in
            guard error == nil else {
                action.fail()
                return
            }
            if isEndingActiveCall {
                // XXX: Alice and Bob are in a call, Carol calls Alice, Alice chooses to hang up the call
                // with Bob and pick the one with Carol, after the second call is connected, Alice will
                // hear nothing from Carol, but Carol can hear from Alice.
                // Disabling RTCAudioSession here resolves the audio routing issue.
                RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
                    RTCAudioSession.sharedInstance().isAudioEnabled = false
                    action.fulfill()
                }
            } else {
                action.fulfill()
            }
        }
    }
    
    func perform(setMutedAction action: CXSetMutedCallAction) {
        let error = service.performSetMute(uuid: action.callUUID, muted: action.isMuted)
        if error == nil {
            action.fulfill()
        } else {
            action.fail()
        }
    }
    
    private func makeCallUpdate(for call: Call) -> CXCallUpdate {
        let update = CXCallUpdate()
        update.remoteHandle = call.cxHandle
        update.localizedCallerName = call.localizedName
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        update.hasVideo = false
        return update
    }
    
}

extension CallKitAdapter: CallAdapter {
    
    func requestStartCall(_ call: Call, completion: @escaping Call.Completion) {
        let action = CXStartCallAction(call: call.uuid, handle: call.cxHandle)
        callController.requestTransaction(with: action) { error in
            Task { @MainActor in
                completion(error)
            }
        }
    }
    
    func requestAnswerCall(_ call: Call, completion: @escaping Call.Completion) {
        let action = CXAnswerCallAction(call: call.uuid)
        callController.requestTransaction(with: action) { error in
            Task { @MainActor in
                completion(error)
            }
        }
    }
    
    func requestEndCall(_ call: Call, completion: @escaping Call.Completion) {
        let action = CXEndCallAction(call: call.uuid)
        callController.requestTransaction(with: action) { error in
            Task { @MainActor in
                completion(error)
            }
        }
    }
    
    func requestSetMute(_ call: Call, muted: Bool, completion: @escaping Call.Completion) {
        let action = CXSetMutedCallAction(call: call.uuid, muted: muted)
        callController.requestTransaction(with: action) { error in
            Task { @MainActor in
                completion(error)
            }
        }
    }
    
    func reportNewIncomingCall(_ call: Call, completion: @escaping Call.Completion) {
        let update = makeCallUpdate(for: call)
        provider.reportNewIncomingCall(with: call.uuid, update: update) { error in
            // It's already ringing if a push of the same call has reported it with `reportDuplicateIncomingCall`
            let isAlreadyReported = (error as? CXErrorCodeIncomingCallError)?.code == .callUUIDAlreadyExists
            DispatchQueue.main.async {
                completion(isAlreadyReported ? nil : error)
            }
        }
    }
    
    func reportCall(_ call: Call, callerNameUpdatedWith name: String) {
        let update = CXCallUpdate()
        update.localizedCallerName = name
        provider.reportCall(with: call.uuid, updated: update)
    }
    
    func reportOutgoingCallStartedConnecting(_ call: Call) {
        provider.reportOutgoingCall(with: call.uuid, startedConnectingAt: nil)
    }
    
    func reportOutgoingCallConnected(_ call: Call) {
        provider.reportOutgoingCall(with: call.uuid, connectedAt: nil)
    }
    
    func reportCall(_ call: Call, endedByReason reason: Call.EndedReason, side: Call.EndedSide) {
        let cxReason: CXCallEndedReason
        switch reason {
        case .busy:
            switch side {
            case .local:
                assertionFailure("No way this is happening")
                return
            case .remote:
                cxReason = .remoteEnded
            }
        case .declined:
            switch side {
            case .local:
                return
            case .remote:
                cxReason = .remoteEnded
            }
        case .cancelled:
            cxReason = .unanswered
        case .ended:
            switch side {
            case .local:
                return
            case .remote:
                cxReason = .remoteEnded
            }
        case .failed:
            cxReason = .failed
        }
        provider.reportCall(with: call.uuid, endedAt: nil, reason: cxReason)
    }
    
}
