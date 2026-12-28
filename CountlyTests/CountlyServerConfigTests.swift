import XCTest
@testable import Countly

class CountlyServerConfigTests: CountlyBaseTestCase {

    class CountTracker {
        var counts: [Int] = [0, 0, 0, 0, 0]
        // When true, the mock returns 200 for stored /i requests and records them (in send
        // order) in `sentRequests`, so the request queue actually drains and the content
        // refresh queue-flush runnable fires. Default false preserves the 400 behavior that
        // every other test relies on (requests stay in the RQ for index-based inspection).
        var drainQueue = false
        var sentRequests: [String] = []
        var scRequests: [String] = []
    }

    /// How many requests of each kind the SDK sends directly. A kind that is not named is expected zero times.
    private struct RequestCounts {
        var healthChecks = 0
        var feedbacks = 0
        var remoteConfigs = 0
        var contentFetches = 0
        var settingsFetches = 0
    }

    /// Local Countly instances created during tests.
    /// Stored so they can be properly halted in tearDown to prevent zombie
    /// notification observers from polluting subsequent tests.
    var localCountlyInstances: [Countly] = []

    /// How long a content round may take: three requests a second apart, which a stalled runner can stretch far apart.
    let contentRoundTimeout: TimeInterval = 30

    override func setUp() {
        TestUtils.cleanup()
        localCountlyInstances = []
        // Clear server config to prevent test pollution
        UserDefaults.standard.removeObject(forKey: "kCountlyServerConfigPersistencyKey")
        UserDefaults.standard.synchronize()
    }

    override func tearDown() {
        // Clean up local instances first
        for instance in localCountlyInstances {
            instance.halt(true)
        }
        localCountlyInstances = []

        // Also clean up sharedInstance if it was used
        if Countly.sharedInstance() != nil {
            Countly.sharedInstance().halt(true)
        }

        // Clear server config after each test
        UserDefaults.standard.removeObject(forKey: "kCountlyServerConfigPersistencyKey")
        UserDefaults.standard.synchronize()
        super.tearDown()
    }

    /// Creates a local Countly instance and tracks it for tearDown cleanup.
    func createLocalCountly() -> Countly {
        let instance = Countly()
        localCountlyInstances.append(instance)
        return instance
    }
    // MARK: - Basic Configuration Tests

    /**
     * Test default configuration when server config is disabled and storage is empty
     */
    func test_defaultConfig_whenServerConfigDisabledAndStorageEmpty() {
        let config = TestUtils.createBaseConfig()

        Countly.sharedInstance().start(with: config)

        let serverConfig = retrieveServerConfig()

        XCTAssertTrue(serverConfig.isEmpty)
        assertDefaultConfigValues(Countly.sharedInstance())
    }

    /**
     * Test default configuration when server config is enabled and storage is empty
     */
    func test_defaultConfig_whenServerConfigEnabledAndStorageEmpty() {
        let config = TestUtils.createBaseConfig()
        let countly = createLocalCountly()
        countly.start(with: config)

        XCTAssertNotNil(retrieveServerConfig())
        assertDefaultConfigValues(countly)
    }

    // MARK: - Server Configuration Tests

    /**
     * Test configuration when server config is enabled and all properties are allowing
     */
    func test_serverConfig_whenEnabledAndAllPropertiesAllowing() throws {
        setServerConfig(createStorageConfig(tracking: true, networking: true, crashes: true))
        let config = TestUtils.createBaseConfig()
        let countly = createLocalCountly()
        countly.start(with: config)

        XCTAssertNotNil(CountlyPersistency.sharedInstance().retrieveServerConfig())
        assertDefaultConfigValues(countly)
    }

    /**
     * Test configuration when server config is enabled and all properties are forbidding
     */
    func test_serverConfig_whenEnabledAndAllPropertiesForbidding() {
        setServerConfig(createStorageConfig(tracking: false, networking: false, crashes: false))
        let config = TestUtils.createBaseConfig()
        config.enableDebug = false

        Countly.sharedInstance().start(with: config)

        TestUtils.sleep(2, {
            XCTAssertFalse(retrieveServerConfig().isEmpty)
            XCTAssertFalse(CountlyServerConfig.sharedInstance().networkingEnabled())
            XCTAssertFalse(CountlyServerConfig.sharedInstance().trackingEnabled())
            XCTAssertFalse(CountlyServerConfig.sharedInstance().crashReportingEnabled())
        })
    }

    /**
     * Test configuration when server config is disabled and all properties are allowing
     */
    func test_serverConfig_whenDisabledAndAllPropertiesAllowing() throws {

        setServerConfig(createStorageConfig(tracking: true, networking: true, crashes: true))
        let config = TestUtils.createBaseConfig()
        let countly = createLocalCountly()
        countly.start(with: config)

        XCTAssertNotNil(CountlyPersistency.sharedInstance().retrieveServerConfig())
        assertDefaultConfigValues(countly)
    }

    // MARK: - Server Configuration Validation Tests

    /**
     * Tests that default server configuration values are correctly applied when no custom configuration is provided.
     * Verifies that all default values match the expected configuration.
     */
    func test_serverConfig_defaultValues() throws {

        let config = TestUtils.createBaseConfig()
        config.enableDebug = false
        Countly.sharedInstance().start(with: config)
        TestUtils.sleep(2, {ServerConfigBuilder().defaults().validateAgainst()})
    }

    /**
     * Tests that custom server configuration values are correctly applied when provided directly.
     * Verifies that the configuration is properly parsed and applied to the SDK.
     */
    func test_serverConfig_providedValues() throws {

        try initServerConfigWithValues { config, serverConfig in
            config.sdkBehaviorSettings = serverConfig
        }
    }

    /**
     * Tests that server configuration values are correctly applied when using an immediate request generator.
     * Verifies that the configuration is properly handled when received through the request generator.
     */
    func test_serverConfig_withImmediateRequestGenerator() throws {

        try initServerConfigWithValues { config, serverConfig in
            config.urlSessionConfiguration = createUrlSessionConfigForResponse(serverConfig)
        }
    }

    /**
     * Regression test for SDK Behavior Settings (server config) deferral in temporary device ID mode.
     *
     * The server config fetch is an immediate request carrying device_id. When the SDK starts in
     * temporary device ID mode it must not be sent (it would create a CLYTemporaryDeviceID user), but
     * it must not be lost either: it should be deferred and run once a real device ID is assigned.
     *
     * 1- Start the SDK already in temporary device ID mode, with a mock session that counts method=sc requests
     * 2- Verify NO server config request is sent while in temporary mode (inverted expectation)
     * 3- Assign a real device ID (leaving temporary mode)
     * 4- Verify the deferred server config request now runs
     */
    func test_serverConfigFetch_isDeferred_untilLeavingTemporaryDeviceIDMode() {
        let realDeviceID = "real_user_after_temp"

        // A distinctive server config so we can prove the re-fetched response is actually applied
        // through the cached config (i.e. the cached config is valid and the re-fetch works end-to-end).
        let builder = ServerConfigBuilder()
            .networking(true)
            .sessionUpdateInterval(120)
            .limitKeyLength(89)
            .limitValueSize(43)
        let serverConfigJson = builder.build()

        let noFetchInTempMode = self
            .expectation(description: "No server config fetch while in temporary device ID mode")
        noFetchInTempMode.isInverted = true
        let fetchAfterExit = self
            .expectation(description: "Deferred server config fetch runs after leaving temporary mode")
        fetchAfterExit.assertForOverFulfill = false

        var inTemporaryMode = true
        var capturedSCRequestURL: String?
        MockURLProtocol.requestHandler = { request in
            let urlString = request.url?.absoluteString ?? ""
            if urlString.contains("method=sc") {
                if inTemporaryMode {
                    noFetchInTempMode.fulfill()
                } else {
                    capturedSCRequestURL = urlString
                    fetchAfterExit.fulfill()
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (serverConfigJson.data(using: .utf8), response, nil)
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return ("{}".data(using: .utf8), response, nil)
        }

        let config = TestUtils.createBaseConfig()
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig
        config.enableTemporaryDeviceIDMode()

        let countly = createLocalCountly()
        countly.start(with: config)

        // Phase 1: nothing should hit the server config endpoint while in temporary mode
        wait(for: [noFetchInTempMode], timeout: 4)

        // Phase 2: leaving temporary mode should run the deferred fetch using the cached config
        inTemporaryMode = false
        countly.changeDeviceIDWithoutMerge(realDeviceID)

        wait(for: [fetchAfterExit], timeout: 10)

        // The re-fetch must carry the real device ID (the cached config / ordering must not leak the
        // temporary device ID, which is what created the CLYTemporaryDeviceID user in the first place).
        XCTAssertNotNil(capturedSCRequestURL,
                        "A server config request should have been made after leaving temporary mode")
        XCTAssertTrue(capturedSCRequestURL?.contains("device_id=\(realDeviceID)") ?? false,
                      "SBS re-fetch must use the real device ID")
        XCTAssertFalse(capturedSCRequestURL?.contains("CLYTemporaryDeviceID") ?? true,
                       "SBS re-fetch must not leak the temporary device ID")
        // The re-fetch must use the cached config's app key.
        XCTAssertTrue(capturedSCRequestURL?.contains("app_key=\(TestUtils.commonAppKey)") ?? false,
                      "SBS re-fetch must use the cached config app key")

        // The re-fetched response must actually be applied to the SDK. This proves the cached config is
        // valid and the re-fetch path works end-to-end (not just that a request was sent).
        TestUtils.waitUntil("the fetched settings to be stored") { !retrieveServerConfig().isEmpty }
        builder.validateAgainst()
    }

    /**
     * Tests that all features work correctly with default server configuration.
     * Verifies that all SDK features (sessions, events, views, crashes, etc.) function as expected
     * when using default configuration values.
     */
    // The all-features flows exercise feedback widgets and the content zone, which are
    // compiled out on watchOS, tvOS and macOS, and assert exact per-platform request counts.
    //
    // iOS only, even though feedback and content do exist on visionOS: visionOS produces one
    // content request where iOS produces two, because refreshContentZone's queue-flush
    // runnable does not fire the same way there. Covering visionOS needs its own expected
    // counts, not a widened guard.
    #if os(iOS)
    func test_serverConfig_defaults_allFeatures() throws {

        try baseAllFeatures({ _ in }, RequestCounts(healthChecks: 1, feedbacks: 1, remoteConfigs: 1, contentFetches: 2,
                                                    settingsFetches: 1))
    }

    /**
     * Tests that all features are properly disabled when explicitly configured to be disabled.
     * Verifies that no requests are generated and no data is collected when all features are disabled.
     */
    func test_disable_allFeatures() {

        let settingsBuilder = ServerConfigBuilder()
        settingsBuilder.networking(false)
            .sessionTracking(false)
            .customEventTracking(false)
            .viewTracking(false)
            .crashReporting(false)
            .locationTracking(false)
            .contentZone(false)
            .refreshContentZone(false)
            .tracking(false)
            .consentRequired(true)

        // answered after start, so the health check start sends always goes out before networking is turned off
        let tracker = setupTestAllFeatures(settingsBuilder.buildJson(), answerAfterStart: true)

        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        flowAllFeatures()
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)

        immediateFlowAllFeatures()
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        feedbackFlowAllFeatures()
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        validateCounts(tracker, RequestCounts(healthChecks: 1, settingsFetches: 1))
    }

    /**
     * Tests that consent requirement is properly handled when enabled.
     * Verifies that:
     * 1. Initial consent request is sent
     * 2. No data is collected until consent is given
     * 3. Location is properly handled with empty value
     */
    func test_consentEnabled_allFeatures() {
        let settingsBuilder = ServerConfigBuilder()
        settingsBuilder.consentRequired(true)

        let tracker = setupTestAllFeatures(settingsBuilder.buildJson())

        // The consent and location requests are emitted by notifySdkConfigChange: only once
        // `hasFinishedInit` is set, so they land shortly after start rather than synchronously.
        TestUtils.waitUntil("the consent and location requests to be queued") {
            TestUtils.getCurrentRQ()?.count == 2
        }
        XCTAssertEqual(2, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        flowAllFeatures()
        immediateFlowAllFeatures()
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)
        feedbackFlowAllFeatures()

        XCTAssertEqual(2, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)
        let consents: [String: Any?] = [
            "push": 0,
            "content": 0,
            "crashes": 0,
            "events": 0,
            "users": 0,
            "feedback": 0,
            "apm": 0,
            "location": 0,
            "remote-config": 0,
            "sessions": 0,
            "attribution": 0,
            "views": 0,
            "metrics": 0,
            "clicks": 0,
            "session-replay": 0
        ]
        TestUtils.validateRequest(["location": ""], 0)
        TestUtils.validateRequest(["consent": consents], 1)

        validateCounts(tracker, RequestCounts(healthChecks: 1, settingsFetches: 1))
    }

    /**
     * Tests that session tracking is properly disabled when configured.
     * Verifies that:
     * 1. No session requests are generated
     * 2. Other features (events, views, crashes) continue to work
     * 3. Request counts and order are maintained correctly
     */
    func test_sessionsDisabled_allFeatures() throws {
        let settingsBuilder = ServerConfigBuilder()
        settingsBuilder.sessionTracking(false)
        let tracker = setupTestAllFeatures(settingsBuilder.buildJson(), drainQueue: true)

        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        let stackTrace = flowAllFeatures()
        immediateFlowAllFeatures()
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)
        feedbackFlowAllFeatures()
        waitForQueueToDrain(tracker, expected: 8)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        let sent = tracker.sentRequests
        XCTAssertEqual(8, sent.count, "Sent request count mismatch")

        // Sessions disabled => no begin_session; the crash request is first.
        TestUtils.validateRequest([:], 0, { request in
            let crash = request["crash"] as? [String: Any]
            XCTAssertTrue(crash != nil)
        }, from: sent)
        try TestUtils.validateEventInRQ("test_event", [:], 1, 7, 0, 2, from: sent)
        try TestUtils.validateEventInRQ("[CLY]_view",
                                        ["name": "test_view", "segment": CountlyDeviceInfo.osName()!, "visit": "1"], 1,
                                        7, 1, 2, from: sent)
        TestUtils.validateRequest([:], 2, { request in
            let userDetails = request["user_details"] as? [String: Any]
            let custom = userDetails?["custom"] as? [String: Any] ?? [:]
            XCTAssertTrue(TestUtils.compareDictionaries(custom, ["test_property": "test_value"]))
        }, from: sent)
        TestUtils.validateRequest(["location": "33.689500,139.691700"], 3, from: sent)
        TestUtils.validateRequest([:], 4, { request in
            let apm = request["apm"] as? [String: Any]
            XCTAssertEqual("test_trace", apm?["name"] as? String)
            XCTAssertEqual("network", apm?["type"] as? String)
            XCTAssertTrue(TestUtils.compareDictionaries(apm?["apm_metrics"] as? [String: Any] ?? [:],
                                                        ["response_time": 1111,
                                                         "response_code": 400,
                                                         "request_payload_size": 2000,
                                                         "response_payload_size": 2000]))
        }, from: sent)
        TestUtils.validateRequest(["attribution_data": "test_data"], 5, from: sent)
        TestUtils.validateRequest(["key": "value"], 6, from: sent)

        try TestUtils.validateEventInRQ("[CLY]_star_rating", [
            "platform": CountlyDeviceInfo.osName()!,
            "app_version": CountlyDeviceInfo.appVersion()!,
            "rating": "5",
            "widget_id": "test",
            "contactMe": "1",
            "email": "test",
            "comment": "test"
        ], 7, 8, 0, 2, from: sent)

        try TestUtils.validateEventInRQ("[CLY]_nps", [
            "app_version": CountlyDeviceInfo.appVersion()!,
            "widget_id": "test",
            "closed": "1",
            "platform": CountlyDeviceInfo.osName()!
        ], 7, 8, 1, 2, from: sent)

        validateCounts(tracker, RequestCounts(healthChecks: 1, feedbacks: 1, remoteConfigs: 1, contentFetches: 2,
                                              settingsFetches: 1))
    }
    #endif

