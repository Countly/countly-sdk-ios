//
//  CountlyTempConsentModeChangeTests.swift
//  CountlyTests
//
//  The temporary consent mode when the user, the consent requirement or the request queue changes under it.
//

import XCTest

@testable import Countly

/// Another device ID, with and without merge, and temporary device ID mode.
class CountlyTempConsentModeUserTests: TempConsentModeTestCase {

    /**
     * <pre>
     * A device ID change with merge keeps what waits, and the merge request waits behind it.
     *
     * 1- Record a visit undecided, change the device ID with merge and record an error
     * 2- Verify the new device ID is stored and nothing is sent
     * 3- Give all consents and verify the order, and the device ID of each request
     * </pre>
     */
    func test_withMerge_keepsTheDataAndPutsTheMergeBehindIt() {
        sdk.start(with: undecidedConfig())
        recordVisit()
        sdk.changeDeviceID(withMerge: "merged")
        recordError("after the merge")
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })
        XCTAssertEqual([], storedKinds())
        XCTAssertEqual("merged", CountlyPersistency.sharedInstance().retrieveDeviceID())

        sdk.giveAllConsents()
        waitForRequest("consent")
        let before = ["begin_session"] + visitKinds.dropLast()
        XCTAssertEqual(before + ["old_device_id", "crash", "events", "consent"], server.queued.map { $0.kind })
        let expected = before.map { _ in TestUtils.commonDeviceId } + ["merged", "merged", "merged", "merged"]
        XCTAssertEqual(expected, server.queued.map { $0.parameters["device_id"] as? String })
        let merge = server.received("old_device_id").first
        XCTAssertEqual(TestUtils.commonDeviceId, merge?.parameters["old_device_id"] as? String)
    }

    /**
     * <pre>
     * A device ID change without merge deletes what waits for the previous user, and the next user is undecided.
     *
     * 1- Record a visit undecided with a location, a running timed event, trace and view, and an unsaved property
     * 2- Change the device ID without merge, end what the previous user started, and record an error
     * 3- Verify nothing is sent, give all consents, and verify only the session and the error of the next user arrive
     * </pre>
     */
    func test_withoutMerge_deletesTheDataOfThePreviousUser() {
        let config = undecidedConfig()
        config.city = "Tokyo"
        config.isoCountryCode = "JP"
        sdk.start(with: config)
        recordVisit()
        sdk.startEvent("timed")
        sdk.startCustomTrace("trace")
        Countly.user().set("not_saved", value: "yet")

        sdk.changeDeviceIDWithoutMerge("next_user")
        sdk.endEvent("timed")
        sdk.endCustomTrace("trace", metrics: nil)
        sdk.views().stopView(withName: "Home")
        recordError("of the next user")
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })
        XCTAssertEqual([], storedKinds())

        sdk.giveAllConsents()
        waitForRequest("consent")
        settle()
        XCTAssertEqual(["begin_session", "crash", "consent"], server.queued.map { $0.kind })
        XCTAssertTrue(server.received.allSatisfy { $0.parameters["device_id"] as? String == "next_user" })
        XCTAssertNil(server.received("begin_session").first?.parameters["city"])
        let crash = server.received("crash").first?.parameters["crash"] as? [String: Any]
        XCTAssertEqual("", crash?["_logs"] as? String ?? "", "no breadcrumb of the previous user")
    }

    /**
     * <pre>
     * After a yes, a device ID change without merge sends everything of the old user, also the end of a manual
     * session, and holds what the next user does.
     *
     * 1- Give all consents, record an event, a view and an unsaved property on a manual session
     * 2- Change the device ID without merge and record an error
     * 3- Verify the old user's data arrives under their device ID, and nothing of the next user
     * 4- Give all consents and verify the error arrives, without a second settings request or health check
     * </pre>
     */
    func test_withoutMergeAfterAYes_sendsTheOldUserAndHoldsTheNext() {
        let config = undecidedConfig()
        config.manualSessionHandling = true
        sdk.start(with: config)
        sdk.beginSession()
        sdk.giveAllConsents()
        waitForRequest("consent")
        waitForRequest("hc")
        settle()
        server.forgetReceived()

        sdk.recordEvent("of the old user")
        sdk.views().startView("Home")
        Countly.user().set("not_saved", value: "yet")
        sdk.changeDeviceIDWithoutMerge("next_user")
        recordError("of the next user")
        waitForRequest("end_session")
        settle()
        XCTAssertEqual(["events", "user_details", "events", "end_session"], server.received.map { $0.kind })
        XCTAssertTrue(server.received.allSatisfy { $0.parameters["device_id"] as? String == TestUtils.commonDeviceId })
        XCTAssertEqual([], storedKinds())

        server.forgetReceived()
        sdk.giveAllConsents()
        waitForRequest("consent")
        settle()
        XCTAssertEqual(["crash", "consent"], server.received.map { $0.kind })
        XCTAssertTrue(server.received.allSatisfy { $0.parameters["device_id"] as? String == "next_user" })
    }

    /**
     * <pre>
     * After a no, a device ID change without merge makes the next user undecided, without anything of the previous one.
     *
     * 1- Remove all consents and set a user property, which the SDK keeps although it has no consent
     * 2- Change the device ID without merge, record an error, and verify nothing is sent
     * 3- Give all consents and verify the session and the error of the next user arrive
     * </pre>
     */
    func test_withoutMergeAfterANo_theNextUserIsUndecided() {
        sdk.start(with: undecidedConfig())
        sdk.cancelConsentForAllFeatures()
        waitForRequest("location")
        waitForRequest("hc")
        settle()
        server.forgetReceived()

        Countly.user().set("after_the_no", value: "1")
        sdk.changeDeviceIDWithoutMerge("next_user")
        recordError("of the next user")
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })

        sdk.giveAllConsents()
        waitForRequest("consent")
        XCTAssertEqual(["begin_session", "crash", "consent"], server.received.map { $0.kind })
    }

    /**
     * <pre>
     * Temporary device ID mode deletes what waits when it starts, and gives what waits the real device ID when it ends.
     *
     * 1- Record a visit undecided, enter the mode and record an error
     * 2- Leave the mode with a device ID and verify nothing is sent
     * 3- Give all consents and verify what was recorded in the mode arrives under the real device ID and its type
     * </pre>
     */
    func test_temporaryDeviceID_enteredAndLeftWhileUndecided() {
        sdk.start(with: undecidedConfig())
        recordVisit()
        sdk.enableTemporaryDeviceIDMode()
        recordError("offline")
        sdk.changeDeviceIDWithoutMerge("real_user")
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })

        sdk.giveAllConsents()
        waitForRequest("consent")
        waitForRequest("hc")
        waitForRequest("method=sc")
        settle()
        XCTAssertEqual(["begin_session", "crash", "consent"], server.queued.map { $0.kind })
        XCTAssertEqual(5, server.received.count, "one settings request and one health check beside them")
        XCTAssertTrue(server.received.allSatisfy { $0.parameters["device_id"] as? String == "real_user" })
        XCTAssertTrue(server.received.allSatisfy { $0.parameters["t"] as? String == "0" })
    }

    /**
     * <pre>
     * A yes in temporary device ID mode stores what waits, and it is sent once the mode ends.
     *
     * 1- Enter the mode undecided, record an error, give all consents, and verify nothing is sent
     * 2- Leave the mode with a device ID and verify everything arrives once, under that device ID
     * </pre>
     */
    func test_temporaryDeviceID_aYesInItSendsOnceItIsLeft() {
        sdk.start(with: undecidedConfig())
        sdk.enableTemporaryDeviceIDMode()
        recordError("offline")
        sdk.giveAllConsents()
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })
        XCTAssertEqual(["begin_session", "crash", "consent"], storedKinds())

        sdk.changeDeviceIDWithoutMerge("real_user")
        waitForRequest("consent")
        waitForRequest("hc")
        waitForRequest("method=sc")
        settle()
        XCTAssertEqual(["begin_session", "crash", "consent"], server.queued.map { $0.kind })
        XCTAssertEqual(5, server.received.count)
        XCTAssertTrue(server.received.allSatisfy { $0.parameters["device_id"] as? String == "real_user" })
    }

    /**
     * <pre>
     * While no consent is required the option changes nothing at a device ID change without merge, also not that a
     * running view goes on for the next user.
     *
     * 1- Start without a requirement, with and without the option, start a view and change the device ID without merge
     * 2- Verify the same requests are stored under the same device IDs
     * </pre>
     */
    func test_withoutMerge_whileNoConsentIsRequired_theOptionChangesNothing() {
        let runs: [[String]] = [false, true].map { isEnabled in
            server.isReachable = false
            let config = undecidedConfig()
            config.enableTempConsentMode = isEnabled
            config.requiresConsent = false
            config.city = "Tokyo"
            config.isoCountryCode = "JP"
            sdk.start(with: config)
            recordVisit()
            sdk.startCustomTrace("trace")
            sdk.changeDeviceIDWithoutMerge("next_user")
            sdk.endCustomTrace("trace", metrics: nil)
            sdk.recordEvent("of the next user")
            systemCalls("suspend")
            let requests = storedRequests().map { request -> String in
                let events = ReceivedRequest.events(in: request).map {
                    "\($0["key"] ?? "") \(($0["segmentation"] as? [String: Any])?["name"] ?? "")"
                }
                let place = request["city"] ?? ""
                return "\(request["device_id"] ?? "") \(ReceivedRequest.kind(of: request)) \(place) \(events)"
            }
            endRun()
            return requests
        }
        XCTAssertTrue(runs[0].contains { $0.hasPrefix("next_user events") && $0.contains("Home") }, "\(runs[0])")
        XCTAssertEqual(runs[0], runs[1])
    }

    // MARK: - Threads

    /**
     * <pre>
     * A decision or another user that comes from another thread in the middle of a call counts before or after the
     * whole call, so that nothing of the call is left for later.
     *
     * 1- Record an event, an error and a view undecided, and in the middle of each call refuse the consent, or change
     *    the device ID without merge, on another thread
     * 2- Give all consents and verify nothing of the interrupted call is sent
     * </pre>
     */
    func test_aDecisionOnAnotherThread_leavesNothingOfTheCallItInterrupts() {
        let calls: [(text: String, call: () -> Void)] = [
            ("it is not a reserved event", { self.sdk.recordEvent("late") }),
            ("crash recorded, isFatal", { self.recordError("late") }),
            (
                "segmentation of the view being started",
                { self.sdk.views().startView("late", segmentation: ["name": "x"]) }
            ),
        ]
        let decisions: [(name: String, decide: () -> Void)] = [
            ("a no", { self.sdk.cancelConsentForAllFeatures() }),
            ("another user", { self.sdk.changeDeviceIDWithoutMerge("next_user") }),
        ]
        for (text, call) in calls {
            for (name, decide) in decisions {
                let interruption = MidCallInterruption(at: text, decide)
                let config = undecidedConfig()
                config.internalLogLevel = CLYInternalLogLevelVerbose
                config.loggerDelegate = interruption
                sdk.start(with: config)
                call()
                XCTAssertEqual(.success, interruption.finished.wait(timeout: .now() + patience), "\(text), \(name)")

                sdk.giveAllConsents()
                sdk.views().stopView(withName: "late")
                sdk.attemptToSendStoredRequests()
                waitForRequest("begin_session")
                settle()
                let late = server.received.filter { "\($0.parameters)".contains("late") }.map { $0.kind }
                XCTAssertEqual([], late, "\(text), \(name)")
                endRun()
            }
        }
    }
}

