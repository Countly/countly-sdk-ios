//
//  CountlyOtelMetricTests.swift
//  CountlyTests
//

import XCTest

@testable import Countly
@testable import CountlyOtel

/// Metrics as the server receives them.
final class CountlyOtelMetricTests: CountlyOtelTestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        startCountly()
    }

    private func record(
        _ name: String, _ value: Double, type: CLYOtelMetricType = .gauge, attributes: [String: Any]? = nil
    ) {
        let options = CountlyOtelMetricOptions()
        options.type = type
        options.attributes = attributes
        otel.recordMetric(name, value: value, options: options)
    }

    private func values(_ name: String) -> [Double] {
        metrics.filter { $0.name == name }.flatMap { Self.points($0) }.compactMap { $0["asDouble"] as? Double }
    }

    func test_gauge_sendsItsLastValue() throws {
        startOtel()
        otel.recordMetric("cart.size", value: 1)
        let options = CountlyOtelMetricOptions()
        options.unit = "{item}"
        options.metricDescription = "Items in the cart"
        otel.recordMetric("cart.size", value: 2, options: options)
        otel.recordMetric("cart.size", value: 3, options: options)
        waitForFlush()

        XCTAssertEqual(metrics.count, 2, "a metric with another unit is another metric")
        let metric = try XCTUnwrap(metrics.first { $0["unit"] as? String == "{item}" })
        XCTAssertEqual(metric.name, "cart.size")
        XCTAssertEqual(metric["description"] as? String, "Items in the cart")
        XCTAssertNil(metric["sum"])
        let points = Self.points(metric)
        XCTAssertEqual(points.compactMap { $0["asDouble"] as? Double }, [3])
        let time = try XCTUnwrap((points.first?["timeUnixNano"] as? String).flatMap(Double.init))
        XCTAssertEqual(time / 1e9, Date().timeIntervalSince1970, accuracy: 30)
        XCTAssertNil(points.first?["startTimeUnixNano"])
    }

    func test_counter_sendsTheDifferenceSinceTheLastExport() throws {
        startOtel()
        record("taps", 1, type: .counter)
        record("taps", 2.5, type: .counter)
        waitForFlush()
        record("taps", 4, type: .counter)
        waitForFlush()
        waitForFlush()

        XCTAssertEqual(
            values("taps"), [3.5, 4], "each export starts again from 0, and one without values sends nothing")
        let sums = metrics.compactMap { $0["sum"] as? [String: Any] }
        XCTAssertEqual(sums.compactMap { $0["aggregationTemporality"] as? Int }, [1, 1])
        XCTAssertEqual(sums.compactMap { $0["isMonotonic"] as? Bool }, [true, true])
        let points = metrics.flatMap { Self.points($0) }
        let starts = points.compactMap { ($0["startTimeUnixNano"] as? String).flatMap(UInt64.init) }
        let ends = points.compactMap { ($0["timeUnixNano"] as? String).flatMap(UInt64.init) }
        XCTAssertEqual(starts.count, 2)
        XCTAssertEqual(ends.count, 2)
        let edges = zip(starts, ends).flatMap { [$0, $1] }
        XCTAssertEqual(edges, edges.sorted(), "each interval ends before the next one starts")
    }

    func test_attributes_separateTheValues() throws {
        startOtel()
        record("taps", 1, type: .counter, attributes: ["button": "buy", "page": 1])
        record("taps", 1, type: .counter, attributes: ["page": 1, "button": "buy"])
        record("taps", 1, type: .counter, attributes: ["button": "cancel", "page": 1])
        record("taps", 1, type: .counter, attributes: ["button": "buy", "page": "1"])
        waitForFlush()

        XCTAssertEqual(metrics.count, 1)
        let points = Self.points(metrics.first)
        let sums = points.map { point -> String in
            let attributes = Self.plain(point["attributes"])
            let page = attributes["page"] is Int ? "number" : "text"
            return "\(attributes["button"] ?? "") \(page) \(point["asDouble"] ?? "")"
        }
        XCTAssertEqual(Set(sums), ["buy number 2", "cancel number 1", "buy text 1"])
    }

    func test_unusualNumbers() {
        startOtel()
        record("zero", 0)
        record("negative", -12.5)
        record("large", Double.greatestFiniteMagnitude)
        record("small", Double.leastNonzeroMagnitude)
        record("zero counter", 0, type: .counter)
        record("ignored", .nan)
        record("ignored", .infinity)
        record("ignored", -.infinity)
        record("ignored", .nan, type: .counter)
        record("ignored", -1, type: .counter)
        record("overflow", Double.greatestFiniteMagnitude, type: .counter)
        record("overflow", Double.greatestFiniteMagnitude, type: .counter)
        record("", 1)
        waitForFlush()

        XCTAssertEqual(values("zero"), [0])
        XCTAssertEqual(values("negative"), [-12.5])
        XCTAssertEqual(values("large"), [Double.greatestFiniteMagnitude])
        XCTAssertEqual(values("small"), [Double.leastNonzeroMagnitude])
        XCTAssertEqual(values("zero counter"), [0])
        XCTAssertEqual(values("overflow"), [Double.greatestFiniteMagnitude])
        XCTAssertEqual(metrics.count, 6)
    }

    func test_unknownType_isAGauge() {
        startOtel()
        record("metric", 1, type: CLYOtelMetricType(rawValue: "histogram"))
        record("metric", 2, type: CLYOtelMetricType(rawValue: "histogram"))
        waitForFlush()
        XCTAssertEqual(values("metric"), [2])
        XCTAssertNotNil(metrics.first?["gauge"])
    }

    func test_tooManySetsOfAttributes_areBounded() {
        startOtel()
        for index in 0..<1005 { record("metric", 1, type: .counter, attributes: ["index": index]) }
        // a set that is already counted goes on
        record("metric", 1, type: .counter, attributes: ["index": 0])
        XCTAssertEqual(CLYOtelRunningEngine()?.metricStore.droppedCount, 5)
        waitForFlush()
        XCTAssertEqual(metrics.count, 10, "a metric with many values is split into records of 100")
        XCTAssertEqual(values("metric").count, 1000)
        XCTAssertEqual(values("metric").reduce(0, +), 1001)
    }

    /// Keeps the warnings the SDK logs.
    private final class WarningLog: NSObject, CountlyLoggerDelegate {
        private(set) var warnings: [String] = []
        func internalLog(_ log: String, with level: CLYInternalLogLevel) {
            if level == CLYInternalLogLevelWarning { warnings.append(log) }
        }
    }

    func test_tooManySetsOfAttributes_areWarnedAboutOnceInAnInterval() {
        startOtel()
        let log = WarningLog()
        CountlyCommon.sharedInstance().loggerDelegate = log
        for index in 0..<1005 { record("metric", 1, attributes: ["index": index]) }
        CountlyCommon.sharedInstance().loggerDelegate = nil
        XCTAssertEqual(log.warnings.filter { $0.contains("too many different sets of attributes") }.count, 1)
    }

    func test_exportInterval_sendsWithoutAFlush() {
        startOtel { $0.metricExportIntervalMillis = 100 }
        record("first", 1)
        assertEventually("the first export") { self.values("first") == [1] }
        record("second", 2)
        assertEventually("the second export") { self.values("second") == [2] }
    }

    func test_exportThatEndsDuringASlowRequest_followsItAtOnce() {
        server.handler = { _ in .init(delay: 1) }
        startOtel { $0.metricExportIntervalMillis = 100 }
        record("first", 1)
        assertEventually("the first request, which is not answered yet") { self.values("first") == [1] }
        record("second", 2)
        assertEventually("the second export") { self.values("second") == [2] }
    }

    func test_manyThreads_countEveryValue() {
        startOtel()
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for _ in 0..<200 { record("taps", 1, type: .counter) }
        }
        waitForFlush()
        XCTAssertEqual(values("taps"), [1600])
    }
}

