//
//  CountlyTempConsentModeQueueTests.swift
//  CountlyTests
//
//  The temporary consent mode next to the requests of an earlier run, and with calls that decide nothing.
//

import XCTest

@testable import Countly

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
     * 2- Record an event, and once all lines are uploaded, verify the lines of the visit are there after a yes only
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
            sdk.recordEvent("later")
            let isGathering = TestUtils.waitUntil("a later line to be uploaded", timeout: patience) {
                CountlyCommon.sharedInstance().flushSdkLogs()
                return self.uploadedLines.contains("later")
            }
            XCTAssertTrue(isGathering, "no later line")
            finishLogUploads()
            XCTAssertEqual(isGiven, uploadedLines.contains("purchase"), "after a \(isGiven ? "yes" : "no")")
            endRun()
        }
    }

    /// Returns once the server has every log line that is gathered so far.
    private func finishLogUploads() {
        // a delivery on another thread can hold lines that are in neither the buffer nor the request queue
        let deliveries = CountlyCommon.sharedInstance().value(forKey: "sdkLogsDeliveryQueue") as? DispatchQueue
        XCTAssertNotNil(deliveries)
        deliveries?.sync {}
        CountlyCommon.sharedInstance().flushSdkLogs()
        let isFinished = TestUtils.waitUntil("the gathered lines to be uploaded", timeout: patience) {
            !CountlyPersistency.sharedInstance().queueContainsSdkLogs()
        }
        XCTAssertTrue(isFinished, "gathered lines are still queued")
    }

    /// The gathered log lines the server has.
    private var uploadedLines: String { server.received("sdk_logs").map { "\($0.parameters)" }.joined() }
}
