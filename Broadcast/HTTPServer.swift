import Foundation
import Network

/// Minimaler HTTP-Server, über den der Fernseher die HLS-Playlist und Segmente lädt.
final class HTTPServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "tvspiegeln.http")
    private let segmenter: HLSSegmenter

    init(port: UInt16, segmenter: HLSSegmenter) throws {
        self.segmenter = segmenter
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
    }

    func start() {
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: queue)
    }

    func stop() {
        listener.cancel()
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }

            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                self.respond(to: head, on: connection)
            } else if isComplete || error != nil || buffer.count > 65_536 {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private func respond(to head: String, on connection: NWConnection) {
        let requestLine = head.components(separatedBy: "\r\n").first ?? ""
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return send(400, "text/plain", Data(), on: connection) }
        let method = String(parts[0])
        let path = String(parts[1].split(separator: "?").first ?? "")
        let headOnly = method == "HEAD"

        if method == "OPTIONS" { return send(204, "text/plain", Data(), on: connection) }

        switch path {
        case "/live.m3u8":
            if let list = segmenter.playlist() {
                send(200, "application/vnd.apple.mpegurl", Data(list.utf8), headOnly: headOnly, on: connection)
            } else {
                send(404, "text/plain", Data("Stream startet…".utf8), on: connection)
            }
        case "/init.mp4":
            if let data = segmenter.initializationData() {
                send(200, "video/mp4", data, headOnly: headOnly, on: connection)
            } else {
                send(404, "text/plain", Data(), on: connection)
            }
        case let p where p.hasPrefix("/seg") && p.hasSuffix(".m4s"):
            let number = p.dropFirst(4).dropLast(4)
            if let index = Int(number), let data = segmenter.segmentData(index: index) {
                send(200, "video/iso.segment", data, headOnly: headOnly, on: connection)
            } else {
                send(404, "text/plain", Data(), on: connection)
            }
        default:
            send(404, "text/plain", Data("Nicht gefunden".utf8), on: connection)
        }
    }

    private func send(_ status: Int, _ contentType: String, _ body: Data,
                      headOnly: Bool = false, on connection: NWConnection) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 204: reason = "No Content"
        case 400: reason = "Bad Request"
        default: reason = "Not Found"
        }
        let header = "HTTP/1.1 \(status) \(reason)\r\n"
            + "Content-Type: \(contentType)\r\n"
            + "Content-Length: \(body.count)\r\n"
            + "Access-Control-Allow-Origin: *\r\n"
            + "Access-Control-Allow-Methods: GET, HEAD, OPTIONS\r\n"
            + "Access-Control-Allow-Headers: *\r\n"
            + "Cache-Control: no-cache\r\n"
            + "Connection: close\r\n\r\n"
        var data = Data(header.utf8)
        if !headOnly { data.append(body) }
        connection.send(content: data, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}
