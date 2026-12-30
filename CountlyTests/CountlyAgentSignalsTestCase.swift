//
//  CountlyAgentSignalsTestCase.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// Starts the SDK with agent signals on, as an app that changes nothing does. The tests run inside xctest, so the
/// SDK finds XCTest in the process and every run here shows the "ag" evidence. Requests fail and stay in the queue:
/// on a mock where requests can be intercepted, and on a host name that never resolves where they can not.
class CountlyAgentSignalsTestCase: CountlyBaseTestCase {
    private let lock = NSLock()
    private var seenRequests: [URLRequest] = []
    private var seenParameters: [String] = []

    /// Every request that reached the network mock, in the order they were sent.
    var sentRequests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return seenRequests
    }

    /// The parameters of every request that reached the network mock, from its URL or its body.
    var sentParameters: [String] {
        lock.lock()
        defer { lock.unlock() }
        return seenParameters
    }

    /// Starts each test from a clean SDK with failing replies.
    override func setUpWithError() throws {
        try super.setUpWithError()
        replyWithFailure()
    }

    /// Leaves a mock that answers requests still in flight.
    override func tearDownWithError() throws {
        MockURLProtocol.replyEmptyToEveryRequest()
        try super.tearDownWithError()
    }

    /// A configuration that keeps its requests in the queue, with manual sessions and agent signals on.
    func agentConfig() -> CountlyConfig {
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        config.disableAgentSignals = false
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig
        return config
    }

    /// Starts the SDK with `agentConfig()`, changed by `adjust` first.
    func start(_ adjust: (CountlyConfig) -> Void = { _ in }) {
        let config = agentConfig()
        adjust(config)
        Countly.sharedInstance().start(with: config)
    }

    /// Takes away the evidence the start found, as in a run a person drives: xctest is always in this process.
    func forgetEvidence() {
        CountlyAgentSignals.sharedInstance()?.setValue(nil, forKey: "evidence")
    }

    /// Answers every request with a failure, so the queue keeps them, and records them.
    func replyWithFailure() {
        MockURLProtocol.requestHandler = { [weak self] request in
            self?.record(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)
            return (#"{"result":"fail"}"#.data(using: .utf8), response, nil)
        }
    }

    /// Answers the behavior settings fetch with `settings` once the returned semaphore is signalled, and every other
    /// request with a failure.
    func holdBehaviorSettingsAnswer(_ settings: String) -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        MockURLProtocol.requestHandler = { [weak self] request in
            self?.record(request)
            let isSettings = request.url?.absoluteString.contains("method=sc") == true
            if isSettings {
                _ = release.wait(timeout: .now() + 10)
            }
            let status = isSettings ? 200 : 400
            let body = isSettings ? settings : #"{"result":"fail"}"#
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)
            return (body.data(using: .utf8), response, nil)
        }
        return release
    }

    /// Behavior settings in the server's answer format, with `config` as their settings.
    func behaviorSettings(_ config: [String: Any]) -> String {
        let answer: [String: Any] = ["v": 1, "t": Int(Date().timeIntervalSince1970), "c": config]
        let data = try? JSONSerialization.data(withJSONObject: answer)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Waits until the stored behavior settings say what `predicate` looks for.
    func waitForStoredSettings(_ predicate: ([String: Any]) -> Bool) {
        TestUtils.waitUntil("the behavior settings answer is applied") {
            let stored = CountlyPersistency.sharedInstance()?.retrieveServerConfig()?["c"] as? [String: Any]
            return stored.map(predicate) ?? false
        }
    }

    /// The queued requests.
    func queue() -> [String] {
        return TestUtils.getCurrentRQ() ?? []
    }

    /// The parameters of the first queued request that has `key`.
    func queuedRequest(with key: String) -> [String: Any]? {
        return queue().map { TestUtils.parseQueryString($0) }.first { $0[key] != nil }
    }

    /// The metrics of a request, or nil when it carries none.
    func metrics(of request: [String: Any]?) -> [String: Any]? {
        return request?["metrics"] as? [String: Any]
    }

    /// How many metrics parameters the queued request that has `key` carries.
    func metricsParameterCount(inRequestWith key: String) -> Int {
        guard let request = queue().first(where: { TestUtils.parseQueryString($0)[key] != nil }) else {
            return 0
        }
        return request.components(separatedBy: "&metrics=").count - 1
    }

    /// Records an event and moves it into a request, then returns that request.
    func queueEvent(_ key: String) -> [String: Any]? {
        Countly.sharedInstance().recordEvent(key)
        CountlyConnectionManager.sharedInstance().sendEvents()
        return queue().map { TestUtils.parseQueryString($0) }.last { request in
            // the parser leaves a JSON array as its text
            guard let text = request["events"] as? String, let data = text.data(using: .utf8),
                  let events = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return false
            }
            return events.contains { $0["key"] as? String == key }
        }
    }

    /// Whether any queued request carries the "_agent" metric.
    func queueCarriesAgentMetric() -> Bool {
        return queue().contains { metrics(of: TestUtils.parseQueryString($0))?["_agent"] != nil }
    }

    /// Keeps a request the mock saw, with its parameters.
    private func record(_ request: URLRequest) {
        let parameters = request.url?.query ?? String(data: body(of: request), encoding: .utf8) ?? ""
        lock.lock()
        seenRequests.append(request)
        seenParameters.append(parameters)
        lock.unlock()
    }

    /// The body of a request, which a URL protocol gets as a stream.
    private func body(of request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        stream.open()
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else {
                break
            }
            data.append(buffer, count: read)
        }
        stream.close()
        return data
    }
}
