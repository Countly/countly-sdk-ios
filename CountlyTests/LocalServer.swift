//
//  LocalServer.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

#if os(iOS)
import Foundation
import Network

/// An HTTP server on the device the tests run on, for what a mocked protocol does not show: the requests come over a
/// connection, and the answers go back over it.
final class LocalServer {
    /// A status and a text.
    typealias Answer = (status: Int, text: String)

    private let listener: NWListener
    private let queue = DispatchQueue(label: "ly.count.tests.server")
    private let answering: (String, Data) -> Answer?

    /// The address to give the SDK.
    var address: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }

    /// Starts a server.
    /// - Parameter answering: Gets the path and the body of each request, one after the other, on a queue of the
    ///   server. Nil closes the connection without an answer.
    init(answering: @escaping (String, Data) -> Answer?) throws {
        self.answering = answering
        // reached from this device only
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let isReady = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state {
                isReady.signal()
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self = self else { return }
            connection.start(queue: self.queue)
            self.read(connection, after: Data())
        }
        listener.start(queue: queue)
        _ = isReady.wait(timeout: .now() + 10)
    }

    /// Stops the server.
    func stop() {
        listener.cancel()
    }

    /// Reads a request to its end, and answers it.
    private func read(_ connection: NWConnection, after start: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self = self, let data = data, !data.isEmpty else {
                connection.cancel()
                return
            }
            let request = start + data
            guard let end = request.range(of: Data("\r\n\r\n".utf8)) else {
                self.read(connection, after: request)
                return
            }
            let head = String(decoding: request[..<end.lowerBound], as: UTF8.self)
            let body = Data(request[end.upperBound...])
            guard body.count >= self.bodyLength(head) else {
                self.read(connection, after: request)
                return
            }
            let path = head.components(separatedBy: " ").dropFirst().first ?? ""
            self.answer(connection, with: self.answering(path, body))
        }
    }

    /// The length of the body a head says follows it.
    private func bodyLength(_ head: String) -> Int {
        let line = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
        return line.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
    }

    /// Sends an answer and closes the connection.
    private func answer(_ connection: NWConnection, with answer: Answer?) {
        guard let answer = answer else {
            connection.cancel()
            return
        }
        let head = "HTTP/1.1 \(answer.status) Answer\r\nContent-Length: \(answer.text.utf8.count)\r\nConnection: close"
        connection.send(content: Data("\(head)\r\n\r\n\(answer.text)".utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
#endif
