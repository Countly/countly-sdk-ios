//
//  CountlyConnectionManagerTests.swift
//  CountlyTests
//
//  Created by Arif Burak Demiray on 13.05.2024.
//  Copyright © 2024 Countly. All rights reserved.
//

import XCTest
@testable import Countly

class CountlyConnectionManagerTests: CountlyBaseTestCase {

    override func setUp() {
        super.setUp()
        // Initialize or reset necessary objects here
        Countly.sharedInstance().halt(true)
        TestURLProtocol.reset()
    }

    override func tearDown() {
        // Ensure everything is cleaned up properly
        super.tearDown()
        Countly.sharedInstance().halt(true)
    }
    /**
     * <pre>
     * 1- Init countly with the limit of 250 requests
     *  - Check RQ is empty
     * 2- Add 300 requests
     *  - Check if the first 50 requests are removed
     *  - Check size is 250
     * 3- Stop the countly
     * 4 - Init countly with the limit of 10 requests
     *  - Check RQ is 250
     * 5- Add 20 requests
     *  - On every request addition queue should be dropped to the limit of 10
     *  - On first one queue should be dropped to the 150
     *  - On second one queue should be dropped to the 50
     *  - On third one queue should be dropped to the 10
     *  - On the last one queue should be size of 10
     *  </pre>
     */
    func test_addRequest_maxQueueSizeLimit_Scenario() throws {
        let config = createBaseConfig()
        config.storedRequestsLimit = 250
        config.manualSessionHandling = true
        // No Device ID provided during init
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(0, CountlyPersistency.sharedInstance().remainingRequestCount())

        addRequests(count: 300)
        XCTAssertEqual(250, CountlyPersistency.sharedInstance().remainingRequestCount())

        Countly.sharedInstance().halt(false)
        config.storedRequestsLimit = 10
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(250, CountlyPersistency.sharedInstance().remainingRequestCount())

        addRequests(count: 1)
        XCTAssertEqual(150, CountlyPersistency.sharedInstance().remainingRequestCount())

        addRequests(count: 1)
        XCTAssertEqual(50, CountlyPersistency.sharedInstance().remainingRequestCount())

        addRequests(count: 1)
        XCTAssertEqual(10, CountlyPersistency.sharedInstance().remainingRequestCount())

        addRequests(count: 17)
        XCTAssertEqual(10, CountlyPersistency.sharedInstance().remainingRequestCount())

        Countly.sharedInstance().halt(true)

    }

    /**
     * addCustomNetworkRequestHeaders after SDK init
     * validate that added network headers are existing with outgoing requests
     * intercept request with a test protocol and validate existance of 2 added headers
     */
    func test_addCustomNetworkRequestHeaders() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let config = createBaseConfig()
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.protocolClasses = [TestURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig

        Countly.sharedInstance().start(with: config)
        // Add custom headers through the Objective-C API
        let customHeaders: [String: String] = [
            "Authorization": "Bearer 123",
            "X-Test": "Value1"
        ]

        Countly.sharedInstance().addCustomNetworkRequestHeaders(customHeaders)
        Countly.sharedInstance().addDirectRequest(["test": "request"])

        // the requests queued at start go out first, one at a time, so the direct request is found by its content
        TestUtils.waitUntil("the direct request to be intercepted", timeout: 30) {
            TestURLProtocol.capturedHeaders(forRequestContaining: "test=request") != nil
        }

        let captured = TestURLProtocol.capturedHeaders(forRequestContaining: "test=request")
        XCTAssertEqual(captured?["Authorization"], "Bearer 123")
        XCTAssertEqual(captured?["X-Test"], "Value1")
        XCTAssertEqual(captured?.count, 2)
    }

    /**
     * addCustomNetworkRequestHeaders after SDK init and while initializing the SDK
     * validate that added network headers are existing with outgoing requests and 1 header overridden by post-init
     *   headers
     * after SDK init validate that given 1 header exists
     * intercept request with a test protocol and validate existance of 2 added headers and validate one header is
     *   overridden
     */
    func test_addCustomNetworkRequestHeaders_override() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let config = createBaseConfig()
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.protocolClasses = [TestURLProtocol.self]
        sessionConfig.httpAdditionalHeaders = ["X-Test": "Value0"]
        config.urlSessionConfiguration = sessionConfig

        Countly.sharedInstance().start(with: config)
        // Add custom headers through the Objective-C API

        TestUtils.sleep(1) {}
        let captured = TestURLProtocol.capturedHeaders()
        XCTAssertEqual(captured?["X-Test"], "Value0")
        XCTAssertEqual(captured?.count, 1)

        let customHeaders: [String: String] = [
            "Authorization": "Bearer 123",
            "X-Test": "Value1"
        ]

        Countly.sharedInstance().addCustomNetworkRequestHeaders(customHeaders)
        Countly.sharedInstance().addDirectRequest(["test": "request"])

