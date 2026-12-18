//
//  CountlyOtelConfigTests.swift
//  CountlyTests
//

import XCTest

@testable import Countly
@testable import CountlyOtel

/// Every option with its default and its invalid values, and the order of the start of telemetry and of the SDK.
final class CountlyOtelConfigTests: CountlyOtelTestCase {

    func test_defaults() {
        let config = CountlyOtelConfig()
        XCTAssertTrue(config.enabled)
        XCTAssertNil(config.endpoint)
        XCTAssertEqual(config.sampleRate, 1)
        XCTAssertEqual(config.keepSlowerThanMs, 3000)
        XCTAssertTrue(config.resourceAttributes.isEmpty)
        XCTAssertTrue(config.headers.isEmpty)
        XCTAssertFalse(config.autoInstrument)
        XCTAssertTrue(config.instrumentNetwork)
        XCTAssertTrue(config.instrumentScreens)
        XCTAssertTrue(config.instrumentAppStart)
        XCTAssertTrue(config.deviceMetrics)
        XCTAssertTrue(config.captureErrors)
        XCTAssertTrue(config.propagateTargets.isEmpty)
        XCTAssertEqual(config.maxQueueSize, 2048)
        XCTAssertEqual(config.maxBatchSize, 512)
        XCTAssertEqual(config.scheduledDelayMillis, 5000)
        XCTAssertEqual(config.metricExportIntervalMillis, 10000)
        XCTAssertEqual(config.attributeCountLimit, 128)
        XCTAssertEqual(config.attributeValueLengthLimit, 1024)
    }

    func test_invalidValues_keepTheValueBefore() {
        let config = CountlyOtelConfig()
        config.sampleRate = 0.5
        for rate in [-0.1, 1.1, Double.nan, Double.infinity] { config.sampleRate = rate }
        XCTAssertEqual(config.sampleRate, 0.5)
        config.keepSlowerThanMs = 500
        config.keepSlowerThanMs = 0
        XCTAssertEqual(config.keepSlowerThanMs, 500)
        config.sampleRate = 0
        XCTAssertEqual(config.sampleRate, 0)

        config.endpoint = "https://collector.example.com"
        for endpoint in ["", "collector", "ftp://collector.example.com", "https://"] { config.endpoint = endpoint }
        XCTAssertEqual(config.endpoint, "https://collector.example.com")
        config.endpoint = nil
        XCTAssertNil(config.endpoint)

        let negative = UInt(bitPattern: -1)
        for invalid in [0, negative] {
            config.maxQueueSize = invalid
            config.maxBatchSize = invalid
            config.scheduledDelayMillis = invalid
            config.metricExportIntervalMillis = invalid
            config.attributeCountLimit = invalid
            config.attributeValueLengthLimit = invalid
        }
        XCTAssertEqual(config.maxQueueSize, 2048)
        XCTAssertEqual(config.maxBatchSize, 512)
        XCTAssertEqual(config.scheduledDelayMillis, 5000)
        XCTAssertEqual(config.metricExportIntervalMillis, 10000)
        XCTAssertEqual(config.attributeCountLimit, 128)
        XCTAssertEqual(config.attributeValueLengthLimit, 1024)

        config.setValue(["a": "1", "b": 2] as [String: Any], forKey: "headers")
        XCTAssertEqual(config.headers, ["a": "1"])
        config.setValue(["a.example.com", 5, ""] as [Any], forKey: "propagateTargets")
        XCTAssertEqual(config.propagateTargets, ["a.example.com"])
    }

    func test_beforeTheStart_everyCallIsSafeAndNothingIsSent() {
        startCountly()
        let options = CountlyOtelLogOptions()
        let span = otel.startSpan("early")
        options.span = span
        span.setAttribute("key", value: "value")
        span.addEvent("event")
        span.recordError(URLError(.timedOut))
        span.end()
        otel.recordMetric("early", value: 1)
        otel.emitLog("early", options: options)
        otel.recordScreen("early")
        otel.reportTrace("early", type: "network", startTimeMs: 1, endTimeMs: 2, metrics: nil, attributes: nil)
        otel.stop()
        waitForFlush()

        XCTAssertFalse(otel.isActive())
        XCTAssertEqual(span.traceID, "")
        XCTAssertEqual(span.spanID, "")
        XCTAssertEqual(span.traceparent, "")
        XCTAssertEqual(telemetryRequests.count, 0)
    }

    func test_disabled_recordsNothing() {
        startCountly()
        startOtel { $0.enabled = false }
        XCTAssertFalse(otel.isActive())
        otel.startSpan("span").end()
        waitForFlush()
        XCTAssertEqual(telemetryRequests.count, 0)
    }

    func test_startedBeforeTheSDK_worksOnceTheSDKStarts() {
        startOtel()
        XCTAssertFalse(otel.isActive())
        otel.startSpan("too early").end()

        startCountly()
        XCTAssertTrue(otel.isActive())
        otel.startSpan("in time").end()
        waitForFlush()
        XCTAssertEqual(spans.map(\.name), ["in time"])
    }

    func test_startedTwice_keepsTheFirstConfiguration() {
        startCountly()
        startOtel { $0.resourceAttributes = ["service.name": "first"] }
        otel.startSpan("one").end()
        startOtel { $0.resourceAttributes = ["service.name": "second"] }
        otel.startSpan("two").end()
        waitForFlush()
        XCTAssertEqual(Set(spans.compactMap(\.name)), ["one", "two"])
        XCTAssertEqual(Set(spans.compactMap { $0.resource["service.name"] as? String }), ["first"])
    }

