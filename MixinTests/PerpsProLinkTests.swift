import Foundation
import Testing
@testable import Mixin
@testable import MixinServices

struct PerpsProLinkTests {
    
    @Test func testPerpsProURLParsing() {
        let validMarketID = "11111111-1111-1111-1111-111111111111"
        let cases: [(String, String?)] = [
            ("https://mixin.one/trade?type=perps-pro", nil),
            ("mixin://mixin.one/trade?type=perps-pro", nil),
            ("https://mixin.one/trade?type=perps-pro&market=\(validMarketID)", validMarketID),
            ("https://mixin.one/trade?type=perps-pro&market=BTC", nil),
        ]
        for (raw, expectedMarketID) in cases {
            let url = URL(string: raw)!
            guard case let .trade(trade) = SafeURL(url: url) else {
                Issue.record("Expected SafeURL.trade for \(raw)")
                continue
            }
            guard case let .perpsPro(marketID) = trade.type else {
                Issue.record("Expected TradeURL.TradingType.perpsPro for \(raw)")
                continue
            }
            #expect(marketID == expectedMarketID)
        }
    }
    
    @Test func testExistingTradeURLParsingUnchanged() {
        let perpsHome = SafeURL(url: URL(string: "https://mixin.one/trade?type=perps")!)
        guard case let .trade(perpsHomeTrade) = perpsHome,
              case .trade(trading: .perpetualFutures, input: nil, output: nil) = perpsHomeTrade.type else {
            Issue.record("Expected perpetualFutures for type=perps")
            return
        }
        
        let perpsMarket = SafeURL(url: URL(string: "mixin://mixin.one/trade?type=perps&market=m1")!)
        guard case let .trade(perpsMarketTrade) = perpsMarket,
              case .perpsMarket(id: "m1") = perpsMarketTrade.type else {
            Issue.record("Expected perpsMarket for type=perps&market=m1")
            return
        }
        
        let perpsOpen = SafeURL(url: URL(string: "https://mixin.one/trade?type=perps&market=m1&action=open&side=long&leverage=5&margin=10")!)
        guard case let .trade(perpsOpenTrade) = perpsOpen,
              case let .perpsOpen(position) = perpsOpenTrade.type,
              position.marketID == "m1",
              position.side == .long,
              position.leverage == 5,
              position.margin == Decimal(10) else {
            Issue.record("Expected perpsOpen for type=perps&action=open")
            return
        }
        
        let perpsAddMargin = SafeURL(url: URL(string: "https://mixin.one/trade?type=perps&market=m1&action=add_margin&margin=10")!)
        guard case let .trade(perpsAddMarginTrade) = perpsAddMargin,
              case let .perpsAddMargin(marketID: "m1", value: value) = perpsAddMarginTrade.type,
              value == Decimal(10) else {
            Issue.record("Expected perpsAddMargin for type=perps&action=add_margin")
            return
        }
        
        let swap = SafeURL(url: URL(string: "https://mixin.one/trade?type=swap&input=in1&output=out1")!)
        guard case let .trade(swapTrade) = swap,
              case .trade(trading: .simpleSpot, input: "in1", output: "out1") = swapTrade.type else {
            Issue.record("Expected simpleSpot for type=swap")
            return
        }
        
        let limit = SafeURL(url: URL(string: "https://mixin.one/trade?type=limit")!)
        guard case let .trade(limitTrade) = limit,
              case .trade(trading: .advancedSpot, input: nil, output: nil) = limitTrade.type else {
            Issue.record("Expected advancedSpot for type=limit")
            return
        }
        
        let defaultTrade = SafeURL(url: URL(string: "https://mixin.one/trade")!)
        guard case let .trade(noTypeTrade) = defaultTrade,
              case .trade(trading: nil, input: nil, output: nil) = noTypeTrade.type else {
            Issue.record("Expected nil trading for trade without type")
            return
        }
    }
    
    @Test func testFirstClassicWalletQuery() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("perps-pro-link-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: url) }
        let db = try Web3Database(url: url)
        db.migrate()
        
        #expect(Web3WalletDAO.shared.firstClassicWallet(in: db) == nil)
        
        db.write { db in
            try db.execute(
                sql: """
                INSERT INTO wallets (wallet_id, category, name, created_at, updated_at) VALUES
                ('imported-1', 'imported_mnemonic', 'Imported', '2025-01-01T00:00:00Z', '2025-01-01T00:00:00Z'),
                ('classic-2', 'classic', 'Classic 2', '2025-01-03T00:00:00Z', '2025-01-03T00:00:00Z'),
                ('classic-1', 'classic', 'Classic 1', '2025-01-02T00:00:00Z', '2025-01-02T00:00:00Z')
                """
            )
        }
        
        let first = Web3WalletDAO.shared.firstClassicWallet(in: db)
        #expect(first?.walletID == "classic-1")
        #expect(first?.category.knownCase == .classic)
        
        db.write { db in
            try db.execute(sql: "DELETE FROM wallets WHERE category = 'classic'")
        }
        #expect(Web3WalletDAO.shared.firstClassicWallet(in: db) == nil)
    }
    
}