/// A crash that ends the app while another thread records.
class CountlyTempConsentModeCrashTests: TempConsentModeTestCase {

    /**
     * <pre>
     * The report of a crash that ends the app does not wait for a call of another thread, which may never go on.
     *
     * 1- Give all consents, and let a call on another thread stop in the middle until the crash is reported
     * 2- Report a crash and verify that this released the call, and that the crash arrived
     * </pre>
     */
    func test_aCrash_isReportedWhileAnotherThreadRecords() throws {
        let hasStopped = DispatchSemaphore(value: 0)
        let isReported = DispatchSemaphore(value: 0)
        let logger = StoppingLogger(at: "it is not a reserved event", hasStopped: hasStopped, until: isReported)
        let config = undecidedConfig()
        config.internalLogLevel = CLYInternalLogLevelVerbose
        config.loggerDelegate = logger
        sdk.start(with: config)
        sdk.giveAllConsents()
        waitForRequest("consent")
        let handler = try XCTUnwrap(NSGetUncaughtExceptionHandler())

        let recorded = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            self.sdk.recordEvent("on another thread")
            recorded.signal()
        }
        XCTAssertEqual(.success, hasStopped.wait(timeout: .now() + patience))
        handler(NSException(name: NSExceptionName("fatal"), reason: "ends the app"))
        isReported.signal()
        XCTAssertEqual(.success, recorded.wait(timeout: .now() + patience))
        XCTAssertEqual(.success, logger.result, "the crash was reported while the call still stood")
        waitForRequest("crash")
    }
}

