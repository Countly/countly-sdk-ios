//
//  CountlyOtelSpanTests.swift
//  CountlyTests
//

import XCTest

@testable import Countly
@testable import CountlyOtel

/// Spans as the server receives them.
final class CountlyOtelSpanTests: CountlyOtelTestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        startCountly()
    }

    /// Starts a span with options.
    private func startSpan(_ name: String, _ customize: (CountlyOtelSpanOptions) -> Void) -> CountlyOtelSpan {
        let options = CountlyOtelSpanOptions()
        customize(options)
        return otel.startSpan(name, options: options)
    }

    /// The span with a name, out of those the server got.
    private func span(_ name: String) throws -> Received {
        try XCTUnwrap(spans.first { $0.name == name }, "no span named \(name)")
    }

    func test_span_hasItsIDsKindTimesAndScope() throws {
        startOtel()
        let before = Date().timeIntervalSince1970
        let started = otel.startSpan("checkout")
        started.end()
        let after = Date().timeIntervalSince1970
        waitForFlush()

        let span = try span("checkout")
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(span["traceId"] as? String, started.traceID)
        XCTAssertEqual(span["spanId"] as? String, started.spanID)
        XCTAssertNotNil(started.traceID.range(of: "^[0-9a-f]{32}$", options: .regularExpression))
        XCTAssertNotNil(started.spanID.range(of: "^[0-9a-f]{16}$", options: .regularExpression))
        XCTAssertNil(span["parentSpanId"])
        XCTAssertEqual(span["kind"] as? Int, 1)
        XCTAssertEqual((span["status"] as? [String: Any])?.count, 0)
        XCTAssertEqual(span["droppedAttributesCount"] as? Int, 0)
        XCTAssertEqual(span["droppedEventsCount"] as? Int, 0)
        let start = try XCTUnwrap((span["startTimeUnixNano"] as? String).flatMap(UInt64.init))
        let end = try XCTUnwrap((span["endTimeUnixNano"] as? String).flatMap(UInt64.init))
        XCTAssertLessThanOrEqual(start, end)
        XCTAssertGreaterThanOrEqual(Double(start) / 1e9, before - 0.01)
        XCTAssertLessThanOrEqual(Double(end) / 1e9, after + 0.01)

        let resources = try XCTUnwrap(traceRequests.first?.json["resourceSpans"] as? [[String: Any]])
        let scope = (resources.first?["scopeSpans"] as? [[String: Any]])?.first?["scope"] as? [String: String]
        XCTAssertEqual(scope, ["name": "countly-otel-ios", "version": TestUtils.SDK_VERSION])
    }

    func test_kinds_haveTheNumbersOfOTLP() throws {
        startOtel()
        let kinds: [(CLYOtelSpanKind, Int)] = [
            (.internal, 1), (.server, 2), (.client, 3), (.producer, 4), (.consumer, 5),
            (CLYOtelSpanKind(rawValue: "CLIENT"), 3), (CLYOtelSpanKind(rawValue: "unknown"), 1)
        ]
        for (kind, _) in kinds { startSpan(kind.rawValue) { $0.kind = kind }.end() }
        waitForFlush()
        for (kind, number) in kinds { XCTAssertEqual(try span(kind.rawValue)["kind"] as? Int, number, kind.rawValue) }
    }

    func test_children_shareTheTraceOfTheirParent() throws {
        startOtel()
        let parent = otel.startSpan("parent")
        let child = startSpan("child") { $0.parent = parent }
        let grandchild = startSpan("grandchild") { $0.parent = child }
        grandchild.end()
        child.end()
        parent.end()
        // a parent that has ended can still get children
        let late = startSpan("late") { $0.parent = parent }
        late.end()
        waitForFlush()

        XCTAssertEqual(Set(spans.compactMap { $0["traceId"] as? String }), [parent.traceID])
        XCTAssertEqual(Set(spans.compactMap { $0["spanId"] as? String }).count, 4)
        XCTAssertEqual(try span("child")["parentSpanId"] as? String, parent.spanID)
        XCTAssertEqual(try span("grandchild")["parentSpanId"] as? String, child.spanID)
        XCTAssertEqual(try span("late")["parentSpanId"] as? String, parent.spanID)
    }

    func test_remoteParent_isJoinedOnlyWhenItsIDsAreValid() throws {
        startOtel()
        let traceID = "4bf92f3577b34da6a3ce929d0e0e4736"
        startSpan("joined") {
            $0.traceID = traceID.uppercased()
            $0.parentSpanID = "00f067aa0ba902b7"
        }.end()
        startSpan("badTrace") {
            $0.traceID = "xyz"
            $0.parentSpanID = "00f067aa0ba902b7"
        }.end()
        startSpan("noSpan") { $0.traceID = traceID }.end()
        waitForFlush()

        XCTAssertEqual(try span("joined")["traceId"] as? String, traceID)
        XCTAssertEqual(try span("joined")["parentSpanId"] as? String, "00f067aa0ba902b7")
        for name in ["badTrace", "noSpan"] {
            XCTAssertNotEqual(try span(name)["traceId"] as? String, traceID)
            XCTAssertNil(try span(name)["parentSpanId"])
        }
    }

    func test_traceparent_namesTheSpanAndWhetherItIsSampled() {
        startOtel()
        let sampled = otel.startSpan("sampled")
        XCTAssertEqual(sampled.traceparent, "00-\(sampled.traceID)-\(sampled.spanID)-01")
        otel.stop()
        startOtel { $0.sampleRate = 0 }
        let unsampled = otel.startSpan("unsampled")
        XCTAssertEqual(unsampled.traceparent, "00-\(unsampled.traceID)-\(unsampled.spanID)-00")
        XCTAssertEqual(unsampled.traceID.count, 32)
    }

    func test_attributes_ofEveryType() throws {
        startOtel()
        let span = startSpan("span") { $0.attributes = ["initial": "yes", "replaced": 1] }
        span.setAttribute("text", value: "a")
        span.setAttribute("integer", value: 42)
        span.setAttribute("big", value: Int64.max)
        span.setAttribute("double", value: 1.25)
        span.setAttribute("boolean", value: true)
        span.setAttribute("list", value: ["a", "b"])
        span.setAttribute("map", value: ["k": 1])
        span.setAttributes(["replaced": 2, "more": false])
        span.setAttribute("", value: "no key")
        span.setAttribute("date", value: Date())
        span.setAttribute("nan", value: Double.nan)
        span.end()
        span.setAttribute("late", value: "ignored")
        waitForFlush()

        let attributes = try self.span("span").attributes
        XCTAssertEqual(
            Set(attributes.keys),
            ["initial", "replaced", "text", "integer", "big", "double", "boolean", "list", "map", "more"])
        XCTAssertEqual(attributes["initial"] as? String, "yes")
        XCTAssertEqual(attributes["replaced"] as? Int, 2)
        XCTAssertEqual(attributes["text"] as? String, "a")
        XCTAssertEqual(attributes["integer"] as? Int, 42)
        XCTAssertEqual(attributes["big"] as? Int, Int.max)
        XCTAssertEqual(attributes["double"] as? Double, 1.25)
        XCTAssertEqual(attributes["boolean"] as? Bool, true)
        XCTAssertEqual(attributes["list"] as? [String], ["a", "b"])
        XCTAssertEqual(attributes["map"] as? [String: Int], ["k": 1])
        XCTAssertEqual(attributes["more"] as? Bool, false)
    }

    func test_attributeValue_isTakenWhenItIsSet() throws {
        startOtel()
        let list = NSMutableArray(array: ["a"])
        let text = NSMutableString(string: "before")
        let span = otel.startSpan("span")
        span.setAttribute("list", value: list)
        span.setAttribute("text", value: text)
        list.add("b")
        text.setString("after")
        span.end()
        waitForFlush()
        XCTAssertEqual(try self.span("span").attributes["list"] as? [String], ["a"])
        XCTAssertEqual(try self.span("span").attributes["text"] as? String, "before")
    }

    func test_attributeLimits_dropFurtherOnesAndCutLongValues() throws {
        startOtel {
            $0.attributeCountLimit = 3
            $0.attributeValueLengthLimit = 5
        }
        let span = otel.startSpan("span")
        for index in 0..<10 { span.setAttribute("key\(index)", value: "value \(index)") }
        span.setAttribute("key0", value: "replaced")
        span.addEvent("event", attributes: ["a": 1, "b": 2, "c": 3, "d": 4])
        span.end()
        waitForFlush()

        let received = try self.span("span")
        XCTAssertEqual(received.attributes as? [String: String], ["key0": "repla", "key1": "value", "key2": "value"])
        XCTAssertEqual(received["droppedAttributesCount"] as? Int, 7)
        let event = try XCTUnwrap((received["events"] as? [[String: Any]])?.first)
        XCTAssertEqual(CountlyOtelTestCase.plain(event["attributes"]) as? [String: Int], ["a": 1, "b": 2, "c": 3])
        XCTAssertEqual(event["droppedAttributesCount"] as? Int, 1)
    }

    func test_secretsInURLAttributes_areRedacted() throws {
        startOtel()
        let span = otel.startSpan("span")
        span.setAttribute("url.full", value: "https://user:pw@example.com/a?token=abc&page=1")
        span.setAttribute("url.query", value: "sig=abc&page=1")
        span.setAttribute("http.url", value: "https://example.com/?password=abc")
        span.end()
        waitForFlush()
        let attributes = try self.span("span").attributes
        XCTAssertEqual(attributes["url.full"] as? String, "https://REDACTED@example.com/a?token=REDACTED&page=1")
        XCTAssertEqual(attributes["url.query"] as? String, "sig=REDACTED&page=1")
        XCTAssertEqual(attributes["http.url"] as? String, "https://example.com/?password=REDACTED")
    }

    func test_events_haveTheirNameTimeAndAttributes() throws {
        startOtel()
        let span = startSpan("span") { $0.startTimeMs = 1_700_000_000_000 }
        span.addEvent("plain")
        span.addEvent("detailed", attributes: ["step": 2])
        span.addEvent("timed", attributes: nil, timeMs: 1_700_000_000_500)
        span.addEvent("")
        span.end()
        span.addEvent("late")
        waitForFlush()

        let events = try XCTUnwrap(try self.span("span")["events"] as? [[String: Any]])
        XCTAssertEqual(events.compactMap { $0["name"] as? String }, ["plain", "detailed", "timed"])
        let detailed = events.first { $0["name"] as? String == "detailed" }
        XCTAssertEqual(CountlyOtelTestCase.plain(detailed?["attributes"])["step"] as? Int, 2)
        XCTAssertEqual(events.last?["timeUnixNano"] as? String, "1700000000500000000")
        let time = try XCTUnwrap((events.first?["timeUnixNano"] as? String).flatMap(Double.init))
        XCTAssertEqual(time / 1e9, Date().timeIntervalSince1970, accuracy: 30)
    }

    func test_moreEventsThanTheServerKeeps_areCounted() throws {
        startOtel()
        let span = otel.startSpan("span")
        for index in 0..<130 { span.addEvent("event \(index)") }
        span.end()
        waitForFlush()
        let received = try self.span("span")
        XCTAssertEqual((received["events"] as? [Any])?.count, 128)
        XCTAssertEqual(received["droppedEventsCount"] as? Int, 2)
    }

    func test_exceptionsAndErrors_becomeEventsAndFailTheSpan() throws {
        startOtel()
        let withException = otel.startSpan("exception")
        withException.recordException(NSException(name: .rangeException, reason: "index 5", userInfo: nil))
        withException.end()
        let withError = otel.startSpan("error")
        withError.recordError(NSError(domain: "shop", code: 7, userInfo: [NSLocalizedDescriptionKey: "Out of stock"]))
        withError.end()
        waitForFlush()

        func event(_ name: String) throws -> [String: Any] {
            let event = try XCTUnwrap((try span(name)["events"] as? [[String: Any]])?.first)
            XCTAssertEqual(event["name"] as? String, "exception")
            return CountlyOtelTestCase.plain(event["attributes"])
        }
        XCTAssertEqual(
            try event("exception") as? [String: String],
            ["exception.type": "NSRangeException", "exception.message": "index 5"])
        XCTAssertEqual(
            try event("error") as? [String: String], ["exception.type": "shop:7", "exception.message": "Out of stock"])
        XCTAssertEqual(try span("exception")["status"] as? NSDictionary, ["code": 2, "message": "index 5"])
        XCTAssertEqual(try span("error")["status"] as? NSDictionary, ["code": 2, "message": "Out of stock"])
    }

    func test_status_followsTheOrderOfOpenTelemetry() throws {
        startOtel()
        struct Case {
            let name: String
            let statuses: [(CLYOtelStatus, String?)]
            let expected: NSDictionary
        }
        let why: NSDictionary = ["code": 2, "message": "why"]
        let cases = [
            Case(name: "ok", statuses: [(.ok, "not kept")], expected: ["code": 1]),
            Case(name: "error", statuses: [(.error, "why")], expected: why),
            Case(name: "ok stays", statuses: [(.ok, nil), (.error, "late")], expected: ["code": 1]),
            Case(name: "ok after error", statuses: [(.error, "why"), (.ok, nil)], expected: ["code": 1]),
            Case(name: "unset changes nothing", statuses: [(.error, "why"), (.unset, nil)], expected: why),
            Case(name: "unknown changes nothing", statuses: [(CLYOtelStatus(rawValue: "weird"), nil)], expected: [:])
        ]
        for item in cases {
            let span = otel.startSpan(item.name)
            for (status, message) in item.statuses { span.setStatus(status, message: message) }
            span.end()
            span.setStatus(.error)
        }
        waitForFlush()
        for item in cases {
            XCTAssertEqual(try span(item.name)["status"] as? NSDictionary, item.expected, item.name)
        }
    }

    func test_endedTwice_isSentOnce() {
        startOtel()
        let span = otel.startSpan("span")
        span.end()
        span.end()
        span.end(atTimeMs: 1_700_000_000_000)
        waitForFlush()
        XCTAssertEqual(spans.count, 1)
    }

    func test_neverEnded_isNotSentAndNotKept() {
        startOtel()
        weak var weakSpan: CountlyOtelSpan?
        autoreleasepool {
            let span = otel.startSpan("forgotten")
            span.setAttribute("key", value: "value")
            weakSpan = span
            XCTAssertNotNil(weakSpan)
        }
        XCTAssertNil(weakSpan)
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 0)
    }

    func test_explicitTimes_areKeptExactly() throws {
        startOtel()
        startSpan("past") { $0.startTimeMs = 1_700_000_000_001 }.end(atTimeMs: 1_700_000_000_251)
        startSpan("backwards") { $0.startTimeMs = 1_700_000_000_000 }.end(atTimeMs: 1_600_000_000_000)
        startSpan("invalid start") { $0.startTimeMs = -5 }.end(atTimeMs: -5)
        waitForFlush()

        XCTAssertEqual(try span("past")["startTimeUnixNano"] as? String, "1700000000001000000")
        XCTAssertEqual(try span("past")["endTimeUnixNano"] as? String, "1700000000251000000")
        XCTAssertEqual(try span("backwards")["endTimeUnixNano"] as? String, "1700000000000000000")
        for key in ["startTimeUnixNano", "endTimeUnixNano"] {
            let time = try XCTUnwrap((try span("invalid start")[key] as? String).flatMap(Double.init))
            XCTAssertEqual(time / 1e9, Date().timeIntervalSince1970, accuracy: 30)
        }
    }

    func test_spanWithoutAName_recordsNothing() {
        startOtel()
        let span = otel.startSpan("")
        XCTAssertEqual(span.traceparent, "")
        span.end()
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 0)
    }

    // MARK: - Sampling

    func test_sampleRateZero_sendsNoTraceButMetricsAndLogs() {
        startOtel { $0.sampleRate = 0 }
        let parent = otel.startSpan("parent")
        startSpan("child") { $0.parent = parent }.end()
        parent.end()
        otel.recordMetric("metric", value: 1)
        otel.emitLog("log")
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 0)
        XCTAssertEqual(metrics.count, 1)
        XCTAssertEqual(logs.count, 1)
    }

    func test_sampleRateBetween_keepsWholeTracesInTheRightShare() {
        startOtel { $0.sampleRate = 0.5 }
        let total = 600
        for _ in 0..<total {
            let parent = otel.startSpan("parent")
            startSpan("child") { $0.parent = parent }.end()
            parent.end()
        }
        waitForFlush()
        let sentSpans = spans
        let parents = Set(sentSpans.filter { $0.name == "parent" }.compactMap { $0["traceId"] as? String })
        let children = Set(sentSpans.filter { $0.name == "child" }.compactMap { $0["traceId"] as? String })
        XCTAssertEqual(parents, children)
        // six standard deviations around the half, so a correct sampler fails once in half a billion runs
        XCTAssertEqual(Double(parents.count), 300, accuracy: 74)
        XCTAssertEqual(sentSpans.filter { $0["traceState"] as? String != "ot=th:8" }.count, 0, "every span in the share stands for 2")
    }

    func test_outsideTheShare_aTraceThatWentWrongIsSentAndStandsForItself() throws {
        startOtel { $0.sampleRate = 0; $0.keepSlowerThanMs = 1000 }
        let failed = otel.startSpan("failed")
        startSpan("failed child") { $0.parent = failed }.end()
        failed.setStatus(.error)
        failed.end()
        let threw = otel.startSpan("threw")
        threw.recordException(NSException(name: .rangeException, reason: "out of stock", userInfo: nil))
        threw.end()
        startSpan("slow") { $0.startTimeMs = Int64(Date().timeIntervalSince1970 * 1000) - 1500 }.end()
        otel.startSpan("fine").end()
        let running = otel.startSpan("running")
        XCTAssertTrue(running.traceparent.hasSuffix("-00"), "other systems are told that the trace is not recorded")
        let underRunning = startSpan("failed under a running span") { $0.parent = running }
        underRunning.setStatus(.error)
        underRunning.end()
        waitForFlush()
        running.end()
        waitForFlush()
        let sent = spans
        XCTAssertEqual(sent.compactMap { $0.name }.sorted(), ["failed", "failed child", "failed under a running span", "running", "slow", "threw"])
        for span in sent {
            XCTAssertEqual(span["traceState"] as? String, "ot=th:0", span.name ?? "")
            XCTAssertEqual(span["flags"] as? Int, 1, span.name ?? "")
        }

        otel.stop()
        startOtel()
        otel.startSpan("at 1").end()
        waitForFlush()
        XCTAssertNil(try span("at 1")["traceState"], "no trace state when every trace is sent")
    }

    func test_remoteParent_isSampledWhateverTheRate() throws {
        startOtel { $0.sampleRate = 0 }
        startSpan("joined") {
            $0.traceID = "4bf92f3577b34da6a3ce929d0e0e4736"
            $0.parentSpanID = "00f067aa0ba902b7"
        }.end()
        waitForFlush()
        XCTAssertEqual(spans.map(\.name), ["joined"])
    }

    // MARK: - Legacy traces

    func test_reportTrace_bridgesLegacyTraces() throws {
        startOtel()
        otel.reportTrace(
            "/api/cart", type: "network", startTimeMs: 1_700_000_000_000, endTimeMs: 1_700_000_000_120,
            metrics: ["response_time": 120, "response_code": 200], attributes: ["region": "eu"])
        otel.reportTrace(
            "render", type: "device", startTimeMs: 1_700_000_000_000, endTimeMs: 1_700_000_000_005, metrics: nil,
            attributes: nil)
        otel.reportTrace("backwards", type: "device", startTimeMs: 10, endTimeMs: 5, metrics: nil, attributes: nil)
        waitForFlush()

        XCTAssertEqual(Set(spans.compactMap(\.name)), ["/api/cart", "render"])
        let network = try span("/api/cart")
        XCTAssertEqual(network["kind"] as? Int, 3)
        XCTAssertEqual(network["startTimeUnixNano"] as? String, "1700000000000000000")
        XCTAssertEqual(network["endTimeUnixNano"] as? String, "1700000000120000000")
        XCTAssertEqual(network.attributes["apm.response_time"] as? Int, 120)
        XCTAssertEqual(network.attributes["apm.response_code"] as? Int, 200)
        XCTAssertEqual(network.attributes["region"] as? String, "eu")
        XCTAssertEqual(try span("render")["kind"] as? Int, 1)
    }

    // MARK: - Threads

    func test_manyThreads_loseAndMixUpNothing() {
        startOtel { $0.maxQueueSize = 5000 }
        let shared = otel.startSpan("shared")
        DispatchQueue.concurrentPerform(iterations: 8) { thread in
            for index in 0..<50 {
                let span = otel.startSpan("span")
                span.setAttribute("id", value: "\(thread)-\(index)")
                shared.setAttribute("\(thread)", value: index)
                shared.addEvent("event")
                span.end()
            }
        }
        DispatchQueue.concurrentPerform(iterations: 8) { _ in shared.end() }
        waitForFlush()

        let ids = spans.filter { $0.name == "span" }.compactMap { $0.attributes["id"] as? String }
        XCTAssertEqual(ids.count, 400)
        XCTAssertEqual(Set(ids).count, 400)
        let sharedSpans = spans.filter { $0.name == "shared" }
        XCTAssertEqual(sharedSpans.count, 1)
        XCTAssertEqual(
            sharedSpans.first?.attributes as? [String: Int],
            Dictionary(uniqueKeysWithValues: (0..<8).map { ("\($0)", 49) }))
    }

    func test_loggerThatCallsBack_doesNotDeadlock() {
        final class Logger: NSObject, CountlyLoggerDelegate {
            var span: CountlyOtelSpan?
            func internalLog(_ log: String, with level: CLYInternalLogLevel) {
                guard let span, log.contains("leaving out an attribute") else { return }
                self.span = nil
                span.setAttribute("from the logger", value: true)
            }
        }
        Countly.sharedInstance().halt(true)
        let logger = Logger()
        startCountly { $0.loggerDelegate = logger }
        startOtel()
        let span = otel.startSpan("span")
        logger.span = span
        span.setAttribute("date", value: Date())
        span.end()
        waitForFlush()
        XCTAssertEqual(spans.first?.attributes["from the logger"] as? Bool, true)
    }
}
