import UIKit
import MixinClient

final class DatabaseUpgradeViewController: UIViewController, CheckSessionEnvironmentChild {
    
    private let session: SignedInSession
    private let sessionHost: AppSessionHost
    
    private var isUpgrading = false
    
    init(session: SignedInSession, sessionHost: AppSessionHost) {
        self.session = session
        self.sessionHost = sessionHost
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(upgrade),
            name: UIApplication.didBecomeActiveNotification,
            object: nil,
        )
        upgrade()
    }
    
    static func needsUpgrade(session: SignedInSession) async throws(MixinClientError) -> Bool {
        if try await session.client.needsDatabaseUpgrade() {
            return true
        }
        if try await session.web3Store.needsUpgrade() {
            return true
        }
        return try await session.perpsStore.needsUpgrade()
    }
    
    @objc private func upgrade() {
        guard UIApplication.shared.applicationState == .active, !isUpgrading else {
            return
        }
        session.client.logs.login.info(
            category: "DatabaseUpgrade",
            message: "Begin upgrade with app state: \(UIApplication.shared.applicationStateString)",
        )
        isUpgrading = true
        // Avoid flashing the view if the upgrade finishes quickly
        let minimumDisplayEnd: ContinuousClock.Instant = .now + .seconds(2)
        let keepAlive = session.client.acquireDatabaseUpgradeKeepAlive()
        Task { [weak self, session, sessionHost] in
            defer {
                keepAlive.release()
            }
            do {
                try await session.client.upgradeDatabases()
                guard sessionHost.signedInSession === session,
                      let lockManager = sessionHost.lockManager,
                      case let .held(leaseID) = lockManager.currentState
                else {
                    throw MixinClientError.lifecycleInterrupted
                }
                let defaults = session.client.userDefaults
                let user = defaults.user
                let localVersion = user[.localVersion]
                
                try await session.web3Store.upgrade()
                try await session.perpsStore.upgrade()
                if localVersion < 28 {
                    await Task.detached(priority: .userInitiated) {
                        guard lockManager.currentState == .held(leaseID: leaseID) else {
                            return
                        }
                        guard let container = try? AppGroupContainer.resolve(
                            groupIdentifier: MixinClientConfiguration.appGroupIdentifier,
                        ) else {
                            return
                        }
                        let cache = container.documentsURL.appendingPathComponent("Sticker/Lottie", isDirectory: true)
                        try? FileManager.default.removeItem(at: cache)
                    }.value
                }
                
                guard !Task.isCancelled,
                      sessionHost.signedInSession === session,
                      lockManager.currentState == .held(leaseID: leaseID)
                else {
                    throw MixinClientError.lifecycleInterrupted
                }
                
                if localVersion < 4 {
                    session.managedTasks.submit(RefreshAllTokensTask())
                }
                if localVersion < 18 {
                    user[.hasRecoverMedia] = true
                }
                if localVersion < 26 {
                    user[.isCircleSynchronized] = true
                }
                if localVersion < 27 {
                    // Intentionally dropped legacy logs. Those are too old and don't mean a lot
                }
                if localVersion < 30 {
                    session.stickers.refresh()
                }
                if localVersion < 31 {
                    // Intentionally dropped legacy device IDs. Not that important
                }
                if localVersion < 34, let offset = defaults.crypto[.statusOffset] {
                    // Legacy Date.nanosecond() counted the fractional second twice.
                    defaults.crypto[.statusOffset] = max(offset, Int64(NSEC_PER_SEC)) - Int64(NSEC_PER_SEC)
                }
                
                let build = Bundle.main.bundleVersion
                if user[.lastUpdateOrInstallVersion] != build {
                    user[.lastUpdateOrInstallDate] = Date()
                    user[.lastUpdateOrInstallVersion] = build
                }
                user[.needsRebuildDatabase] = false
                user[.localVersion] = AppGroupUserDefaults.User.currentVersion

                // The upgrade is done. Don't hold the background task just for display.
                keepAlive.release()
                try? await Task.sleep(until: minimumDisplayEnd, clock: .continuous)
                self?.sessionEnvironmentChecker?.check(pin: nil)
            } catch {
                session.client.logs.login.error(category: "DatabaseUpgrade", message: "Upgrade failed: \(error)")
                self?.isUpgrading = false
                if sessionHost.signedInSession === session, UIApplication.shared.applicationState == .active {
                    self?.sessionEnvironmentChecker?.reportFailure(error)
                }
            }
        }
    }
    
}
