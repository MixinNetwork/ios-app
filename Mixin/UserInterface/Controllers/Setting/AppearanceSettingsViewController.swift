import UIKit
import MixinClient

class AppearanceSettingsViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    private let currencyRow = SettingsRow(title: R.string.localizable.currency(), accessory: .disclosure)
    
    private lazy var userInterfaceStyleRow = SettingsRow(title: R.string.localizable.interface_style(), accessory: .disclosure)
    private lazy var languageRow = SettingsRow(title: R.string.localizable.language(),
                                               subtitle: R.string.localizable.current_language(),
                                               accessory: .disclosure)
    private let chatBackgroundRow = SettingsRow(title: R.string.localizable.chat_background(), accessory: .disclosure)
    private lazy var chatTextSizeRow = SettingsRow(title: R.string.localizable.chat_text_size(), subtitle: chatTextSizeSubtitle, accessory: .disclosure)
    
    private var chatTextSizeSubtitle: String {
        if let size = session.messageFonts.current.customSize {
            return "\(size.fontSize)pt"
        } else {
            return R.string.localizable.system()
        }
    }
    
    private lazy var dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [userInterfaceStyleRow]),
        SettingsSection(rows: [languageRow]),
        SettingsSection(rows: [currencyRow]),
        SettingsSection(rows: [chatBackgroundRow, chatTextSizeRow]),
        SettingsSection(rows: [
            SettingsRow(title: R.string.localizable.quote_color(),
                        subtitle: session.client.userDefaults.user.marketColorAppearance.description,
                        accessory: .disclosure,
                        menu: UIMenu(children: colorAppearanceActions()))
        ]),
    ])
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.appearance()
        updateCurrencySubtitle()
        updateUserInterfaceStyleSubtitle()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updateCurrencySubtitle),
            name: AppSessionHost.fiatCurrencyDidChangeNotification,
            object: nil,
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updateUserInterfaceStyleSubtitle),
            name: AppGroupUserDefaults.User.didChangeUserInterfaceStyleNotification,
            object: nil,
        )
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension AppearanceSettingsViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch indexPath.section {
        case 0:
            pickUserInterfaceStyle()
        case 1:
            pickLanguage()
        case 2:
            pickCurrency()
        case 3:
            if indexPath.row == 0 {
                changeChatBackground()
            } else {
                changeChatTextSize()
            }
        default:
            break
        }
    }
    
}

extension AppearanceSettingsViewController {
    
    @objc private func updateCurrencySubtitle() {
        let currency = session.client.fiatCurrency
        let subtitle = currency.code + " (" + currency.symbol + ")"
        currencyRow.subtitle = .text(subtitle)
    }
    
    @objc private func updateUserInterfaceStyleSubtitle() {
        let subtitle: String
        switch session.client.userDefaults.user.userInterfaceStyle {
        case .light:
            subtitle = R.string.localizable.light()
        case .dark:
            subtitle = R.string.localizable.dark()
        case .unspecified:
            subtitle = R.string.localizable.automatic()
        @unknown default:
            subtitle = ""
        }
        userInterfaceStyleRow.subtitle = .text(subtitle)
    }
    
    private func colorAppearanceActions() -> [UIAction] {
        let selected = session.client.userDefaults.user.marketColorAppearance
        return MarketColorAppearance.allCases.map { appearance in
            UIAction(
                title: appearance.description,
                image: appearance.image,
                state: appearance == selected ? .on : .off,
                handler: { [weak self] _ in self?.setColorAppearance(appearance) }
            )
        }
    }
    
    private func pickUserInterfaceStyle() {
        let sheet = UIAlertController(title: R.string.localizable.interface_style(), message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.light(), style: .default, handler: { (_) in
            self.session.client.userDefaults.user.userInterfaceStyle = .light
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.dark(), style: .default, handler: { (_) in
            self.session.client.userDefaults.user.userInterfaceStyle = .dark
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.automatic(), style: .default, handler: { (_) in
            self.session.client.userDefaults.user.userInterfaceStyle = .unspecified
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        present(sheet, animated: true, completion: nil)
    }
    
    private func pickLanguage() {
        let alert = UIAlertController(title: R.string.localizable.change_your_app_language(),
                                      message: R.string.localizable.setting_appearance_language_alert_description(),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.settings(), style: .default, handler: { (_) in
            UIApplication.shared.openAppSettings()
        }))
        present(alert, animated: true, completion: nil)
    }
    
    private func pickCurrency() {
        let selectedCurrencyCode = session.client.fiatCurrency.code
        var currencies = FiatCurrency.all
        if let index = currencies.firstIndex(where: { $0.code == selectedCurrencyCode }) {
            let selected = currencies.remove(at: index)
            currencies.insert(selected, at: 0)
        }
        let selector = CurrencySelectorViewController(
            currencies: currencies,
            selectedCurrencyCode: selectedCurrencyCode,
        ) { [weak self, client = session.client] currency in
            let hud = Hud()
            hud.show(style: .busy, text: "")
            Task {
                do {
                    let account = try await client.http.updatePreference(.currency(currency.code))
                    try await client.updateAccount(account)
                    hud.set(style: .notification, text: R.string.localizable.saved())
                    self?.dismiss(animated: true, completion: nil)
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                }
                hud.scheduleAutoHidden()
            }
        }
        present(selector, animated: true, completion: nil)
    }
    
    private func changeChatBackground() {
        let vc = PreviewWallpaperViewController.instance(session: session, scope: .global)
        navigationController?.pushViewController(vc, animated: true)
    }
    
    private func changeChatTextSize() {
        let vc = ChatTextSizeViewController.instance(session: session) { [weak self] in
            guard let self else {
                return
            }
            self.chatTextSizeRow.subtitle = .text(self.chatTextSizeSubtitle)
        }
        navigationController?.pushViewController(vc, animated: true)
    }
    
    private func setColorAppearance(_ appearance: MarketColorAppearance) {
        session.client.userDefaults.user.marketColorAppearance = appearance
        let menu = UIMenu(children: colorAppearanceActions())
        let row = SettingsRow(
            title: R.string.localizable.quote_color(),
            subtitle: session.client.userDefaults.user.marketColorAppearance.description,
            accessory: .disclosure,
            menu: menu
        )
        let section = SettingsSection(rows: [row])
        dataSource.replaceSection(at: 4, with: section, animation: .none)
        
        switch appearance {
        case .greenUpRedDown:
            EventReporting.report(event: .marketsQuoteColorSwitch, tags: ["color_scheme": "green_up_red_down"])
        case .redUpGreenDown:
            EventReporting.report(event: .marketsQuoteColorSwitch, tags: ["color_scheme": "red_up_green_down"])
        }
    }
    
}