    func test_changingTheConfigurationAfterTheStart_hasNoEffect() {
        startCountly()
        let config = quietConfig()
        config.resourceAttributes = ["service.name": "before"]
        otel.start(with: config)
        config.resourceAttributes = ["service.name": "after"]
        config.sampleRate = 0
        otel.startSpan("span").end()
        waitForFlush()
        XCTAssertEqual(spans.map { $0.resource["service.name"] as? String }, ["before"])
    }

    func test_stop_sendsWhatWaitsAndDropsRunningSpans() {
        startCountly()
        startOtel()
        let running = otel.startSpan("running")
        otel.startSpan("finished").end()
        otel.recordMetric("metric", value: 1)
        otel.emitLog("log")
        otel.stop()
        running.end()
        XCTAssertFalse(otel.isActive())
        assertEventually("the waiting telemetry arrives") { self.telemetryRequests.count == 3 }
        XCTAssertEqual(spans.map(\.name), ["finished"])
        XCTAssertEqual(metrics.map(\.name), ["metric"])
        XCTAssertEqual(logs.count, 1)

        startOtel { $0.resourceAttributes = ["service.name": "again"] }
        otel.startSpan("after").end()
        waitForFlush()
        XCTAssertEqual(spans.map(\.name), ["finished", "after"])
        XCTAssertEqual(spans.last?.resource["service.name"] as? String, "again")
    }

    func test_resource_describesTheAppAndNeverHoldsTheAppKey() {
        startCountly()
        startOtel {
            $0.resourceAttributes = ["deployment.environment.name": "test", "service.namespace": "shop", "build": 7]
        }
        otel.startSpan("span").end()
        otel.recordMetric("metric", value: 1)
        otel.emitLog("log")
        waitForFlush()

        let expectedName = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        for received in [spans.first, metrics.first, logs.first] {
            let resource = received?.resource ?? [:]
            XCTAssertEqual(resource["service.name"] as? String, expectedName)
            XCTAssertEqual(resource["service.version"] as? String, CountlyDeviceInfo.appVersion())
            XCTAssertEqual(resource["device.id"] as? String, "device-1")
            XCTAssertEqual(resource["telemetry.sdk.name"] as? String, "countly-otel-ios")
            XCTAssertEqual(resource["telemetry.sdk.version"] as? String, TestUtils.SDK_VERSION)
            XCTAssertEqual(resource["telemetry.sdk.language"] as? String, "swift")
            XCTAssertEqual(resource["deployment.environment.name"] as? String, "test")
            XCTAssertEqual(resource["service.namespace"] as? String, "shop")
            XCTAssertEqual(resource["build"] as? Int, 7)
        }
        for request in telemetryRequests {
            XCTAssertFalse("\(request.json)".contains(appKey))
            XCTAssertFalse(request.path.contains(appKey))
        }
    }

    func test_resourceAttributes_replaceTheServiceButNotWhatTheSDKSets() {
        startCountly()
        startOtel {
            $0.resourceAttributes = [
                "service.name": "checkout", "service.version": "9", "device.id": "fake",
                "telemetry.sdk.name": "fake", "telemetry.sdk.version": "fake", "telemetry.sdk.language": "fake"
            ]
        }
        otel.startSpan("span").end()
        waitForFlush()
        let resource = spans.first?.resource ?? [:]
        XCTAssertEqual(resource["service.name"] as? String, "checkout")
        XCTAssertEqual(resource["service.version"] as? String, "9")
        XCTAssertEqual(resource["device.id"] as? String, "device-1")
        XCTAssertEqual(resource["telemetry.sdk.name"] as? String, "countly-otel-ios")
        XCTAssertEqual(resource["telemetry.sdk.version"] as? String, TestUtils.SDK_VERSION)
        XCTAssertEqual(resource["telemetry.sdk.language"] as? String, "swift")
    }

    func test_request_carriesTheAppKeyInItsHeaderOnly() throws {
        startCountly()
        startOtel { $0.headers = ["X-Tenant": "a", "X-Countly-App-Key": "fake", "Content-Type": "text/plain"] }
        otel.startSpan("span").end()
        waitForFlush()
        let request = try XCTUnwrap(traceRequests.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/v2/v1/traces")
        XCTAssertEqual(request.headers["x-countly-app-key"], appKey)
        XCTAssertEqual(request.headers["content-type"], "application/json")
        XCTAssertEqual(request.headers["x-tenant"], "a")
    }

    func test_customEndpoint_getsTelemetryWithoutTheAppKey() throws {
        let collector = CountlyOtelTestServer()
        try collector.start()
        defer { collector.stop() }
        startCountly()
        startOtel {
            $0.endpoint = collector.url + "/collect/"
            $0.headers = ["Authorization": "Bearer abc"]
        }
        otel.startSpan("span").end()
        otel.recordMetric("metric", value: 1)
        otel.emitLog("log")
        waitForFlush()
        XCTAssertEqual(
            Set(collector.requests(to: "/").map(\.path)),
            ["/collect/v1/traces", "/collect/v1/metrics", "/collect/v1/logs"])
        for request in collector.requests(to: "/") {
            XCTAssertNil(request.headers["x-countly-app-key"])
            XCTAssertEqual(request.headers["authorization"], "Bearer abc")
        }
        XCTAssertEqual(telemetryRequests.count, 0)
    }

    func test_endpointOnTheServerOfTheSDK_getsTheAppKey() throws {
        startCountly()
        startOtel { $0.endpoint = self.server.url + "/proxy" }
        otel.startSpan("span").end()
        waitForFlush()
        XCTAssertEqual(server.requests(to: "/proxy/v1/traces").map { $0.headers["x-countly-app-key"] }, [appKey])
    }
}
