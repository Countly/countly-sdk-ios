//
//  CountlyTempConsentModeTests.swift
//  CountlyTests
//
//  The temporary consent mode before the user decides.
//

import XCTest

@testable import Countly

class CountlyTempConsentModeTests: TempConsentModeTestCase {

    // MARK: - Nothing changes without a reason to wait

    /**
     * <pre>
     * Without the option, what is recorded before the consent is ignored.
     *
     * 1- Require consent without the option, record a visit and verify only the refusal is stored
     * 2- Give all consents and verify a session begins without anything of the visit
     * </pre>
     */
    func test_withoutTheOption_callsBeforeTheConsentAreIgnored() {
        server.isReachable = false
        let config = undecidedConfig()
        config.enableTempConsentMode = false
        sdk.start(with: config)
        recordVisit()
        XCTAssertEqual(["consent", "location"], storedKinds())

        sdk.giveAllConsents()
        XCTAssertEqual(["consent", "location", "begin_session", "consent"], storedKinds())
        XCTAssertEqual([], TestUtils.getCurrentEQ()?.map { $0.key })
    }

    /**
     * <pre>
     * The option changes nothing while consent is not required, nor when the configuration gives the consent for every
     * feature, all at once or by name.
     *
     * 1- Leave a request of an earlier run, then run the same visit with and without the option, for each of these
     *    configurations
     * 2- Verify the start logs the same steps
     * 3- Verify the same requests are stored, in the same order and with the same content
     * </pre>
     */
    func test_withoutAnUndecidedUser_theOptionChangesNothing() {
        let setups: [(String, (CountlyConfig) -> Void)] = [
            ("consent is not required", { $0.requiresConsent = false }),
            ("the configuration gives all consents", { $0.enableAllConsents = true }),
            ("the configuration names every feature", { $0.consents = self.everyFeature.map { CLYConsent($0) } })
        ]
        for (name, setUp) in setups {
            let runs: [(steps: Set<String>, requests: [String])] = [false, true].map { isEnabled in
                leaveRequestsOfAnEarlierRun(["earlier"])
                server.isReachable = false
                let logger = StartStepsLogger()
                let config = undecidedConfig()
                config.enableTempConsentMode = isEnabled
                config.loggerDelegate = logger
                config.internalLogLevel = CLYInternalLogLevelVerbose
                setUp(config)
                sdk.start(with: config)
                let steps = logger.steps
                recordVisit()
                systemCalls("suspend")
                let requests = storedRequests().map(comparable)
                endRun()
                return (steps, requests)
            }
            XCTAssertFalse(runs[0].steps.isEmpty, name)
            XCTAssertEqual([], runs[0].steps.symmetricDifference(runs[1].steps), name)
            XCTAssertGreaterThan(runs[0].requests.count, 1, name)
            XCTAssertEqual(runs[0].requests, runs[1].requests, name)
        }
    }

    // MARK: - Before the decision

    /**
     * <pre>
     * While the user is undecided nothing leaves the device and nothing recorded is written to it.
     *
     * 1- Start undecided, record a visit, let the timer fire, and move the app to the background and back
     * 2- Verify the server got no request, the stored requests are none, and the stored keys are the ones without
     *    user data
     * 3- Terminate the app and verify the same
     * </pre>
     */
    func test_undecided_nothingLeavesAndNothingRecordedIsStored() {
        sdk.start(with: undecidedConfig())
        recordVisit()
        sdk.startEvent("timed")
        Countly.user().set("not_saved", value: "yet")
        systemCalls("onTimer:")
        systemCalls("applicationWillResignActive:")
        systemCalls("applicationDidEnterBackground:")
        systemCalls("applicationDidBecomeActive:")
        sdk.attemptToSendStoredRequests()

        for moment in ["while the app runs", "once it is terminated"] {
            if moment != "while the app runs" { systemCalls("applicationWillTerminate:") }
            CountlyHealthTracker.sharedInstance().hcQueue.sync {}
            settle()
            XCTAssertEqual([], server.received.map { $0.kind }, moment)
            XCTAssertEqual([], storedKinds(), moment)
            XCTAssertEqual(keysWithoutUserData, storedKeys(), moment)
            XCTAssertEqual([:], CountlyPersistency.sharedInstance().retrieveServerConfig() as? [String: String], moment)
        }
        XCTAssertEqual(TestUtils.commonDeviceId, CountlyPersistency.sharedInstance().retrieveDeviceID())
    }