    // MARK: - Queue Size Tests

    /**
     * Tests that the event queue size limit is properly enforced.
     * Verifies that:
     * 1. Events are queued until the size limit is reached
     * 2. When limit is reached, events are sent in a batch
     * 3. New events are queued after the batch is sent
     * 4. Event order is maintained in the queue
     */
    func test_eventQueueSize() throws {
        let countlyConfig = TestUtils.createBaseConfig()
        countlyConfig.manualSessionHandling = true
        countlyConfig
            .urlSessionConfiguration = createUrlSessionConfigForResponse(ServerConfigBuilder().eventQueueSize(3)
            .build())
        Countly.sharedInstance().start(with: countlyConfig)

        TestUtils.sleep(3) {}

        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)

        Countly.sharedInstance().recordEvent("test_event")
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("test_event_1")
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(2, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("test_event_2")
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("test_event_3")
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)

        try TestUtils.validateEventInRQ("test_event", [:], 0, 1, 0, 3)
        try TestUtils.validateEventInRQ("test_event_1", [:], 0, 1, 1, 3)
        try TestUtils.validateEventInRQ("test_event_2", [:], 0, 1, 2, 3)
    }

    /**
     * Tests that the request queue size limit is properly enforced.
     * Verifies that:
     * 1. Requests are queued until the size limit is reached
     * 2. When limit is reached, new requests are rejected
     * 3. Different types of requests (sessions, attribution, location) are counted towards the limit
     */
    func test_requestQueueSize() throws {

        let countlyConfig = TestUtils.createBaseConfig()
        countlyConfig.manualSessionHandling = true
        countlyConfig
            .urlSessionConfiguration = createUrlSessionConfigForResponse(ServerConfigBuilder().requestQueueSize(3)
            .build())
        Countly.sharedInstance().start(with: countlyConfig)

        // This test asserts absolute queue indices, so it needs the limit actually in effect and
        // a queue with nothing else in it. An earlier test's in-flight flush can land here after
        // setUp purged, which is why this passed locally and failed on CI.
        TestUtils.waitUntil("the request queue size limit to be applied") {
            CountlyServerConfig.sharedInstance().requestQueueSize() == 3
        }
        CountlyPersistency.sharedInstance().flushQueue()

        Countly.sharedInstance().beginSession()
        XCTAssertTrue(TestUtils.getCurrentRQ()![0].contains("begin_session"))

        Countly.sharedInstance().recordDirectAttribution(withCampaignType: "_special_test",
                                                         andCampaignData: "_special_test")
        XCTAssertEqual(2, TestUtils.getCurrentRQ()?.count)

        Countly.sharedInstance().recordLocation(CLLocationCoordinate2D(latitude: 33.6895, longitude: 139.6917),
                                                city: "Tokyo", isoCountryCode: "JP", ip: "255.255.255.255")
        XCTAssertEqual(3, TestUtils.getCurrentRQ()?.count)

        let params = ["key": "value"]
        Countly.sharedInstance().addDirectRequest(params)

        XCTAssertFalse(TestUtils.getCurrentRQ()![0].contains("begin_session"))
    }

    func test_validateServerConfigParsing_invalid() {
        XCTAssertTrue(retrieveServerConfig().isEmpty)
        // Test various invalid configurations
        initAndValidateConfigParsingResult("", false)
        initAndValidateConfigParsingResult("{}", false)
        initAndValidateConfigParsingResult("{'t':2,'c':{'aa':'bb'}}", false)
        initAndValidateConfigParsingResult("{'v':1,'c':{'aa':'bb'}}", false)
        initAndValidateConfigParsingResult("{'v':1,'t':2}", false)
        initAndValidateConfigParsingResult("{'v':1,'t':2,'c':123}", false)
        initAndValidateConfigParsingResult("{'v':1,'t':2,'c':false}", false)
        initAndValidateConfigParsingResult("{'v':1,'t':2,'c':'fdf'}", false)
    }

    func test_serverConfig_missingOrInvalidKeys() {
        let invalidConfigs: [String] = [
            "{}",
            "{\"v\":1}", // Missing "t" and "c"
            "{\"v\":1,\"t\":2}", // Missing "c"
            "{\"v\":1,\"t\":2,\"c\":123}", // Invalid "c" type
            "{\"v\":1,\"t\":2,\"c\":false}", // Invalid "c" type
            "{\"v\":1,\"t\":2,\"c\":\"invalid\"}" // Invalid "c" type
        ]

        for config in invalidConfigs {
            let countly = initAndValidateConfigParsingResult(config, false)
            XCTAssertTrue(retrieveServerConfig().isEmpty)
            assertDefaultConfigValues(countly)
        }
    }

    /// An empty "c" and sibling top level keys are valid: "t" and "v" are stored, the siblings never reach storage.
    func test_serverConfig_emptyInnerConfigAndTopLevelSiblingsAreAccepted() {
        let answer = "{\"v\":7,\"t\":1234,\"c\":{},\"lg\":{\"e\":false},\"ct\":0,\"unknown\":1}"
        let countly = initAndValidateConfigParsingResult(answer, true)

        let stored = retrieveServerConfig()
        XCTAssertEqual(7, stored["v"] as? Int)
        XCTAssertEqual(1234, stored["t"] as? Int)
        XCTAssertEqual(0, (stored["c"] as? [String: Any])?.count)
        XCTAssertNil(stored["lg"])
        XCTAssertNil(stored["ct"])
        XCTAssertNil(stored["unknown"])
        assertDefaultConfigValues(countly)
    }

    func test_serverConfig_emptyConfig() {
        setServerConfig([:])
        let config = TestUtils.createBaseConfig()
        let countly = createLocalCountly()
        countly.start(with: config)

        XCTAssertTrue(retrieveServerConfig().isEmpty)
        assertDefaultConfigValues(countly)
    }

    func test_serverConfig_overrideDefaultValues() {
        let customConfig = createStorageConfig(tracking: false, networking: false, crashes: false)
        setServerConfig(customConfig)

        let config = TestUtils.createBaseConfig()
        let countly = createLocalCountly()
        countly.start(with: config)

        XCTAssertFalse(CountlyServerConfig.sharedInstance().trackingEnabled())
        XCTAssertFalse(CountlyServerConfig.sharedInstance().networkingEnabled())
        XCTAssertFalse(CountlyServerConfig.sharedInstance().crashReportingEnabled())
    }

    func test_serverConfig_consentRequirement() {
        let customConfig = ServerConfigBuilder()
            .consentRequired(true)
            .buildJson()
        setServerConfig(customConfig)

        let config = TestUtils.createBaseConfig()
        let countly = createLocalCountly()
        countly.start(with: config)

        XCTAssertTrue(CountlyServerConfig.sharedInstance().consentRequired())
    }

    func test_serverConfig_loggingEnabled() {
        let customConfig = ServerConfigBuilder()
            .logging(true)
            .buildJson()
        setServerConfig(customConfig)

        let config = TestUtils.createBaseConfig()
        let countly = createLocalCountly()
        countly.start(with: config)

        XCTAssertTrue(CountlyServerConfig.sharedInstance().loggingEnabled())
    }

    func test_serverConfig_queueSizeLimits() {
        let customConfig = ServerConfigBuilder()
            .eventQueueSize(5)
            .requestQueueSize(10)
            .buildJson()
        setServerConfig(customConfig)

        let config = TestUtils.createBaseConfig()
        let countly = createLocalCountly()
        countly.start(with: config)

        XCTAssertEqual(CountlyServerConfig.sharedInstance().eventQueueSize(), 5)
        XCTAssertEqual(CountlyServerConfig.sharedInstance().requestQueueSize(), 10)
    }

    #if os(iOS)
    /**
         * Tests that event tracking is properly disabled when configured.
         * Verifies that:
         * 1. No event requests are generated
         * 2. Other features (sessions, views, crashes) continue to work
         * 3. Request counts and order are maintained correctly
         */
        func test_eventsDisabled_allFeatures() throws {
            let settingsBuilder = ServerConfigBuilder()
                .customEventTracking(false)
            let tracker = setupTestAllFeatures(settingsBuilder.buildJson(), drainQueue: true)

            XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
            XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

            let stackTrace = flowAllFeatures()
            immediateFlowAllFeatures()
            waitForQueueToDrain(tracker, expected: 8)
            let sent = tracker.sentRequests

            XCTAssertTrue(sent[0].contains("begin_session"))
            // Events should not be tracked
            XCTAssertFalse(containsEventWithKey(sent, "test_event"))

            // But other features should work
            try TestUtils.validateEventInRQ("[CLY]_view",
                                            [
                                                "name": "test_view",
                                                "segment": CountlyDeviceInfo.osName()!,
                                                "visit": "1",
                                                "start": "1"
                                            ],
                                            2, 7, 0, 1, from: sent)
            TestUtils.validateRequest([:], 3, { request in
                let userDetails = request["user_details"] as? [String: Any]
                let custom = userDetails?["custom"] as? [String: Any] ?? [:]
                XCTAssertTrue(TestUtils.compareDictionaries(custom, ["test_property": "test_value"]))
            }, from: sent)

            XCTAssertEqual(8, sent.count)
            XCTAssertFalse(containsEventWithKey(sent, "test_event"))
            XCTAssertTrue(TestUtils.getCurrentEQ()!.isEmpty)
            validateCounts(tracker, RequestCounts(healthChecks: 1, feedbacks: 1, remoteConfigs: 1, contentFetches: 2,
                                                  settingsFetches: 1))
        }

    /**
         * Tests that crashes are properly disabled when configured.
         * Verifies that:
         * 1. No crash reports are sent
         * 2. Other features (sessions, events, views) continue to work
         */
        func test_crashesDisabled_allFeatures() throws {
            let settingsBuilder = ServerConfigBuilder()
                .crashReporting(false)
            let tracker = setupTestAllFeatures(settingsBuilder.buildJson(), drainQueue: true)

            XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)

            let stackTrace = flowAllFeatures()
            immediateFlowAllFeatures()
            waitForQueueToDrain(tracker, expected: 7)
            let sent = tracker.sentRequests
            // Verify that crash is not recorded
            for request in sent {
                XCTAssertFalse(request.contains("crash="))
            }

            // But other features should work
            XCTAssertTrue(sent[0].contains("begin_session"))
            try TestUtils.validateEventInRQ("test_event", [:], 2, 7, 0, 2, from: sent)

            validateCounts(tracker, RequestCounts(healthChecks: 1, feedbacks: 1, remoteConfigs: 1, contentFetches: 2,
                                                  settingsFetches: 1))
        }

        /**
         * Tests the behavior when multiple features are disabled simultaneously.
         * Verifies correct handling when sessions, events, and views are all disabled.
         */
        func test_multipleDisabledFeatures_allFeatures() throws {
            let settingsBuilder = ServerConfigBuilder()
                .sessionTracking(false)
                .customEventTracking(false)
                .viewTracking(false)
            let tracker = setupTestAllFeatures(settingsBuilder.buildJson(), drainQueue: true)

            XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)

            let stackTrace = flowAllFeatures()
            immediateFlowAllFeatures()
            waitForQueueToDrain(tracker, expected: 6)
            let sent = tracker.sentRequests
            // Verify no sessions, events, or views are recorded
            for request in sent {
                XCTAssertFalse(request.contains("begin_session"))
                XCTAssertFalse(containsEventWithKey(sent, "test_event"))
                XCTAssertFalse(containsEventWithKey(sent, "[CLY]_view"))
            }

            XCTAssertEqual(6, sent.count)

            TestUtils.validateRequest([:], 0, { request in
                XCTAssertTrue(request.contains(where: { (key: String, _: Any) in
                    return key.elementsEqual("crash")
                }))
            }, from: sent)
            TestUtils.validateRequest([:], 1, { request in
                let userDetails = request["user_details"] as? [String: Any]
                let custom = userDetails?["custom"] as? [String: Any] ?? [:]
                XCTAssertTrue(TestUtils.compareDictionaries(custom, ["test_property": "test_value"]))
            }, from: sent)
            TestUtils.validateRequest(["location": "33.689500,139.691700"], 2, from: sent)

            validateCounts(tracker, RequestCounts(healthChecks: 1, feedbacks: 1, remoteConfigs: 1, contentFetches: 2,
                                                  settingsFetches: 1))
        }

    #endif
    /**
     * Tests the behavior when server configuration changes between app launches.
     * Verifies that the SDK correctly applies the new configuration when starting.
     */
    func test_configChangesBetweenLaunches() {
        // First "launch" with default config
        let initialConfig = ServerConfigBuilder().buildJson()
        setServerConfig(initialConfig)

        let config1 = TestUtils.createBaseConfig()
        let countly1 = createLocalCountly()
        countly1.start(with: config1)

        // Record an event to verify it works
        Countly.sharedInstance().recordEvent("test_event_launch_1")

        TestUtils.sleep(2) {
            XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)
        }

        // Clean up for "second launch"
        TestUtils.cleanup()

        // Change config to disable events before "second launch"
        let updatedConfig = ServerConfigBuilder()
            .customEventTracking(false)
            .buildJson()
        setServerConfig(updatedConfig)

        // "Second launch"
        let config2 = TestUtils.createBaseConfig()
        let countly2 = createLocalCountly()
        countly2.start(with: config2)

        // Try to record an event
        Countly.sharedInstance().recordEvent("test_event_launch_2")

        TestUtils.sleep(2) {
            // Event shouldn't be recorded since custom events are disabled
            XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)
        }
    }

    /**
     * Tests the behavior when key length and value size limits are enforced.
     * Verifies that:
     * 1. Keys exceeding the length limit are truncated
     * 2. Values exceeding the size limit are truncated
     * 3. The number of segmentation values is limited as specified
     */
    func test_keyLengthAndValueSizeLimits() throws {
        let settingsBuilder = ServerConfigBuilder()
            .limitKeyLength(5)  // Limit key length to 5 characters
            .limitValueSize(10) // Limit value size to 10 characters
            .limitSegmentationValues(2) // Limit segmentation values to 2
        let tracker = setupTestAllFeatures(settingsBuilder.buildJson())

        // Record event with long key and values
        let longKey = "veryLongEventKey"
        let segmentation = [
            "key1": "value1",
            "key2": "value2",
            "key3": "value3VeryLong",
            "veryLongKey": "value4"
        ]

        Countly.sharedInstance().recordEvent(longKey, segmentation: segmentation)

        TestUtils.waitUntil("the event to be recorded") { !(TestUtils.getCurrentEQ()?.isEmpty ?? true) }
        let eventQueue = TestUtils.getCurrentEQ()!
        let event = eventQueue[0]

        // Verify key is truncated to 5 chars
        XCTAssertEqual(event.key, "veryL")

        // Verify only 2 segmentation values
        let segmentationCount = event.segmentation.count
        XCTAssertEqual(2, segmentationCount)

        // Verify value is truncated
        if let segmentation = event.segmentation,
           let longValue = segmentation["key3"] as? String {
            XCTAssertEqual(10, longValue.count)
        }

        validateCounts(tracker, RequestCounts(healthChecks: 1, settingsFetches: 1))
    }
    // MARK: - Helper Methods

    private func containsEventWithKey(_ requests: [String], _ key: String) -> Bool {
        return getEventWithKey(requests, key) != nil
    }

    private func getEventWithKey(_ requests: [String], _ key: String) -> [String: Any]? {
        for request in requests {
            let parsed = TestUtils.parseQueryString(request)
            if let eventsStr = parsed["events"] as? String,
               let data = eventsStr.data(using: .utf8),
               let eventArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                for event in eventArray {
                    if let eventKey = event["key"] as? String, eventKey == key {
                        return event
                    }
                }
            }
        }
        return nil
    }

    private func assertDefaultConfigValues(_ countly: Countly) {
        XCTAssertTrue(CountlyServerConfig.sharedInstance().networkingEnabled())
        XCTAssertTrue(CountlyServerConfig.sharedInstance().trackingEnabled())
        XCTAssertTrue(CountlyServerConfig.sharedInstance().crashReportingEnabled())
    }

    private func createStorageConfig(tracking: Bool, networking: Bool, crashes: Bool) -> [String: Any] {
        let builder = ServerConfigBuilder()
        builder.tracking(tracking)
        builder.networking(networking)
        builder.crashReporting(crashes)
        return builder.buildJson()
    }

    private func initAndValidateConfigParsingResult(_ targetResponse: String, _ responseAccepted: Bool) -> Countly {
        let config = TestUtils.createBaseConfig()
        config.urlSessionConfiguration = createUrlSessionConfigForResponse(targetResponse)

        let countly = createLocalCountly()
        countly.start(with: config)

        TestUtils.sleep(2) {
            let serverConfig = retrieveServerConfig()

            if !responseAccepted {
                XCTAssertTrue(serverConfig.isEmpty)
                assertDefaultConfigValues(countly)
            } else {
                XCTAssertFalse(serverConfig.isEmpty)
            }
        }

        return countly
    }

    private func createUrlSessionConfigForResponse(_ targetResponse: String) -> URLSessionConfiguration {

        MockURLProtocol.requestHandler = { request in
            let requestString = request.url?.absoluteString ?? ""
            var response = HTTPURLResponse(url: request.url!,
                                           statusCode: 200,
                                           httpVersion: nil,
                                           headerFields: nil)
            if requestString.contains("method=sc") {
                return (targetResponse.data(using: .utf8), response, nil)
            }

            response = HTTPURLResponse(url: request.url!,
                                       statusCode: 400,
                                       httpVersion: nil,
                                       headerFields: nil)
            return ("{\"result\":\"fail\"}".data(using: .utf8), response, nil)
        }

        // Create a URLSession using the mock protocol
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]

        return config
    }

    private func initServerConfigWithValues(_ configSetter: (CountlyConfig, String) -> Void) throws {
        let builder = ServerConfigBuilder()
            // Feature flags
            .tracking(false)
            .networking(false)
            .crashReporting(false)
            .viewTracking(false)
            .sessionTracking(false)
            .customEventTracking(false)
            .contentZone(true)
            .locationTracking(false)
            .refreshContentZone(false)

            // Intervals and sizes
            .serverConfigUpdateInterval(8)
            .requestQueueSize(2000)
            .eventQueueSize(200)
            .logging(true)
            .sessionUpdateInterval(120)
            .contentZoneInterval(60)
            .consentRequired(true)
            .dropOldRequestTime(1)
            .limitKeyLength(89)
            .limitValueSize(43)
            .limitSegmentationValues(25)
            .limitBreadcrumb(90)
            .limitTraceLength(78)
            .limitTraceLines(89)

        let serverConfig = builder.build()
        let countlyConfig = TestUtils.createBaseConfig()
        configSetter(countlyConfig, serverConfig)

        let countly = createLocalCountly()
        countly.start(with: countlyConfig)

        TestUtils.waitUntil("the settings to be stored") { !retrieveServerConfig().isEmpty }
        // a consent requirement that arrives after start is applied on the main thread
        TestUtils.drainMainQueue()
        builder.validateAgainst()

    }

    /// Returns the query string of a captured request: the POST body (read from the body
    /// stream, since URLProtocol nils out `httpBody`) when present, otherwise the URL query.
    /// `parseQueryString` expects a bare `app_key=...&...` string, which is exactly what the
    /// stored /i request body contains.
    static func capturedQueryString(_ request: URLRequest) -> String {
        if let body = request.httpBody, let bodyText = String(data: body, encoding: .utf8), !bodyText.isEmpty {
            return bodyText
        }
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            let bufferSize = 8192
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
            defer { buffer.deallocate() }
            var data = Data()
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: bufferSize)
                if read > 0 { data.append(buffer, count: read) } else { break }
            }
            if let bodyText = String(data: data, encoding: .utf8), !bodyText.isEmpty { return bodyText }
        }
        return request.url?.query ?? ""
    }

    /// Spins until the stored request queue has fully drained (so the captured `sentRequests`
    /// are complete and the content-refresh queue-flush runnable has run). Used by the
    /// drainQueue-mode tests.
    private func waitForQueueToDrain(_ tracker: CountTracker, expected: Int) {
        for _ in 0..<12 {
            if tracker.sentRequests.count >= expected && (TestUtils.getCurrentRQ()?.isEmpty ?? true) { break }
            TestUtils.sleep(0.5) {}
        }
    }

    /// Answers the requests of the SDK and counts them by kind.
    /// With a semaphore, the answer with the server config waits for its signal.
    private func answerRequests(with serverConfig: [String: Any], tracker: CountTracker,
                                after startReturned: DispatchSemaphore?) {
        // Define the mock behavior
        MockURLProtocol.requestHandler = { request in
            let requestString = request.url?.absoluteString ?? ""
            var responseString: Data? = nil
            NSLog("REQUEST_FROM_PROTOCOL: %@", requestString)

            if requestString.contains("hc=") {
                tracker.counts[0] += 1
            } else if requestString.contains("method=feedback") {
                tracker.counts[1] += 1
            } else if requestString.contains("method=rc") {
                tracker.counts[2] += 1
            } else if requestString.contains("method=queue") {
                tracker.counts[3] += 1
            } else if requestString.contains("method=sc") {
                tracker.counts[4] += 1
                tracker.scRequests.append(requestString)
                _ = startReturned?.wait(timeout: .now() + TestUtils.asyncTimeout)
                do {
                    responseString = try JSONSerialization.data(withJSONObject: serverConfig)
                } catch {
                    // ignored
                }
            } else if tracker.drainQueue {
                // Stored /i request: record its query string (POST body / GET query) in send
                // order and return success so the request queue drains, letting the
                // content-refresh queue-flush runnable run.
                tracker.sentRequests.append(CountlyServerConfigTests.capturedQueryString(request))
                responseString = "{\"result\":\"Success\"}".data(using: .utf8)
            }

            if responseString != nil {
                return (responseString, HTTPURLResponse(url: request.url!,
                                                        statusCode: 200,
                                                        httpVersion: nil,
                                                        headerFields: nil), nil)
            } else {
                return ("{\"result\":\"fail\"}".data(using: .utf8), HTTPURLResponse(url: request.url!,
                                                                                    statusCode: 400,
                                                                                    httpVersion: nil,
                                                                                    headerFields: nil), nil)
            }

        }
    }

    private func setupTestAllFeatures(_ serverConfig: [String: Any], drainQueue: Bool = false,
                                      answerAfterStart: Bool = false,
                                      configure: ((CountlyConfig) -> Void)? = nil) -> CountTracker {
        let tracker = CountTracker()
        tracker.drainQueue = drainQueue
        let startReturned = DispatchSemaphore(value: 0)
        answerRequests(with: serverConfig, tracker: tracker, after: answerAfterStart ? startReturned : nil)

        // Create a URLSession using the mock protocol
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]

        let countlyConfig = TestUtils.createBaseConfig()
        countlyConfig.manualSessionHandling = true
        countlyConfig.urlSessionConfiguration = config
        configure?(countlyConfig)

        Countly.sharedInstance().start(with: countlyConfig)
        startReturned.signal()
        #if os(iOS) || os(visionOS)
        CountlyContentBuilderInternal.sharedInstance().contentInitialDelay = 0
        #endif

        // Wait for the async server config response to be *applied*, not merely requested.
        // Keying on the request count was wrong: the SDK parses the response afterwards, so
        // tests could set user properties or record events before the filters existed, which is
        // why the filter tests failed even run in isolation. `populateServerConfig:` stores the
        // merged settings as its last step, so a non-empty stored config means it has landed.
        TestUtils.waitUntil("the server config response to be applied") {
            CountlyPersistency.sharedInstance().retrieveServerConfig().count > 0
        }

        return tracker
    }

    /// Waits for the tracker to reach the expected request counts before asserting.
    ///
    /// These counts are produced by asynchronous requests, so sampling `tracker.counts` the
    /// instant the flow returns is a race: it passes on an idle machine and fails on a busy
    /// one, which is why a different test in this family failed on each CI cell. Polling first
    /// costs nothing when the counts are already there.
    private func validateCounts(_ tracker: CountTracker, _ expected: RequestCounts) {
        let counts = [expected.healthChecks, expected.feedbacks, expected.remoteConfigs, expected.contentFetches,
                      expected.settingsFetches]
        TestUtils.waitUntil("request counts \(counts)") { tracker.counts == counts }
        // Deliberately named differently from this overload: an earlier version called
        // `validateCounts(tracker, ...)` here and recursed until the stack overflowed, which
        // took the whole test bundle down with a SIGSEGV.
        assertCounts(tracker.counts, expected)
    }

    private func assertCounts(_ counts: [Int], _ expected: RequestCounts) {
        XCTAssertEqual(expected.healthChecks, counts[0],
                       "Health check count mismatch. Expected: \(expected.healthChecks), Got: \(counts[0])")
        XCTAssertEqual(expected.feedbacks, counts[1],
                       "Feedback request count mismatch. Expected: \(expected.feedbacks), Got: \(counts[1])")
        XCTAssertEqual(expected.remoteConfigs, counts[2],
                       "Remote config count mismatch. Expected: \(expected.remoteConfigs), Got: \(counts[2])")
        XCTAssertEqual(expected.contentFetches, counts[3],
                       "Content request count mismatch. Expected: \(expected.contentFetches), Got: \(counts[3])")
        XCTAssertEqual(expected.settingsFetches, counts[4],
                       "Server config count mismatch. Expected: \(expected.settingsFetches), Got: \(counts[4])")
    }

    private func flowAllFeatures() -> String {
        Countly.sharedInstance().beginSession()
        Countly.sharedInstance().recordEvent("test_event")
        Countly.sharedInstance().views().startView("test_view")

        let exception = NSException()
        Countly.sharedInstance().record(exception)

        Countly.user().set("test_property", value: "test_value")
        Countly.user().save()

        Countly.sharedInstance().recordLocation(CLLocationCoordinate2D(latitude: 33.6895, longitude: 139.6917),
                                                city: "Tokyo", isoCountryCode: "JP", ip: "255.255.255.255")
        Countly.sharedInstance().recordNetworkTrace("test_trace", requestPayloadSize: 2000, responsePayloadSize: 2000,
                                                    responseStatusCode: 400, startTime: 1111, endTime: 2222)
        Countly.sharedInstance().recordDirectAttribution(withCampaignType: "_special_test",
                                                         andCampaignData: "test_data")

        let params = ["key": "value"]
        Countly.sharedInstance().addDirectRequest(params)

        return CountlyCrashReporterTests.extractStackTrace(exception)!
    }

    private func immediateFlowAllFeatures() {
        Countly.sharedInstance().remoteConfig().downloadKeys { _, _, _, _ in
         }
        // Feedback widgets and the content zone are iOS/visionOS-only.
        #if os(iOS)
        let feedback = Countly.sharedInstance().feedback()
        feedback.getAvailableFeedbackWidgets { (feedbackWidgets: [CountlyFeedbackWidget]?, error) in
            if error != nil {
              print("Getting widgets list failed. \n \(error!.localizedDescription) \n \((error! as NSError).userInfo)")
            }
            else {
              print("Getting widgets list successfully completed. \(String(describing: feedbackWidgets))")
            }
          }
        Countly.sharedInstance().content().enterContentZone()
        TestUtils.sleep(2) {
            Countly.sharedInstance().content().refreshContentZone()
        }
        TestUtils.sleep(2) {}
        #endif
    }

    private func feedbackFlowAllFeatures() {
        // Rating/feedback widgets are compiled out on watchOS, tvOS and macOS.
        #if os(iOS)
        Countly.sharedInstance().recordRatingWidget(withID: "test", rating: 5, email: "test", comment: "test",
                                                    userCanBeContacted: true)
        let mockWidget = MockFeedbackWidget(id: "test",
                                            type: CLYFeedbackWidgetType.NPS)
        mockWidget.recordResult(nil)
        #endif
    }

    private func baseAllFeatures(_ consumer: (ServerConfigBuilder) -> Void, _ counts: RequestCounts) throws {

        let settingsBuilder = ServerConfigBuilder()
        consumer(settingsBuilder)
        let tracker = setupTestAllFeatures(settingsBuilder.buildJson(), drainQueue: true)

        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        // Record the whole flow first. Under drainQueue the stored /i requests are answered
        // with 200 and removed as they go, so we validate against the ordered `sentRequests`
        // the mock saw (same FIFO order as the live RQ) rather than the live RQ, which empties
        // asynchronously. Draining the queue is also what lets refreshContentZone's queue-flush
        // runnable fire, producing the second content request (contentFetches == 2).
        let stackTrace = flowAllFeatures()
        immediateFlowAllFeatures()
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)
        feedbackFlowAllFeatures()

        // Wait until the queue has fully drained (all 9 stored requests sent).
        for _ in 0..<10 {
            if tracker.sentRequests.count >= 9 && (TestUtils.getCurrentRQ()?.isEmpty ?? true) { break }
            TestUtils.sleep(0.5) {}
        }
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        let sent = tracker.sentRequests
        XCTAssertEqual(9, sent.count, "Sent request count mismatch")
        try validateStoredRequests(sent)
        validateCounts(tracker, counts)
    }

    /// The nine stored requests of `baseAllFeatures`, in the order the mock saw them.
    private func validateStoredRequests(_ sent: [String]) throws {
        XCTAssertTrue(sent[0].contains("begin_session"))
        TestUtils.validateRequest([:], 1, { request in
            let crash = request["crash"] as? [String: Any]
            XCTAssertTrue(crash != nil)
        }, from: sent)
        // try TestUtils.validateEventInRQ("[CLY]_orientation", ["mode": "portrait"], 2, 8, 0, 3)
        try TestUtils.validateEventInRQ("test_event", [:], 2, 8, 0, 2, from: sent) // 1, 3
        try TestUtils.validateEventInRQ("[CLY]_view",
                                        [
                                            "name": "test_view",
                                            "segment": CountlyDeviceInfo.osName()!,
                                            "visit": "1",
                                            "start": "1"
                                        ],
                                        2, 8, 1, 2, from: sent) // 2, 3
        TestUtils.validateRequest([:], 3, { request in
            let userDetails = request["user_details"] as? [String: Any]
            let custom = userDetails?["custom"] as? [String: Any] ?? [:]
            XCTAssertTrue(TestUtils.compareDictionaries(custom, ["test_property": "test_value"]))
        }, from: sent)
        TestUtils.validateRequest(["location": "33.689500,139.691700"], 4, from: sent)
        TestUtils.validateRequest([:], 5, { request in
            let apm = request["apm"] as? [String: Any]
            XCTAssertEqual("test_trace", apm?["name"] as? String)
            XCTAssertEqual("network", apm?["type"] as? String)
            XCTAssertTrue(TestUtils.compareDictionaries(apm?["apm_metrics"] as? [String: Any] ?? [:],
                                                        ["response_time": 1111,
                                                         "response_code": 400,
                                                         "request_payload_size": 2000,
                                                         "response_payload_size": 2000]))
        }, from: sent)
        TestUtils.validateRequest(["attribution_data": "test_data"], 6, from: sent)
        TestUtils.validateRequest(["key": "value"], 7, from: sent)

        try TestUtils.validateEventInRQ("[CLY]_star_rating", [
            "platform": CountlyDeviceInfo.osName()!,
            "app_version": CountlyDeviceInfo.appVersion()!,
            "rating": "5",
            "widget_id": "test",
            "contactMe": 1,
            "email": "test",
            "comment": "test"
        ], 8, 9, 0, 2, from: sent)

        try TestUtils.validateEventInRQ("[CLY]_nps", [
            "app_version": CountlyDeviceInfo.appVersion()!,
            "widget_id": "test",
            "closed": "1",
            "platform": CountlyDeviceInfo.osName()!
        ], 8, 9, 1, 2, from: sent)
    }

    private func setServerConfig(_ serverConfig: [String: Any]) {
        UserDefaults.standard.set(serverConfig, forKey: "kCountlyServerConfigPersistencyKey")
        UserDefaults.standard.synchronize()
    }

    func retrieveServerConfig() -> [String: Any] {
        return UserDefaults.standard.object(forKey: "kCountlyServerConfigPersistencyKey") as? [String: Any] ?? [:]
    }

    // MARK: - Event Blacklist Tests (eb)

    /**
     * Tests that event blacklist blocks filtered events.
     * Verifies that:
     * 1. Blacklisted events are not recorded
     * 2. Non-blacklisted events are recorded normally
     */
    func test_eventBlacklist_blocksFilteredEvents() {
        let settingsBuilder = ServerConfigBuilder()
            .eventBlacklist(["blocked_event", "another_blocked"])
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.sharedInstance().recordEvent("blocked_event")
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("allowed_event")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("another_blocked")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)
    }

    /**
     * Tests that event whitelist only allows specified events.
     * Verifies that:
     * 1. Whitelisted events are recorded
     * 2. Non-whitelisted events are blocked
     */
    func test_eventWhitelist_onlyAllowsSpecifiedEvents() {
        let settingsBuilder = ServerConfigBuilder()
            .eventWhitelist(["allowed_event", "another_allowed"])
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.sharedInstance().recordEvent("allowed_event")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("not_in_whitelist")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("another_allowed")
        XCTAssertEqual(2, TestUtils.getCurrentEQ()?.count)
    }

    /**
     * Tests that internal/reserved events bypass event filters.
     * Verifies that view events and other reserved events still work when event filter is active.
     */
    func test_eventFilter_internalEventsNotAffected() {
        let settingsBuilder = ServerConfigBuilder()
            .eventBlacklist(["[CLY]_view", "test_blocked"])
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        // View events are reserved and should bypass the filter
        Countly.sharedInstance().views().startView("test_view")

        TestUtils.waitUntil("the view event to be recorded") {
            TestUtils.getCurrentEQ()?.contains(where: { $0.key == "[CLY]_view" }) ?? false
        }
        // View event should still be recorded (internal events bypass custom event filters)
        let eventQueue = TestUtils.getCurrentEQ()
        let hasView = eventQueue?.contains(where: { $0.key == "[CLY]_view" }) ?? false
        XCTAssertTrue(hasView, "View events should bypass event blacklist")

        // Custom blocked event should be blocked
        Countly.sharedInstance().recordEvent("test_blocked")
        let customEq = TestUtils.getCurrentEQ()?.filter { $0.key == "test_blocked" }
        XCTAssertEqual(0, customEq?.count)
    }

    /**
     * Tests that blacklist takes precedence when both eb and ew are present.
     */
    func test_eventFilter_blacklistPrecedenceOverWhitelist() {
        let configDict: [String: Any] = [
            "v": 1,
            "t": Int(Date().timeIntervalSince1970),
            "c": [
                "eb": ["event_a", "event_b"],
                "ew": ["event_a", "event_c"]
            ]
        ]
        setServerConfig(configDict)
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        // With blacklist precedence: event_a and event_b should be blocked
        Countly.sharedInstance().recordEvent("event_a")
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("event_b")
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        // event_c should be allowed (not in blacklist)
        Countly.sharedInstance().recordEvent("event_c")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)
    }

    /**
     * Tests empty event filter allows all events.
     */
    func test_eventFilter_emptyFilterAllowsAll() {
        let settingsBuilder = ServerConfigBuilder()
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.sharedInstance().recordEvent("any_event")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("another_event")
        XCTAssertEqual(2, TestUtils.getCurrentEQ()?.count)
    }

    // MARK: - Segmentation Blacklist Tests (sb)

    /**
     * Tests that segmentation blacklist removes filtered keys from events.
     * Verifies that:
     * 1. Blacklisted segmentation keys are removed
     * 2. Non-blacklisted keys remain
     */
    func test_segmentationBlacklist_removesFilteredKeys() throws {
        let settingsBuilder = ServerConfigBuilder()
            .segmentationBlacklist(["blocked_key", "another_blocked"])
            .eventQueueSize(1)
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.sharedInstance().recordEvent("test_event", segmentation: [
            "blocked_key": "value1",
            "another_blocked": "value2",
            "allowed_key": "value3"
        ])

        try TestUtils.validateEventInRQ("test_event", ["allowed_key": "value3"], 0, 1, 0, 1)
    }

    /**
     * Tests that segmentation whitelist only keeps specified keys.
     */
    func test_segmentationWhitelist_onlyKeepsSpecifiedKeys() throws {
        let settingsBuilder = ServerConfigBuilder()
            .segmentationWhitelist(["allowed_key"])
            .eventQueueSize(1)
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.sharedInstance().recordEvent("test_event", segmentation: [
            "allowed_key": "value1",
            "not_allowed_1": "value2",
            "not_allowed_2": "value3"
        ])

        try TestUtils.validateEventInRQ("test_event", ["allowed_key": "value1"], 0, 1, 0, 1)
    }

    // MARK: - Event Segmentation Blacklist Tests (esb)

    /**
     * Tests that event-specific segmentation blacklist only affects the specified event.
     * Verifies that:
     * 1. For the targeted event, blacklisted seg keys are removed
     * 2. For other events, the same seg keys remain untouched
     */
    func test_eventSegmentationBlacklist_affectsSpecificEvents() throws {
        let settingsBuilder = ServerConfigBuilder()
            .eventSegmentationBlacklist(["event1": ["blocked_for_event1"]])
            .eventQueueSize(1)
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        // For event1, blocked_for_event1 should be removed
        Countly.sharedInstance().recordEvent("event1", segmentation: [
            "blocked_for_event1": "value1",
            "allowed_key": "value2"
        ])

        try TestUtils.validateEventInRQ("event1", ["allowed_key": "value2"], 0, 1, 0, 1)

        // For event2, blocked_for_event1 should NOT be removed
        Countly.sharedInstance().recordEvent("event2", segmentation: [
            "blocked_for_event1": "value1",
            "other_key": "value2"
        ])

        try TestUtils.validateEventInRQ("event2", ["blocked_for_event1": "value1", "other_key": "value2"], 1, 2, 0, 1)
    }

    /**
     * Tests that event-specific segmentation whitelist only keeps specified keys for the targeted event.
     */
    func test_eventSegmentationWhitelist_affectsSpecificEvents() throws {
        let settingsBuilder = ServerConfigBuilder()
            .eventSegmentationWhitelist(["purchase": ["keep"]])
            .eventQueueSize(1)
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        // For purchase, only "keep" should remain
        Countly.sharedInstance().recordEvent("purchase", segmentation: [
            "card": "1111",
            "keep": "ok",
            "drop": "no"
        ])

        try TestUtils.validateEventInRQ("purchase", ["keep": "ok"], 0, 1, 0, 1)

        // For non-purchase, all keys should remain
        Countly.sharedInstance().recordEvent("not-purchase", segmentation: [
            "card": "1111",
            "keep": "ok",
            "drop": "no"
        ])

        try TestUtils.validateEventInRQ("not-purchase", ["card": "1111", "keep": "ok", "drop": "no"], 1, 2, 0, 1)
    }

    // MARK: - Combined Segmentation Filter Tests

    /**
     * Tests that both global and event-specific segmentation filters work together.
     */
    func test_combinedSegmentationFilters_bothApplied() throws {
        let settingsBuilder = ServerConfigBuilder()
            .segmentationBlacklist(["global_blocked"])
            .eventSegmentationBlacklist(["my_event": ["event_blocked"]])
            .eventQueueSize(1)
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.sharedInstance().recordEvent("my_event", segmentation: [
            "global_blocked": "value1",
            "event_blocked": "value2",
            "allowed_key": "value3"
        ])

        try TestUtils.validateEventInRQ("my_event", ["allowed_key": "value3"], 0, 1, 0, 1)
    }

    // MARK: - User Property Blacklist Tests (upb)

    /**
     * Tests that user property blacklist blocks filtered properties in modifications.
     * Verifies that:
     * 1. Blacklisted custom properties are not sent
     * 2. Non-blacklisted custom properties are sent
     */
    func test_userPropertyBlacklist_blocksFilteredProperties() {
        let settingsBuilder = ServerConfigBuilder()
            .userPropertyBlacklist(["blocked_prop", "another_blocked"])
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.user().set("blocked_prop", value: "value1")
        Countly.user().set("another_blocked", value: "value2")
        Countly.user().set("allowed_prop", value: "value3")
        Countly.user().save()

        TestUtils.waitUntil("the user details request to be queued") {
            TestUtils.getCurrentRQ()?.contains { $0.contains("user_details") } ?? false
        }
        let requestQueue = TestUtils.getCurrentRQ()!
        let userDetailsRequest = requestQueue.first { $0.contains("user_details") }
        XCTAssertNotNil(userDetailsRequest)
        if let requestStr = userDetailsRequest {
            XCTAssertTrue(requestStr.contains("allowed_prop"))
            XCTAssertFalse(requestStr.contains("blocked_prop"))
            XCTAssertFalse(requestStr.contains("another_blocked"))
        }
    }

    /**
     * Tests that user property whitelist only allows specified properties.
     */
    func test_userPropertyWhitelist_onlyAllowsSpecifiedProperties() {
        let settingsBuilder = ServerConfigBuilder()
            .userPropertyWhitelist(["allowed_prop"])
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.user().set("allowed_prop", value: "value1")
        Countly.user().set("not_allowed", value: "value2")
        Countly.user().save()

        TestUtils.waitUntil("the user details request to be queued") {
            TestUtils.getCurrentRQ()?.contains { $0.contains("user_details") } ?? false
        }
        let requestQueue = TestUtils.getCurrentRQ()!
        let userDetailsRequest = requestQueue.first { $0.contains("user_details") }
        XCTAssertNotNil(userDetailsRequest)
        if let requestStr = userDetailsRequest {
            XCTAssertTrue(requestStr.contains("allowed_prop"))
            XCTAssertFalse(requestStr.contains("not_allowed"))
        }
    }

    /**
     * Tests that user property blacklist also filters the custom dictionary property.
     */
    func test_userPropertyBlacklist_filtersCustomDictionary() {
        let settingsBuilder = ServerConfigBuilder()
            .userPropertyBlacklist(["blocked_custom"])
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.user().custom = [
            "blocked_custom": "value1",
            "allowed_custom": "value2"
        ] as NSDictionary
        Countly.user().save()

        TestUtils.waitUntil("the user details request to be queued") {
            TestUtils.getCurrentRQ()?.contains { $0.contains("user_details") } ?? false
        }
        let requestQueue = TestUtils.getCurrentRQ()!
        let userDetailsRequest = requestQueue.first { $0.contains("user_details") }
        XCTAssertNotNil(userDetailsRequest)
        if let requestStr = userDetailsRequest {
            XCTAssertTrue(requestStr.contains("allowed_custom"))
            XCTAssertFalse(requestStr.contains("blocked_custom"))
        }
    }

    // MARK: - User Property Cache Limit Tests (upcl)

    /**
     * Tests that user property cache limit trims excess properties.
     */
    func test_userPropertyCacheLimit_trimsExcessProperties() {
        let settingsBuilder = ServerConfigBuilder()
            .userPropertyCacheLimit(3)
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        // Set more properties than the limit
        Countly.user().set("prop1", value: "value1")
        Countly.user().set("prop2", value: "value2")
        Countly.user().set("prop3", value: "value3")
        Countly.user().set("prop4", value: "value4")
        Countly.user().set("prop5", value: "value5")
        Countly.user().save()

        TestUtils.waitUntil("the user details request to be queued") {
            TestUtils.getCurrentRQ()?.contains { $0.contains("user_details") } ?? false
        }
        let requestQueue = TestUtils.getCurrentRQ()!
        let userDetailsRequest = requestQueue.first { $0.contains("user_details") }
        XCTAssertNotNil(userDetailsRequest)
        if let requestStr = userDetailsRequest,
           let range = requestStr.range(of: "user_details="),
           let decoded = requestStr[range.upperBound...].removingPercentEncoding,
           let data = decoded.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let custom = json["custom"] as? [String: Any] {
            // Should have at most 3 properties
            XCTAssertLessThanOrEqual(custom.count, 3)
        }
    }

    /**
     * Tests that default user property cache limit is 100.
     */
    func test_userPropertyCacheLimit_defaultIs100() {
        let settingsBuilder = ServerConfigBuilder()
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        XCTAssertEqual(100, CountlyServerConfig.sharedInstance()?.userPropertyCacheLimit())
    }

    // MARK: - Journey Trigger Events Tests (jte)

    /**
     * Tests that journey trigger events are configured correctly.
     */
    func test_journeyTriggerEvents_configuredCorrectly() {
        let settingsBuilder = ServerConfigBuilder()
            .journeyTriggerEvents(["trigger_event", "another_trigger"])
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        XCTAssertTrue(CountlyServerConfig.sharedInstance()!.isJourneyTriggerEvent("trigger_event"))
        XCTAssertTrue(CountlyServerConfig.sharedInstance()!.isJourneyTriggerEvent("another_trigger"))
        XCTAssertFalse(CountlyServerConfig.sharedInstance()!.isJourneyTriggerEvent("not_a_trigger"))
    }

    /**
     * Tests that recording a JTE event forces flush of the event queue.
     * Verifies that:
     * 1. Regular events stay in event queue (high threshold)
     * 2. JTE event forces immediate flush of all events to RQ
     * 3. The flush happens in a content trigger round, so the request carries no callback
     */
    func test_journeyTriggerEvents_triggersEventFlush() {
        let settingsBuilder = ServerConfigBuilder()
            .journeyTriggerEvents(["jte_event"])
            .eventQueueSize(100) // High threshold
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)

        // Record non-JTE event - should stay in EQ
        Countly.sharedInstance().recordEvent("regular_event")
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)

        // Record JTE event - its content trigger round flushes all events to RQ on the main queue
        Countly.sharedInstance().recordEvent("jte_event")
        TestUtils.sleep(0.5) {}
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        // Verify the flushed request contains both events
        let requestQueue = TestUtils.getCurrentRQ()!
        XCTAssertTrue(requestQueue[0].contains("regular_event"))
        XCTAssertTrue(requestQueue[0].contains("jte_event"))
        XCTAssertFalse(requestQueue[0].contains("callback_id"))
    }

    /**
     * Tests that non-JTE events stay queued normally.
     */
    func test_journeyTriggerEvents_nonJteStaysQueued() {
        let settingsBuilder = ServerConfigBuilder()
            .journeyTriggerEvents(["journey_event"])
            .eventQueueSize(100)
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        // Record non-JTE events - should stay in queue
        Countly.sharedInstance().recordEvent("regular_event")
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().recordEvent("another_regular")
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(2, TestUtils.getCurrentEQ()?.count)

        // Record JTE event - should flush ALL events
        Countly.sharedInstance().recordEvent("journey_event")
        TestUtils.sleep(0.5) {}
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        // Verify all events in the flushed request
        let requestQueue = TestUtils.getCurrentRQ()!
        XCTAssertTrue(requestQueue[0].contains("regular_event"))
        XCTAssertTrue(requestQueue[0].contains("another_regular"))
        XCTAssertTrue(requestQueue[0].contains("journey_event"))
    }

    /**
     * Tests that event blacklist and JTE work together correctly.
     * A blacklisted event that is also a JTE should not be recorded or trigger a flush.
     */
    func test_eventBlacklist_withJTE_blacklistedJTENotRecorded() {
        let settingsBuilder = ServerConfigBuilder()
            .eventBlacklist(["blocked_jte"])
            .journeyTriggerEvents(["blocked_jte", "allowed_jte"])
            .eventQueueSize(100)
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        // Record a blacklisted JTE - should be blocked before JTE check
        Countly.sharedInstance().recordEvent("blocked_jte")
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        // Record a non-blacklisted JTE - should trigger flush
        Countly.sharedInstance().recordEvent("allowed_jte")
        TestUtils.sleep(0.5) {}
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)
    }

    // MARK: - Mutual Exclusivity Tests

    /**
     * Tests that when config changes from blacklist to whitelist, the old blacklist is removed.
     */
    func test_filterMerge_whitelistReplacesBlacklist() {
        // First "launch" with event blacklist
        let initialConfig = ServerConfigBuilder()
            .eventBlacklist(["event_a"])
            .buildJson()
        setServerConfig(initialConfig)
        let config1 = TestUtils.createBaseConfig()
        config1.manualSessionHandling = true
        Countly.sharedInstance().start(with: config1)

        Countly.sharedInstance().recordEvent("event_a")
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count, "event_a should be blocked by blacklist")

        Countly.sharedInstance().recordEvent("event_b")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count, "event_b should be allowed")

        TestUtils.cleanup()

        // Second "launch" with event whitelist via mock server
        let updatedConfig = ServerConfigBuilder()
            .eventWhitelist(["event_a"])
            .buildJson()
        setServerConfig(updatedConfig)
        let config2 = TestUtils.createBaseConfig()
        config2.manualSessionHandling = true
        Countly.sharedInstance().start(with: config2)

        Countly.sharedInstance().recordEvent("event_a")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count, "event_a should be allowed by whitelist")

        Countly.sharedInstance().recordEvent("event_b")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count, "event_b should be blocked (not in whitelist)")
    }

    /**
     * Tests that server config with all new listing filter keys can be parsed and validated.
     */
    func test_serverConfig_allNewKeysProvidedValues() {
        let builder = ServerConfigBuilder()
            .eventBlacklist(["blocked_ev1", "blocked_ev2"])
            .userPropertyBlacklist(["blocked_prop"])
            .segmentationBlacklist(["blocked_seg"])
            .eventSegmentationBlacklist(["ev1": ["seg1", "seg2"]])
            .journeyTriggerEvents(["jte1", "jte2"])
            .userPropertyCacheLimit(50)

        setServerConfig(builder.buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        TestUtils.sleep(1) {
            builder.validateAgainst()
        }
    }

    // MARK: - All Features with Listing Filters

    // MARK: - Applying behavior settings at runtime

    /**
     * <pre>
     * A refresh after the app comes back from the background applies the behavior settings on top of the
     * configuration given at start, so it never turns the consent requirement, debug logging or the
     * developer's queue settings back to their defaults.
     *
     * 1- Start requiring consent, with debug logging, a custom event threshold and request queue size
     * 2- Let the refresh interval pass and trigger the foreground refresh with a reply that sets none of those
     * 3- Verify consent is still required, logging is still on and the queue settings are unchanged
     * 4- Verify an event without events consent is still not recorded
     * </pre>
     */
    func test_foregroundRefresh_appliesTheSettingsOnTopOfTheConfigGivenAtStart() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let fetches = FetchCounter()
        replySettings(ServerConfigBuilder().tracking(true).build()) { fetches.increment() }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }

        let config = mockedConfig(manualSessions: true)
        config.requiresConsent = true
        config.enableDebug = true
        config.eventSendThreshold = 7
        config.storedRequestsLimit = 321
        Countly.sharedInstance().start(with: config)
        TestUtils.waitUntil("the fetch at start to be answered") { fetches.count == 1 }
        TestUtils.sleep(0.5) {}

        let fiveHoursAgo = Int64(Date().timeIntervalSince1970 * 1000) - 5 * 60 * 60 * 1000
        CountlyServerConfig.sharedInstance()?.setValue(NSNumber(value: fiveHoursAgo), forKey: "lastFetchTimestamp")
        CountlyServerConfig.sharedInstance()?.fetchIfTimeIsUp()
        TestUtils.waitUntil("the foreground refresh to be answered") { fetches.count == 2 }
        TestUtils.sleep(0.5) {}

        XCTAssertEqual(2, fetches.count)
        XCTAssertTrue(CountlyConsentManager.sharedInstance().requiresConsent,
                      "the refresh must not drop the consent requirement")
        XCTAssertTrue(CountlyCommon.sharedInstance().enableDebug, "the refresh must not turn debug logging off")
        XCTAssertEqual(7, CountlyPersistency.sharedInstance().eventSendThreshold)
        XCTAssertEqual(321, CountlyPersistency.sharedInstance().storedRequestsLimit)

        Countly.sharedInstance().recordEvent("after_the_refresh")
        XCTAssertFalse(TestUtils.getCurrentEQ()?.contains { $0.key == "after_the_refresh" } ?? true,
                       "without events consent the event is still dropped")
    }

    /**
     * <pre>
     * A runtime change of automatic session tracking applies to the running session: a session the SDK
     * started automatically ends when it is turned off, a session starts when it is turned on, and a
     * session the app began itself is left alone.
     *
     * 1- Start with automatic sessions and the settings reply held back, verify the session begins
     * 2- Release a reply that turns automatic sessions off, verify the session ends
     * 3- Start again with manual sessions and a reply that turns automatic sessions on, verify a session begins
     * 4- Start again with manual sessions, begin a session by hand, release a reply that keeps automatic
     *    sessions off, and verify the app's session is not ended
     * </pre>
     */
    func test_runtimeAutomaticSessionTracking_reconcilesTheRunningSession() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()

        var release = startHoldingSettings(ServerConfigBuilder().automaticSessionTracking(false).build(),
                                           manualSessions: false)
        XCTAssertEqual(1, requestCount("begin_session=1"), "automatic sessions begin one at start")
        release.signal()
        TestUtils.waitUntil("the automatic session to end") { self.requestCount("end_session=1") == 1 }
        XCTAssertEqual(1, requestCount("end_session=1"),
                       "turning automatic sessions off ends the session the SDK started")
        Countly.sharedInstance().halt(true)

        release = startHoldingSettings(ServerConfigBuilder().automaticSessionTracking(true).build(),
                                       manualSessions: true)
        XCTAssertEqual(0, requestCount("begin_session=1"), "manual sessions begin nothing at start")
        release.signal()
        TestUtils.waitUntil("a session to begin") { self.requestCount("begin_session=1") == 1 }
        XCTAssertEqual(1, requestCount("begin_session=1"),
                       "turning automatic sessions on begins a session in the foreground")
        Countly.sharedInstance().halt(true)

        release = startHoldingSettings(ServerConfigBuilder().automaticSessionTracking(false).build(),
                                       manualSessions: true)
        Countly.sharedInstance().beginSession()
        XCTAssertEqual(1, requestCount("begin_session=1"))
        release.signal()
        TestUtils.sleep(1) {}
        XCTAssertEqual(0, requestCount("end_session=1"), "a settings reply never ends a session the app began")
        MockURLProtocol.replyEmptyToEveryRequest()
    }

    /**
     * <pre>
     * Session tracking the behavior settings turn off while a session runs lets that session end normally. It is not
     * updated anymore, and no new session begins.
     *
     * 1- Start with manual sessions, begin one, then apply settings that turn session tracking off
     * 2- Update, end and begin a session, and verify only the end goes out
     * 3- Start again with automatic sessions, apply the same settings, then move the app to the background and back
     * 4- Verify the session ends and no new one begins
     * </pre>
     */
    func test_sessionTrackingTurnedOffWhileASessionRuns_letsThatSessionEnd() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let sessionTrackingOff = ServerConfigBuilder().sessionTracking(false)
        MockURLProtocol.failEveryRequest()
        let manual = mockedConfig(manualSessions: true)
        Countly.sharedInstance().start(with: manual)
        Countly.sharedInstance().beginSession()
        TestUtils.applyBehaviorSettings(sessionTrackingOff, to: manual)
        XCTAssertEqual(0, requestCount("end_session=1"), "the running session is not cut short")

        Countly.sharedInstance().updateSession()
        XCTAssertEqual(0, requestCount("session_duration="), "a session update needs session tracking")
        Countly.sharedInstance().endSession()
        XCTAssertEqual(1, requestCount("end_session=1"), "the running session ends normally")
        Countly.sharedInstance().beginSession()
        XCTAssertEqual(1, requestCount("begin_session=1"), "no new session begins")
        Countly.sharedInstance().halt(true)

        #if os(iOS) || os(tvOS) || os(visionOS)
        MockURLProtocol.failEveryRequest()
        let automatic = mockedConfig(manualSessions: false)
        Countly.sharedInstance().start(with: automatic)
        TestUtils.applyBehaviorSettings(sessionTrackingOff, to: automatic)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(1, requestCount("end_session=1"), "going to the background ends the running session")
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(1, requestCount("begin_session=1"), "and no new session begins on return")
        #endif
    }

    /// Starts the SDK with a settings reply held until the returned semaphore is signalled, failing every other
    /// request.
    private func startHoldingSettings(_ reply: String, manualSessions: Bool) -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        replySettings(reply) { _ = release.wait(timeout: .now() + 5) }
        Countly.sharedInstance().start(with: mockedConfig(manualSessions: manualSessions))
        return release
    }

    /// Answers every behavior settings fetch with the given reply once `beforeReply` returns, and fails every other
    /// request so it stays in the queue.
    private func replySettings(_ reply: String, beforeReply: @escaping () -> Void) {
        MockURLProtocol.requestHandler = { request in
            if request.url?.absoluteString.contains("method=sc") == true {
                beforeReply()
                return (reply.data(using: .utf8),
                        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil), nil)
            }
            return ("{\"result\":\"fail\"}".data(using: .utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil), nil)
        }
    }

    /// The base config with the given session handling and every request routed through `MockURLProtocol`.
    private func mockedConfig(manualSessions: Bool) -> CountlyConfig {
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = manualSessions
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig
        return config
    }

    /// How many queued requests contain the given text.
    private func requestCount(_ text: String) -> Int {
        TestUtils.getCurrentRQ()?.filter { $0.contains(text) }.count ?? 0
    }

    #if os(iOS) || os(tvOS)
    /**
     * <pre>
     * Automatic view tracking the app paused stays paused through settings responses that do not change it.
     *
     * 1- Start with automatic view tracking enabled by stored settings and wait for it to run
     * 2- Pause it the way the app does, then apply the same settings twice
     * 3- Verify it is still paused
     * </pre>
     */
    func test_avt_aPauseByTheAppSurvivesSettingsResponsesThatDoNotChangeIt() {
        setServerConfig(ServerConfigBuilder().automaticViewTracking(true).buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        TestUtils
            .waitUntil("automatic view tracking to start") {
            CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive }
        XCTAssertTrue(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive)

        CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive = false
        CountlyServerConfig.sharedInstance()?.applyAutomaticTrackingState()
        CountlyServerConfig.sharedInstance()?.applyAutomaticTrackingState()
        TestUtils.sleep(0.5) {}

        XCTAssertFalse(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                       "a settings response that leaves avt as it is keeps the app's pause")
    }
    #endif

    // MARK: - Automatic Tracking Flags (ast / avt / acr) and Journey Trigger Views (jtv)

    /**
     * Tests that the automatic tracking flags are seeded from the developer config when the server is silent.
     * Verifies for each developer config fixture that:
     * 1. The resolved ast/avt/acr values equal the developer's choices (drop-in behavior)
     * 2. A begin_session request is sent automatically only when ast resolves to true
     */
    // Automatic view tracking is implemented for iOS and tvOS only; on the other platforms
    // the public API is a logged no-op and CountlyViewTrackingInternal does not expose the flag.
    #if os(iOS) || os(tvOS)
    func test_automaticTrackingFlags_seededFromDeveloperConfig() {
        // (manualSessionHandling, enableAutomaticViewTracking, crashFeature, expected ast, expected avt, expected acr)
        let fixtures: [(Bool, Bool, Bool, Bool, Bool, Bool)] = [
            (false, false, false, true, false, false),
            (true, true, true, false, true, true)
        ]

        for (manualSessions, autoViews, crashFeature, ast, avt, acr) in fixtures {
            let reason = "fixture: manualSessions=\(manualSessions), autoViews=\(autoViews), " +
                "crashFeature=\(crashFeature)"
            let config = TestUtils.createBaseConfig()
            config.manualSessionHandling = manualSessions
            config.enableAutomaticViewTracking = autoViews
            config.features = crashFeature ? [CLYFeature.crashReporting] : []

            Countly.sharedInstance().start(with: config)

            XCTAssertEqual(ast, CountlyServerConfig.sharedInstance()?.automaticSessionTrackingEnabled(), reason)
            XCTAssertEqual(avt, CountlyServerConfig.sharedInstance()?.automaticViewTrackingEnabled(), reason)
            XCTAssertEqual(acr, CountlyServerConfig.sharedInstance()?.automaticCrashReportingEnabled(), reason)

            let beginSessionCount = TestUtils.getCurrentRQ()?.filter { $0.contains("begin_session") }.count ?? 0
            XCTAssertEqual(ast ? 1 : 0, beginSessionCount, reason)

            TestUtils.cleanup()
        }
    }

    /**
     * Tests that the server can force automatic session tracking on an app using manual session control.
     * Verifies that:
     * 1. A begin_session request is sent automatically at init despite manualSessionHandling
     * 2. The manual session API is ignored while automatic session tracking is active
     */
    #endif
    func test_ast_serverOverridesManualSessionControl() {
        setServerConfig(ServerConfigBuilder().automaticSessionTracking(true).buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(true, CountlyServerConfig.sharedInstance()?.automaticSessionTrackingEnabled())
        XCTAssertTrue(TestUtils.getCurrentRQ()![0].contains("begin_session"),
                      "automatic begin_session expected at init")

        // Manual session API must be ignored while automatic session tracking is active
        Countly.sharedInstance().updateSession()
        Countly.sharedInstance().endSession()
        Countly.sharedInstance().beginSession()

        let requestQueue = TestUtils.getCurrentRQ()!
        XCTAssertEqual(1, requestQueue.filter { $0.contains("begin_session") }.count)
        XCTAssertEqual(0, requestQueue.filter { $0.contains("end_session") }.count)
        XCTAssertEqual(0, requestQueue.filter { $0.contains("session_duration") }.count)
    }

    /**
     * Tests that the server can disable automatic session tracking on an app using automatic sessions.
     * Verifies that:
     * 1. No begin_session request is sent at init
     * 2. The manual session API becomes functional
     */
    func test_ast_serverDisablesAutomaticSessions() {
        setServerConfig(ServerConfigBuilder().automaticSessionTracking(false).buildJson())
        let config = TestUtils.createBaseConfig()
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(false, CountlyServerConfig.sharedInstance()?.automaticSessionTrackingEnabled())
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.filter { $0.contains("begin_session") }.count)

        Countly.sharedInstance().beginSession()
        Countly.sharedInstance().endSession()

        let requestQueue = TestUtils.getCurrentRQ()!
        XCTAssertEqual(1, requestQueue.filter { $0.contains("begin_session") }.count,
                       "manual beginSession should work when ast is false")
        XCTAssertEqual(1, requestQueue.filter { $0.contains("end_session") }.count,
                       "manual endSession should work when ast is false")
    }

    /**
     * Tests that the server can force-enable automatic view tracking when the developer did not opt in.
     */
    // Automatic view tracking is implemented for iOS and tvOS only; on the other platforms
    // the public API is a logged no-op and CountlyViewTrackingInternal does not expose the flag.
    #if os(iOS) || os(tvOS)
    func test_avt_serverForceEnables() {
        setServerConfig(ServerConfigBuilder().automaticViewTracking(true).buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(true, CountlyServerConfig.sharedInstance()?.automaticViewTrackingEnabled())
        XCTAssertTrue(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                      "automatic view tracking should be force-enabled by the server")
    }

    /**
     * Tests that the server can disable automatic view tracking enabled by the developer,
     * while manual view recording keeps working.
     */
    func test_avt_serverForceDisables() {
        setServerConfig(ServerConfigBuilder().automaticViewTracking(false).buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        config.enableAutomaticViewTracking = true
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(false, CountlyServerConfig.sharedInstance()?.automaticViewTrackingEnabled())
        XCTAssertFalse(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                       "automatic view tracking should stay off when the server disables avt")

        // Manual view recording is governed by 'vt' (true by default), not 'avt'
        Countly.sharedInstance().views().startView("manual_view")
        let eventQueue = TestUtils.getCurrentEQ()!
        let viewEvent = eventQueue.first { $0.key == "[CLY]_view" }
        XCTAssertNotNil(viewEvent, "manual startView should still record when avt is false")
        XCTAssertEqual("manual_view", viewEvent?.segmentation["name"] as? String)

        // automatic views would not be recorded anyway, so turning the flag on would only misreport the state
        CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive = true
        XCTAssertFalse(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                       "turning the active state on should not re-enable automatic view tracking while the server " +
                       "keeps avt false")
    }

    /**
     * Tests that revoking view tracking consent clears the automatic view tracking active state,
     * even for a tracker the server force-enabled. Verifies that:
     * 1. Automatic view tracking becomes active once view tracking consent is given
     * 2. Revoking the consent turns it off (the consent flag flips before 'stopAutoViewTracking' runs)
     * 3. Giving the consent back re-activates it
     */
    #endif
    // Automatic view tracking is implemented for iOS and tvOS only; on the other platforms
    // the public API is a logged no-op and CountlyViewTrackingInternal does not expose the flag.
    #if os(iOS) || os(tvOS)
    func test_avt_consentRevocationClearsActiveState() {
        setServerConfig(ServerConfigBuilder().automaticViewTracking(true).buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        config.requiresConsent = true
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(true, CountlyServerConfig.sharedInstance()?.automaticViewTrackingEnabled())
        XCTAssertFalse(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                       "automatic view tracking should not be active before view tracking consent is given")

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.viewTracking)
        XCTAssertTrue(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                      "automatic view tracking should start once view tracking consent is given")

        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.viewTracking)
        XCTAssertFalse(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                       "automatic view tracking should stop when view tracking consent is revoked")

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.viewTracking)
        XCTAssertTrue(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                      "automatic view tracking should start again when view tracking consent is given back")
    }

    /**
     * Tests that the server can disable automatic crash reporting enabled by the developer.
     * Verifies that:
     * 1. The uncaught exception handler is not installed
     * 2. Manually recorded exceptions still produce a crash request (governed by 'crt' only)
     */
    #endif
    func test_acr_serverDisablesAutomaticCrashReporting() {
        NSSetUncaughtExceptionHandler(nil)
        setServerConfig(ServerConfigBuilder().automaticCrashReporting(false).buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(false, CountlyServerConfig.sharedInstance()?.automaticCrashReportingEnabled())
        XCTAssertNil(NSGetUncaughtExceptionHandler(),
                     "uncaught exception handler should not be installed when acr is false")

        Countly.sharedInstance().record(NSException(name: NSExceptionName("TestException"), reason: "test",
                                                    userInfo: nil))
        let crashRequests = TestUtils.getCurrentRQ()!.filter { $0.contains("crash=") }
        XCTAssertEqual(1, crashRequests.count, "manually recorded exceptions stay governed by crt only")
    }

    /**
     * Tests that the server can force-enable automatic crash reporting when the developer did not opt in.
     */
    func test_acr_serverForceEnables() {
        NSSetUncaughtExceptionHandler(nil)
        setServerConfig(ServerConfigBuilder().automaticCrashReporting(true).buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        config.features = []
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(true, CountlyServerConfig.sharedInstance()?.automaticCrashReportingEnabled())
        XCTAssertNotNil(NSGetUncaughtExceptionHandler(),
                        "uncaught exception handler should be installed when the server enables acr")
    }

    /**
     * Tests that recording a view whose name is a journey trigger view force-flushes the event queue.
     * Verifies that:
     * 1. Regular events and non-matching views stay in the event queue (high threshold)
     * 2. A matching view flushes all queued events to the request queue in a content trigger round
     */
    func test_jtv_triggersEventFlushForMatchingView() {
        setServerConfig(ServerConfigBuilder()
            .journeyTriggerViews(["jtv_view"])
            .eventQueueSize(100)
            .buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        XCTAssertTrue(CountlyServerConfig.sharedInstance()!.isJourneyTriggerView("jtv_view"))
        XCTAssertFalse(CountlyServerConfig.sharedInstance()!.isJourneyTriggerView("other_view"))

        Countly.sharedInstance().recordEvent("regular_event")
        Countly.sharedInstance().views().startView("other_view")
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count, "non-matching views should not flush the event queue")
        XCTAssertEqual(2, TestUtils.getCurrentEQ()?.count)

        Countly.sharedInstance().views().startView("jtv_view")
        TestUtils.sleep(0.5) {}
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count, "a journey trigger view should flush the event queue")
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        let request = TestUtils.getCurrentRQ()![0]
        XCTAssertTrue(request.contains("regular_event"))
        XCTAssertTrue(request.contains("other_view"))
        XCTAssertTrue(request.contains("jtv_view"))
        XCTAssertFalse(request.contains("callback_id"))
    }

    /**
     * Tests that a journey trigger event is matched with the key the app passed, before the key length limit cuts it.
     * A key of 140 characters is sent cut to the default limit of 128, and it still flushes the event queue.
     */
    func test_journeyTriggerEvents_keyMatchedBeforeTheLengthLimit() {
        let longKey = String(repeating: "k", count: 140)
        let settingsBuilder = ServerConfigBuilder()
            .journeyTriggerEvents([longKey])
            .eventQueueSize(100)
        _ = setupTestAllFeatures(settingsBuilder.buildJson())

        Countly.sharedInstance().recordEvent("regular_event")
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)

        Countly.sharedInstance().recordEvent(longKey)
        TestUtils.sleep(0.5) {}
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count, "the full key is a journey trigger event")
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count)

        let request = TestUtils.getCurrentRQ()![0]
        XCTAssertTrue(request.contains(String(repeating: "k", count: 128)))
        XCTAssertFalse(request.contains(longKey))
    }

    /**
     * Tests that a journey trigger view is matched with the view name the app passed, before the key length limit cuts
     * it, and that the cut name alone doesn't match.
     */
    func test_jtv_viewNameMatchedBeforeTheLengthLimit() {
        let longName = String(repeating: "v", count: 140)
        let cutName = String(repeating: "v", count: 128)
        setServerConfig(ServerConfigBuilder()
            .journeyTriggerViews([longName])
            .eventQueueSize(100)
            .buildJson())
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().views().startView(cutName)
        TestUtils.sleep(0.5) {}
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count, "the cut name is not the listed name")

        Countly.sharedInstance().views().startView(longName)
        TestUtils.sleep(0.5) {}
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count, "the full view name is a journey trigger view")
    }

    // MARK: - Content triggers (jt)

    /// The behavior settings answer, with the content triggers next to "c" when given
    private func behaviorSettings(_ builder: ServerConfigBuilder, contentTriggers: [String: Any]?) -> [String: Any] {
        var json = builder.buildJson()
        if let contentTriggers {
            json["jt"] = contentTriggers
        }
        return json
    }

    #if os(iOS) || os(visionOS)
    /// Enters the content zone and waits for the content fetch entering it makes, then returns the content requests so
    /// far.
    private func enterContentZoneAndWaitForItsFetch(_ tracker: CountTracker) -> Int {
        let before = tracker.counts[3]
        Countly.sharedInstance().content().enterContentZone()
        TestUtils
            .waitUntil("the content fetch entering the zone makes", timeout: contentRoundTimeout) {
            tracker.counts[3] > before }
        return tracker.counts[3]
    }

    /// Waits until the content requests reach the expected count, then three retry intervals more, so a round that asks
    /// more often than it should still shows before the count is checked.
    private func waitForContentRequests(_ tracker: CountTracker, toReach expected: Int) {
        TestUtils
            .waitUntil("\(expected) content requests", timeout: contentRoundTimeout) { tracker.counts[3] >= expected }
        TestUtils.sleep(3) {}
    }

    /**
     * Tests that the behavior settings request asks for the content triggers with jt=1, and that the answer's content
     * triggers are stored with the settings.
     */
    func test_contentTriggers_askedForAndStored() {
        let tracker = setupTestAllFeatures(behaviorSettings(ServerConfigBuilder(),
                                                            contentTriggers: ["e": ["purchase"], "v": ["Checkout"]]))

        XCTAssertTrue(tracker.scRequests.first?.contains("jt=1") ?? false)
        XCTAssertNotNil(retrieveServerConfig()["jt"])
        XCTAssertTrue(CountlyServerConfig.sharedInstance()!.hasContentTriggers())
        XCTAssertTrue(CountlyServerConfig.sharedInstance()!.contentTriggerKeys().contains("purchase"))
        XCTAssertTrue(CountlyServerConfig.sharedInstance()!.contentTriggerViews().contains("Checkout"))
        XCTAssertTrue(CountlyServerConfig.sharedInstance()!.contentTriggerProperties().isEmpty)
    }

    /**
     * Tests that a listed event, while the app wants the content zone, sends the queued requests and then asks for
     * content 3 times, 1 second apart, when the server has no content.
     */
    func test_contentTriggers_listedEvent_sendsTheQueueThenAsksForContent() {
        let tracker =
            setupTestAllFeatures(behaviorSettings(ServerConfigBuilder().eventQueueSize(100),
                                                  contentTriggers: ["e": ["purchase"]]),
                                 drainQueue: true)
        let contentRequests = enterContentZoneAndWaitForItsFetch(tracker)

        Countly.sharedInstance().recordEvent("browse")
        Countly.sharedInstance().recordEvent("purchase")
        waitForContentRequests(tracker, toReach: contentRequests + 3)

        XCTAssertEqual(contentRequests + 3, tracker.counts[3])
        XCTAssertTrue(tracker.sentRequests.contains { $0.contains("browse") && $0.contains("purchase") })
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
    }

    /**
     * Tests that content triggers apply only while the app wants the content zone.
     */
    func test_contentTriggers_zoneNotWanted_asksForNothing() {
        let tracker =
            setupTestAllFeatures(behaviorSettings(ServerConfigBuilder().eventQueueSize(100),
                                                  contentTriggers: ["e": ["purchase"]]),
                                 drainQueue: true)

        Countly.sharedInstance().recordEvent("purchase")
        TestUtils.sleep(3) {}

        XCTAssertEqual(0, tracker.counts[3])
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)
    }

    /**
     * Tests that an answer with content triggers, even an empty one, makes the SDK ignore the journey trigger events.
     */
    func test_contentTriggers_emptyAnswer_journeyTriggerEventsIgnored() {
        let tracker =
            setupTestAllFeatures(behaviorSettings(ServerConfigBuilder().journeyTriggerEvents(["purchase"])
            .eventQueueSize(100), contentTriggers: [:]),
                                 drainQueue: true)
        let contentRequests = enterContentZoneAndWaitForItsFetch(tracker)

        Countly.sharedInstance().recordEvent("purchase")
        TestUtils.sleep(3) {}

        XCTAssertEqual(contentRequests, tracker.counts[3])
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)
    }

    /**
     * Tests that without content triggers (an older server), a journey trigger event sends the queue and asks for
     * content, also while the app doesn't want the content zone.
     */
    func test_journeyTriggerEvents_withoutContentTriggers_askForContent() {
        let tracker = setupTestAllFeatures(ServerConfigBuilder().journeyTriggerEvents(["purchase"]).eventQueueSize(100)
            .buildJson(),
                                           drainQueue: true)

        Countly.sharedInstance().recordEvent("purchase")
        waitForContentRequests(tracker, toReach: 3)

        XCTAssertEqual(3, tracker.counts[3])
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)
    }

    /**
     * Tests that the same trigger inside its gap neither sends the queue nor asks for content.
     */
    func test_contentTriggers_sameTriggerInsideItsGap_startsNoSecondRound() {
        let tracker =
            setupTestAllFeatures(behaviorSettings(ServerConfigBuilder().eventQueueSize(100),
                                                  contentTriggers: ["e": ["purchase"]]),
                                 drainQueue: true)
        let contentRequests = enterContentZoneAndWaitForItsFetch(tracker)

        Countly.sharedInstance().recordEvent("purchase")
        waitForContentRequests(tracker, toReach: contentRequests + 3)
        XCTAssertEqual(contentRequests + 3, tracker.counts[3])

        Countly.sharedInstance().recordEvent("purchase")
        TestUtils.sleep(3) {}
        XCTAssertEqual(contentRequests + 3, tracker.counts[3])
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)
    }

    /**
     * Tests that a listed view starts a round when it starts and again when it ends, each with its own gap.
     */
    func test_contentTriggers_viewStartAndEnd_eachStartsARound() {
        let tracker =
            setupTestAllFeatures(behaviorSettings(ServerConfigBuilder().eventQueueSize(100),
                                                  contentTriggers: ["v": ["Checkout"]]),
                                 drainQueue: true)
        let contentRequests = enterContentZoneAndWaitForItsFetch(tracker)

        Countly.sharedInstance().views().startView("Checkout")
        waitForContentRequests(tracker, toReach: contentRequests + 3)
        XCTAssertEqual(contentRequests + 3, tracker.counts[3])

        Countly.sharedInstance().views().stopView(withName: "Checkout")
        waitForContentRequests(tracker, toReach: contentRequests + 6)
        XCTAssertEqual(contentRequests + 6, tracker.counts[3])
    }

    /**
     * Tests that on a first start, without stored behavior settings, the first answer's "ecz" enters the content zone.
     */
    func test_ecz_firstStart_firstAnswerEntersTheZone() {
        let tracker = setupTestAllFeatures(ServerConfigBuilder().contentZone(true).buildJson())

        TestUtils.waitUntil("the zone to ask for content", timeout: 30) { tracker.counts[3] >= 1 }
        XCTAssertGreaterThanOrEqual(tracker.counts[3], 1)
    }
    #endif

    #if os(iOS)
    /**
     * Tests that with disableAutoContentTriggers the SDK neither asks for the content triggers nor follows them.
     */
    func test_contentTriggers_disableAutoContentTriggers_neitherAsksNorFollows() {
        // every CountlyConfig in the process shares one content config, so the one-way switch is turned off again for
        // the next tests
        defer { CountlyConfig().content().setValue(false, forKey: "autoContentTriggersDisabled") }
        let tracker =
            setupTestAllFeatures(behaviorSettings(ServerConfigBuilder().eventQueueSize(100),
                                                  contentTriggers: ["e": ["purchase"]]),
                                 drainQueue: true, configure: { $0.content().disableAutoContentTriggers() })

        XCTAssertFalse(tracker.scRequests.first?.contains("jt=1") ?? true)
        XCTAssertFalse(CountlyServerConfig.sharedInstance()!.hasContentTriggers())

        let contentRequests = enterContentZoneAndWaitForItsFetch(tracker)

        Countly.sharedInstance().recordEvent("purchase")
        TestUtils.sleep(3) {}
        XCTAssertEqual(contentRequests, tracker.counts[3])
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count)
    }
    #endif

    /**
     * Tests that the four new keys are parsed from a provided configuration and that
     * an invalid jtv type is ignored, keeping the default empty set.
     */
    // Automatic view tracking is implemented for iOS and tvOS only; on the other platforms
    // the public API is a logged no-op and CountlyViewTrackingInternal does not expose the flag.
    #if os(iOS) || os(tvOS)
    func test_automaticTrackingFlags_providedValuesAndInvalidJtv() {
        let builder = ServerConfigBuilder()
            .automaticSessionTracking(false)
            .automaticViewTracking(true)
            .automaticCrashReporting(true)
            .journeyTriggerViews(["jtv_view_a", "jtv_view_b"])
        setServerConfig(builder.buildJson())

        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = false
        Countly.sharedInstance().start(with: config)

        TestUtils.sleep(1) {
            builder.validateAgainst()
        }

        TestUtils.cleanup()

        // Invalid jtv type (dictionary instead of array) is ignored; the default empty set is kept
        let invalidConfig: [String: Any] = [
            "v": 1,
            "t": Int(Date().timeIntervalSince1970),
            "c": ["jtv": ["not": "an array"]]
        ]
        setServerConfig(invalidConfig)
        let config2 = TestUtils.createBaseConfig()
        config2.manualSessionHandling = true
        Countly.sharedInstance().start(with: config2)

        XCTAssertFalse(CountlyServerConfig.sharedInstance()!.isJourneyTriggerView("not"))
        XCTAssertFalse(CountlyServerConfig.sharedInstance()!.isJourneyTriggerView("jtv_view_a"))
    }

    /**
     * Tests that a server response received at runtime updates the resolved automatic tracking values.
     * Verifies that:
     * 1. ast/avt/acr flip to the server values after the fetch
     * 2. Automatic view tracking starts reactively
     * 3. The uncaught exception handler installs reactively
     */
    func test_automaticTrackingFlags_runtimeChangeFromServer() {
        NSSetUncaughtExceptionHandler(nil)
        let serverConfig = ServerConfigBuilder()
            .automaticSessionTracking(false)
            .automaticViewTracking(true)
            .automaticCrashReporting(true)
            .build()

        let config = TestUtils.createBaseConfig()
        config.features = []
        config.urlSessionConfiguration = createUrlSessionConfigForResponse(serverConfig)
        Countly.sharedInstance().start(with: config)

        // Seeded values before the fetch lands are the developer's: ast true, avt false, acr false.
        // After the mocked fetch they must flip to the server values.
        TestUtils.waitUntil("automatic view tracking and the crash handler to start") {
            CountlyViewTrackingInternal.sharedInstance()
                .isAutoViewTrackingActive && NSGetUncaughtExceptionHandler() != nil
        }
        XCTAssertEqual(false, CountlyServerConfig.sharedInstance()?.automaticSessionTrackingEnabled())
        XCTAssertEqual(true, CountlyServerConfig.sharedInstance()?.automaticViewTrackingEnabled())
        XCTAssertEqual(true, CountlyServerConfig.sharedInstance()?.automaticCrashReportingEnabled())

        XCTAssertTrue(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                      "automatic view tracking should start reactively on a runtime avt enable")
        XCTAssertNotNil(NSGetUncaughtExceptionHandler(),
                        "crash handler should install reactively on a runtime acr enable")
    }

    /**
     * Tests all features work correctly with event blacklist applied.
     * Sessions, views, crashes, etc. should still work while custom events are filtered.
     */
    #if os(iOS)
    #endif
    func test_eventBlacklist_allFeatures() throws {
        let settingsBuilder = ServerConfigBuilder()
            .eventBlacklist(["test_event"])
        let tracker = setupTestAllFeatures(settingsBuilder.buildJson())

        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count)

        _ = flowAllFeatures()

        // test_event should NOT be in the request queue
        XCTAssertFalse(containsEventWithKey(TestUtils.getCurrentRQ()!, "test_event"))

        // But other features should work
        XCTAssertTrue(TestUtils.getCurrentRQ()![0].contains("begin_session"))

        // Views should still work (reserved events bypass custom event filters)
        XCTAssertTrue(containsEventWithKey(TestUtils.getCurrentRQ()!, "[CLY]_view"))

        validateCounts(tracker, RequestCounts(healthChecks: 1, settingsFetches: 1))
    }
    #endif
}

/// Counts the behavior settings fetches a mocked session answered, from whichever thread answers them.
private final class FetchCounter {
    private let lock = NSLock()
    private var value = 0

    /// Records one more fetch.
    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }

    /// The fetches recorded so far.
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