/// Stops the thread that logs the given text until it is released, at most two seconds.
private final class StoppingLogger: NSObject, CountlyLoggerDelegate {
    private(set) var result: DispatchTimeoutResult?
    private let text: String
    private let hasStopped: DispatchSemaphore
    private let release: DispatchSemaphore

    init(at text: String, hasStopped: DispatchSemaphore, until release: DispatchSemaphore) {
        self.text = text
        self.hasStopped = hasStopped
        self.release = release
    }

    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard result == nil, log.contains(text) else { return }
        hasStopped.signal()
        result = release.wait(timeout: .now() + 2)
    }
}

/// A consent requirement that the server turns on or off, and what works on the request queue.
class CountlyTempConsentModeRequirementTests: TempConsentModeTestCase {

    /// Starts without a consent requirement and has the server turn it on after some recording. Returns the view.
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
     * 3- End the timed event and the view, record an error, and verify nothing is sent and crash handling is off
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
        let cases: [(name: String, work: () -> Void, kinds: [String], key: String)] = [
            ("flush", { self.sdk.flushQueues() }, ["consent"], "appkey"),
            (
                "remove", { onNewKey(); self.sdk.removeDifferentAppKeysFromQueue() },
                ["begin_session", "events", "consent"], "other"
            ),
            (
                "replace", { onNewKey(); self.sdk.replaceAllAppKeysInQueueWithCurrentAppKey() },
                all + ["events", "end_session", "begin_session", "events", "consent"], "other"
            ),
        ]
        for (name, work, kinds, key) in cases {
            sdk.start(with: undecidedConfig())
            recordVisit()
            work()
            sdk.giveAllConsents()
            waitForRequest("consent")
            settle()
            XCTAssertEqual(kinds, server.queued.map { $0.kind }, name)
            XCTAssertTrue(server.queued.allSatisfy { $0.parameters["app_key"] as? String == key }, name)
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
        sdk.halt(false)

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
                sdk.halt(false)
            }
        }
        waitForRequest("hc")
        let report = server.received("hc").first?.parameters["hc"] as? [String: Any]
        XCTAssertEqual(1, (report?["fu"] as? [String: [String: Int]])?["crashes"]?["record:a"])
    }

}

