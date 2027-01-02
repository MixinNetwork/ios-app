//
//  ViewController.swift
//  MixinDebug
//
//  Created by Wu on 21/12/2026.
//  Copyright © 2026 Mixin. All rights reserved.
//

import UIKit

final class ViewController: UIViewController {
    
    private enum Section: Int, CaseIterable {
        case server
    }
    
    private enum ServerRow: Int, CaseIterable {
        case webDAV
    }
    
    private static let appGroupIdentifier = "group.one.mixin.messenger"
    private static let cellReuseIdentifier = "cell"
    
    @IBOutlet weak var tableView: UITableView!
    
    private var webDAVServer: WebDAVServer?
    private var webDAVStatusText: String?
    private var runningURL: URL?
    private var isWebDAVEnabled = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "MixinDebug"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellReuseIdentifier)
        tableView.dataSource = self
        tableView.delegate = self
    }
    
    @objc private func toggleWebDAV(_ sender: UISwitch) {
        if sender.isOn {
            startWebDAVServer(switchControl: sender)
        } else {
            stopWebDAVServer()
        }
    }
    
    private func startWebDAVServer(switchControl: UISwitch) {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier,
        ) else {
            switchControl.setOn(false, animated: true)
            isWebDAVEnabled = false
            webDAVStatusText = "App Group unavailable"
            runningURL = nil
            reloadWebDAVRow()
            presentAlert(
                title: "WebDAV",
                message: "Cannot access App Group container (\(Self.appGroupIdentifier)). Make sure the App Group capability is enabled for MixinDebug.",
            )
            return
        }
        
        let server = WebDAVServer(rootURL: containerURL)
        server.onStateChange = { [weak self] state in
            Task { @MainActor [weak self] in
                self?.handleWebDAVStateChange(state)
            }
        }
        
        do {
            try server.start()
            webDAVServer = server
            isWebDAVEnabled = true
            webDAVStatusText = "Starting..."
            runningURL = nil
            reloadWebDAVRow()
        } catch {
            switchControl.setOn(false, animated: true)
            isWebDAVEnabled = false
            webDAVStatusText = error.localizedDescription
            runningURL = nil
            reloadWebDAVRow()
            presentAlert(
                title: "WebDAV Failed",
                message: error.localizedDescription,
            )
        }
    }
    
    private func stopWebDAVServer() {
        webDAVServer?.onStateChange = nil
        webDAVServer?.stop()
        webDAVServer = nil
        isWebDAVEnabled = false
        webDAVStatusText = nil
        runningURL = nil
        reloadWebDAVRow()
    }
    
    private func handleWebDAVStateChange(_ state: WebDAVServer.State) {
        switch state {
        case .stopped:
            isWebDAVEnabled = false
            webDAVStatusText = nil
            runningURL = nil
        case .starting:
            isWebDAVEnabled = true
            webDAVStatusText = "Starting..."
            runningURL = nil
        case .running(let url):
            isWebDAVEnabled = true
            webDAVStatusText = url.absoluteString
            runningURL = url
        case .failed(let message):
            webDAVServer = nil
            isWebDAVEnabled = false
            webDAVStatusText = message
            runningURL = nil
            presentAlert(
                title: "WebDAV Failed",
                message: message,
            )
        }
        reloadWebDAVRow()
    }
    
    private func reloadWebDAVRow() {
        let indexPath = IndexPath(
            row: ServerRow.webDAV.rawValue,
            section: Section.server.rawValue,
        )
        tableView.reloadRows(at: [indexPath], with: .none)
    }
    
    private func presentAlert(
        title: String,
        message: String,
    ) {
        let alert = UIAlertController(
            title: title,
            message: message,
            preferredStyle: .alert,
        )
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
    
}

extension ViewController: UITableViewDataSource {
    
    func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }
    
    func tableView(
        _ tableView: UITableView,
        numberOfRowsInSection section: Int,
    ) -> Int {
        guard let section = Section(rawValue: section) else {
            return 0
        }
        switch section {
        case .server:
            return ServerRow.allCases.count
        }
    }
    
    func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath,
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: Self.cellReuseIdentifier,
            for: indexPath,
        )
        var configuration = cell.defaultContentConfiguration()
        configuration.text = "WebDAV"
        configuration.secondaryText = webDAVStatusText
        configuration.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = configuration
        cell.selectionStyle = runningURL == nil ? .none : .default
        
        let switchControl = UISwitch()
        switchControl.isOn = isWebDAVEnabled
        switchControl.addTarget(
            self,
            action: #selector(toggleWebDAV(_:)),
            for: .valueChanged,
        )
        cell.accessoryView = switchControl
        return cell
    }
    
}

extension ViewController: UITableViewDelegate {
    
    func tableView(
        _ tableView: UITableView,
        didSelectRowAt indexPath: IndexPath,
    ) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let url = runningURL else {
            return
        }
        UIPasteboard.general.string = url.absoluteString
        presentAlert(
            title: "Copied",
            message: url.absoluteString,
        )
    }
    
}
