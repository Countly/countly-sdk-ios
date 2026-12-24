//
//  CountlyTempConsentModeTests.swift
//  CountlyTests
//
//  The temporary consent mode for one user: what is recorded before the decision, and what a yes and a no do with it.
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
            ("the configuration names every feature", { $0.consents = self.everyFeature.map { CLYConsent($0) } }),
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
     * 3- Pass a crash to the kept handler, record a handled error, give all consents, and verify only the error arrives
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

/// What a yes and a no for all features do with what was recorded before.
class CountlyTempConsentModeDecisionTests: TempConsentModeTestCase {

    // MARK: - A yes

    /**
     * <pre>
     * A yes sends the whole visit as one session, in the order and with the times of the recording, and the consent
     * last.
     *
     * 1- Start undecided, record a visit, and let some time pass
     * 2- Give all consents and verify every request, its order and its timestamp
     * 3- Verify the settings request and the health check went out once, after the decision, and that the SDK goes on
     * </pre>
     */
    func test_giveAll_sendsTheVisitInOrderWithItsTimes() {
        let recordedFrom = now()
        sdk.start(with: undecidedConfig())
        recordVisit()
        let recordedUntil = now()
        letTimePass()

        let decidedAt = Date()
        sdk.giveAllConsents()
        waitForRequest("consent")
        waitForRequest("method=sc")
        waitForRequest("hc")
        settle()

        let visit = Array(server.queued.dropLast())
        XCTAssertEqual(["begin_session"] + visitKinds, visit.map { $0.kind })
        let events = visit.flatMap { $0.events }
        XCTAssertEqual(["[CLY]_view", "purchase", "not_sent_yet"], events.map { $0["key"] as? String })
        // the last event had not been put into a request yet, so its request is as old as the decision
        let requestTimes = visit.dropLast().map { $0.timestamp }
        XCTAssertTrue(requestTimes.allSatisfy((recordedFrom...recordedUntil).contains), "\(requestTimes)")
        XCTAssertEqual(requestTimes.sorted(), requestTimes)
        let eventTimes = events.map { $0["timestamp"] as? Int64 ?? 0 }
        XCTAssertTrue(eventTimes.allSatisfy((recordedFrom...recordedUntil).contains), "\(eventTimes)")

        XCTAssertEqual("consent", server.queued.last?.kind)
        XCTAssertEqual(everyFeature, givenFeatures(server.queued.last))
        XCTAssertEqual(1, server.received("method=sc").count)
        XCTAssertEqual(1, server.received("hc").count)
        XCTAssertTrue(server.received.allSatisfy { $0.receivedAt >= decidedAt }, "nothing left before the decision")
        XCTAssertEqual([], TestUtils.getCurrentRQ())
        XCTAssertTrue(CountlyConnectionManager.sharedInstance().isSessionStarted(), "the session goes on")
    }

    /**
     * <pre>
     * A yes stores what was recorded, so that it is sent later when the server can not be reached.
     *
     * 1- Record a visit undecided while the server can not be reached, and give all consents
     * 2- Verify the queue file has the whole visit and the consent, without a save by the app
     * </pre>
     */
    func test_giveAll_storesWhatWasRecorded() throws {
        server.isReachable = false
        sdk.start(with: undecidedConfig())
        recordVisit()
        sdk.giveAllConsents()

        let url = CountlyPersistency.sharedInstance().perform(NSSelectorFromString("storageFileURL"))
        let data = try Data(contentsOf: XCTUnwrap(url?.takeUnretainedValue() as? URL))
        let text = String(data: data, encoding: .isoLatin1) ?? ""
        for recorded in ["begin_session", "purchase", "not_sent_yet", "campaign_id", "apm", "crash", "user_details"] {
            XCTAssertTrue(text.contains(recorded), "the file has no \(recorded)")
        }
        XCTAssertEqual(["begin_session"] + visitKinds + ["consent"], storedKinds())
    }

