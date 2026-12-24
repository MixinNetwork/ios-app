import UIKit
import Combine
import MixinClient

class TransferToDesktopViewController: DeviceTransferSettingViewController {
    
    private let session: SignedInSession
    private let networkMonitor = NetworkPathMonitor()
    private let section = SettingsRadioSection(rows: [
        SettingsRow(title: R.string.localizable.transfer_now(), titleStyle: .highlighted)
    ])
    
    private lazy var dataSource = SettingsDataSource(sections: [section])
    
    private var observers: Set<AnyCancellable> = []
    private var eventsTask: Task<Void, Never>?
    private var server: DeviceTransferServer?
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.transfer_to_pc()
        tableHeaderView.imageView.image = R.image.setting.ic_transfer_desktop()
        tableHeaderView.label.text = R.string.localizable.transfer_to_pc_hint()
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

extension TransferToDesktopViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let client = session.client
        if client.userDefaults.account[.extensionSession]?.isEmpty == false {
            guard networkMonitor.currentStatus?.isWiFiOrEthernet == true else {
                client.logs.general.info(category: "TransferToDesktop", message: "Network is not reachable")
                alert(R.string.localizable.devices_on_same_network())
                return
            }
            tableView.isUserInteractionEnabled = false
            let section = SettingsRadioSection(footer: R.string.localizable.open_desktop_to_confirm(),
                                               rows: [SettingsRow(title: R.string.localizable.waiting(), titleStyle: .normal)])
            section.setAccessory(.busy, forRowAt: indexPath.row)
            dataSource.replaceSection(at: indexPath.section, with: section, animation: .automatic)
            let server: DeviceTransferServer
            do {
                server = try DeviceTransferServer(client: client)
            } catch {
                alert(R.string.localizable.connection_establishment_failed(), message: error.localizedDescription) { _ in
                    self.navigationController?.popViewController(animated: true)
                }
                return
            }
            server.$state
                .receive(on: DispatchQueue.main)
                .sink { [weak self] state in
                    self?.server(server, didChangeToState: state)
                }
                .store(in: &observers)
            server.$lastConnectionRejectedReason
                .sink { [weak self] reason in
                    if let self, let reason {
                        self.server(server, didRejectConnection: reason)
                    }
                }
                .store(in: &observers)
            self.server = server
            server.startListening() { [weak self] error in
                guard let self else {
                    return
                }
                client.logs.general.info(category: "TransferToDesktop", message: "Failed to start listening: \(error)")
                self.alert(R.string.localizable.connection_establishment_failed()) { _ in
                    self.navigationController?.popViewController(animated: true)
                }
            }
        } else {
            alert(R.string.localizable.login_desktop_first())
        }
    }
    
}

// MARK: - State Handler
extension TransferToDesktopViewController {
    
    private func handleDeviceTransferCommand(data: Data) {
        guard
            let command = try? JSONDecoder.default.decode(DeviceTransferCommand.self, from: data),
            case .cancel = command.action
        else {
            session.client.logs.general.info(category: "TransferToDesktop", message: "Invalid command")
            return
        }
        session.client.logs.general.info(category: "TransferToDesktop", message: "Command: \(command)")
        tableView.isUserInteractionEnabled = true
        dataSource.replaceSection(at: 0, with: section, animation: .automatic)
        server?.stopListening()
    }
    
    private func server(_ server: DeviceTransferServer, didChangeToState state: DeviceTransferServer.State) {
        switch state {
        case .idle:
            break
        case let .listening(hostname, port):
            let client = session.client
            let context = DeviceTransferCommand.PushContext(hostname: hostname,
                                                            port: port,
                                                            code: server.code,
                                                            key: server.key,
                                                            userID: client.userID)
            let push = DeviceTransferCommand(action: .push(context))
            guard
                let jsonData = try? JSONEncoder.default.encode(push),
                let content = String(data: jsonData, encoding: .utf8),
                let sessionId = client.userDefaults.account[.extensionSession]
            else {
                client.logs.general.info(category: "TransferToDesktop", message: "Send push command failed, PushCommand: \(push)")
                alert(R.string.localizable.connection_establishment_failed(), message: nil) { _ in
                    self.navigationController?.popViewController(animated: true)
                }
                client.logs.general.error(category: "TransferToDesktop", message: "Unable to make push command")
                return
            }
            Task { @MainActor [weak self] in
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
                    client.logs.general.info(category: "TransferToDesktop", message: "Send push command: true")
                } catch {
                    client.logs.general.info(category: "TransferToDesktop", message: "Send push command: false, error: \(error)")
                    if let self {
                        self.alert(R.string.localizable.unable_connect_to_desktop())
                        self.dataSource.replaceSection(at: 0, with: self.section, animation: .automatic)
                        self.tableView.isUserInteractionEnabled = true
                    }
                }
            }
        case .transfer:
            observers.forEach({ $0.cancel() })
            tableView.isUserInteractionEnabled = true
            dataSource.replaceSection(at: 0, with: section, animation: .automatic)
            let progress = DeviceTransferProgressViewController(
                session: session,
                connection: .server(server, .desktop),
            )
            navigationController?.pushViewController(progress, animated: true)
        case let .closed(reason):
            switch reason {
            case .finished:
                break
            case .exception(let error):
                alert(R.string.localizable.connection_establishment_failed(), message: error.localizedDescription) { _ in
                    self.navigationController?.popViewController(animated: true)
                }
            }
        }
    }
    
    private func server(_ server: DeviceTransferServer, didRejectConnection reason: DeviceTransferServer.ConnectionRejectedReason) {
        tableView.isUserInteractionEnabled = true
        dataSource.replaceSection(at: 0, with: section, animation: .automatic)
        let title: String
        switch reason {
        case .mismatchedUser:
            title = R.string.localizable.unable_synced_between_different_account()
        case .mismatchedCode:
            title = R.string.localizable.connection_establishment_failed()
        }
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: R.string.localizable.ok(), style: .cancel) { [server] _ in
            server.consumeLastConnectionBlockedReason()
        })
        present(alert, animated: true, completion: nil)
    }
    
}