/// Features that start by themselves: the content zone of the behavior settings, automatic views and traces.
class CountlyTempConsentModeAutomaticTests: TempConsentModeTestCase {

    #if os(iOS)
        /// Whether the SDK wants to be in the content zone.
        private var wantsContentZone: Bool {
            TestUtils.drainMainQueue()
            settle()
            return CountlyContentBuilderInternal.sharedInstance().value(forKey: "contentZoneWanted") as? Bool ?? false
        }

        /**
         * <pre>
         * The content zone that the settings ask for waits for the consent, and is entered once in a run.
         *
         * 1- Start undecided with settings that ask for the content zone, and verify it is not entered
         * 2- Give all consents, verify it is entered, and leave it as the app
         * 3- Change the device ID without merge, give all consents, and verify it is not entered again
         * </pre>
         */
        func test_contentZoneOfTheSettings_isEnteredOnceInARun() {
            let settings = ServerConfigBuilder().contentZone(true)
            server.answerSettings(settings)
            let config = undecidedConfig()
            config.sdkBehaviorSettings = settings.build()
            sdk.start(with: config)
            XCTAssertFalse(wantsContentZone, "not before the decision")

            sdk.giveAllConsents()
            XCTAssertTrue(wantsContentZone, "with the yes")
            sdk.content().exitContentZone()
            sdk.changeDeviceIDWithoutMerge("next_user")
            sdk.giveAllConsents()
            XCTAssertFalse(wantsContentZone, "not again with the yes of the next user")
        }
    #endif

