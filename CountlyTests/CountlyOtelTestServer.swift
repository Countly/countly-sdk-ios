//
//  CountlyOtelTestServer.swift
//  CountlyTests
//
//  An HTTP server on the loopback interface, so telemetry and the requests it measures go through the real network
//  stack.
//

import Foundation
import Network
import XCTest

final class CountlyOtelTestServer {

    struct Request {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
        let time: Date

        /// The JSON body, unpacked when it is compressed.
        var json: [String: Any] {
            var data = body
            if headers["content-encoding"] == "gzip" {
                let deflated = NSData(data: body.dropFirst(10).dropLast(8))
                data = (try? deflated.decompressed(using: .zlib)) as Data? ?? Data()
            }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        }
    }

    struct Response {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data("{}".utf8)
        /// Seconds before the answer is sent.
        var delay: TimeInterval = 0
        /// Closes the connection instead of answering.
        var isConnectionLost = false
    }

    private let queue = DispatchQueue(label: "ly.count.tests.otel.server")
    private let lock = NSLock()
    private var listener: NWListener?
    private var receivedRequests: [Request] = []
    private var currentHandler: (Request) -> Response = { _ in Response() }
    private(set) var port: UInt16 = 0

    var url: String { "http://127.0.0.1:\(port)" }

    /// Decides the answer to every request that is not one of the Countly SDK.
    var handler: (Request) -> Response {
        get { lock.withLock { currentHandler } }
        set { lock.withLock { currentHandler = newValue } }
    }

    /// The requests so far whose path starts with the given one.
    func requests(to path: String) -> [Request] {
        lock.withLock { receivedRequests.filter { $0.path.hasPrefix(path) } }
    }

    /// Starts listening, on the port it had before when it is started again.
    func start() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        let listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
            if case .failed = state { ready.signal() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.receive(on: connection, buffer: Data())
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 10) == .success, let port = listener.port?.rawValue, port != 0 else {
            throw URLError(.cannotConnectToHost)
        }
        self.port = port
        self.listener = listener
    }

    /// Stops listening, so connections are refused until the next start.
    func stop() {
        let stopped = DispatchSemaphore(value: 0)
        listener?.stateUpdateHandler = { state in
            if case .cancelled = state { stopped.signal() }
        }
        listener?.cancel()
        _ = stopped.wait(timeout: .now() + 10)
        listener = nil
    }

    /// Reads a connection until it holds a whole request, then answers it.
    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            let received = buffer + (data ?? Data())
            if let request = Self.parse(received) {
                self.answer(request, on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: received)
            }
        }
    }

    private func answer(_ request: Request, on connection: NWConnection) {
        // the SDK itself has its own endpoints on the same server
        let isSDKRequest = ["/i", "/o"].contains {
            request.path == $0 || request.path.hasPrefix($0 + "?") || request.path.hasPrefix($0 + "/")
        }
        let handler = lock.withLock { () -> (Request) -> Response in
            receivedRequests.append(request)
            return currentHandler
        }
        let response = isSDKRequest ? Response(body: Data("{\"result\":\"Success\"}".utf8)) : handler(request)
        queue.asyncAfter(deadline: .now() + response.delay) {
            if response.isConnectionLost {
                connection.cancel()
                return
            }
            var head =
                "HTTP/1.1 \(response.status) Status\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n"
            if response.headers["Content-Type"] == nil { head += "Content-Type: application/json\r\n" }
            response.headers.forEach { head += "\($0.key): \($0.value)\r\n" }
            let body = request.method == "HEAD" ? Data() : response.body
            connection.send(
                content: Data((head + "\r\n").utf8) + body, contentContext: .finalMessage, isComplete: true,
                completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    /// The request in the data, or nil while it is not complete.
    private static func parse(_ data: Data) -> Request? {
        guard let headEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<headEnd.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let requestLine = lines[0].components(separatedBy: " ")
        guard requestLine.count == 3 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(
                in: .whitespaces)
        }

        var body = Data(data[headEnd.upperBound...])
        if headers["transfer-encoding"]?.lowercased() == "chunked" {
            guard let unchunked = unchunk(body) else { return nil }
            body = unchunked
        } else if body.count < Int(headers["content-length"] ?? "0") ?? 0 {
            return nil
        }
        return Request(method: requestLine[0], path: requestLine[1], headers: headers, body: body, time: Date())
    }

    /// The content of a chunked body, or nil while its last chunk is missing.
    private static func unchunk(_ data: Data) -> Data? {
        var rest = data
        var content = Data()
        while let lineEnd = rest.range(of: Data("\r\n".utf8)) {
            guard let size = Int(String(decoding: rest[..<lineEnd.lowerBound], as: UTF8.self), radix: 16) else {
                return nil
            }
            if size == 0 { return content }
            guard rest.distance(from: lineEnd.upperBound, to: rest.endIndex) >= size + 2 else { return nil }
            let chunkEnd = rest.index(lineEnd.upperBound, offsetBy: size)
            content += rest[lineEnd.upperBound..<chunkEnd]
            rest = Data(rest[rest.index(chunkEnd, offsetBy: 2)...])
        }
        return nil
    }
}
