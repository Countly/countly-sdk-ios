//
//  CountlyTempConsentModeRequirementTests.swift
//  CountlyTests
//
//  The temporary consent mode when the consent requirement or the request queue changes under it.
//

import XCTest

@testable import Countly

/// A consent requirement that the server turns on or off, and what works on the request queue.
class CountlyTempConsentModeRequirementTests: TempConsentModeTestCase {

    /// A method that works on the request queue, and what a yes sends after it.
    private struct QueueCase {
        let name: String
        let kinds: [String]
        let key: String
        let work: () -> Void
    }

    /// Starts without a consent requirement and has the server turn it on after some recording. Returns the view once
    /// what was recorded has arrived.
    private func startAndRequireConsent(_ config: CountlyConfig, with extra: [String: Any] = [:]) -> String {
        config.requiresConsent = false
        sdk.start(with: config)
        waitForRequest("hc")
        waitForRequest("method=sc")
        settle()
        sdk.startEvent("timed")
        let view = sdk.views().startView("Home")
        sdk.recordEvent("before")
        Countly.user().set("not_saved", value: "yet")
        applySettings(ServerConfigBuilder().consentRequired(true), with: extra, to: config)
        waitForRequest("user_details")
        settle()
        return view ?? ""
    }

    /**
     * <pre>
     * When the server starts to require consent, what was recorded before is sent, the session goes on, and what
     * follows waits. A connection test that the same answer asks for does not run.
     *
     * 1- Run without a requirement, then apply settings that require consent and arm a connection test
     * 2- Verify what was recorded before arrives, and nothing that ends the session or tells a consent state
     * 3- End the timed event and the view, record an error, wait for the connection test to end, and verify nothing is
     *    sent and crash handling is off
     * 4- Give all consents and verify they arrive on the same session, without another settings request or health check
     * </pre>
     */
    func test_turnedOn_theRunGoesOnUndecided() {
        let config = undecidedConfig()
        let view = startAndRequireConsent(config, with: ["ct": 1])
        XCTAssertEqual(["begin_session", "events", "user_details"], server.queued.map { $0.kind })
        XCTAssertNil(NSGetUncaughtExceptionHandler(), "no crash is written before the decision")

        server.forgetReceived()
        sdk.endEvent("timed")
        sdk.views().stopView(withID: view)
        recordError("after")
        systemCalls("onTimer:")
        // it runs on a background queue, and one that only starts after the yes would be sent
        TestUtils.waitUntil("the connection test to end") { !CountlyConnectionTest.sharedInstance().isBatteryRunning }
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })
        XCTAssertEqual([], storedKinds())

        sdk.giveAllConsents()
        waitForRequest("consent")
        settle()
        XCTAssertEqual(["crash", "session_duration", "events", "consent"], server.received.map { $0.kind })
        XCTAssertEqual(["timed", "[CLY]_view"], server.received("events").first?.events.map { $0["key"] as? String })
        XCTAssertNotNil(NSGetUncaughtExceptionHandler())
    }

    /**
     * <pre>
     * A no after the server started to require consent sends the refusal only, and a settings request that was due.
     *
     * 1- Let the server turn the requirement on during a run, record an error, and let the settings timer fire
     * 2- Remove all consents and verify the refusal and one settings request arrive, without an end of the session
     * </pre>
     */
    func test_turnedOn_aNoSendsOnlyTheRefusal() {
        let config = undecidedConfig()
        _ = startAndRequireConsent(config)
        server.forgetReceived()
        recordError("after")
        CountlyServerConfig.sharedInstance().fetch(config)
        CountlyServerConfig.sharedInstance().fetch(config)
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })

        sdk.cancelConsentForAllFeatures()
        waitForRequest("location")
        waitForRequest("method=sc")
        settle()
        XCTAssertEqual(["consent", "location"], server.queued.map { $0.kind })
        XCTAssertEqual(3, server.received.count, "one settings request beside them, and no health check")
    }

    /**
     * <pre>
     * Log lines that the server gathers already are not uploaded for a user who has not decided, and are released
     * with a yes.
     *
     * 1- Let the server gather log lines, then turn the requirement on, record an event and let the timer fire
     * 2- Give all consents and verify the line of the event is uploaded by a request that was made after the yes
     * </pre>
     */
    func test_turnedOn_gatheredLogLinesWaitForTheConsent() {
        let config = undecidedConfig()
        let directive: [String: Any] = ["e": true, "i": "gather", "l": "ewidv", "b": 1000]
        _ = startAndRequireConsent(config, with: ["lg": directive])
        sdk.recordEvent("while undecided")
        CountlyCommon.sharedInstance().flushSdkLogs()
        let undecidedUntil = now()
        letTimePass()
        sdk.giveAllConsents()
        CountlyCommon.sharedInstance().flushSdkLogs()

        var uploads: [ReceivedRequest] = []
        TestUtils.waitUntil("the line to be uploaded", timeout: patience) {
            uploads = server.received("sdk_logs").filter { "\($0.parameters)".contains("while undecided") }
            return !uploads.isEmpty
        }
        XCTAssertFalse(uploads.isEmpty)
        XCTAssertTrue(uploads.allSatisfy { $0.timestamp > undecidedUntil })
    }

    /**
     * <pre>
     * When the server lifts the requirement, what waited is sent like after a yes, but without a consent state.
     *
     * 1- Let a settings answer without the requirement be on its way, turn the requirement on, and record an error
     * 2- Let the answer arrive and verify the error is sent, the session goes on, and no consent state is told
     * </pre>
     */
    func test_turnedOff_whatWaitsIsSent() {
        let config = undecidedConfig()
        config.requiresConsent = false
        sdk.start(with: config)
        waitForRequest("method=sc")
        settle()
        let lifted = ServerConfigBuilder().consentRequired(false)
        let release = server.holdNextSettingsAnswer(MockCountlyServer.answer(lifted))
        CountlyServerConfig.sharedInstance().fetch(config)
        waitForRequest("method=sc", count: 2)
        CountlyConsentManager.sharedInstance().applyConsentRequirement(true)

        recordError("waiting")
        XCTAssertEqual([], storedKinds().filter { $0 == "crash" })
        release.signal()
        waitForSettings(lifted)
        waitForRequest("crash")
        settle()
        XCTAssertEqual(["begin_session", "crash"], server.queued.map { $0.kind })
        XCTAssertTrue(CountlyConnectionManager.sharedInstance().isSessionStarted())
    }

    /**
     * <pre>
     * What the SDK kept after a no is not sent either when the server lifts the requirement.
     *
     * 1- Remove all consents, set a user property, and let the server lift the requirement
     * 2- Record an error and verify it arrives without the user property
     * </pre>
     */
    func test_turnedOffAfterANo_whatFollowedTheNoIsNotSent() {
        let config = undecidedConfig()
        sdk.start(with: config)
        sdk.cancelConsentForAllFeatures()
        waitForRequest("location")
        Countly.user().set("after_the_no", value: "1")
        applySettings(ServerConfigBuilder().consentRequired(false), to: config)
        recordError("allowed again")
        waitForRequest("crash")
        settle()
        XCTAssertEqual(0, server.received("user_details").count)
    }

    /**
     * <pre>
     * A decision counts for its user only, also when the user changes while no consent is required. For the same user
     * it counts again when the requirement returns.
     *
     * 1- Give all consents and let the server lift the requirement
     * 2- Change the device ID without merge, or not, and let the server require consent again
     * 3- Record an error and verify it waits for the next user only
     * </pre>
     */
    func test_turnedOnAgain_theDecisionBelongsToItsUser() {
        for isNextUser in [false, true] {
            let config = undecidedConfig()
            sdk.start(with: config)
            sdk.giveAllConsents()
            waitForRequest("consent")
            applySettings(ServerConfigBuilder().consentRequired(false), to: config)
            if isNextUser { sdk.changeDeviceIDWithoutMerge("next_user") }
            applySettings(ServerConfigBuilder().consentRequired(true), to: config)
            recordError("after")
            settle()
            XCTAssertEqual(isNextUser ? 0 : 1, server.received("crash").count)

            sdk.giveAllConsents()
            waitForRequest("crash")
            settle()
            XCTAssertEqual(1, server.received("crash").count)
            endRun()
        }
    }

    /**
     * <pre>
     * When the configuration gave all consents while none was required, a requirement of the server finds a decision,
     * and the option changes nothing.
     *
     * 1- Start with and without the option, with all consents given and none required, and let the server require
     *    consent
     * 2- Verify the same requests are stored
     * </pre>
     */
    func test_turnedOn_afterTheConfigurationGaveAll_theOptionChangesNothing() {
        let runs: [[String]] = [false, true].map { isEnabled in
            server.isReachable = false
            let config = undecidedConfig()
            config.enableTempConsentMode = isEnabled
            config.requiresConsent = false
            config.enableAllConsents = true
            sdk.start(with: config)
            recordError("before")
            applySettings(ServerConfigBuilder().consentRequired(true), to: config)
            recordError("after")
            let kinds = storedKinds()
            endRun()
            return kinds
        }
        XCTAssertTrue(runs[0].contains("consent"))
        XCTAssertEqual(runs[0], runs[1])
    }

    // MARK: - The request queue

    /**
     * <pre>
     * Methods that work on the request queue reach what waits too.
     *
     * 1- Record a visit undecided and flush the queues, or change the app key and remove or replace the other app key
     * 2- Give all consents and verify what is left, and its app key
     * </pre>
     */
    func test_queueMethods_reachWhatWaits() {
        let all = ["begin_session"] + visitKinds.dropLast()
        let onNewKey = { self.sdk.setNewAppKey("other") }
        let cases = [
            QueueCase(name: "flush", kinds: ["consent"], key: "appkey") { self.sdk.flushQueues() },
            QueueCase(name: "remove", kinds: ["begin_session", "events", "consent"], key: "other") {
                onNewKey()
                self.sdk.removeDifferentAppKeysFromQueue()
            },
            QueueCase(
                name: "replace",
                kinds: all + ["events", "end_session", "begin_session", "events", "consent"],
                key: "other"
            ) {
                onNewKey()
                self.sdk.replaceAllAppKeysInQueueWithCurrentAppKey()
            }
        ]
        for queueCase in cases {
            let name = queueCase.name
            sdk.start(with: undecidedConfig())
            recordVisit()
            queueCase.work()
            sdk.giveAllConsents()
            waitForRequest("consent")
            settle()
            XCTAssertEqual(queueCase.kinds, server.queued.map { $0.kind }, name)
            XCTAssertTrue(server.queued.allSatisfy { $0.parameters["app_key"] as? String == queueCase.key }, name)
            endRun()
        }
    }

    /**
     * <pre>
     * The automatic crashes an earlier run counted are not taken from the storage before the decision, so they are
     * not lost when the app ends without one.
     *
     * 1- Store a count of an earlier run, and end a run undecided, after the app went to the background
     * 2- Start without a consent requirement and verify the health check reports the crash
     * </pre>
     */
    func test_crashCountOfAnEarlierRun_waitsForTheDecision() {
        let config = plainConfig()
        config.disableHealthCheck = true
        sdk.start(with: config)
        CountlyPersistency.sharedInstance().recordAutomaticCrashReport()
        haltAndKeepStorage()

        for next in [undecidedConfig(), plainConfig()] {
            CountlyHealthTracker.sharedInstance().setValue(false, forKey: "persistedStateLoaded")
            sdk.start(with: next)
            systemCalls("applicationWillResignActive:")
            CountlyHealthTracker.sharedInstance().hcQueue.sync {}
            if next.requiresConsent {
                let stored = UserDefaults.standard.dictionary(forKey: "kCountlyHealthCheckStatePersistencyKey")
                XCTAssertEqual(0, stored?.count ?? 0)
                settle()
                XCTAssertEqual([], server.received("hc").map { $0.kind })
                server.forgetReceived()
                haltAndKeepStorage()
            }
        }
        waitForRequest("hc")
        let report = server.received("hc").first?.parameters["hc"] as? [String: Any]
        XCTAssertEqual(1, (report?["fu"] as? [String: [String: Int]])?["crashes"]?["record:a"])
    }

}