    #if os(iOS) || os(tvOS)
        /**
         * <pre>
         * The screen on top at the start is recorded before the decision, with the segmentation of the configuration.
         *
         * 1- Start undecided with automatic view tracking and global segmentation while a screen is on top
         * 2- Give all consents and verify the view of the screen arrives with the segmentation
         * </pre>
         */
        func test_automaticView_isRecordedWithTheSegmentationOfTheConfiguration() throws {
            let restore = try putScreenOnTop()
            defer { restore() }
            let config = undecidedConfig()
            config.enableAutomaticViewTracking = true
            config.globalViewSegmentation = ["theme": "dark"]
            sdk.start(with: config)
            sdk.giveAllConsents()
            waitForRequest("consent")

            let views = server.received("events").flatMap { $0.events }.map { $0["segmentation"] as? [String: Any] }
            XCTAssertEqual(["Screen"], views.map { $0?["name"] as? String })
            XCTAssertEqual("dark", views.first??["theme"] as? String)
        }

        /**
         * <pre>
         * Automatic views stop with a no and start again for the next user, with the screen that is on top.
         *
         * 1- Start undecided with automatic view tracking while a screen is on top, and remove all consents
         * 2- Change the device ID without merge, give all consents, and verify the view of the next user arrives
         * </pre>
         */
        func test_automaticView_isRecordedForTheNextUser() throws {
            let restore = try putScreenOnTop()
            defer { restore() }
            let config = undecidedConfig()
            config.enableAutomaticViewTracking = true
            sdk.start(with: config)
            sdk.cancelConsentForAllFeatures()
            XCTAssertFalse(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive)

            sdk.changeDeviceIDWithoutMerge("next_user")
            sdk.giveAllConsents()
            waitForRequest("events")
            settle()
            XCTAssertEqual(["next_user"], server.received("events").map { $0.parameters["device_id"] as? String })
            let view = server.received("events").first?.events.first?["segmentation"] as? [String: Any]
            XCTAssertEqual("Screen", view?["name"] as? String)
            XCTAssertEqual(1, view?["start"] as? Int, "the first view of the next user's session")
        }

        /// Makes the SDK find a screen with the title "Screen" on top. Returns a block that ends this.
        private func putScreenOnTop() throws -> () -> Void {
            let screen = UIViewController()
            screen.title = "Screen"
            let method = try XCTUnwrap(
                class_getInstanceMethod(CountlyCommon.self, NSSelectorFromString("topViewController")))
            let onTop: @convention(block) (AnyObject) -> UIViewController? = { _ in screen }
            let original = method_setImplementation(method, imp_implementationWithBlock(onTop))
            return { method_setImplementation(method, original) }
        }
    #endif

    #if os(iOS) || os(macOS) || os(tvOS)
        /**
         * <pre>
         * The trace of the time in the foreground starts again for the next user.
         *
         * 1- Start undecided with foreground and background tracking and change the device ID without merge
         * 2- Move the app out of the foreground, give all consents, and verify one trace arrives, of the next user
         * </pre>
         */
        func test_foregroundTrace_startsAgainForTheNextUser() {
            let config = undecidedConfig()
            config.apm().enableForegroundBackgroundTracking = true
            defer { config.apm().enableForegroundBackgroundTracking = false }
            sdk.start(with: config)
            sdk.changeDeviceIDWithoutMerge("next_user")
            CountlyPerformanceMonitoring.sharedInstance().perform(NSSelectorFromString("startBackgroundTrace"))
            sdk.giveAllConsents()
            waitForRequest("consent")

            let traces = server.received("apm")
            XCTAssertEqual(["next_user"], traces.map { $0.parameters["device_id"] as? String })
            XCTAssertEqual("app_in_foreground", (traces.first?.parameters["apm"] as? [String: Any])?["name"] as? String)
        }
    #endif
}