    /**
     * <pre>
     * Breadcrumbs that a crash tool of its own reads from a file wait in memory, are written with a yes and dropped
     * with a no.
     *
     * 1- Start undecided with the breadcrumb file in use, record a breadcrumb and verify there is no file
     * 2- Give all consents and verify the file has the breadcrumb, or remove them and verify there is still none
     * </pre>
     */
    func test_undecided_breadcrumbsForAFileWaitInMemory() {
        for isGiven in [true, false] {
            let config = undecidedConfig()
            config.features = []
            config.shouldUsePLCrashReporter = true
            sdk.start(with: config)
            sdk.recordCrashLog("opened the cart")
            settle()
            XCTAssertNil(storedBreadcrumbs(), "nothing is written before the decision")

            decide(isGiven)
            TestUtils.waitUntil("the breadcrumb file to be written", timeout: 0.5) { self.storedBreadcrumbs() != nil }
            XCTAssertEqual(isGiven ? "opened the cart\n" : nil, storedBreadcrumbs())
            sdk.clearCrashLogs()
            CountlyPersistency.sharedInstance().deleteCustomCrashLogFile()
            endRun()
        }
    }

    /**
     * <pre>
     * What the configuration gives a feature once, at the start, counts for what is recorded before the decision.
     *
     * 1- Start undecided with a location, user properties, crash and view segmentation, then record an error and a view
     * 2- Give all consents and verify each value is in the request that carries it
     * </pre>
     */
    func test_undecided_valuesOfTheConfigurationCount() {
        let config = undecidedConfig()
        config.city = "Tokyo"
        config.isoCountryCode = "JP"
        config.providedUserProperties = ["plan": "free"]
        config.crashSegmentation = ["build": "nightly"]
        config.globalViewSegmentation = ["theme": "dark"]
        sdk.start(with: config)
        recordError("handled")
        sdk.views().startView("Home")
        sdk.giveAllConsents()
        waitForRequest("consent")

        let details = server.received("user_details").first?.parameters["user_details"] as? [String: Any]
        XCTAssertEqual(["plan": "free"], details?["custom"] as? [String: String])
        XCTAssertEqual("Tokyo", server.received("begin_session").first?.parameters["city"] as? String)
        XCTAssertEqual("JP", server.received("begin_session").first?.parameters["country_code"] as? String)
        let crash = server.received("crash").first?.parameters["crash"] as? [String: Any]
        XCTAssertEqual("nightly", (crash?["_custom"] as? [String: Any])?["build"] as? String)
        let view = server.received("events").first?.events.first?["segmentation"] as? [String: Any]
        XCTAssertEqual("dark", view?["theme"] as? String)
    }

    /**
     * <pre>
     * A crash that ends the app before the decision leaves nothing, also when another crash tool passes it on to the
     * SDK.
     *
     * 1- Start undecided and verify the SDK installed no crash handler
     * 2- Give all consents, keep the handler that is installed then, and change the user without merge
     * 3- Once the session end of the previous user is sent, pass a crash to the kept handler, and verify nothing is
     *    stored
     * 4- Record a handled error, give all consents, and verify only the error arrives
     * </pre>
     */
    func test_undecided_aCrashLeavesNothing() throws {
        sdk.start(with: undecidedConfig())
        XCTAssertNil(NSGetUncaughtExceptionHandler(), "no handler before the decision")
        sdk.giveAllConsents()
        let handler = try XCTUnwrap(NSGetUncaughtExceptionHandler(), "a yes starts the crash reporting")
        waitForRequest("consent")

        sdk.changeDeviceIDWithoutMerge("next_user")
        XCTAssertNil(NSGetUncaughtExceptionHandler(), "the next user is undecided")
        let isSent = TestUtils.waitUntil("the session end of the previous user to be sent", timeout: patience) {
            self.storedKinds() == []
        }
        XCTAssertTrue(isSent, "still stored: \(storedKinds())")
        handler(NSException(name: NSExceptionName("fatal"), reason: "passed on by another crash tool"))
        XCTAssertEqual([], storedKinds())
        XCTAssertEqual(0, CountlyPersistency.sharedInstance().takeAutomaticCrashReportCount())

        recordError("handled")
        sdk.giveAllConsents()
        waitForRequest("consent", count: 2)
        settle()
        let crashes = server.received("crash").map { ($0.parameters["crash"] as? [String: Any])?["_type"] as? String }
        XCTAssertEqual(["handled"], crashes)
    }

