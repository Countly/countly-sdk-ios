//
//  CountlyTempConsentModeDecisionTests.swift
//  CountlyTests
//
//  The temporary consent mode when the user says yes or no.
//

import XCTest

@testable import Countly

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
