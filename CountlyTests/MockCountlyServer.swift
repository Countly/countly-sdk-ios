//
//  MockCountlyServer.swift
//  CountlyTests
//
//  A server that keeps every request it gets, and a way to act in the middle of an SDK call.
//

import XCTest

@testable import Countly

/// A request the mock server received, with its parameters decoded.
struct ReceivedRequest {
    let path: String
    let parameters: [String: Any]
    let receivedAt: Date

    /// What the request is about, by the parameter that tells it apart.
    var kind: String { ReceivedRequest.kind(of: parameters, path: path) }

    /// The events of the request, decoded.
    var events: [[String: Any]] { ReceivedRequest.events(in: parameters) }

    /// The time the SDK gave the request, in milliseconds.
    var timestamp: Int64 { Int64(parameters["timestamp"] as? String ?? "") ?? 0 }

    static func kind(of parameters: [String: Any], path: String = "") -> String {
        if let method = parameters["method"] as? String { return "method=\(method)" }
        if path.hasSuffix("/content") { return "content" }
        if parameters["ct"] != nil { return "connection test" }
        let kinds = [
            "hc", "sdk_logs", "ct_results", "begin_session", "end_session", "session_duration", "old_device_id",
            "token_session", "events", "user_details", "consent", "crash", "apm", "campaign_id", "aid", "dr",
            "location", "city", "metrics"
        ]
        return kinds.first { parameters[$0] != nil } ?? "unknown"
    }

    static func events(in parameters: [String: Any]) -> [[String: Any]] {
        guard let text = parameters["events"] as? String,
            let events = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]]
        else { return [] }
        return events
    }
}

/// A server for `MockURLProtocol` that keeps every request it gets and answers the behavior settings request.
final class MockCountlyServer {
    /// What the server answers to a request.
    private struct Reply {
        let body: String
        var status = 200
    }

    private let lock = NSLock()
    private var requests: [ReceivedRequest] = []
    private var heldAnswers: [(answer: String, release: DispatchSemaphore)] = []
    private var answer = ServerConfigBuilder().build()
    private var reachable = true

    /// Whether requests succeed. While they fail, the SDK keeps its queued requests.
    var isReachable: Bool {
        get { locked { reachable } }
        set { locked { reachable = newValue } }
    }

    /// The body of the next answers to a behavior settings request.
    var settingsAnswer: String {
        get { locked { answer } }
        set { locked { answer = newValue } }
    }

    /// Every request received so far, in the order of their arrival.
    var received: [ReceivedRequest] { locked { requests } }

    /// The requests of the request queue, which come one after the other, without the ones the SDK sends at once.
    var queued: [ReceivedRequest] { received.filter { $0.kind != "hc" && !$0.kind.hasPrefix("method=") } }

    func received(_ kind: String) -> [ReceivedRequest] { received.filter { $0.kind == kind } }

    func forgetReceived() { locked { requests = [] } }

    /// Answers the next behavior settings request with the given body once the returned semaphore is signalled.
    func holdNextSettingsAnswer(_ answer: String) -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        locked { heldAnswers.append((answer, release)) }
        return release
    }

    /// Makes this the server that `MockURLProtocol` asks.
    func install() {
        MockURLProtocol.requestHandler = { [unowned self] request in
            let reply = self.reply(to: request)
            let response = HTTPURLResponse(
                url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)
            return (Data(reply.body.utf8), response, nil)
        }
    }

    /// Keeps a request and returns what the server answers to it.
    private func reply(to request: URLRequest) -> Reply {
        guard let url = request.url, !url.path.hasSuffix("/settle") else { return Reply(body: "{}") }
        let query = (url.query ?? "") + "&" + MockCountlyServer.body(of: request)
        let parameters = TestUtils.parseQueryString(query)
        let received = ReceivedRequest(path: url.path, parameters: parameters, receivedAt: Date())
        locked { requests.append(received) }

        guard received.kind == "method=sc" else {
            return isReachable ? Reply(body: #"{"result":"Success"}"#) : Reply(body: #"{"result":"fail"}"#, status: 400)
        }
        let held = locked { heldAnswers.isEmpty ? nil : heldAnswers.removeFirst() }
        if let held = held { _ = held.release.wait(timeout: .now() + 10) }
        return Reply(body: held?.answer ?? settingsAnswer)
    }

    /// The body of a request, which a URL protocol gets as a stream.
    private static func body(of request: URLRequest) -> String {
        if let body = request.httpBody { return String(data: body, encoding: .utf8) ?? "" }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func locked<Result>(_ work: () -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }
}

/// Runs a block on another thread in the middle of an SDK call, the first time the SDK logs the given text.
final class MidCallInterruption: NSObject, CountlyLoggerDelegate {
    let finished = DispatchSemaphore(value: 0)
    private let text: String
    private let block: () -> Void
    private let lock = NSLock()
    private var hasRun = false

    init(at text: String, _ block: @escaping () -> Void) {
        self.text = text
        self.block = block
    }

    /// Starts the block and gives it the time to finish, which it can not while the SDK holds it off until the end
    /// of the call.
    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard log.contains(text), claim() else { return }
        let ran = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            self.block()
            ran.signal()
            self.finished.signal()
        }
        _ = ran.wait(timeout: .now() + 0.3)
    }

    private func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        defer { hasRun = true }
        return !hasRun
    }
}

extension MockCountlyServer {
    /// Answers the next behavior settings requests with the given settings, and with entries of its own next to them.
    func answerSettings(_ settings: ServerConfigBuilder, with extra: [String: Any] = [:]) {
        settingsAnswer = MockCountlyServer.answer(settings, with: extra)
    }

    static func answer(_ settings: ServerConfigBuilder, with extra: [String: Any] = [:]) -> String {
        let body = settings.buildJson().merging(extra) { $1 }
        let data = try? JSONSerialization.data(withJSONObject: body)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Returns once the requests started before are received, which takes a few round trips of requests of its own.
    func settle(with configuration: URLSessionConfiguration) {
        TestUtils.drainMainQueue()
        let session = URLSession(configuration: configuration)
        let url = URL(string: "https://settle.invalid/settle")!
        for _ in 0..<3 {
            let answered = DispatchSemaphore(value: 0)
            session.dataTask(with: url) { _, _, _ in answered.signal() }.resume()
            _ = answered.wait(timeout: .now() + 10)
        }
        session.finishTasksAndInvalidate()
        TestUtils.drainMainQueue()
    }
}