    /**
     * <pre>
     * The features that need answers of the server ignore calls before the decision and start with a yes.
     *
     * 1- Start undecided with automatic remote config downloads and the automatic star rating question
     * 2- Ask for remote config values and verify no request is made and no star rating session is counted
     * 3- Give all consents and verify the values are downloaded once, with the metrics, and the session is counted
     * </pre>
     */
    func test_giveAll_startsTheFeaturesThatWaited() {
        let config = undecidedConfig()
        config.enableRemoteConfigAutomaticTriggers = true
        #if os(iOS)
            config.starRatingSessionCount = 5
        #endif
        sdk.start(with: config)
        sdk.remoteConfig().downloadKeys { _, _, _, _ in XCTFail("remote config answered without the consent") }
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })
        XCTAssertFalse(storedKeys().contains("kCountlyStarRatingStatusKey"))

        sdk.giveAllConsents()
        waitForRequest("method=rc")
        settle()
        XCTAssertEqual(1, server.received("method=rc").count)
        XCTAssertNotNil(server.received("method=rc").first?.parameters["metrics"])
        #if os(iOS)
            XCTAssertTrue(storedKeys().contains("kCountlyStarRatingStatusKey"))
        #endif
    }

    /**
     * <pre>
     * A settings request and a health check that the configuration turned off are not sent with a yes either.
     *
     * 1- Start undecided with both turned off and give all consents
     * 2- Verify only the session and the consent state arrive
     * </pre>
     */
    func test_giveAll_sendsNothingThatIsTurnedOff() {
        let config = undecidedConfig()
        config.disableHealthCheck = true
        config.disableSDKBehaviorSettingsUpdates = true
        sdk.start(with: config)
        sdk.giveAllConsents()
        waitForRequest("consent")
        settle()
        XCTAssertEqual(["begin_session", "consent"], server.received.map { $0.kind })
    }

    // MARK: - A no

    /**
     * <pre>
     * A no deletes the visit and sends only what a run without consent sends.
     *
     * 1- Start undecided, record a visit and remove all consents
     * 2- Verify the server gets the settings request, the health check, the consent state and the empty location,
     *    once each
     * 3- Verify none of the visit is in memory or stored, and that later calls are ignored
     * </pre>
     */
    func test_removeAll_deletesTheVisitAndSendsOnlyTheRefusal() {
        sdk.start(with: undecidedConfig())
        recordVisit()
        sdk.cancelConsentForAllFeatures()
        waitForRequest("location")
        recordVisit()
        systemCalls("onTimer:")
        waitForRequest("hc")
        waitForRequest("method=sc")
        settle()

        XCTAssertEqual(["consent", "location"], server.queued.map { $0.kind })
        XCTAssertEqual([], givenFeatures(server.received("consent").first))
        XCTAssertEqual("", server.received("location").first?.parameters["location"] as? String)
        XCTAssertEqual(1, server.received("hc").count)
        XCTAssertEqual(1, server.received("method=sc").count)
        XCTAssertEqual([], TestUtils.getCurrentEQ()?.map { $0.key })
        XCTAssertEqual([], storedKinds())
        XCTAssertFalse(CountlyConnectionManager.sharedInstance().isSessionStarted())
    }

    /**
     * <pre>
     * What the features held, and what they are told after a no, does not come out with a later yes.
     *
     * 1- Start undecided with a location; start a timed event, a trace and a view, record a breadcrumb and set a
     *    property
     * 2- Remove all consents, then set another property, and give all consents
     * 3- End the timed event, the trace and the view, record an error, and verify only the error is sent, on a new
     *    session
     * </pre>
     */
    func test_removeAll_theFeaturesForgetWhatTheyHold() {
        let config = undecidedConfig()
        config.city = "Tokyo"
        config.isoCountryCode = "JP"
        sdk.start(with: config)
        sdk.recordEvent("deleted")
        sdk.startEvent("timed")
        sdk.startCustomTrace("trace")
        let view = sdk.views().startView("Home")
        sdk.recordCrashLog("before the no")
        Countly.user().set("before_the_no", value: "1")

        sdk.cancelConsentForAllFeatures()
        Countly.user().set("after_the_no", value: "1")
        waitForRequest("location")
        server.forgetReceived()

        sdk.giveAllConsents()
        sdk.endEvent("timed")
        sdk.endCustomTrace("trace", metrics: nil)
        sdk.views().stopView(withID: view)
        recordError("handled")
        sdk.recordEvent("after_the_yes")
        sdk.attemptToSendStoredRequests()
        waitForRequest("events")
        settle()

        XCTAssertEqual(["begin_session", "consent", "crash", "events"], server.queued.map { $0.kind })
        XCTAssertNil(server.received("begin_session").first?.parameters["city"])
        XCTAssertEqual(["after_the_yes"], server.received("events").first?.events.map { $0["key"] as? String })
        let event = server.received("events").first?.events.first
        XCTAssertEqual("", event?["peid"] as? String, "no deleted event is named")
        XCTAssertEqual("", event?["cvid"] as? String, "no deleted view is named")
        let crash = server.received("crash").first?.parameters["crash"] as? [String: Any]
        XCTAssertEqual("", crash?["_logs"] as? String ?? "", "no breadcrumb of before")
    }

    /**
     * <pre>
     * A view that a no deleted is not the first view of a later session.
     *
     * 1- Start a view undecided, remove all consents, and give them again
     * 2- Start another view and verify it is marked as the start of the session
     * </pre>
     */
    func test_removeAll_theNextSessionHasItsFirstView() {
        server.isReachable = false
        sdk.start(with: undecidedConfig())
        sdk.views().startView("deleted")
        XCTAssertEqual(1, (TestUtils.getCurrentEQ()?.first?.segmentation as? [String: Any])?["start"] as? Int)
        sdk.cancelConsentForAllFeatures()
        sdk.views().startView("ignored")
        sdk.giveAllConsents()
        sdk.views().startView("first")

        let views = TestUtils.getCurrentEQ()?.map { $0.segmentation as? [String: Any] ?? [:] } ?? []
        XCTAssertEqual(["first"], views.map { $0["name"] as? String })
        XCTAssertEqual(1, views.first?["start"] as? Int)
    }
}

