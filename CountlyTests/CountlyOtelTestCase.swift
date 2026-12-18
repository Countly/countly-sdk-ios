//
//  CountlyOtelTestCase.swift
//  CountlyTests
//
//  Base of the CountlyOtel tests: the SDK and telemetry against a server on the loopback interface.
//

import XCTest

@testable import Countly
@testable import CountlyOtel

class CountlyOtelTestCase: CountlyBaseTestCase {

    let server = CountlyOtelTestServer()
    let otel = CountlyOtel.sharedInstance()

    override func setUpWithError() throws {
        // the loopback interface of the watchOS simulator is not reachable through its networking daemon
        try TestPlatform.skipUnlessHTTPInterceptable()
        try server.start()
        host = server.url
        try super.setUpWithError()
    }

    override func tearDownWithError() throws {
        stopOtelAndWait()
        Countly.sharedInstance().halt(true)
        server.stop()
        try super.tearDownWithError()
    }

    // MARK: - Start

    /// Starts the SDK without sessions and health checks, so its requests do not mix with those of a test.
    func startCountly(
        deviceID: String = "device-1", requiresConsent: Bool = false, consents: [CLYConsent]? = nil,
        customize: (CountlyConfig) -> Void = { _ in }
    ) {
        let config = createBaseConfig()
        config.features = []
        config.deviceID = deviceID
        config.manualSessionHandling = true
        config.disableHealthCheck = true
        config.requiresConsent = requiresConsent
        if let consents { config.consents = consents }
        customize(config)
        Countly.sharedInstance().start(with: config)
    }

    /// A configuration whose timers do not go off within a test, so only a flush sends something.
    func quietConfig() -> CountlyOtelConfig {
        let config = CountlyOtelConfig()
        config.scheduledDelayMillis = 600_000
        config.metricExportIntervalMillis = 600_000
        config.retryBaseDelay = 600
        config.retryMaxDelay = 600
        return config
    }

    /// Starts telemetry that sends only on a flush, unless the configuration is changed.
    func startOtel(customize: (CountlyOtelConfig) -> Void = { _ in }) {
        let config = quietConfig()
        customize(config)
        otel.start(with: config)
    }

    /// Stops telemetry and waits until it is done with the SDK, which it sends what waits with on another thread. The
    /// SDK can be halted only after that.
    func stopOtelAndWait() {
        let engine = CLYOtelRunningEngine()
        otel.stop()
        guard let engine else { return }
        let finished = expectation(description: "the stopped telemetry is done")
        engine.flush { finished.fulfill() }
        wait(for: [finished], timeout: TestUtils.asyncTimeout)
    }

    // MARK: - Delivery

    /// Sends what is waiting and returns when the server has answered.
    func waitForFlush() {
        let flushed = expectation(description: "telemetry is flushed")
        otel.flush { flushed.fulfill() }
        wait(for: [flushed], timeout: TestUtils.asyncTimeout)
    }

    /// Fails unless the condition holds before the timeout.
    func assertEventually(
        _ description: String, timeout: TimeInterval = TestUtils.asyncTimeout, file: StaticString = #filePath,
        line: UInt = #line, _ condition: () -> Bool
    ) {
        XCTAssertTrue(
            TestUtils.waitUntil(description, timeout: timeout, condition), "Timed out waiting for: \(description)",
            file: file, line: line)
    }

    // MARK: - What the server got

    var traceRequests: [CountlyOtelTestServer.Request] { server.requests(to: "/v2/v1/traces") }
    var metricRequests: [CountlyOtelTestServer.Request] { server.requests(to: "/v2/v1/metrics") }
    var logRequests: [CountlyOtelTestServer.Request] { server.requests(to: "/v2/v1/logs") }
    var telemetryRequests: [CountlyOtelTestServer.Request] { server.requests(to: "/v2/v1/") }

    /// A record and the resource it came with.
    struct Received {
        let record: [String: Any]
        let resource: [String: Any]

        var name: String? { record["name"] as? String }
        var attributes: [String: Any] { CountlyOtelTestCase.plain(record["attributes"]) }
        subscript(key: String) -> Any? { record[key] }
    }

    var spans: [Received] { received(traceRequests, "resourceSpans", "scopeSpans", "spans") }
    var metrics: [Received] { received(metricRequests, "resourceMetrics", "scopeMetrics", "metrics") }
    var logs: [Received] { received(logRequests, "resourceLogs", "scopeLogs", "logRecords") }

    private func received(
        _ requests: [CountlyOtelTestServer.Request], _ resourceKey: String, _ scopeKey: String, _ recordKey: String
    ) -> [Received] {
        requests.flatMap { request in
            (request.json[resourceKey] as? [[String: Any]] ?? []).flatMap { resource -> [Received] in
                let attributes = Self.plain((resource["resource"] as? [String: Any])?["attributes"])
                let scopes = resource[scopeKey] as? [[String: Any]] ?? []
                return scopes.flatMap { $0[recordKey] as? [[String: Any]] ?? [] }.map {
                    Received(record: $0, resource: attributes)
                }
            }
        }
    }

    /// OTLP attributes as a dictionary of plain values: an integer as Int, which fails to read when it did not travel
    /// as a string.
    static func plain(_ attributes: Any?) -> [String: Any] {
        var result: [String: Any] = [:]
        for attribute in attributes as? [[String: Any]] ?? [] {
            guard let key = attribute["key"] as? String, let value = attribute["value"] as? [String: Any] else {
                continue
            }
            result[key] = plainValue(value)
        }
        return result
    }

    private static func plainValue(_ value: [String: Any]) -> Any {
        if let string = value["stringValue"] as? String { return string }
        if let integer = value["intValue"] as? String { return Int(integer) ?? "not an integer: \(integer)" }
        if let boolean = value["boolValue"] as? Bool { return boolean }
        if let double = value["doubleValue"] as? Double { return double }
        if let array = value["arrayValue"] as? [String: Any] {
            return (array["values"] as? [[String: Any]] ?? []).map(plainValue)
        }
        if let list = value["kvlistValue"] as? [String: Any] { return plain(list["values"]) }
        return "unknown value: \(value)"
    }

    /// The data points of a metric, whatever its type.
    static func points(_ metric: Received?) -> [[String: Any]] {
        let data = metric?["gauge"] as? [String: Any] ?? metric?["sum"] as? [String: Any]
        return data?["dataPoints"] as? [[String: Any]] ?? []
    }
}
