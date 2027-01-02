import Foundation
import CryptoKit
import MixinClient
import MixinReporting

actor TIP {
    
    struct InterruptionContext: Sendable {
        
        enum Situation: Sendable {
            case pendingUpdate
            case pendingSign(_ failedSigners: [TIPSigner])
        }
        
        let action: Action
        let situation: Situation
        let accountTIPCounter: UInt64
        let maxNodeCounter: UInt64
        
#if DEBUG
        init(
            action: Action,
            situation: Situation,
            accountTIPCounter: UInt64,
            maxNodeCounter: UInt64,
        ) {
            self.action = action
            self.situation = situation
            self.accountTIPCounter = accountTIPCounter
            self.maxNodeCounter = maxNodeCounter
        }
#endif
        
        init(
            account: Account,
            situation: Situation,
            maxNodeCounter: UInt64,
        ) {
            if maxNodeCounter == 1 {
                if account.hasPIN {
                    self.action = .migrate
                } else {
                    self.action = .create
                }
            } else {
                self.action = .change
            }
            self.situation = situation
            self.accountTIPCounter = account.tipCounter
            self.maxNodeCounter = maxNodeCounter
        }
        
    }
    
    enum Action: Sendable {
        case create
        case change
        case migrate
    }
    
    enum Progress: Sendable {
        case creating
        case connecting
        case synchronizing(Float)
    }
    
    enum Error: Swift.Error, CustomNSError, Sendable {
        
        case operationInProgress
        case missingPINToken
        case unableToGenerateSecuredRandom
        case identitySeedHash
        case incorrectPIN
        case missingSessionSecret
        case generateSTSeed
        case generateTIPPrivKey
        case hashAggSigToPrivSeed
        case noAccount
        case unableToHashTIPPrivKey
        case tipCounterExceedsNodeCounter
        case invalidCounterGroups
        case hashTIPPrivToPrivSeed
        case invalidUserID
        case missingAccountSalt
        case noSalt
        case invalidSecretSeed
        case invalidSize([String: String])
        case missingMnemonics
        case invalidAnonymousSalt
        #if DEBUG
        case mock
        #endif
        
        var errorUserInfo: [String: Any] {
            switch self {
            case let .invalidSize(sizes):
                sizes
            default:
                [:]
            }
        }
        
    }
    
    struct RegisterSafeError: Swift.Error, CustomNSError, Sendable {
        
        let underlying: any Swift.Error
        let step1: String
        let step2: String
        
        var errorUserInfo: [String: Any] {
            ["underlying": "\(underlying)", "step1": step1, "step2": step2]
        }
        
    }
    
    let client: MixinClient
    let config: TIPConfig
    
    private let logger: MixinLogger
    
    private(set) var isCounterChecked = false
    
    private var counterCheck: (
        account: Account?,
        task: Task<InterruptionContext?, any Swift.Error>,
        waiters: Set<UUID>,
    )?
    private var mutationGeneration: UInt64 = 0
    private var isMutatingPIN = false
    private var isLoadingTIPPriv = false
    
    init(
        client: MixinClient,
        config: TIPConfig,
    ) {
        self.client = client
        self.config = config
        self.logger = client.logs.tip
    }
    
    deinit {
        counterCheck?.task.cancel()
    }
    
}

extension TIP {
    
    @discardableResult
    func createTIPPriv(
        pin: String,
        failedSigners: [TIPSigner],
        legacyPIN: String?,
        forRecover: Bool,
        progressHandler: (@MainActor @Sendable (Progress) -> Void)?,
    ) async throws -> Data {
        try await beginPINMutation()
        defer {
            isMutatingPIN = false
        }
        try Task.checkCancellation()
        
        let tipPriv = try await performCreateTIPPriv(
            pinData: Data(pin.utf8),
            failedSigners: failedSigners,
            legacyPIN: legacyPIN,
            forRecover: forRecover,
            progressHandler: progressHandler,
        )
        if !forRecover {
            isCounterChecked = true
        }
        return tipPriv
    }
    