/// Logs as the server receives them.
final class CountlyOtelLogTests: CountlyOtelTestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        startCountly()
    }

    private func emit(_ body: String, _ customize: (CountlyOtelLogOptions) -> Void) {
        let options = CountlyOtelLogOptions()
        customize(options)
        otel.emitLog(body, options: options)
    }

    private func log(_ body: String) throws -> Received {
        try XCTUnwrap(logs.first { ($0["body"] as? [String: String])?["stringValue"] == body }, "no log \(body)")
    }

    func test_severities_haveTheNumbersOfOTLP() throws {
        startOtel()
        struct Case {
            let severity: CLYOtelSeverity
            let number: Int
            let text: String
        }
        let cases = [
            Case(severity: .trace, number: 1, text: "TRACE"),
            Case(severity: .debug, number: 5, text: "DEBUG"),
            Case(severity: .info, number: 9, text: "INFO"),
            Case(severity: .warn, number: 13, text: "WARN"),
            Case(severity: .error, number: 17, text: "ERROR"),
            Case(severity: .fatal, number: 21, text: "FATAL"),
            Case(severity: CLYOtelSeverity(rawValue: "ERROR"), number: 17, text: "ERROR"),
            Case(severity: CLYOtelSeverity(rawValue: "loud"), number: 9, text: "INFO")
        ]
        for item in cases { emit("severity \(item.severity.rawValue)") { $0.severity = item.severity } }
        otel.emitLog("plain")
        emit("number") {
            $0.severity = .info
            $0.severityNumber = 18
        }
        emit("number out of range") {
            $0.severity = .warn
            $0.severityNumber = 25
        }
        waitForFlush()

        for item in cases {
            XCTAssertEqual(try log("severity \(item.severity.rawValue)")["severityNumber"] as? Int, item.number)
            XCTAssertEqual(try log("severity \(item.severity.rawValue)")["severityText"] as? String, item.text)
        }
        XCTAssertEqual(try log("plain")["severityNumber"] as? Int, 9)
        XCTAssertEqual(try log("number")["severityNumber"] as? Int, 18)
        XCTAssertEqual(try log("number")["severityText"] as? String, "ERROR")
        XCTAssertEqual(try log("number out of range")["severityNumber"] as? Int, 13)
    }

    func test_log_hasItsTimeAndAttributes() throws {
        startOtel()
        emit("saved") { $0.attributes = ["count": 3, "url.full": "https://example.com/?token=abc"] }
        waitForFlush()
        let log = try log("saved")
        XCTAssertEqual(log.attributes["count"] as? Int, 3)
        XCTAssertEqual(log.attributes["url.full"] as? String, "https://example.com/?token=REDACTED")
        let time = try XCTUnwrap((log["timeUnixNano"] as? String).flatMap(Double.init))
        XCTAssertEqual(time / 1e9, Date().timeIntervalSince1970, accuracy: 30)
        XCTAssertEqual(log["observedTimeUnixNano"] as? String, log["timeUnixNano"] as? String)
        XCTAssertNil(log["traceId"])
        XCTAssertNil(log["spanId"])
    }

    func test_logOfASpan_carriesItsIDs() throws {
        startOtel()
        let span = otel.startSpan("span")
        emit("in the span") { $0.span = span }
        span.end()
        emit("after the span") { $0.span = span }
        waitForFlush()
        for body in ["in the span", "after the span"] {
            XCTAssertEqual(try log(body)["traceId"] as? String, span.traceID)
            XCTAssertEqual(try log(body)["spanId"] as? String, span.spanID)
            XCTAssertEqual(try log(body)["flags"] as? Int, 1)
        }
        XCTAssertEqual(spans.first?["traceId"] as? String, span.traceID)
    }

    func test_logOfAnUnsampledSpan_saysSo() throws {
        startOtel { $0.sampleRate = 0 }
        let span = otel.startSpan("span")
        emit("in the span") { $0.span = span }
        waitForFlush()
        XCTAssertEqual(try log("in the span")["traceId"] as? String, span.traceID)
        XCTAssertEqual(try log("in the span")["flags"] as? Int, 0)
    }

    func test_body_isRequiredAndCutToWhatTheServerKeeps() throws {
        startOtel()
        otel.emitLog("")
        otel.emitLog(String(repeating: "a", count: 70_000))
        waitForFlush()
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual((logs.first?["body"] as? [String: String])?["stringValue"]?.count, 65_536)
    }
}