/// What waits in memory next to what an earlier run stored, and calls that are no decision.
class CountlyTempConsentModeQueueTests: TempConsentModeTestCase {

    // MARK: - Another start

    /**
     * <pre>
     * What was recorded without a decision ends with the run, also when the app closes the SDK in order.
     *
     * 1- Record a visit undecided and start again, undecided
     * 2- Give all consents and verify only the session of the second run arrives
     * </pre>
     */
    func test_newStart_hasNothingOfAnUndecidedRun() {
        sdk.start(with: undecidedConfig())
        recordVisit()
        let endOfFirstRun = now()
        letTimePass()
        startAgain(with: undecidedConfig())
        XCTAssertEqual([], server.received.map { $0.kind })
        sdk.giveAllConsents()
        waitForRequest("consent")

        XCTAssertEqual(["begin_session", "consent"], server.queued.map { $0.kind })
        XCTAssertTrue(server.queued.allSatisfy { $0.timestamp > endOfFirstRun })
    }

    /**
     * <pre>
     * Requests that an earlier run stored are sent while the user is undecided, and say nothing about what waits.
     *
     * 1- Store the errors of an earlier run and start undecided
     * 2- Verify the errors arrive, each with the count of the stored requests that remain, and the visit does not
     * </pre>
     */
    func test_earlierRun_itsRequestsAreSentWhileUndecided() {
        leaveRequestsOfAnEarlierRun(["first", "second", "third"])
        sdk.start(with: undecidedConfig())
        recordVisit()
        sdk.attemptToSendStoredRequests()
        waitForRequest("crash", count: 3)
        settle()

        let errors = server.received.map { ($0.parameters["crash"] as? [String: Any])?["_type"] as? String }
        XCTAssertEqual(["first", "second", "third"], errors)
        XCTAssertEqual(["2", "1", "0"], server.received.map { $0.parameters["rr"] as? String })
    }