    func updateTIPPriv(
        oldPIN: String,
        newPIN: String,
        isCounterBalanced: Bool,
        failedSigners: [TIPSigner],
        progressHandler: (@MainActor @Sendable (Progress) -> Void)?,
    ) async throws {
        try await beginPINMutation()
        defer {
            isMutatingPIN = false
        }
        try Task.checkCancellation()
        
        logger.info(category: "TIP", message: "Update priv with failedSigners: \(failedSigners.map(\.index))")
        let oldPINData = Data(oldPIN.utf8)
        let newPINData = Data(newPIN.utf8)
        
        await progressHandler?(.creating)
        let ephemeralSeed = try await ephemeralSeed()
        logger.info(category: "TIP", message: "Ephemeral seed ready")
        
        // 1. Change PIN, requires assignee
        // 2. Change PIN interrupted, failure in some of the nodes, requires assignee
        // 3. Change PIN interrupted, all node succeed, does not requires assignee
        let identityPriv: Data
        let watcher: Data
        let assigneePriv: Data?
        if !isCounterBalanced && failedSigners.isEmpty {
            (identityPriv, watcher) = try await TIPIdentityManager.identityPair(
                pinData: newPINData,
                client: client,
                logger: logger,
            )
            logger.info(category: "TIP", message: "Identity pair ready")
            assigneePriv = nil
            logger.info(category: "TIP", message: "No assigneePriv needed")
        } else {
            (identityPriv, watcher) = try await TIPIdentityManager.identityPair(
                pinData: oldPINData,
                client: client,
                logger: logger,
            )
            logger.info(category: "TIP", message: "Identity pair ready")
            assigneePriv = try await TIPIdentityManager.identityPair(
                pinData: newPINData,
                client: client,
                logger: logger,
            ).priv
            logger.info(category: "TIP", message: "assigneePriv ready")
        }
        
        await progressHandler?(.connecting)
        let (aggSig, _) = try await TIPNode.sign(
            client: client,
            config: config,
            logger: logger,
            identityPriv: identityPriv,
            ephemeral: ephemeralSeed,
            watcher: watcher,
            assigneePriv: assigneePriv,
            failedSigners: failedSigners,
            forRecover: false,
            progressHandler: progressHandler,
        )
        logger.info(category: "TIP", message: "aggSig ready")
        let tipPriv: Data
        do {
            tipPriv = try SHA3.sha3_256(aggSig)
        } catch {
            throw Error.hashAggSigToPrivSeed
        }
        let aesKey = try await generateAESKey(pinData: newPINData)
        logger.info(category: "TIP", message: "AES key ready")
        let privateKey = try Ed25519PrivateKey(rawRepresentation: tipPriv)
        let pub = privateKey.publicKey.rawRepresentation
        let accountBeforeUpdate = await client.account
        let accountCounter = accountBeforeUpdate.tipCounter
        let body = try TIPBody.verify(timestamp: accountCounter)
        let oldEncryptedPIN = try await encryptTIPPIN(tipPriv: tipPriv, body: body)
        let nextCounterBytes = withUnsafeBytes(of: (accountCounter + 1).bigEndian) { Data($0) }
        let newEncryptPIN = try await encryptPIN(code: pub + nextCounterBytes)
        
        let pinTokenEncryptedSalt: (old: String, new: String)?
        let encryptedSaltToSave: Data?
        if accountBeforeUpdate.hasSafe {
            let newSaltKey = try saltAESKey(pin: newPINData, tipPriv: tipPriv)
            if accountBeforeUpdate.isAnonymous {
                logger.info(category: "TIP", message: "Update for anonymous user")
                guard let accountSalt = accountBeforeUpdate.salt else {
                    throw Error.missingAccountSalt
                }
                let placeholdingSalt = Data(count: MixinMnemonics.EntropyCount.default.rawValue)
                let newEncryptedPlaceholdingSalt = try AESCBCCryptor.encrypt(placeholdingSalt, key: newSaltKey)
                let newPinTokenEncryptedSalt = try await client.encryptWithPINToken(newEncryptedPlaceholdingSalt)
                pinTokenEncryptedSalt = (
                    old: accountSalt,
                    new: newPinTokenEncryptedSalt.base64RawURLEncodedString(),
                )
                encryptedSaltToSave = newEncryptedPlaceholdingSalt
            } else {
                logger.info(category: "TIP", message: "Update for phone user")
                
                // Always fetch the salt from the server because the local cache may be outdated
                try await client.secrets { store in
                    try store.removeData(for: .tipEncryptedSalt)
                }
                
                let oldEncryptedSalt = try await custodialEncryptedSalt()
                let oldSaltKey = try saltAESKey(pin: oldPINData, tipPriv: tipPriv)
                let salt = try AESCBCCryptor.decrypt(ivPrefixedCiphertext: oldEncryptedSalt, key: oldSaltKey)
                let newEncryptedSalt = try AESCBCCryptor.encrypt(salt, key: newSaltKey)
                let oldPinTokenSalt = try await client.encryptWithPINToken(oldEncryptedSalt)
                let newPinTokenSalt = try await client.encryptWithPINToken(newEncryptedSalt)
                pinTokenEncryptedSalt = (
                    old: oldPinTokenSalt.base64RawURLEncodedString(),
                    new: newPinTokenSalt.base64RawURLEncodedString(),
                )
                encryptedSaltToSave = newEncryptedSalt
            }
        } else {
            logger.info(category: "TIP", message: "Account not registered to safe")
            pinTokenEncryptedSalt = nil
            encryptedSaltToSave = nil
        }
        
        let request = PINRequest(
            pin: newEncryptPIN,
            oldPIN: oldEncryptedPIN,
            salt: pinTokenEncryptedSalt?.new,
            oldSalt: pinTokenEncryptedSalt?.old,
            timestamp: nil,
        )
        try await client.secrets { store in
            try store.removeData(for: .tipEncryptedPrivateKey)
            try store.removeData(for: .tipEncryptedSalt)
        }
        logger.info(category: "TIP", message: "TIP Priv/Salt is removed")
#if DEBUG
        try await MainActor.run {
            if TIPDiagnostic.failPINUpdateServerSideOnce {
                TIPDiagnostic.failPINUpdateServerSideOnce = false
                throw Error.mock
            }
        }
#endif
        logger.info(category: "TIP", message: "Will update PIN")
        let account = try await client.http.updatePIN(request: request)
#if DEBUG
        try await MainActor.run {
            if TIPDiagnostic.failPINUpdateClientSideOnce {
                TIPDiagnostic.failPINUpdateClientSideOnce = false
                throw Error.mock
            }
            if TIPDiagnostic.crashAfterUpdatePIN {
                abort()
            }
        }
#endif
        try await client.updateAccount(account)
        logger.info(category: "TIP", message: "Local account is updated with tip_counter: \(account.tipCounter)")
        let encryptedTIPPriv = try encryptTIPPriv(pinData: newPINData, tipPriv: tipPriv, aesKey: aesKey)
        try await client.secrets { store in
            try store.setData(encryptedTIPPriv, for: .tipEncryptedPrivateKey)
            if let encryptedSaltToSave {
                try store.setData(encryptedSaltToSave, for: .tipEncryptedSalt)
            } else {
                try store.removeData(for: .tipEncryptedSalt)
            }
        }
        isCounterChecked = true
        logger.info(category: "TIP", message: "TIP Priv and encrypted salt(\(encryptedSaltToSave == nil)) are saved")
    }
    
}