    /**
     * <pre>
     * Requests that the app builds itself, metrics and attribution wait as well.
     *
     * 1- Start undecided, record metrics, a request with parameters of the app, and an indirect attribution
     * 2- Give all consents and verify each arrives
     * </pre>
     */
    func test_undecided_customRequestsAndMetricsAreRecorded() {
        sdk.start(with: undecidedConfig())
        sdk.recordMetrics(["_app_version": "9.9"])
        sdk.addDirectRequest(["mine": "1"])
        sdk.recordIndirectAttribution(["idfa": "id"])
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })

        sdk.giveAllConsents()
        waitForRequest("consent")
        XCTAssertEqual(["begin_session", "metrics", "dr", "aid", "consent"], server.queued.map { $0.kind })
    }

    /**
     * <pre>
     * A requirement that the stored behavior settings carry leaves the user undecided from the start.
     *
     * 1- Start without a requirement in the configuration, but with settings that require consent, and record a visit
     * 2- Verify nothing is sent, give all consents, and verify the visit arrives
     * </pre>
     */
    func test_undecided_byARequirementOfTheStoredSettings() {
        let config = undecidedConfig()
        config.requiresConsent = false
        config.sdkBehaviorSettings = ServerConfigBuilder().consentRequired(true).build()
        server.answerSettings(ServerConfigBuilder().consentRequired(true))
        sdk.start(with: config)
        recordVisit()
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })
        XCTAssertEqual(keysWithoutUserData, storedKeys())

        sdk.giveAllConsents()
        waitForRequest("consent")
        XCTAssertEqual(["begin_session"] + visitKinds + ["consent"], server.queued.map { $0.kind })
    }

    #if os(iOS)
        /**
         * <pre>
         * A feedback widget that the app already has asks the server for nothing before the decision.
         *
         * 1- Start undecided, ask a widget for its data, and verify no request is made
         * 2- Give all consents, ask again, and verify the request arrives
         * </pre>
         */
        func test_undecided_aFeedbackWidgetAsksForNothing() throws {
            sdk.start(with: undecidedConfig())
            let made = CountlyFeedbackWidget.perform(
                NSSelectorFromString("createWithDictionary:"), with: ["_id": "widget", "type": "nps"])
            let widget = try XCTUnwrap(made?.takeUnretainedValue() as? CountlyFeedbackWidget)
            widget.getData { _, _ in }
            settle()
            XCTAssertEqual([], server.received.map { $0.path })

            sdk.giveAllConsents()
            widget.getData { _, _ in }
            settle()
            XCTAssertEqual(1, server.received.filter { $0.parameters["widget_id"] as? String == "widget" }.count)
        }
    #endif

    // MARK: - Helpers

    /// A request without the values that differ between two runs, such as times and random IDs.
    private func comparable(_ request: [String: Any]) -> String {
        var kept = request
        ["timestamp", "session_duration", "hour"].forEach { kept[$0] = nil }
        if let crash = kept["crash"] as? [String: Any] { kept["crash"] = crash["_type"] }
        kept["events"] = ReceivedRequest.events(in: request).map {
            "\($0["key"] ?? "") \(($0["segmentation"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key })"
        }
        return kept.sorted { $0.key < $1.key }.map { "\($0.key): \(describe($0.value))" }.joined(separator: ", ")
    }

    /// A value as text that does not depend on the order of dictionaries.
    private func describe(_ value: Any) -> String {
        guard let dictionary = value as? [String: Any] else { return "\(value)" }
        let kept = dictionary.filter { $0.key != "_ram_current" }.sorted { $0.key < $1.key }
        return "\(kept.map { "\($0.key)=\($0.value)" })"
    }
}

/// Keeps which methods of the SDK log on the main thread, where the steps of a start follow each other.
private final class StartStepsLogger: NSObject, CountlyLoggerDelegate {
    private(set) var steps: Set<String> = []

    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard Thread.isMainThread,
            let method = log.range(of: #"[-+]\[[^\]]+\]"#, options: .regularExpression)
        else { return }
        // a late save of the run before can open the storage while that run halts, and the start finds it open then
        guard log[method] != "-[CountlyPersistency init]" else { return }
        steps.insert(String(log[method]))
    }
}
