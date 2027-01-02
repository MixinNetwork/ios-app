import Foundation
import GRDB
import MixinClient

struct ReloadMarketAlertsTask: WalletTask {
    
    let key = "ReloadMarketAlerts"
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        let alerts = try await session.route.markets.alerts()
        guard !alerts.isEmpty else {
            return
        }
        let ids = Set(alerts.map(\.coinID))
        let missing = try await client.read { db in
            let query: SQL = "SELECT coin_id FROM markets WHERE coin_id IN \(ids)"
            let saved = try String.fetchSet(db, SQLRequest<String>(literal: query))
            return ids.subtracting(saved)
        }
        if !missing.isEmpty {
            let markets = try await session.route.markets.markets(ids: Array(missing))
            let records = try markets.map {
                try UserStore.MarketRecord(record: $0, coinID: $0.coinID, assetIDs: $0.assetIDs ?? [])
            }
            try Task.checkCancellation()
            try await client.saveMarkets(records, list: .other, createdAt: Date().rfc3339String())
        }
        try Task.checkCancellation()
        try await client.write { db in
            try db.execute(sql: "DELETE FROM market_alerts")
            for alert in alerts {
                try alert.save(db)
            }
        }
        await MainActor.run {
            NotificationCenter.default.post(name: MarketAlertDAO.didChangeNotification, object: client)
        }
    }
    
}