// MARK: - Counter checks
extension TIP {
    
    func checkCounter(
        with freshAccount: Account?,
        timeoutInterval: TimeInterval,
    ) async throws -> InterruptionContext? {
        guard !isMutatingPIN else {
            throw Error.operationInProgress
        }
        let generation = mutationGeneration
        if let counterCheck {
            let checkedAccount = counterCheck.account
            guard checkedAccount?.userID == freshAccount?.userID,
                  checkedAccount?.sessionID == freshAccount?.sessionID,
                  checkedAccount?.tipKey == freshAccount?.tipKey,
                  checkedAccount?.tipCounter == freshAccount?.tipCounter,
                  checkedAccount?.hasPIN == freshAccount?.hasPIN
            else {
                throw Error.operationInProgress
            }
            let context = try await waitForCounterCheck(counterCheck.task)
            try Task.checkCancellation()
            guard mutationGeneration == generation else {
                throw Error.operationInProgress
            }
            return context
        }
        let task = Task<InterruptionContext?, any Swift.Error> {
            let account: Account
            if let freshAccount {
                logger.info(category: "TIP", message: "Check counter with provided account")
                account = freshAccount
            } else {
                logger.info(category: "TIP", message: "Reloading account")
                account = try await client.refreshAccount()
                logger.info(category: "TIP", message: "Check counter with newest account")
            }
            let watcher = try await TIPIdentityManager.watcher(client: client)
            logger.info(category: "TIP", message: "Watcher ready")
#if DEBUG
            try await MainActor.run {
                if TIPDiagnostic.failCounterWatchOnce {
                    TIPDiagnostic.failCounterWatchOnce = false
                    throw Error.mock
                }
            }
#endif
            let counters = try await TIPNode.watch(
                client: client,
                config: config,
                logger: logger,
                watcher: watcher,
                timeoutInterval: timeoutInterval,
            )
            guard !counters.isEmpty, counters.count == config.signers.count else {
                logger.warning(
                    category: "TIP",
                    message: "Watch count: \(counters.count), node count: \(config.signers.count)",
                )
                throw Error.invalidCounterGroups
            }
            logger.info(category: "TIP", message: "Counters ready")
            let groups = Dictionary(grouping: counters, by: \.value)
            if groups.count == 1 {
                let nodeCounter = counters[0].value
                if nodeCounter == account.tipCounter {
                    return nil
                } else if nodeCounter < account.tipCounter {
                    throw Error.tipCounterExceedsNodeCounter
                } else {
                    return InterruptionContext(
                        account: account,
                        situation: .pendingUpdate,
                        maxNodeCounter: nodeCounter,
                    )
                }
            } else if groups.count == 2,
                      let maxCounter = groups.keys.max(),
                      let minCounter = groups.keys.min(),
                      let failedNodes = groups[minCounter]
            {
                return InterruptionContext(
                    account: account,
                    situation: .pendingSign(failedNodes.map(\.signer)),
                    maxNodeCounter: maxCounter,
                )
            } else {
                throw Error.invalidCounterGroups
            }
        }
        counterCheck = (freshAccount, task, [])
        defer {
            if counterCheck?.task == task {
                counterCheck = nil
            }
        }
        let context = try await waitForCounterCheck(task)
        try Task.checkCancellation()
        guard mutationGeneration == generation else {
            throw Error.operationInProgress
        }
        isCounterChecked = (context == nil)
        return context
    }
    
