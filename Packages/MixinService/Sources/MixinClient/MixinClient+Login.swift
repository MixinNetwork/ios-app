import Foundation

extension MixinClient {
    
    /// Runs before the WebSocket starts. Only mark a step complete on its original lease.
    public func prepareSignalForLogin() async throws {
        let runtime = try await waitForActiveRuntime()
        let defaults = runtime.userDefaults
        let signal = runtime.storage.signalStore
        let users = runtime.storage.userStore
        try Task.checkCancellation()
        try runtime.lease.validate()
        if !defaults.crypto[.isPrekeyLoaded] {
            let registrationID = defaults.signal[.registrationID]
            let publicKey = defaults.signal[.publicKey]
            let privateKey = defaults.signal[.privateKey]
            guard registrationID > 0, publicKey.count == 33, privateKey.count == 32 else {
                throw SignalProtocolError.missingLocalIdentity
            }
            let identity = SignalIdentity(
                address: SignalKeyStore.localIdentityAddress,
                registrationID: Int(registrationID),
                publicKey: publicKey,
                privateKey: privateKey,
                nextPreKeyID: nil,
                timestamp: Date().timeIntervalSince1970,
            )
            try await signal.identities.save(identity)
            let keys = try await runtime.signalEngine.generateAndStoreSignalKeys(
                in: signal,
                userDefaults: defaults,
            )
            try await runtime.http.signalKeys(keys)
            try Task.checkCancellation()
            try runtime.lease.validate()
            defaults.crypto[.isPrekeyLoaded] = true
        }
        if !defaults.crypto[.isSessionSynchronized] {
            defaults.account[.extensionSession] = nil
            try await users.jobs.deleteSessionJobs()
            let sessions = try await signal.sessions.fetchAll().filter { $0.device == 1 }
            let remote: [UserSessionResponse]
            do {
                remote = try await runtime.http.fetchSignalSessions(userIDs: sessions.map(\.address))
            } catch {
                logs.login.error(category: "SignalLoading", message: "Sync session failed: \(error)")
                throw error
            }
            try Task.checkCancellation()
            try runtime.lease.validate()
            var mobileIDs: [String: String] = [:]
            for session in remote where session.platform == "Android" || session.platform == "iOS" {
                mobileIDs[session.userID] = session.sessionID
            }
            if !mobileIDs.isEmpty {
                let devices = mobileIDs.mapValues { SignalProtocolEngine.convertSessionIDToDeviceID($0) }
                for session in sessions {
                    guard let device = devices[session.address] else {
                        continue
                    }
                    try await signal.sessions.save(SignalSession(
                        address: session.address,
                        device: device,
                        record: session.record,
                        timestamp: session.timestamp,
                    ))
                }
                for key in try await signal.senderKeys.fetchAll() where key.senderID.hasSuffix(":1") {
                    let userID = String(key.senderID.dropLast(2))
                    guard let device = devices[userID] else {
                        continue
                    }
                    try await signal.senderKeys.save(SignalSenderKey(
                        groupID: key.groupID,
                        senderID: "\(userID):\(device)",
                        record: key.record,
                    ))
                }
                try await users.participantSessions.restoreMobileSessions(mobileIDs)
            }
            try Task.checkCancellation()
            try runtime.lease.validate()
            defaults.crypto[.isSessionSynchronized] = true
        }
    }
    
}