    /**
     * <pre>
     * A no does not delete the requests that an earlier run stored.
     *
     * 1- Store the errors of an earlier run and start undecided while the server can not be reached
     * 2- Record a visit, remove all consents, and verify the errors are stored before the refusal
     * </pre>
     */
    func test_earlierRun_aNoKeepsItsRequests() {
        leaveRequestsOfAnEarlierRun(["first", "second"])
        server.isReachable = false
        sdk.start(with: undecidedConfig())
        recordVisit()
        sdk.cancelConsentForAllFeatures()
        XCTAssertEqual(["first", "second", "consent", "location"], storedErrors())
    }

    // MARK: - Limits

    /**
     * <pre>
     * As many requests wait as the request queue holds, the newest ones.
     *
     * 1- Start undecided with room for 4 requests, record 5 errors after the session began, and verify 4 requests wait
     * 2- Give all consents and verify the health check reports the 2 dropped requests, and the newest ones are stored
     * </pre>
     */
    func test_limit_theNewestRequestsWait() {
        server.isReachable = false
        let config = undecidedConfig()
        config.storedRequestsLimit = 4
        sdk.start(with: config)
        ["1", "2", "3", "4", "5"].forEach(recordError)
        XCTAssertEqual(4, (CountlyPersistency.sharedInstance().value(forKey: "heldRequests") as? [String])?.count)
        sdk.giveAllConsents()
        waitForRequest("hc")

        XCTAssertEqual(2, reportedLogCodes()["w310"])
        XCTAssertEqual(["3", "4", "5", "consent"], storedErrors())
    }

    /**
     * <pre>
     * What waited and what was stored share the room of the request queue once the user says yes, and the oldest go.
     *
     * 1- Store 3 errors of an earlier run and start undecided with room for 4 requests
     * 2- Record 2 errors after the session began, give all consents, and verify the 2 oldest errors are dropped for
     *    them
     * </pre>
     */
    func test_limit_aYesDropsTheOldestStoredRequests() {
        leaveRequestsOfAnEarlierRun(["old 1", "old 2", "old 3"])
        server.isReachable = false
        let config = undecidedConfig()
        config.storedRequestsLimit = 4
        sdk.start(with: config)
        ["1", "2"].forEach(recordError)
        sdk.giveAllConsents()
        waitForRequest("hc")

        XCTAssertEqual(2, reportedLogCodes()["w310"])
        XCTAssertEqual(["begin_session", "1", "2", "consent"], storedErrors())
    }

    // MARK: - All or nothing