    private func waitForCounterCheck(
        _ task: Task<InterruptionContext?, any Swift.Error>,
    ) async throws -> InterruptionContext? {
        let id = UUID()
        counterCheck?.waiters.insert(id)
        defer {
            removeCounterWaiter(id)
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { await self.removeCounterWaiter(id) }
        }
    }
    
    private func removeCounterWaiter(_ id: UUID) {
        guard counterCheck?.waiters.remove(id) != nil, counterCheck?.waiters.isEmpty == true else {
            return
        }
        counterCheck?.task.cancel()
    }
    
}

// MARK: - Safe registration
extension TIP {
    
    func registerToSafeIfNeeded(
        account providedAccount: Account?,
        pin: String,
    ) async throws -> Account? {
        try await beginPINMutation()
        defer {
            isMutatingPIN = false
        }
        try Task.checkCancellation()
        
        logger.info(category: "TIP", message: "Register to safe")
        let account: Account
        if let providedAccount {
            account = providedAccount
        } else {
            account = try await client.refreshAccount()
        }
        guard !account.hasSafe else {
            logger.info(category: "TIP", message: "Already safe")
            return nil
        }
        let pinData = Data(pin.utf8)
        let userIDData = Data(account.userID.utf8)
        let userIDHash: Data
        do {
            userIDHash = try SHA3.sha3_256(userIDData)
        } catch {
            throw Error.invalidUserID
        }
        
        var step1 = "PIN: \(pin.count)"
        var step2 = ""
        do {
            let tipPriv = try await loadTIPPriv(pinData: pinData)
            step1 += ", TIP Priv: \(tipPriv.count)"
            
            let savedEntropy = try await client.secrets { store in
                try store.data(for: .mnemonics)
            }
            let mnemonics: MixinMnemonics
            if let entropy = savedEntropy {
                step1 += ", Using saved entropy"
                mnemonics = try MixinMnemonics(entropy: entropy)
            } else {
                if account.isAnonymous {
                    step1 += ", Missing entropy"
                    // No phone, no mnemonics, a wasted account
                    throw Error.missingMnemonics
                } else {
                    // Sign up with phone, generate a random entropy
                    step1 += ", Using random entropy"
                    mnemonics = try .random()
                    // Save mnemonics to keychain, in case of upcoming request failure
                    try await client.secrets { store in
                        try store.setData(mnemonics.entropy, for: .mnemonics)
                    }
                }
            }
            let masterKeySeed = try MasterKey.seed(from: mnemonics)
            let masterKey = try Ed25519PrivateKey(rawRepresentation: masterKeySeed)
            
            let salt = if account.isAnonymous {
                Data(count: MixinMnemonics.EntropyCount.default.rawValue)
            } else {
                mnemonics.entropy
            }
            let saltKey = try saltAESKey(pin: pinData, tipPriv: tipPriv)
            step1 += ", salt: \(salt.count), saltAESKey: \(saltKey.count)"
            
            let encryptedSalt = try AESCBCCryptor.encrypt(salt, key: saltKey)
            step1 += ", encryptedSalt: \(encryptedSalt.count)"
            
            let pinTokenEncryptedSalt = try await client.encryptWithPINToken(encryptedSalt)
            step1 += ", ptEncryptedSalt: \(pinTokenEncryptedSalt.count)"
            
            let spendSeed = try spendPriv(salt: mnemonics.entropy, tipPriv: tipPriv)
            step1 += ", spendSeed: \(spendSeed.count)"
            
            let keyPair = try Curve25519.Signing.PrivateKey(rawRepresentation: spendSeed)
            step2 += "KeyPair Ready"
            
            let pkHex = keyPair.publicKey.rawRepresentation.hexEncodedString()
            step2 = ", pkHex: \(pkHex.count)"
            
            let registerSignature = try keyPair.signature(for: userIDHash)
            step2 += ", signature: \(registerSignature.count)"
            
            let body = try TIPBody.registerSequencer(userID: account.userID, publicKey: pkHex)
            let encryptedPIN = try await encryptTIPPIN(tipPriv: tipPriv, body: body)
            step2 += ", pin ready"
            
            try await client.secrets { store in
                try store.setData(encryptedSalt, for: .tipEncryptedSalt)
            }
            logger.info(category: "TIP", message: "Encrypted salt is saved")
            
            let masterPublicKey = masterKey.publicKey.rawRepresentation.hexEncodedString()
            let masterSignature = try masterKey.signature(for: userIDData).hexEncodedString()
            let registeredAccount = try await client.http.registerSafe(
                publicKey: pkHex,
                signature: registerSignature.base64RawURLEncodedString(),
                pin: encryptedPIN,
                salt: pinTokenEncryptedSalt.base64RawURLEncodedString(),
                masterPublicKey: masterPublicKey,
                masterSignature: masterSignature,
            )
            let updatedAccount = try await client.updateAccount(registeredAccount)
            logger.info(category: "TIP", message: "Local account is updated with registration")
            if !updatedAccount.isAnonymous {
                try await client.secrets { store in
                    try store.removeData(for: .mnemonics)
                }
                logger.info(category: "TIP", message: "Mnemonics cleared from keychain")
            }
            return updatedAccount
        } catch {
            logger.error(category: "TIP", message: "Error: \(error), step1: \(step1), step2: \(step2)")
            let registerError = RegisterSafeError(underlying: error, step1: step1, step2: step2)
            ErrorReporting.report(error: registerError)
            throw error
        }
    }
    
}

