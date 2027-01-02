import Foundation

final class PerpetualPositionLoader {
    
    let session: SignedInSession
    
    private let walletID: String
    
    private weak var timer: Timer?
    
    private var isRunning = false
    
    init(session: SignedInSession, walletID: String) {
        self.session = session
        self.walletID = walletID
    }
    
    deinit {
        timer?.invalidate()
    }
    
    func start() {
        assert(Thread.isMainThread)
        guard timer == nil else {
            return
        }
        isRunning = true
        let timer: Timer = .scheduledTimer(
            withTimeInterval: 3,
            repeats: true
        ) { [weak self] (timer) in
            if let self, self.isRunning {
                self.reload()
            } else {
                timer.invalidate()
            }
        }
        self.timer = timer
        reload()
    }
    
    func stop() {
        assert(Thread.isMainThread)
        isRunning = false
        timer?.invalidate()
        timer = nil
    }
    
    func reload() {
        Task { [session, walletID] in
            do {
                let positions = try await session.route.perps.positions(walletID: walletID)
                try Task.checkCancellation()
                try await session.perpsStore.positions.replace(positions: positions)
                try await Task.sleep(for: .seconds(3))
                session.managedTasks.submit(SyncPerpsOrdersTask(walletID: walletID))
            } catch {
                session.client.logs.reportWalletError(error, category: "PerpetualPositionLoader")
            }
        }
    }
    
}
