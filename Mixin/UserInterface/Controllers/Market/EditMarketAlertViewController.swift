import UIKit
import MixinClient
import MixinFoundation

final class EditMarketAlertViewController: AddMarketAlertViewController {
    
    private let alert: MarketAlert
    
    override var initialInput: String? {
        if let decimalValue = Decimal(string: alert.value, locale: .enUSPOSIX) {
            let value = switch alertType.valueType {
            case .absolute:
                decimalValue
            case .percentage:
                decimalValue * 100
            }
            return formatter.string(decimal: value)
        } else {
            return nil
        }
    }
    
    init(
        session: SignedInSession,
        coin: MarketAlertCoin,
        alert: MarketAlert,
    ) {
        self.alert = alert
        super.init(
            session: session,
            coin: coin,
            type: alert.type,
            frequency: alert.frequency,
            reportingSource: nil,
        )
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.edit_alert()
        addAlertButton.setTitle(R.string.localizable.edit_alert(), for: .normal)
    }
    
    override func addAlert(_ sender: Any) {
        guard let decimalInputValue else {
            return
        }
        let requestValue = switch alertType.valueType {
        case .absolute:
            decimalInputValue
        case .percentage:
            decimalInputValue / 100
        }
        formatter.locale = .enUSPOSIX
        defer {
            formatter.locale = .current
        }
        guard let value = formatter.string(decimal: requestValue) else {
            return
        }
        let newAlert = alert.replacing(type: alertType, frequency: alertFrequency, value: value)
        addAlertButton.isBusy = true
        Task { [weak self, session] in
            defer {
                self?.addAlertButton.isBusy = false
            }
            do {
                let alert = try await session.route.markets.updateAlert(newAlert)
                try await session.client.saveMarketAlert(alert)
                self?.navigationController?.popViewController(animated: true)
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
}