// MARK: - Spending and PIN verification
extension TIP {
    
    func spendPriv(pin: String) async throws -> Data {
        let pinData = Data(pin.utf8)
        let tipPriv = try await getOrRecoverTIPPriv(pinData: pinData)
        let salt = try await salt(pinData: pinData, tipPriv: tipPriv)
        return try spendPriv(salt: salt, tipPriv: tipPriv)
    }
    
    func salt(pin: String) async throws -> Data {
        let pinData = Data(pin.utf8)
        let tipPriv = try await getOrRecoverTIPPriv(pinData: pinData)
        return try await salt(pinData: pinData, tipPriv: tipPriv)
    }
    
    func encryptedSalt(pin: String) async throws -> Data {
        let pinData = Data(pin.utf8)
        return try await encryptedSalt(pinData: pinData)
    }
    
    // This function is used to retrieve the custodial salt
    // For accounts with phone number added, calling it will return the actual value
    // For mnemonic-based accounts, calling it will return the placeholder
    func custodialSalt(pin: String) async throws -> Data {
        let pinData = Data(pin.utf8)
        return try await custodialSalt(pinData: pinData)
    }
    
    func pinTokenEncryptedSaltForPhoneVerification(pin: String) async throws -> String {
        let pinData = Data(pin.utf8)
        let account = await client.account
        if account.isAnonymous {
            let salt = try await custodialSalt(pinData: pinData)
            let isSaltLegal = salt.allSatisfy { byte in
                byte == 0x00
            }
            guard isSaltLegal else {
                throw Error.invalidAnonymousSalt
            }
        }
        let encryptedSalt = try await encryptedSalt(pinData: pinData)
        let pinTokenEncryptedSalt = try await client.encryptWithPINToken(encryptedSalt)
        return pinTokenEncryptedSalt.base64RawURLEncodedString()
    }
    
    func verifyPIN(_ pin: String) async throws {
        try await encrypt(pin: pin, body: .verify) { [client] encryptedPIN, timestamp in
            try await client.http.verifyPIN(encryptedPIN: encryptedPIN, timestamp: timestamp)
        }
    }
    
    func encrypt<Result: Sendable>(
        pin: String,
        body: TIPBody,
        _ operation: @Sendable (_ encryptedPIN: String, _ timestamp: UInt64) async throws -> Result,
    ) async throws -> Result {
        let encryptedPIN = try await encryptTIPPIN(pin: pin, body: body)
        return try await operation(encryptedPIN, body.timestamp)
    }
    
    func encryptTIPPIN(
        pin: String,
        body: TIPBody,
    ) async throws -> String {
        let pinData = Data(pin.utf8)
        let tipPriv = try await getOrRecoverTIPPriv(pinData: pinData)
        return try await encryptTIPPIN(tipPriv: tipPriv, body: body)
    }
    
}

// MARK: - PIN changes and private key recovery
extension TIP {
    
    // PIN flows are mutually exclusive in the app. A background counter check can still overlap.
    private func beginPINMutation() async throws {
        guard !isMutatingPIN, !isLoadingTIPPriv else {
            throw Error.operationInProgress
        }
        isMutatingPIN = true
        mutationGeneration &+= 1
        if let task = counterCheck?.task {
            counterCheck = nil
            task.cancel()
            _ = await task.result
        }
    }
    