    /**
     * <pre>
     * A call for some of the features, or a list of some in the configuration, decides nothing and is reported.
     *
     * 1- Start undecided with a list that leaves a feature out, then give and remove consent for one and for some
     *    features
     * 2- Verify nothing is sent and the visit still waits
     * 3- Give all consents and verify the health check reports the 5 ignored lists, and the visit arrives
     * </pre>
     */
    func test_singleFeatures_decideNothing() {
        let config = undecidedConfig()
        config.consents = everyFeature.dropLast().map { CLYConsent($0) }
        sdk.start(with: config)
        recordVisit()
        sdk.giveConsent(forFeature: .events)
        sdk.giveConsent(forFeatures: [CLYConsent.events, CLYConsent.sessions])
        sdk.cancelConsent(forFeature: .events)
        sdk.cancelConsent(forFeatures: [CLYConsent.events, CLYConsent.sessions])
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })

        sdk.giveAllConsents()
        waitForRequest("consent")
        waitForRequest("hc")
        XCTAssertEqual(5, reportedLogCodes()["w402"])
        XCTAssertEqual(["begin_session"] + visitKinds + ["consent"], server.queued.map { $0.kind })
    }

    /**
     * <pre>
     * After the decision a call for some of the features is still ignored, and one that names them all counts as all.
     *
     * 1- Name every feature in a call and verify the visit is sent
     * 2- Remove the consent for one feature and verify it still works and no consent state is sent
     * 3- Remove the consent of every feature by name and verify nothing works any more
     * </pre>
     */
    func test_everyFeatureByName_countsAsAll() {
        sdk.start(with: undecidedConfig())
        recordVisit()
        sdk.giveConsent(forFeatures: everyFeature.reversed().map { CLYConsent($0) })
        waitForRequest("consent")
        XCTAssertEqual(["begin_session"] + visitKinds + ["consent"], server.queued.map { $0.kind })

        sdk.cancelConsent(forFeature: .crashReporting)
        recordError("after the ignored call")
        waitForRequest("crash", count: 2)
        XCTAssertEqual(1, server.received("consent").count)

        sdk.cancelConsent(forFeatures: everyFeature.map { CLYConsent($0) })
        waitForRequest("consent", count: 2)
        recordError("after the no")
        settle()
        XCTAssertEqual([], givenFeatures(server.received("consent").last))
        XCTAssertEqual(2, server.received("crash").count)
    }

    // MARK: - What the health check and the gathered log lines tell

    /**
     * <pre>
     * The health check counts no calls of a feature before the decision, but does count what is no feature's own.
     *
     * 1- Start undecided, call methods of features, one of them in a wrong way, and drop a request header that is empty
     * 2- Give all consents and verify only the log code without a feature is reported
     * </pre>
     */
    func test_healthCheck_reportsNoCallsOfTheUndecidedTime() {
        sdk.start(with: undecidedConfig())
        recordVisit()
        sdk.views().stopView(withName: "never started")
        sdk.addCustomNetworkRequestHeaders([:])
        sdk.giveAllConsents()
        waitForRequest("hc")

        let report = server.received("hc").first?.parameters["hc"] as? [String: Any]
        XCTAssertEqual([:], report?["fu"] as? [String: [String: Int]])
        XCTAssertEqual(["w700": 1], reportedLogCodes())
    }

    /**
     * <pre>
     * Log lines gathered before the decision are uploaded after a yes and deleted with a no.
     *
     * 1- Record a visit undecided, decide, and let the server ask for log lines
     * 2- Verify the lines of the visit are uploaded after a yes only
     * </pre>
     */
    func test_gatheredLogLines_areUploadedOnlyWithAYes() {
        for isGiven in [true, false] {
            let directive: [String: Any] = ["e": true, "i": "gather", "l": "ewidv", "b": 1000]
            server.answerSettings(ServerConfigBuilder().tracking(true), with: ["lg": directive])
            sdk.start(with: undecidedConfig())
            recordVisit()
            decide(isGiven)
            waitForSettings(ServerConfigBuilder().tracking(true))
            if !isGiven { sdk.giveAllConsents() }
            systemCalls("suspend")
            waitForRequest("sdk_logs")
            settle()

            let lines = server.received("sdk_logs").map { "\($0.parameters)" }.joined()
            XCTAssertEqual(isGiven, lines.contains("purchase"), "after a \(isGiven ? "yes" : "no")")
            endRun()
        }
    }
}

/// Keeps which methods of the SDK log on the main thread, where the steps of a start follow each other.
private final class StartStepsLogger: NSObject, CountlyLoggerDelegate {
    private(set) var steps: Set<String> = []

    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard Thread.isMainThread,
            let method = log.range(of: #"[-+]\[[^\]]+\]"#, options: .regularExpression)
        else { return }
        steps.insert(String(log[method]))
    }
}
