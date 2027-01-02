//
//  WebDAVServer.swift
//  MixinDebug
//
//  Created by Wu on 21/12/2026.
//  Copyright © 2026 Mixin. All rights reserved.
//

import Darwin
import Foundation
import Network

enum WebDAVServerError: Error, LocalizedError {
    
    case listenerInitializationFailed(any Error)
    
    var errorDescription: String? {
        switch self {
        case .listenerInitializationFailed(let error):
            return error.localizedDescription
        }
    }
    
}

nonisolated final class WebDAVServer: @unchecked Sendable {
    
    enum State: Sendable {
        case stopped
        case starting
        case running(url: URL)
        case failed(String)
    }
    
    private static let defaultPort: NWEndpoint.Port = 8080
    private static let fileChunkSize = 64 * 1024
    
    var onStateChange: (@Sendable (State) -> Void)?
    
    private let rootURL: URL
    private let queue = DispatchQueue(label: "one.mixin.MixinDebug.webdav", qos: .userInitiated)
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    
    init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL
    }
    
    deinit {
        stop()
    }
    
    func start() throws(WebDAVServerError) {
        let listener: NWListener
        do {
            listener = try NWListener(using: .tcp, on: Self.defaultPort)
        } catch {
            throw .listenerInitializationFailed(error)
        }
        
        listener.service = NWListener.Service(name: "MixinDebug", type: "_webdav._tcp")
        listener.stateUpdateHandler = { [weak self] newState in
            self?.handleListenerState(newState)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleNewConnection(connection)
        }
        
        queue.async { [weak self] in
            guard let self else {
                return
            }
            self.stopOnQueue()
            self.listener = listener
            self.onStateChange?(.starting)
            listener.start(queue: self.queue)
        }
    }
    
    func stop() {
        queue.async { [weak self] in
            self?.stopOnQueue()
            self?.onStateChange?(.stopped)
        }
    }
    
    private func stopOnQueue() {
        listener?.cancel()
        listener = nil
        for connection in connections.values {
            connection.cancel()
        }
        connections.removeAll()
    }
    
    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            let port = listener?.port?.rawValue ?? Self.defaultPort.rawValue
            let host = Self.localIPv4Address() ?? "localhost"
            if let url = URL(string: "http://\(host):\(port)/") {
                onStateChange?(.running(url: url))
            } else {
                onStateChange?(.failed("Invalid server URL"))
            }
        case .failed(let error):
            stopOnQueue()
            onStateChange?(.failed(error.localizedDescription))
        case .cancelled:
            onStateChange?(.stopped)
        default:
            break
        }
    }
    
    private func handleNewConnection(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.connections.removeValue(forKey: id)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveRequest(
            on: connection,
            buffer: Data(),
        )
    }
    
    private func receiveRequest(
        on connection: NWConnection,
        buffer: Data,
    ) {
        connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: 64 * 1024,
        ) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            
            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }
            
            if let headerRange = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = accumulated[..<headerRange.lowerBound]
                guard let headerText = String(data: headerData, encoding: .utf8),
                      let request = HTTPRequest.parse(headerText: headerText) else {
                    sendSimpleResponse(
                        on: connection,
                        status: "400 Bad Request",
                        body: "Bad Request",
                    )
                    return
                }
                
                let contentLength = Int(request.headers["content-length"] ?? "") ?? 0
                let receivedBodyLength = accumulated.count - headerRange.upperBound
                if receivedBodyLength >= contentLength || isComplete {
                    handleRequest(
                        request,
                        on: connection,
                    )
                } else {
                    receiveRequest(
                        on: connection,
                        buffer: accumulated,
                    )
                }
            } else if isComplete {
                connection.cancel()
            } else {
                receiveRequest(
                    on: connection,
                    buffer: accumulated,
                )
            }
        }
    }
    
    private func handleRequest(
        _ request: HTTPRequest,
        on connection: NWConnection,
    ) {
        switch request.method {
        case "OPTIONS":
            let response = [
                "HTTP/1.1 200 OK",
                "DAV: 1, 2",
                "MS-Author-Via: DAV",
                "Allow: OPTIONS, PROPFIND, GET, HEAD",
                "Content-Length: 0",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
            sendAndClose(
                on: connection,
                data: Data(response.utf8),
            )
        case "PROPFIND":
            handlePropfind(
                request,
                on: connection,
            )
        case "GET":
            handleGet(
                request,
                includeBody: true,
                on: connection,
            )
        case "HEAD":
            handleGet(
                request,
                includeBody: false,
                on: connection,
            )
        default:
            sendSimpleResponse(
                on: connection,
                status: "405 Method Not Allowed",
                body: "Read-only WebDAV server",
            )
        }
    }
    
    private func handlePropfind(
        _ request: HTTPRequest,
        on connection: NWConnection,
    ) {
        guard let targetURL = resolveURL(requestPath: request.path) else {
            sendSimpleResponse(
                on: connection,
                status: "403 Forbidden",
                body: "Forbidden",
            )
            return
        }
        
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDirectory) else {
            sendSimpleResponse(
                on: connection,
                status: "404 Not Found",
                body: "Not Found",
            )
            return
        }
        
        let depth = request.headers["depth"]?.lowercased() ?? "1"
        var urls = [targetURL]
        if isDirectory.boolValue, depth != "0" {
            let children = (try? fileManager.contentsOfDirectory(
                at: targetURL,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
                options: [],
            )) ?? []
            urls.append(contentsOf: children.sorted { $0.lastPathComponent < $1.lastPathComponent })
        }
        
        let xml = buildPropfindXML(urls: urls)
        let body = Data(xml.utf8)
        let headers = [
            "HTTP/1.1 207 Multi-Status",
            "Content-Type: application/xml; charset=utf-8",
            "DAV: 1, 2",
            "Content-Length: \(body.count)",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")
        var payload = Data(headers.utf8)
        payload.append(body)
        sendAndClose(
            on: connection,
            data: payload,
        )
    }
    
    private func handleGet(
        _ request: HTTPRequest,
        includeBody: Bool,
        on connection: NWConnection,
    ) {
        guard let targetURL = resolveURL(requestPath: request.path) else {
            sendSimpleResponse(
                on: connection,
                status: "403 Forbidden",
                body: "Forbidden",
            )
            return
        }
        
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDirectory) else {
            sendSimpleResponse(
                on: connection,
                status: "404 Not Found",
                body: "Not Found",
            )
            return
        }
        
        if isDirectory.boolValue {
            let html = buildDirectoryHTML(
                directoryURL: targetURL,
                requestPath: request.path,
            )
            let body = Data(html.utf8)
            let headers = [
                "HTTP/1.1 200 OK",
                "Content-Type: text/html; charset=utf-8",
                "Content-Length: \(body.count)",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
            var payload = Data(headers.utf8)
            if includeBody {
                payload.append(body)
            }
            sendAndClose(
                on: connection,
                data: payload,
            )
            return
        }
        
        guard let attributes = try? fileManager.attributesOfItem(atPath: targetURL.path),
              let totalSize = attributes[.size] as? UInt64 else {
            sendSimpleResponse(
                on: connection,
                status: "500 Internal Server Error",
                body: "Unable to read file attributes",
            )
            return
        }
        
        let lastModified = (attributes[.modificationDate] as? Date).map(Self.httpDateString(from:))
        var statusLine = "HTTP/1.1 200 OK"
        var startOffset: UInt64 = 0
        var contentLength = totalSize
        var extraHeaders: [String] = []
        
        if let rangeHeader = request.headers["range"] {
            if let byteRange = Self.parseByteRange(rangeHeader, totalSize: totalSize) {
                startOffset = byteRange.lowerBound
                contentLength = byteRange.upperBound - byteRange.lowerBound + 1
                statusLine = "HTTP/1.1 206 Partial Content"
                extraHeaders.append("Content-Range: bytes \(byteRange.lowerBound)-\(byteRange.upperBound)/\(totalSize)")
            } else {
                let response = [
                    "HTTP/1.1 416 Range Not Satisfiable",
                    "Content-Range: bytes */\(totalSize)",
                    "Content-Length: 0",
                    "Connection: close",
                    "",
                    "",
                ].joined(separator: "\r\n")
                sendAndClose(
                    on: connection,
                    data: Data(response.utf8),
                )
                return
            }
        }
        
        var headerLines = [
            statusLine,
            "Content-Type: application/octet-stream",
            "Accept-Ranges: bytes",
            "Content-Length: \(contentLength)",
        ]
        if let lastModified {
            headerLines.append("Last-Modified: \(lastModified)")
        }
        headerLines.append(contentsOf: extraHeaders)
        headerLines.append("Connection: close")
        headerLines.append("")
        headerLines.append("")
        
        let headerData = Data(headerLines.joined(separator: "\r\n").utf8)
        guard includeBody, contentLength > 0 else {
            sendAndClose(
                on: connection,
                data: headerData,
            )
            return
        }
        
        guard let handle = try? FileHandle(forReadingFrom: targetURL) else {
            sendSimpleResponse(
                on: connection,
                status: "500 Internal Server Error",
                body: "Unable to open file",
            )
            return
        }
        do {
            try handle.seek(toOffset: startOffset)
        } catch {
            try? handle.close()
            sendSimpleResponse(
                on: connection,
                status: "500 Internal Server Error",
                body: "Unable to seek file",
            )
            return
        }
        
        connection.send(
            content: headerData,
            completion: .contentProcessed { [weak self] error in
                guard let self, error == nil else {
                    try? handle.close()
                    connection.cancel()
                    return
                }
                self.streamFile(
                    handle: handle,
                    remainingBytes: contentLength,
                    on: connection,
                )
            },
        )
    }
    
    private func streamFile(
        handle: FileHandle,
        remainingBytes: UInt64,
        on connection: NWConnection,
    ) {
        if remainingBytes == 0 {
            try? handle.close()
            connection.cancel()
            return
        }
        
        let bytesToRead = Int(min(remainingBytes, UInt64(Self.fileChunkSize)))
        let chunk: Data?
        do {
            chunk = try handle.read(upToCount: bytesToRead)
        } catch {
            try? handle.close()
            connection.cancel()
            return
        }
        
        guard let chunk, !chunk.isEmpty else {
            try? handle.close()
            connection.cancel()
            return
        }
        
        let nextRemaining = remainingBytes - UInt64(chunk.count)
        connection.send(
            content: chunk,
            completion: .contentProcessed { [weak self] error in
                guard let self, error == nil else {
                    try? handle.close()
                    connection.cancel()
                    return
                }
                self.streamFile(
                    handle: handle,
                    remainingBytes: nextRemaining,
                    on: connection,
                )
            },
        )
    }
    
    private func sendSimpleResponse(
        on connection: NWConnection,
        status: String,
        body: String,
    ) {
        let bodyData = Data(body.utf8)
        let response = [
            "HTTP/1.1 \(status)",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Length: \(bodyData.count)",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")
        var payload = Data(response.utf8)
        payload.append(bodyData)
        sendAndClose(
            on: connection,
            data: payload,
        )
    }
    
    private func sendAndClose(
        on connection: NWConnection,
        data: Data,
    ) {
        connection.send(
            content: data,
            completion: .contentProcessed { _ in
                connection.cancel()
            },
        )
    }
    
    private func resolveURL(requestPath: String) -> URL? {
        let trimmedPath = requestPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let candidateURL = trimmedPath.isEmpty
            ? rootURL
            : rootURL.appendingPathComponent(trimmedPath).standardizedFileURL
        let rootPath = rootURL.path
        let candidatePath = candidateURL.path
        if candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/") {
            return candidateURL
        }
        return nil
    }
    
    private func href(for url: URL, isDirectory: Bool) -> String {
        let rootPath = rootURL.path
        let itemPath = url.standardizedFileURL.path
        let relativePath: String
        if itemPath == rootPath {
            relativePath = ""
        } else if itemPath.hasPrefix(rootPath + "/") {
            relativePath = String(itemPath.dropFirst(rootPath.count + 1))
        } else {
            relativePath = ""
        }
        
        let encodedComponents = relativePath
            .split(separator: "/")
            .map { component in
                String(component).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(component)
            }
        var path = "/" + encodedComponents.joined(separator: "/")
        if isDirectory, !path.hasSuffix("/") {
            path += "/"
        }
        return path
    }
    
    private func buildPropfindXML(urls: [URL]) -> String {
        let fileManager = FileManager.default
        var responses: [String] = []
        responses.reserveCapacity(urls.count)
        
        for url in urls {
            var isDirectoryFlag: ObjCBool = false
            fileManager.fileExists(atPath: url.path, isDirectory: &isDirectoryFlag)
            let isDirectory = isDirectoryFlag.boolValue
            let attributes = try? fileManager.attributesOfItem(atPath: url.path)
            let contentLength = (attributes?[.size] as? UInt64) ?? 0
            let modifiedDate = (attributes?[.modificationDate] as? Date) ?? Date()
            let resourceType = isDirectory ? "<D:collection/>" : ""
            let displayName = url.standardizedFileURL.path == rootURL.path ? "" : url.lastPathComponent
            let escapedHref = Self.xmlEscape(href(for: url, isDirectory: isDirectory))
            let escapedName = Self.xmlEscape(displayName)
            let lastModified = Self.httpDateString(from: modifiedDate)
            
            var propLines = [
                "<D:displayname>\(escapedName)</D:displayname>",
                "<D:resourcetype>\(resourceType)</D:resourcetype>",
                "<D:getlastmodified>\(lastModified)</D:getlastmodified>",
            ]
            if !isDirectory {
                propLines.append("<D:getcontentlength>\(contentLength)</D:getcontentlength>")
                propLines.append("<D:getcontenttype>application/octet-stream</D:getcontenttype>")
            }
            
            let entry = """
            <D:response>
              <D:href>\(escapedHref)</D:href>
              <D:propstat>
                <D:prop>
                  \(propLines.joined(separator: "\n      "))
                </D:prop>
                <D:status>HTTP/1.1 200 OK</D:status>
              </D:propstat>
            </D:response>
            """
            responses.append(entry)
        }
        
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
        \(responses.joined(separator: "\n"))
        </D:multistatus>
        """
    }
    
    private func buildDirectoryHTML(
        directoryURL: URL,
        requestPath: String,
    ) -> String {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [],
        )) ?? []
        let sorted = children.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let items = sorted.map { url in
            var isDirectoryFlag: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectoryFlag)
            let isDirectory = isDirectoryFlag.boolValue
            let link = Self.xmlEscape(href(for: url, isDirectory: isDirectory))
            let label = Self.xmlEscape(url.lastPathComponent + (isDirectory ? "/" : ""))
            return "<li><a href=\"\(link)\">\(label)</a></li>"
        }.joined(separator: "\n")
        
        let title = Self.xmlEscape(requestPath.isEmpty ? "/" : requestPath)
        return """
        <!doctype html>
        <html>
        <head><meta charset="utf-8"><title>MixinDebug - \(title)</title></head>
        <body>
        <h2>\(title)</h2>
        <ul>
        \(items)
        </ul>
        </body>
        </html>
        """
    }
    
}

nonisolated extension WebDAVServer {
    
    private struct HTTPRequest {
        
        let method: String
        let path: String
        let headers: [String: String]
        
        static func parse(headerText: String) -> HTTPRequest? {
            let lines = headerText.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else {
                return nil
            }
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                return nil
            }
            
            let method = String(parts[0]).uppercased()
            let rawTarget = String(parts[1])
            let pathWithoutQuery = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawTarget
            let decodedPath = pathWithoutQuery.removingPercentEncoding ?? pathWithoutQuery
            
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colonIndex = line.firstIndex(of: ":") else {
                    continue
                }
                let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
            
            return HTTPRequest(
                method: method,
                path: decodedPath,
                headers: headers,
            )
        }
        
    }
    
    private static func xmlEscape(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
    
    private static func httpDateString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }
    
    private static func parseByteRange(
        _ header: String,
        totalSize: UInt64,
    ) -> ClosedRange<UInt64>? {
        guard totalSize > 0 else {
            return nil
        }
        let lowercased = header.trimmingCharacters(in: .whitespaces).lowercased()
        guard lowercased.hasPrefix("bytes=") else {
            return nil
        }
        let spec = lowercased.dropFirst("bytes=".count)
        guard !spec.contains(",") else {
            return nil
        }
        let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else {
            return nil
        }
        
        let startString = bounds[0].trimmingCharacters(in: .whitespaces)
        let endString = bounds[1].trimmingCharacters(in: .whitespaces)
        if startString.isEmpty {
            guard let suffixLength = UInt64(endString), suffixLength > 0 else {
                return nil
            }
            let start = totalSize > suffixLength ? totalSize - suffixLength : 0
            return start...(totalSize - 1)
        }
        guard let start = UInt64(startString), start < totalSize else {
            return nil
        }
        if endString.isEmpty {
            return start...(totalSize - 1)
        }
        guard let rawEnd = UInt64(endString), rawEnd >= start else {
            return nil
        }
        return start...min(rawEnd, totalSize - 1)
    }
    
    private static func localIPv4Address() -> String? {
        var interfaceList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaceList) == 0, let firstInterface = interfaceList else {
            return nil
        }
        defer {
            freeifaddrs(interfaceList)
        }
        
        var fallbackAddress: String?
        var pointer: UnsafeMutablePointer<ifaddrs>? = firstInterface
        while let current = pointer {
            defer {
                pointer = current.pointee.ifa_next
            }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else {
                continue
            }
            
            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostBuffer,
                socklen_t(hostBuffer.count),
                nil,
                0,
                NI_NUMERICHOST,
            )
            guard result == 0 else {
                continue
            }
            let address = String(cString: hostBuffer)
            let interfaceName = String(cString: current.pointee.ifa_name)
            if interfaceName == "en0" {
                return address
            }
            if fallbackAddress == nil {
                fallbackAddress = address
            }
        }
        return fallbackAddress
    }
    
}