    private func performCreateTIPPriv(
        pinData: Data,
        failedSigners: [TIPSigner],
        legacyPIN: String?,
        forRecover: Bool,
        progressHandler: (@MainActor @Sendable (Progress) -> Void)?,
    ) async throws -> Data {
        logger.info(
            category: "TIP",
            message: "createTIPPriv with failedSigners: \(failedSigners.map(\.index)), legacyPIN: \(legacyPIN != nil), forRecover: \(forRecover)",
        )
        await progressHandler?(.creating)
        let ephemeralSeed = try await ephemeralSeed()
        logger.info(category: "TIP", message: "Ephemeral seed ready")
        let (identityPriv, watcher) = try await TIPIdentityManager.identityPair(
            pinData: pinData,
            client: client,
            logger: logger,
        )
        logger.info(category: "TIP", message: "Identity pair ready")
        
        await progressHandler?(.connecting)
        let (aggSig, _) = try await TIPNode.sign(
            client: client,
            config: config,
            logger: logger,
            identityPriv: identityPriv,
            ephemeral: ephemeralSeed,
            watcher: watcher,
            assigneePriv: nil,
            failedSigners: failedSigners,
            forRecover: false,
            progressHandler: progressHandler,
        )
        logger.info(category: "TIP", message: "aggSig ready")
        let tipPriv: Data
        do {
            tipPriv = try SHA3.sha3_256(aggSig)
        } catch {
            throw Error.hashAggSigToPrivSeed
        }
        let priv = try Ed25519PrivateKey(rawRepresentation: tipPriv)
        let pub = priv.publicKey.rawRepresentation
        let localAccount = await client.account
        if let localPub = localAccount.tipKey, !localPub.isEmpty, pub != localPub {
            throw Error.incorrectPIN
        }
        
        let aesKey = try await generateAESKey(pinData: pinData)
        logger.info(category: "TIP", message: "AES key ready")
        if forRecover {
            logger.info(category: "TIP", message: "Recovering")
            let encryptedTIPPriv = try encryptTIPPriv(pinData: pinData, tipPriv: tipPriv, aesKey: aesKey)
            try await client.secrets { store in
                try store.setData(encryptedTIPPriv, for: .tipEncryptedPrivateKey)
            }
            logger.info(category: "TIP", message: "Saved TIP Priv: \(encryptedTIPPriv.count)")
            return tipPriv
        }
        
        let oldEncryptedPIN: String?
        if let legacyPIN {
            oldEncryptedPIN = try await encryptPIN(code: Data(legacyPIN.utf8))
        } else {
            oldEncryptedPIN = nil
        }
        let initialCounterBytes = withUnsafeBytes(of: UInt64(1).bigEndian) { Data($0) }
        let new = try await encryptPIN(code: pub + initialCounterBytes)
        let request = PINRequest(
            pin: new,
            oldPIN: oldEncryptedPIN,
            salt: nil,
            oldSalt: nil,
            timestamp: nil,
        )
#if DEBUG
        try await MainActor.run {
            if TIPDiagnostic.failPINUpdateServerSideOnce {
                TIPDiagnostic.failPINUpdateServerSideOnce = false
                throw Error.mock
            }
        }
#endif
        logger.info(category: "TIP", message: "Will update PIN")
        let account = try await client.http.updatePIN(request: request)
#if DEBUG
        try await MainActor.run {
            if TIPDiagnostic.failPINUpdateClientSideOnce {
                TIPDiagnostic.failPINUpdateClientSideOnce = false
                throw Error.mock
            }
            if TIPDiagnostic.crashAfterUpdatePIN {
                abort()
            }
        }
#endif
        try await client.updateAccount(account)
        logger.info(category: "TIP", message: "Local account is updated with tip_counter: \(account.tipCounter)")
        
        let encryptedTIPPriv = try encryptTIPPriv(pinData: pinData, tipPriv: tipPriv, aesKey: aesKey)
        try await client.secrets { store in
            try store.setData(encryptedTIPPriv, for: .tipEncryptedPrivateKey)
        }
        logger.info(category: "TIP", message: "TIP Priv is saved: \(encryptedTIPPriv.count)")
        return tipPriv
    }
    
    private func getOrRecoverTIPPriv(pinData: Data) async throws -> Data {
        // A cache miss rotates the server secret. Reject accidental reentry across awaits.
        guard !isMutatingPIN, !isLoadingTIPPriv else {
            throw Error.operationInProgress
        }
        isLoadingTIPPriv = true
        defer {
            isLoadingTIPPriv = false
        }
        return try await loadTIPPriv(pinData: pinData)
    }
    
