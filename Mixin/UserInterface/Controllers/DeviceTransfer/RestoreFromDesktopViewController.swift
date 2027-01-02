import UIKit
import Combine
import MixinClient

class RestoreFromDesktopViewController: DeviceTransferSettingViewController {
    
    private let session: SignedInSession
    private lazy var authorization = LocalNetworkAuthorization(logger: session.client.logs.general)
    private let networkMonitor = NetworkPathMonitor()
    private let section = SettingsRadioSection(rows: [
        SettingsRow(title: R.string.localizable.restore_now(), titleStyle: .highlighted)
    ])
    
    private lazy var dataSource = SettingsDataSource(sections: [section])
    
    private var stateObserver: AnyCancellable?
    private var eventsTask: Task<Void, Never>?
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.restore_from_pc()
        tableHeaderView.imageView.image = R.image.setting.ic_restore_desktop()
        tableHeaderView.label.text = R.string.localizable.restore_from_pc_tip()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        networkMonitor.start(onAvailabilityChange: { _ in })
        eventsTask = Task { @MainActor [weak self, client = session.client] in
            for await event in await client.events() {
                guard let self, !Task.isCancelled else {
                    return
                }
                if case let .deviceTransferCommandReceived(data, _) = event {
                    self.handleDeviceTransferCommand(data: data)
                }
            }
        }
    }
    
    deinit {
        eventsTask?.cancel()
    }
    
}

extension RestoreFromDesktopViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let client = session.client
        if client.userDefaults.account[.extensionSession]?.isEmpty == false {
            guard networkMonitor.currentStatus?.isWiFiOrEthernet == true else {
                client.logs.general.info(category: "RestoreFromDesktop", message: "Network is not reachable")
                alert(R.string.localizable.devices_on_same_network())
                return
            }
            let section = SettingsRadioSection(footer: R.string.localizable.open_desktop_to_confirm(),
                                               rows: [SettingsRow(title: R.string.localizable.waiting(), titleStyle: .normal)])
            section.setAccessory(.busy, forRowAt: indexPath.row)
            dataSource.replaceSection(at: indexPath.section, with: section, animation: .automatic)
            tableView.isUserInteractionEnabled = false
            authorization.requestAuthorization { [weak self] isAuthorized in
                guard let strongSelf = self else {
                    return
                }
                if isAuthorized {
                    strongSelf.sendPullCommand { success in
                        if !success, let self {
                            self.alert(R.string.localizable.unable_connect_to_desktop())
                            self.dataSource.replaceSection(at: 0, with: self.section, animation: .automatic)
                            self.tableView.isUserInteractionEnabled = true
                        }
                    }
                } else {
                    tableView.isUserInteractionEnabled = true
                    strongSelf.dataSource.replaceSection(at: 0, with: strongSelf.section, animation: .automatic)
                    client.logs.general.info(category: "RestoreFromDesktop", message: "LocalNetwork is not authorized")
                    strongSelf.alertSettings(R.string.localizable.local_network_unable_accessed())
                }
            }
        } else {
            alert(R.string.localizable.login_desktop_first())
        }
    }
    
}

extension RestoreFromDesktopViewController {
    
    private func sendPullCommand(completion: @escaping (Bool) -> Void) {
        let pull = DeviceTransferCommand(action: .pull)
        let client = session.client
        guard
            let jsonData = try? JSONEncoder.default.encode(pull),
            let content = String(data: jsonData, encoding: .utf8),
            let sessionId = client.userDefaults.account[.extensionSession]
        else {
            session.client.logs.general.info(category: "RestoreFromDesktop", message: "Send pull command failed, command: \(pull)")
            alert(R.string.localizable.connection_establishment_failed(), message: nil) { _ in
                self.navigationController?.popViewController(animated: true)
            }
            return
        }
        client.logs.general.info(category: "RestoreFromDesktop", message: "Start send pull command")
        Task { @MainActor in
            let conversationId = (try? await client.participants.randomSuccessConversationID(userID: client.userID))
                ?? UUID.uniqueObjectIDString(sorting: [client.userID, BotUserID.teamMixin])
            do {
                try await client.withMessaging { messaging in
                    try await messaging.sendDeviceTransferCommand(
                        content,
                        conversationID: conversationId,
                        sessionID: sessionId,
                    )
                }
                client.logs.general.info(category: "RestoreFromDesktopViewController", message: "Send Pull command: true")
                completion(true)
            } catch {
                client.logs.general.info(category: "RestoreFromDesktopViewController", message: "Send Pull command: false, error: \(error)")
                completion(false)
            }
        }
    }
    
    private func handleDeviceTransferCommand(data: Data) {
        let command: DeviceTransferCommand
        do {
            command = try JSONDecoder.default.decode(DeviceTransferCommand.self, from: data)
        } catch {
            session.client.logs.general.info(category: "RestoreFromDesktop", message: "Unable to decode notification: \(error)")
            return
        }
        
        session.client.logs.general.info(category: "RestoreFromDesktop", message: "Notification command: \(command)")
        switch command.action {
        case .cancel:
            dataSource.replaceSection(at: 0, with: section, animation: .automatic)
            tableView.isUserInteractionEnabled = true
        case let .push(context):
            let client = DeviceTransferClient(client: session.client,
                                              hostname: context.hostname,
                                              port: context.port,
                                              code: context.code,
                                              key: context.key,
                                              remotePlatform: command.platform)
            stateObserver = client.$state
                .receive(on: DispatchQueue.main)
                .sink { [weak self] state in
                    self?.stateDidChange(client: client, state: state)
                }
            client.start()
        default:
            session.client.logs.general.info(category: "RestoreFromDesktop", message: "Invalid command")
            alert(R.string.localizable.connection_establishment_failed(), message: nil) { _ in
                self.navigationController?.popViewController(animated: true)
            }
        }
    }
    
    private func stateDidChange(client: DeviceTransferClient, state: DeviceTransferClient.State) {
        switch state {
        case .idle:
            break
        case .transfer:
            stateObserver?.cancel()
            dataSource.replaceSection(at: 0, with: section, animation: .automatic)
            tableView.isUserInteractionEnabled = true
            let progress = DeviceTransferProgressViewController(
                session: session,
                connection: .client(client, .desktop),
            )
            navigationController?.pushViewController(progress, animated: true)
        case let .closed(reason):
            dataSource.replaceSection(at: 0, with: section, animation: .automatic)
            tableView.isUserInteractionEnabled = true
            stateObserver?.cancel()
            if case let .exception(error) = reason {
                alert(R.string.localizable.connection_establishment_failed(), message: error.localizedDescription) { _ in
                    self.navigationController?.popViewController(animated: true)
                }
            }
        }
    }
    
}