        TestUtils.sleep(2) {
            let captured = TestURLProtocol.capturedHeaders()
            XCTAssertEqual(captured?["Authorization"], "Bearer 123")
            XCTAssertEqual(captured?["X-Test"], "Value1")
            XCTAssertEqual(captured?.count, 2)
        }
    }

    /**
     * addCustomNetworkRequestHeaders after SDK init invalid
     * validate that added network headers are existing with outgoing requests and 1 header not there because it is
     *   invalid
     * intercept request with a test protocol and validate that only 1 header exists
     */
    func test_addCustomNetworkRequestHeaders_invalid() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let config = createBaseConfig()
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.protocolClasses = [TestURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig

        Countly.sharedInstance().start(with: config)
        // Add custom headers through the Objective-C API
        let customHeaders: [String: String] = [
            "Authorization": "",
            "": "Value1"
        ]

        Countly.sharedInstance().addCustomNetworkRequestHeaders(customHeaders)
        Countly.sharedInstance().addDirectRequest(["test": "request"])

        TestUtils.waitUntil("the direct request to be intercepted") {
            TestURLProtocol.capturedHeaders(forRequestContaining: "test=request") != nil
        }

        let captured = try XCTUnwrap(TestURLProtocol.capturedHeaders(forRequestContaining: "test=request"),
                                     "The direct request was not intercepted")
        // The empty key must never be forwarded.
        XCTAssertNil(captured[""])
        // The SDK keeps an empty value under a valid key, but Foundation strips
        // empty-valued headers on macOS before they reach the URLProtocol, so accept
        // either and assert that nothing else was added.
        XCTAssertEqual("", captured["Authorization"] ?? "")
        XCTAssertTrue(captured.count <= 1, "Unexpected headers forwarded: \(captured)")
    }

    /**
     * <pre>
     * Test that all outgoing requests use GET method by default
     * when alwaysUsePOST is false and query strings are short.
     *
     * 1- Init SDK with MockURLProtocol, alwaysUsePOST = false
     * 2- Call all possible SDK functions: sessions, events, user details,
     *    location, direct request, attribution, views, crashes, APM, remote config, rating, feedbacks
     * 3- Wait for requests to be sent
     * 4- Verify all intercepted requests use GET method
     * 5- Verify request URL contains query string (no HTTP body)
     * </pre>
     */
    func test_allRequests_useGET_whenAlwaysUsePOSTDisabled() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let expectation = self.expectation(description: "Requests intercepted")
        expectation.assertForOverFulfill = false

        let expectedMinimumRequests = 10
        var capturedRequests: [URLRequest] = []
        let lock = NSLock()
        MockURLProtocol.requestHandler = { request in
            lock.lock()
            capturedRequests.append(request)
            if capturedRequests.count >= expectedMinimumRequests {
                expectation.fulfill()
            }
            lock.unlock()
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: nil)!
            let body = "{\"result\":[]}".data(using: .utf8)!
            return (body, response, nil)
        }

        let config = createBaseConfig()
        config.alwaysUsePOST = false
        config.manualSessionHandling = true
        config.disableSDKBehaviorSettingsUpdates = true
        config.apm().enableForegroundBackgroundTracking = true
        config.apm().enableAppStartTimeTracking = true
        config.apm().enableManualAppLoadedTrigger = true
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig

        Countly.sharedInstance().start(with: config)

        // Session begin
        Countly.sharedInstance().beginSession()

        // Events
        Countly.sharedInstance().recordEvent("test_event_1")
        Countly.sharedInstance().recordEvent("test_event_2", segmentation: ["key": "value"], count: 1, sum: 1.5,
                                             duration: 10)

        // User details
        Countly.user().set("custom_property", value: "custom_value")
        Countly.user().increment("login_count")
        Countly.user().push("tags", value: "vip")
        Countly.user().save()

        // Location
        Countly.sharedInstance().recordLocation(CLLocationCoordinate2D(latitude: 41.0082, longitude: 28.9784),
                                                city: "Istanbul", isoCountryCode: "TR", ip: "1.2.3.4")

        // Direct request
        Countly.sharedInstance().addDirectRequest(["custom_key": "custom_value"])

        // Attribution
        Countly.sharedInstance().recordDirectAttribution(withCampaignType: "_special_test",
                                                         andCampaignData: "{\"cid\":\"test_campaign\"}")
        Countly.sharedInstance().recordIndirectAttribution(["idfa": "test_idfa_value"])

        // Views
        _ = Countly.sharedInstance().views().startAutoStoppedView("TestView")
        _ = Countly.sharedInstance().views().startView("TestView2")
        Countly.sharedInstance().views().stopView(withName: "TestView2")

        // Crash/Error reporting
        Countly.sharedInstance().recordError("TestError", isFatal: false, stackTrace: ["frame1", "frame2"],
                                             segmentation: ["errorType": "test"])

        // Performance monitoring (APM)
        Countly.sharedInstance().recordNetworkTrace("test_trace", requestPayloadSize: 100, responsePayloadSize: 200,
                                                    responseStatusCode: 200, startTime: 1111, endTime: 2222)

        // Remote config
        Countly.sharedInstance().remoteConfig().downloadKeys { _, _, _, _ in }
        Countly.sharedInstance().remoteConfig().enrollIntoABTests(forKeys: ["test_key"])
        Countly.sharedInstance().remoteConfig().exitABTests(forKeys: ["test_key"])

        // Feedbacks and Rating (iOS only)
        #if os(iOS)
        Countly.sharedInstance().recordRatingWidget(withID: "test_widget_id", rating: 5, email: "test@test.com",
                                                    comment: "Great", userCanBeContacted: true)
        Countly.sharedInstance().feedback().getAvailableFeedbackWidgets { _, _ in }
        #endif

        // Session update (flushes queued events)
        Countly.sharedInstance().updateSession()

        // Session end
        Countly.sharedInstance().endSession()

        waitForExpectations(timeout: 15)

        XCTAssertGreaterThanOrEqual(capturedRequests.count, expectedMinimumRequests,
                                    "Should have captured at least \(expectedMinimumRequests) requests from various " +
                                    "SDK functions")
        for request in capturedRequests {
            XCTAssertEqual(request.httpMethod, "GET", "Request to \(request.url?.path ?? "") should use GET")
            XCTAssertTrue(request.url?.query?.isEmpty == false, "GET request should have query string in URL")
        }
    }

    /**
     * <pre>
     * Test that all outgoing requests use POST method
     * when alwaysUsePOST config flag is enabled.
     *
     * 1- Init SDK with MockURLProtocol, alwaysUsePOST = true
     * 2- Call all possible SDK functions: sessions, events, user details,
     *    location, direct request, attribution, views, crashes, APM, remote config, rating, feedbacks
     * 3- Wait for requests to be sent
     * 4- Verify all intercepted requests use POST method
     * 5- Verify requests have HTTP body and no query string in URL
     * </pre>
     */
    func test_allRequests_usePOST_whenAlwaysUsePOSTEnabled() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let expectation = self.expectation(description: "Requests intercepted")
        expectation.assertForOverFulfill = false

        let expectedMinimumRequests = 10
        var capturedRequests: [URLRequest] = []
        var capturedBodies: [Data] = []
        let lock = NSLock()
        MockURLProtocol.requestHandler = { request in
            lock.lock()
            capturedRequests.append(request)
            // Read body from stream if needed
            if let body = request.httpBody {
                capturedBodies.append(body)
            } else if let stream = request.httpBodyStream {
                stream.open()
                let bufferSize = 4096
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
                var data = Data()
                while stream.hasBytesAvailable {
                    let read = stream.read(buffer, maxLength: bufferSize)
                    if read > 0 {
                        data.append(buffer, count: read)
                    }
                }
                buffer.deallocate()
                stream.close()
                capturedBodies.append(data)
            }
            if capturedRequests.count >= expectedMinimumRequests {
                expectation.fulfill()
            }
            lock.unlock()
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: nil)!
            let body = "{\"result\":[]}".data(using: .utf8)!
            return (body, response, nil)
        }

        let config = createBaseConfig()
        config.alwaysUsePOST = true
        config.manualSessionHandling = true
        config.disableSDKBehaviorSettingsUpdates = true
        config.apm().enableForegroundBackgroundTracking = true
        config.apm().enableAppStartTimeTracking = true
        config.apm().enableManualAppLoadedTrigger = true
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig

        Countly.sharedInstance().start(with: config)

        // Session begin
        Countly.sharedInstance().beginSession()

        // Events
        Countly.sharedInstance().recordEvent("test_event_1")
        Countly.sharedInstance().recordEvent("test_event_2", segmentation: ["key": "value"], count: 1, sum: 1.5,
                                             duration: 10)

        // User details
        Countly.user().set("custom_property", value: "custom_value")
        Countly.user().increment("login_count")
        Countly.user().push("tags", value: "vip")
        Countly.user().save()

        // Location
        Countly.sharedInstance().recordLocation(CLLocationCoordinate2D(latitude: 41.0082, longitude: 28.9784),
                                                city: "Istanbul", isoCountryCode: "TR", ip: "1.2.3.4")

        // Direct request
        Countly.sharedInstance().addDirectRequest(["custom_key": "custom_value"])

        // Attribution
        Countly.sharedInstance().recordDirectAttribution(withCampaignType: "_special_test",
                                                         andCampaignData: "{\"cid\":\"test_campaign\"}")
        Countly.sharedInstance().recordIndirectAttribution(["idfa": "test_idfa_value"])

        // Views
        _ = Countly.sharedInstance().views().startAutoStoppedView("TestView")
        _ = Countly.sharedInstance().views().startView("TestView2")
        Countly.sharedInstance().views().stopView(withName: "TestView2")

        // Crash/Error reporting
        Countly.sharedInstance().recordError("TestError", isFatal: false, stackTrace: ["frame1", "frame2"],
                                             segmentation: ["errorType": "test"])

        // Performance monitoring (APM)
        Countly.sharedInstance().recordNetworkTrace("test_trace", requestPayloadSize: 100, responsePayloadSize: 200,
                                                    responseStatusCode: 200, startTime: 1111, endTime: 2222)

        // Remote config
        Countly.sharedInstance().remoteConfig().downloadKeys { _, _, _, _ in }
        Countly.sharedInstance().remoteConfig().enrollIntoABTests(forKeys: ["test_key"])
        Countly.sharedInstance().remoteConfig().exitABTests(forKeys: ["test_key"])

        // Feedbacks and Rating (iOS only)
        #if os(iOS)
        Countly.sharedInstance().recordRatingWidget(withID: "test_widget_id", rating: 5, email: "test@test.com",
                                                    comment: "Great", userCanBeContacted: true)
        Countly.sharedInstance().feedback().getAvailableFeedbackWidgets { _, _ in }
        #endif

        // Session update (flushes queued events)
        Countly.sharedInstance().updateSession()

        // Session end
        Countly.sharedInstance().endSession()

        waitForExpectations(timeout: 15)

        XCTAssertGreaterThanOrEqual(capturedRequests.count, expectedMinimumRequests,
                                    "Should have captured at least \(expectedMinimumRequests) requests from various " +
                                    "SDK functions")
        for (index, request) in capturedRequests.enumerated() {
            XCTAssertEqual(request.httpMethod, "POST", "Request to \(request.url?.path ?? "") should use POST")
            XCTAssertNil(request.url?.query, "POST request URL should not contain query string")

            if index < capturedBodies.count {
                let bodyString = String(data: capturedBodies[index], encoding: .utf8) ?? ""
                XCTAssertTrue(bodyString.contains("app_key="), "POST body should contain app_key for request \(index)")
            }
        }
    }

    func addRequests(count: Int) {
        for loop in 0...count-1 {
            CountlyPersistency.sharedInstance().add(toQueue: "&request=REQUEST\(loop)")
        }
        CountlyPersistency.sharedInstance().saveToFileSync()
    }

    /// A configuration whose requests go to MockURLProtocol, with manual sessions and no behavior settings fetch.
    private func mockedConfig() -> CountlyConfig {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.disableSDKBehaviorSettingsUpdates = true
        config.urlSessionConfiguration = sessionConfig
        return config
    }

    /**
     * <pre>
     * A success status whose body is a JSON list, as a proxy or a misconfigured host can answer, fails
     * the request instead of crashing the app, so the request stays queued for the next attempt.
     *
     * 1- Start against a server that answers every event request with a list
     * 2- Record an event and send it
     * 3- Verify the app is still running and the event request is still queued
     * </pre>
     */
    func test_replyThatIsAList_failsTheRequestInsteadOfCrashing() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let answered = expectation(description: "the event request is answered")
        answered.assertForOverFulfill = false
        MockURLProtocol.requestHandler = { request in
            let body = CountlyServerConfigTests.capturedQueryString(request)
            if body.contains("list_reply_probe") {
                answered.fulfill()
                let okResponse = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                                 headerFields: nil)
                return ("[]".data(using: .utf8), okResponse, nil)
            }
            let okResponse = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
            return ("{\"result\":\"Success\"}".data(using: .utf8), okResponse, nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }

        Countly.sharedInstance().start(with: mockedConfig())
        Countly.sharedInstance().recordEvent("list_reply_probe")
        CountlyConnectionManager.sharedInstance().sendEvents()
        wait(for: [answered], timeout: 5)
        TestUtils.sleep(0.5) {}

        let queue = TestUtils.getCurrentRQ() ?? []
        XCTAssertTrue(queue.contains { $0.contains("list_reply_probe") },
                      "the request answered with a list stays queued")
    }

    /**
     * <pre>
     * An automatically detected crash is sent at once, but the crashing app waits for that send for a
     * bounded time only: a send that does not complete in time is queued for the next start instead of
     * holding the app forever.
     *
     * 1- Start against a server that holds the crash report answer far longer than the wait
     * 2- Send a crash report the way the crash handler does and time it
     * 3- Verify the call returned after the bounded wait and the report is queued
     * </pre>
     */
    func test_immediateCrashReport_waitsBoundedAndQueuesTheReport() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let release = DispatchSemaphore(value: 0)
        MockURLProtocol.requestHandler = { request in
            if CountlyServerConfigTests.capturedQueryString(request).contains("crash=") {
                _ = release.wait(timeout: .now() + 15)
            }
            let okResponse = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
            return ("{\"result\":\"Success\"}".data(using: .utf8), okResponse, nil)
        }
        defer {
            release.signal()
            MockURLProtocol.replyEmptyToEveryRequest()
        }

        Countly.sharedInstance().start(with: mockedConfig())
        let started = Date()
        let report = "{\"_error\":\"bounded_wait_probe\"}"
        CountlyConnectionManager.sharedInstance().sendCrashReport(report, immediately: true)
        let waited = Date().timeIntervalSince(started)

        XCTAssertGreaterThanOrEqual(waited, 4.5, "the crash report send is waited for")
        XCTAssertLessThan(waited, 8, "but not longer than the bounded wait")
        let queue = TestUtils.getCurrentRQ() ?? []
        XCTAssertTrue(queue.contains { $0.contains("bounded_wait_probe") },
                      "a send that did not complete is queued for the next start")
    }

    /**
     * <pre>
     * The session duration is measured on the monotonic clock, which a change of the system clock does not move.
     *
     * 1- Begin a session and move its start 5 seconds back on the monotonic clock
     * 2- Update the session
     * 3- Verify the update reports 5 seconds, plus any whole second a stalled runner spent between steps 1 and 2
     * </pre>
     */
    func test_sessionDuration_isMeasuredOnTheMonotonicClock() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        MockURLProtocol.replyEmptyToEveryRequest()
        Countly.sharedInstance().start(with: mockedConfig())
        Countly.sharedInstance().beginSession()
        let connectionManager = try XCTUnwrap(CountlyConnectionManager.sharedInstance())
        let movedBack = CountlyCommon.sharedInstance().monotonicTime()
        connectionManager.setValue(movedBack - 5, forKey: "lastSessionStartTime")

        Countly.sharedInstance().updateSession()
        let elapsed = CountlyCommon.sharedInstance().monotonicTime() - movedBack

        let update = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("session_duration=") },
                                   "the session update is queued")
        let duration = try XCTUnwrap(Int(TestUtils.parseQueryString(update)["session_duration"] as? String ?? ""))
        // the SDK reports whole seconds, cut off
        XCTAssertGreaterThanOrEqual(duration, 5)
        XCTAssertLessThanOrEqual(duration, Int(5 + elapsed), "the duration does not follow the system clock")
    }

    /**
     * <pre>
     * A custom trace is measured on the monotonic clock, which a change of the system clock does not move, and is sent
     * with a start, an end and a duration that agree.
     *
     * 1- Start a custom trace and move its start 3 seconds back on the monotonic clock
     * 2- End the trace
     * 3- Verify it reports 3 seconds plus the time steps 1 and 2 took, an end from the system clock and a start that
     *    is the end minus the duration
     * </pre>
     */
    func test_customTraceDuration_isMeasuredOnTheMonotonicClock() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        MockURLProtocol.replyEmptyToEveryRequest()
        Countly.sharedInstance().start(with: mockedConfig())
        Countly.sharedInstance().startCustomTrace("clock_trace")
        let startedTraces = try XCTUnwrap(CountlyPerformanceMonitoring.sharedInstance()
            .value(forKey: "startedCustomTraces") as? NSMutableDictionary)
        let movedBack = CountlyCommon.sharedInstance().monotonicTime()
        startedTraces["clock_trace"] = NSNumber(value: movedBack - 3)

        Countly.sharedInstance().endCustomTrace("clock_trace", metrics: nil)
        let elapsed = CountlyCommon.sharedInstance().monotonicTime() - movedBack

        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("clock_trace") },
                                    "the trace is queued")
        let trace = try XCTUnwrap(TestUtils.parseQueryString(request)["apm"] as? [String: Any])
        let duration = try XCTUnwrap(((trace["apm_metrics"] as? [String: Any])?["duration"] as? NSNumber)?.int64Value)
        let start = try XCTUnwrap((trace["stz"] as? NSNumber)?.int64Value)
        let end = try XCTUnwrap((trace["etz"] as? NSNumber)?.int64Value)
        XCTAssertGreaterThanOrEqual(duration, 3000)
        XCTAssertLessThanOrEqual(duration, Int64((3 + elapsed) * 1000), "the duration does not follow the system clock")
        XCTAssertEqual(Date().timeIntervalSince1970 * 1000, Double(end), accuracy: 5000, "the end does")
        XCTAssertEqual(end - duration, start, "the start is the end minus the duration")
    }

    // MARK: - Requests older than the drop age

    /// The query strings the mock server received, in the order it received them.
    private final class ReceivedRequests {
        private let lock = NSLock()
        private var queries: [String] = []

        func append(_ query: String) {
            lock.lock()
            queries.append(query)
            lock.unlock()
        }

        /// The probe values of the received requests, in the order they arrived.
        var probes: [String] {
            lock.lock()
            defer { lock.unlock() }
            return CountlyConnectionManagerTests.probes(queries)
        }
    }

    /// Starts the SDK with a drop age of one hour against a mock server that answers with the given status and records
    /// every request, then waits until nothing is queued or in flight, so only the requests a test queues are sent.
    private func startForDropAge(statusCode: Int = 200) -> ReceivedRequests {
        let received = ReceivedRequests()
        MockURLProtocol.requestHandler = { request in
            received.append(CountlyServerConfigTests.capturedQueryString(request))
            let response = HTTPURLResponse(
                url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: nil)
            return ("{\"result\":\"Success\"}".data(using: .utf8), response, nil)
        }
        addTeardownBlock { MockURLProtocol.replyEmptyToEveryRequest() }

        let config = mockedConfig()
        config.requestDropAgeHours = 1
        CountlyHealthTracker.sharedInstance().setValue(true, forKey: "healthCheckSent")
        Countly.sharedInstance().start(with: config)
        Countly.sharedInstance().flushQueues()
        TestUtils.waitUntil("the requests made at start to be sent") {
            CountlyPersistency.sharedInstance().remainingRequestCount() == 0
                && CountlyConnectionManager.sharedInstance().connection == nil
        }
        CountlyHealthTracker.sharedInstance().clearAndSave()
        CountlyHealthTracker.sharedInstance().hcQueue.sync {}
        return received
    }

    /// Queues a request with the given probe value, recorded now or long before the drop age.
    private func queueProbe(_ probe: String, old: Bool) {
        let timestamp = old ? 1000 : Int64(Date().timeIntervalSince1970 * 1000)
        CountlyPersistency.sharedInstance().add(
            toQueue: "app_key=\(appKey)&device_id=drop_age_device&timestamp=\(timestamp)&probe=\(probe)")
    }

    /// Runs the work on a thread with a 512 KB stack, the size of every secondary thread an app gets, and waits for it.
    private func runOnSecondaryThreadStack(_ work: @escaping () -> Void) {
        let finished = DispatchSemaphore(value: 0)
        let thread = Thread {
            work()
            finished.signal()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        XCTAssertEqual(.success, finished.wait(timeout: .now() + 120), "the work on the secondary thread finishes")
    }

    /// How often a log code was counted since the counters were last cleared.
    private func countedLogCode(_ code: String) -> Int {
        let tracker: CountlyHealthTracker = CountlyHealthTracker.sharedInstance()
        return tracker.hcQueue.sync { (tracker.logCodes[code] as? NSNumber)?.intValue ?? 0 }
    }

    /// The requests in the queue file the SDK last wrote, as a new start restores them.
    private func savedQueue() -> [String]? {
        return CountlyPersistency().value(forKey: "queuedRequests") as? [String]
    }

    /// Runs its work once, on the thread that logs a line with the given text, while the SDK does what it says.
    private final class WorkAtLogLine: NSObject, CountlyLoggerDelegate {
        private let text: String
        private var work: (() -> Void)?

        init(_ text: String, _ work: @escaping () -> Void) {
            self.text = text
            self.work = work
        }

        func internalLog(_ log: String, with level: CLYInternalLogLevel) {
            guard log.contains(text), let work = work else { return }
            self.work = nil
            work()
        }
    }

    /// Processes the queue once and runs the given work when the SDK logs a line with the given text meanwhile.
    private func processQueue(whenLogging text: String, run work: @escaping () -> Void) {
        let common: CountlyCommon = CountlyCommon.sharedInstance()
        let logger = WorkAtLogLine(text, work)
        let level = common.internalLogLevel
        common.internalLogLevel = CLYInternalLogLevelDebug
        common.loggerDelegate = logger
        CountlyConnectionManager.sharedInstance().proceedOnQueue()
        common.loggerDelegate = nil
        common.internalLogLevel = level
    }

    /// The probe values of the given query strings, in order.
    private static func probes(_ queries: [String]) -> [String] {
        return queries.compactMap { TestUtils.parseQueryString($0)["probe"] as? String }
    }

    /**
     * <pre>
     * A full queue of requests older than the drop age, as an app offline for longer than the drop age has, is dropped
     * without growing the stack, on a secondary thread's 512 KB stack too.
     *
     * 1- Queue 999 old requests and a fresh one behind them, which is the default stored requests limit
     * 2- Process the queue on a thread with a 512 KB stack
     * 3- Verify only the fresh request is sent, each old one is counted as w330 and the queue ends empty
     * </pre>
     */
    func test_oldRequests_fullQueue_droppedWithoutGrowingTheStack() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge()
        for index in 0..<999 {
            queueProbe("old\(index)", old: true)
        }
        queueProbe("fresh", old: false)

        runOnSecondaryThreadStack { CountlyConnectionManager.sharedInstance().proceedOnQueue() }

        TestUtils.waitUntil("the fresh request to be sent and the queue to empty") {
            received.probes == ["fresh"] && CountlyPersistency.sharedInstance().remainingRequestCount() == 0
        }
        XCTAssertEqual(["fresh"], received.probes, "no old request is sent")
        XCTAssertEqual(0, CountlyPersistency.sharedInstance().remainingRequestCount())
        XCTAssertEqual(999, countedLogCode("w330"), "each dropped request is counted once")
    }

    /**
     * <pre>
     * Old requests between fresh ones are dropped, and the fresh ones are sent in the order they were queued.
     *
     * 1- Queue fresh, old, old, fresh, old, fresh
     * 2- Process the queue
     * 3- Verify the three fresh requests are sent in order, the three old ones are counted as w330 and the queue ends
     *    empty
     * </pre>
     */
    func test_oldRequests_betweenFreshOnes_freshOnesSentInOrder() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge()
        queueProbe("fresh1", old: false)
        queueProbe("old1", old: true)
        queueProbe("old2", old: true)
        queueProbe("fresh2", old: false)
        queueProbe("old3", old: true)
        queueProbe("fresh3", old: false)

        CountlyConnectionManager.sharedInstance().proceedOnQueue()

        TestUtils.waitUntil("the queue to empty") {
            received.probes.count == 3 && CountlyPersistency.sharedInstance().remainingRequestCount() == 0
        }
        XCTAssertEqual(["fresh1", "fresh2", "fresh3"], received.probes)
        XCTAssertEqual(0, CountlyPersistency.sharedInstance().remainingRequestCount())
        XCTAssertEqual(3, countedLogCode("w330"))
    }

    /**
     * <pre>
     * A queue of only old requests ends empty in the same call, which then runs the queue flush runnables.
     *
     * 1- Queue three old requests and add a queue flush runnable
     * 2- Process the queue
     * 3- Verify when the call returns that the queue is empty, the runnable ran and nothing was sent
     * </pre>
     */
    func test_oldRequests_only_queueEndsEmptyAndRunnablesRun() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge()
        queueProbe("old1", old: true)
        queueProbe("old2", old: true)
        queueProbe("old3", old: true)
        var runnableRuns = 0
        CountlyConnectionManager.sharedInstance().addQueueFlushRunnable { runnableRuns += 1 }

        CountlyConnectionManager.sharedInstance().proceedOnQueue()

        XCTAssertEqual(0, CountlyPersistency.sharedInstance().remainingRequestCount())
        XCTAssertEqual(1, runnableRuns, "the queue flush runnable runs once the queue is empty")
        XCTAssertEqual(3, countedLogCode("w330"))
        XCTAssertEqual([], received.probes, "no old request is sent")
    }

    /**
     * <pre>
     * A request queued while the queue is being finished, here by a queue flush runnable whose own call to process the
     * queue is turned away, is still sent.
     *
     * 1- Queue two old requests and add a runnable that queues a fresh request and asks to process the queue
     * 2- Process the queue
     * 3- Verify the fresh request is sent and the queue ends empty
     * </pre>
     */
    func test_oldRequests_requestQueuedWhileFinishing_isSent() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge()
        queueProbe("old1", old: true)
        queueProbe("old2", old: true)
        CountlyConnectionManager.sharedInstance().addQueueFlushRunnable {
            self.queueProbe("queued_while_finishing", old: false)
            CountlyConnectionManager.sharedInstance().proceedOnQueue()
        }

        CountlyConnectionManager.sharedInstance().proceedOnQueue()

        TestUtils.waitUntil("the request queued while finishing to be sent") {
            received.probes == ["queued_while_finishing"]
                && CountlyPersistency.sharedInstance().remainingRequestCount() == 0
        }
        XCTAssertEqual(["queued_while_finishing"], received.probes)
        XCTAssertEqual(0, CountlyPersistency.sharedInstance().remainingRequestCount())
    }

    /**
     * <pre>
     * Processing ends even when a request that is already too old is queued each time the queue runs empty, and what is
     * queued later is still sent.
     *
     * 1- Register a queue flush runnable that queues an old request and registers itself again, 1000 times at most
     * 2- Process the queue once and verify it ends after 51 old requests, two passes for each of them
     * 3- Take the runnable away, queue a fresh request, process the queue and verify the request is sent
     * </pre>
     */
    func test_oldRequests_queuedEachTimeTheQueueRunsEmpty_processingEnds() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge()
        let connectionManager: CountlyConnectionManager = CountlyConnectionManager.sharedInstance()
        var queued = 0
        func queueOldRequest() {
            queued += 1
            queueProbe("old\(queued)", old: true)
            if queued < 1000 { connectionManager.addQueueFlushRunnable(queueOldRequest) }
        }
        connectionManager.addQueueFlushRunnable(queueOldRequest)

        connectionManager.proceedOnQueue()

        XCTAssertEqual(51, queued)
        XCTAssertEqual(51, countedLogCode("w330"), "each of them is dropped")

        connectionManager.clearQueueFlushRunnables()
        queueProbe("fresh", old: false)
        connectionManager.proceedOnQueue()

        TestUtils.waitUntil("the fresh request to be sent") { received.probes == ["fresh"] }
        XCTAssertEqual(["fresh"], received.probes)
    }

    /**
     * <pre>
     * An app that starts to terminate while old requests are dropped stops after the one it is dropping. The others
     * stay queued for the next start.
     *
     * 1- Queue two old requests and a fresh one
     * 2- Process the queue, and terminate when the first old request is dropped
     * 3- Verify nothing is sent, the second old request and the fresh one are still queued, and one drop is counted
     * </pre>
     */
    func test_oldRequests_appTerminatesWhileTheyAreDropped_theOthersStayQueued() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge()
        queueProbe("old1", old: true)
        queueProbe("old2", old: true)
        queueProbe("fresh", old: false)
        defer { CountlyConnectionManager.sharedInstance().isTerminating = false }

        processQueue(whenLogging: "dropping the request at the head of the queue") {
            CountlyConnectionManager.sharedInstance().isTerminating = true
        }

        XCTAssertNil(CountlyConnectionManager.sharedInstance().connection, "no request is on its way")
        XCTAssertEqual([], received.probes)
        XCTAssertEqual(["old2", "fresh"], Self.probes(TestUtils.getCurrentRQ() ?? []))
        XCTAssertEqual(1, countedLogCode("w330"))
    }

    /**
     * <pre>
     * A request whose timestamp can not be read is not taken for an old one, so it is sent.
     *
     * 1- Queue an old request and one without a timestamp
     * 2- Process the queue
     * 3- Verify the one without a timestamp is sent and only the old one is counted as w330
     * </pre>
     */
    func test_requestWithoutReadableTimestamp_isSent() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge()
        queueProbe("old", old: true)
        CountlyPersistency.sharedInstance().add(
            toQueue: "app_key=\(appKey)&device_id=drop_age_device&probe=no_timestamp")

        CountlyConnectionManager.sharedInstance().proceedOnQueue()

        TestUtils.waitUntil("the request without a timestamp to be sent") { received.probes == ["no_timestamp"] }
        XCTAssertEqual(["no_timestamp"], received.probes)
        XCTAssertEqual(1, countedLogCode("w330"))
    }

    /**
     * <pre>
     * The background task starts once there is a request for it. A save that finishes on another thread ends the task
     * while there is none, so one started earlier could be gone before the request is sent.
     *
     * 1- Note whether a request is on its way when the SDK starts its background task, and queue a fresh request
     * 2- Process the queue
     * 3- Verify the task was started with the request on its way, and that the request is sent
     * </pre>
     */
    func test_backgroundTask_startsOnceTheRequestExists() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge()
        var hadConnection: Bool?
        let noteFirstStart: @convention(block) (CountlyCommon) -> Void = { _ in
            guard hadConnection == nil else { return }
            hadConnection = CountlyConnectionManager.sharedInstance().connection != nil
        }
        let start = try XCTUnwrap(
            class_getInstanceMethod(CountlyCommon.self, #selector(CountlyCommon.startBackgroundTask)))
        let original = method_setImplementation(start, imp_implementationWithBlock(noteFirstStart))
        defer { method_setImplementation(start, original) }
        queueProbe("fresh", old: false)

        CountlyConnectionManager.sharedInstance().proceedOnQueue()

        XCTAssertEqual(true, hadConnection)
        TestUtils.waitUntil("the fresh request to be sent and the queue to empty") {
            received.probes == ["fresh"] && CountlyPersistency.sharedInstance().remainingRequestCount() == 0
        }
        XCTAssertEqual(["fresh"], received.probes)
    }

    /**
     * <pre>
     * A request held for the real device ID is sent when the ID is set while the queue is being processed, without
     * waiting for the next trigger.
     *
     * 1- Queue a request with the temporary device ID
     * 2- Process the queue, and set the real ID when the pass finds the temporary one
     * 3- Verify the request is sent
     * </pre>
     */
    func test_heldRequest_deviceIDSetWhileTheQueueIsProcessed_isSent() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        CountlyPersistency.sharedInstance().add(
            toQueue: "app_key=\(appKey)&device_id=\(CLYTemporaryDeviceID)&timestamp=\(now)&probe=held")

        processQueue(whenLogging: "is the temporary device ID") {
            CountlyPersistency.sharedInstance().replaceAllTemporaryDeviceIDsInQueue(withDeviceID: "real_device")
            CountlyConnectionManager.sharedInstance().proceedOnQueue()
        }

        TestUtils.waitUntil("the held request to be sent") { received.probes == ["held"] }
        XCTAssertEqual(["held"], received.probes)
    }

    /**
     * <pre>
     * After old requests are dropped the saved queue holds what is left, so they are not restored on the next start.
     *
     * 1- Start against a server that fails every request, queue two old requests and a fresh one, and save the queue
     * 2- Process the queue
     * 3- Verify the saved queue holds only the fresh request, which stays queued after its failed send
     * </pre>
     */
    func test_oldRequests_dropped_savedQueueHoldsWhatIsLeft() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let received = startForDropAge(statusCode: 500)
        queueProbe("old1", old: true)
        queueProbe("old2", old: true)
        queueProbe("fresh", old: false)
        CountlyPersistency.sharedInstance().saveToFileSync()
        XCTAssertEqual(3, savedQueue()?.count, "the queue is saved before it is processed")

        CountlyConnectionManager.sharedInstance().proceedOnQueue()

        TestUtils.waitUntil("the fresh request to be sent and the dropped ones to leave the saved queue") {
            received.probes == ["fresh"] && savedQueue()?.count == 1
        }
        let saved = try XCTUnwrap(savedQueue())
        XCTAssertEqual(["fresh"], Self.probes(saved))
        XCTAssertEqual(["fresh"], received.probes)
        XCTAssertEqual(
            1, CountlyPersistency.sharedInstance().remainingRequestCount(), "the failed fresh request stays queued")
    }

    /**
     * <pre>
     * A halt that clears the storage has saved the emptied queue by the time it returns. Saved later, the empty queue
     * would replace what the next start queues.
     *
     * 1- Start against a server that fails every request, queue a request and save the queue
     * 2- Reset the persistency as a halt does, while this thread keeps the saves of other threads waiting
     * 3- Verify the saved queue is empty
     * </pre>
     */
    func test_haltClearingTheStorage_emptiedQueueIsSavedWhenItReturns() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        _ = startForDropAge(statusCode: 500)
        queueProbe("left", old: false)
        let persistency: CountlyPersistency = CountlyPersistency.sharedInstance()
        persistency.saveToFileSync()
        XCTAssertEqual(["left"], Self.probes(savedQueue() ?? []), "the queue is saved before the halt")

        objc_sync_enter(persistency)
        persistency.resetInstance(true)
        let saved = savedQueue()
        objc_sync_exit(persistency)

        XCTAssertEqual([], saved)
    }
}