    // Called under the private key read guard or during exclusive Safe registration.
    private func loadTIPPriv(pinData: Data) async throws -> Data {
        let savedTIPPriv = try await client.secrets { store in
            try store.data(for: .tipEncryptedPrivateKey)
        }
        if let savedTIPPriv {
            logger.info(category: "TIP", message: "Using saved priv: \(savedTIPPriv.count)")
            let body = try TIPBody.verify
            let (_, signature) = try await client.signTIPSecret(pin: pinData, message: body.data)
            let request = TIPSecretReadRequest(
                signature: signature.base64RawURLEncodedString(),
                timestamp: body.timestamp,
            )
            let response = try await client.http.readTIPSecret(request: request)
            guard !response.seedBase64.isEmpty,
                  let seed = Data(base64URLEncoded: response.seedBase64)
            else {
                try? await client.secrets { store in
                    try store.removeData(for: .tipEncryptedPrivateKey)
                }
                logger.warning(category: "TIP", message: "TIP Priv is removed due to invalid secret")
                throw Error.invalidSecretSeed
            }
            let aesKey = try await client.decryptWithPINToken(seed)
            logger.info(category: "TIP", message: "TIP Priv AES key ready: \(aesKey.count)")
            let tipPrivKey: Data
            do {
                tipPrivKey = try SHA3.sha3_256(aesKey + pinData)
            } catch {
                throw Error.unableToHashTIPPrivKey
            }
            let decrypted = try AESCBCCryptor.decrypt(ivPrefixedCiphertext: savedTIPPriv, key: tipPrivKey)
            switch decrypted.count {
            case 32:
                return decrypted
            case 64:
                // In history versions aggSig(64 bytes) was saved in Keychain instead of TIP Priv(32 bytes)
                // Migrate to TIP priv once found
                let tipPriv: Data
                do {
                    tipPriv = try SHA3.sha3_256(decrypted)
                } catch {
                    throw Error.hashAggSigToPrivSeed
                }
                let encrypted = try AESCBCCryptor.encrypt(tipPriv, key: tipPrivKey)
                try await client.secrets { store in
                    try store.setData(encrypted, for: .tipEncryptedPrivateKey)
                }
                logger.info(category: "TIP", message: "TIP Priv is migrated from: \(decrypted.count), to: \(tipPriv.count)")
                return tipPriv
            default:
                try await client.secrets { store in
                    try store.removeData(for: .tipEncryptedPrivateKey)
                }
                let sizeInfo = [
                    "keychain": "\(savedTIPPriv.count)",
                    "key": "\(tipPrivKey.count)",
                    "decrypted": "\(decrypted.count)",
                ]
                logger.error(category: "TIP", message: "Invalid size", metadata: sizeInfo)
                ErrorReporting.report(error: Error.invalidSize(sizeInfo))
            }
        }
        
        return try await performCreateTIPPriv(
            pinData: pinData,
            failedSigners: [],
            legacyPIN: nil,
            forRecover: true,
            progressHandler: nil,
        )
    }
    
}

// MARK: - Salt
extension TIP {
    
    private func encryptedSalt(pinData: Data) async throws -> Data {
        let savedMnemonics = try await client.secrets { store in
            try store.data(for: .mnemonics)
        }
        if let salt = savedMnemonics {
            let tipPriv = try await getOrRecoverTIPPriv(pinData: pinData)
            let key = try saltAESKey(pin: pinData, tipPriv: tipPriv)
            return try AESCBCCryptor.encrypt(salt, key: key)
        } else {
            let account = await client.account
            if account.isAnonymous {
                throw Error.noSalt
            } else {
                return try await custodialEncryptedSalt()
            }
        }
    }
    
    // Anonymous accounts store an encrypted placeholder on the server.
    func custodialEncryptedSalt() async throws -> Data {
        let cachedSalt = try await client.secrets { store in
            try store.data(for: .tipEncryptedSalt)
        }
        if let cachedSalt {
            logger.info(category: "TIP", message: "Using saved encrypted salt")
            return cachedSalt
        } else {
            let account = try await client.refreshAccount()
            guard let accountSalt = account.salt,
                  let pinTokenEncryptedSalt = Data(base64URLEncoded: accountSalt)
            else {
                throw Error.missingAccountSalt
            }
            let encryptedSalt = try await client.decryptWithPINToken(pinTokenEncryptedSalt)
            try await client.secrets { store in
                try store.setData(encryptedSalt, for: .tipEncryptedSalt)
            }
            logger.info(category: "TIP", message: "Encrypted salt is saved")
            return encryptedSalt
        }
    }
    
    private func custodialSalt(pinData: Data) async throws -> Data {
        let encryptedSalt = try await custodialEncryptedSalt()
        let tipPriv = try await getOrRecoverTIPPriv(pinData: pinData)
        let key = try saltAESKey(pin: pinData, tipPriv: tipPriv)
        return try AESCBCCryptor.decrypt(ivPrefixedCiphertext: encryptedSalt, key: key)
    }
    
    private func salt(
        pinData: Data,
        tipPriv: Data,
    ) async throws -> Data {
        let savedMnemonics = try await client.secrets { store in
            try store.data(for: .mnemonics)
        }
        if let salt = savedMnemonics {
            return salt
        } else {
            let account = await client.account
            if account.isAnonymous {
                throw Error.noSalt
            } else {
                let encryptedSalt = try await custodialEncryptedSalt()
                let key = try saltAESKey(pin: pinData, tipPriv: tipPriv)
                return try AESCBCCryptor.decrypt(ivPrefixedCiphertext: encryptedSalt, key: key)
            }
        }
    }
    
}

// MARK: - Encryption and key derivation
extension TIP {
    
    private func encryptPIN(code: Data) async throws -> String {
        let iterator = try await client.reservePINIterator()
        logger.info(category: "TIP", message: "Encrypt with it: \(iterator)")
        var pinData = code
        withUnsafeBytes(of: UInt64(Date().timeIntervalSince1970).littleEndian) { pinData.append(contentsOf: $0) }
        withUnsafeBytes(of: iterator.littleEndian) { pinData.append(contentsOf: $0) }
        let encrypted = try await client.encryptWithPINToken(pinData)
        return encrypted.base64RawURLEncodedString()
    }
    
    func encryptTIPPIN(
        tipPriv: Data,
        body: TIPBody,
    ) async throws -> String {
        let privateKey = try Ed25519PrivateKey(rawRepresentation: tipPriv)
        let signature = try privateKey.signature(for: body.data)
        return try await encryptPIN(code: signature)
    }
    
    private func ephemeralSeed() async throws -> Data {
        let cachedSeed = try await client.secrets { store in
            try store.data(for: .tipEphemeralSeed)
        }
        if let cachedSeed {
            logger.info(category: "TIP", message: "Using saved ephemeral")
            return cachedSeed
        } else {
            let deviceID = client.deviceID
            let ephemerals = try await client.http.tipEphemerals()
            if let newest = ephemerals.max(by: { $0.createdAt < $1.createdAt }),
               let decoded = Data(base64URLEncoded: newest.seed)
            {
                let seed = try await client.decryptWithPINToken(decoded)
                try await client.http.updateTIPEphemeral(
                    deviceID: deviceID,
                    base64URLEncoded: newest.seed,
                )
                try await client.secrets { store in
                    try store.setData(seed, for: .tipEphemeralSeed)
                }
                logger.info(category: "TIP", message: "Using retrieved ephemeral")
                return seed
            } else if let seed = try? SecureRandom.bytes(count: 32) {
                let encrypted = try await client.encryptWithPINToken(seed)
                let encoded = encrypted.base64RawURLEncodedString()
                try await client.http.updateTIPEphemeral(
                    deviceID: deviceID,
                    base64URLEncoded: encoded,
                )
                try await client.secrets { store in
                    try store.setData(seed, for: .tipEphemeralSeed)
                }
                logger.info(category: "TIP", message: "Using updated ephemeral")
                return seed
            } else {
                throw Error.unableToGenerateSecuredRandom
            }
        }
    }
    
    private func encryptTIPPriv(
        pinData: Data,
        tipPriv: Data,
        aesKey: Data,
    ) throws -> Data {
        let key: Data
        do {
            key = try SHA3.sha3_256(aesKey + pinData)
        } catch {
            throw Error.generateTIPPrivKey
        }
        return try AESCBCCryptor.encrypt(tipPriv, key: key)
    }
    
    private func generateAESKey(pinData: Data) async throws -> Data {
        guard let key = try? SecureRandom.bytes(count: 32) else {
            throw Error.unableToGenerateSecuredRandom
        }
        let body = try TIPBody.verify
        let (stPub, signature) = try await client.signTIPSecret(pin: pinData, message: body.data)
        let seedBase64 = try await client.encryptWithPINToken(key).base64RawURLEncodedString()
        let secretBase64 = try await client.encryptWithPINToken(stPub).base64RawURLEncodedString()
        let request = TIPSecretUpdateRequest(
            seed: seedBase64,
            secret: secretBase64,
            signature: signature.base64RawURLEncodedString(),
            timestamp: body.timestamp,
        )
        try await client.http.updateTIPSecret(request: request)
        return key
    }
    
    private func spendPriv(
        salt: Data,
        tipPriv: Data,
    ) throws -> Data {
        try Argon2i.hash(password: tipPriv, salt: salt)
    }
    
    private func saltAESKey(
        pin: Data,
        tipPriv: Data,
    ) throws -> Data {
        try Argon2i.hash(password: pin, salt: tipPriv)
    }
    
}