/// A value that a request can not hold does not stop the requests behind it.
extension CountlyConnectionManagerTests {
    /// A trace metric that is not a number is left out of its trace.
    func test_aTraceMetricThatIsNotANumber_costsNoTrace() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        MockURLProtocol.replyEmptyToEveryRequest()
        Countly.sharedInstance().start(with: mockedConfig())
        Countly.sharedInstance().startCustomTrace("render")

        Countly.sharedInstance().endCustomTrace("render", metrics: ["ratio": NSNumber(value: Double.nan), "frames": 60])

        let trace = try XCTUnwrap(
            TestUtils.parseQueryString(try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("&apm=") }))["apm"]
                as? [String: Any])
        XCTAssertEqual("render", trace["name"] as? String)
        XCTAssertEqual(["duration", "frames"], (trace["apm_metrics"] as? [String: Any])?.keys.sorted())
    }

    /// A direct request with half of a character in it is sent, by GET and by POST, so it does not hold up the ones
    /// behind it.
    func test_halfACharacter_inADirectRequest_doesNotBlockTheQueue() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        for alwaysUsePOST in [false, true] {
            cleanupState()
            let lock = NSLock()
            var paths: [String] = []
            MockURLProtocol.requestHandler = { request in
                lock.lock()
                paths.append(request.url?.query ?? "")
                lock.unlock()
                guard let url = request.url else { return (nil, nil, URLError(.badURL)) }
                return (
                    Data("{\"result\":\"Success\"}".utf8),
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil), nil
                )
            }
            let config = mockedConfig()
            config.alwaysUsePOST = alwaysUsePOST
            Countly.sharedInstance().start(with: config)

            Countly.sharedInstance().addDirectRequest(["note": TestUtils.halfCharacter])
            Countly.sharedInstance().addDirectRequest(["note": "behind it"])

            XCTAssertTrue(
                TestUtils.waitUntil("the queue to be sent") { TestUtils.getCurrentRQ()?.isEmpty == true },
                "POST: \(alwaysUsePOST)")
        }
        MockURLProtocol.replyEmptyToEveryRequest()
    }
}
