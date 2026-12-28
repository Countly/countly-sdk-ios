//
//  CountlyTempConsentModeUserTests.swift
//  CountlyTests
//
//  The temporary consent mode when the user changes.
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
     * 4- Give all consents and verify the error arrives, with a settings request but without a second health check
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
        waitForRequest("method=sc")
        settle()
        XCTAssertEqual(["crash", "consent"], server.queued.map { $0.kind })
        XCTAssertEqual(3, server.received.count, "one settings request beside them")
        XCTAssertTrue(server.received.allSatisfy { $0.parameters["device_id"] as? String == "next_user" })
    }

    /**
     * <pre>
     * After a yes, a view that runs when the user changes ends before its session, also when the app handles the
     * session and views do not end in the background.
     *
     * 1- Give all consents with the restart of views turned off, begin a session, and start a view
     * 2- Change the device ID without merge and verify the end of the view arrives before the end of the session
     * </pre>
     */
    func test_withoutMergeAfterAYes_theViewEndsBeforeItsSession() {
        let config = undecidedConfig()
        config.manualSessionHandling = true
        config.disableViewRestartForManualRecording = true
        sdk.start(with: config)
        sdk.giveAllConsents()
        sdk.beginSession()
        sdk.views().startView("Home")

        sdk.changeDeviceIDWithoutMerge("next_user")
        waitForRequest("end_session")
        settle()
        XCTAssertEqual(["consent", "begin_session", "events", "end_session"], server.queued.map { $0.kind })
        let views = server.received("events").flatMap { $0.events }.map { $0["segmentation"] as? [String: Any] }
        XCTAssertEqual([true, false], views.map { $0?["visit"] != nil }, "the start of the view and its end")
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
        XCTAssertEqual(["begin_session", "crash", "consent"], server.queued.map { $0.kind })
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
     * The behavior settings are requested again for the next user, as the server can have others for them.
     *
     * 1- Start without a consent requirement and change the device ID without merge
     * 2- Set the same device ID again, change it with merge, and enter temporary device ID mode
     * 3- Verify one request for the user of the start and one for the next user
     * 4- Turn the updates of the settings off, change the device ID without merge, and verify there is no request
     * </pre>
     */
    func test_withoutMerge_requestsTheSettingsOfTheNextUser() {
        sdk.start(with: plainConfig())
        sdk.changeDeviceIDWithoutMerge("next_user")
        sdk.changeDeviceIDWithoutMerge("next_user")
        sdk.changeDeviceID(withMerge: "merged")
        sdk.enableTemporaryDeviceIDMode()
        waitForRequest("method=sc", count: 2)
        settle()
        let users = server.received("method=sc").map { $0.parameters["device_id"] as? String ?? "" }
        XCTAssertEqual([TestUtils.commonDeviceId, "next_user"], users.sorted())

        endRun()
        let config = plainConfig()
        config.disableSDKBehaviorSettingsUpdates = true
        sdk.start(with: config)
        sdk.changeDeviceIDWithoutMerge("next_user")
        settle()
        XCTAssertEqual(0, server.received("method=sc").count)
    }

    /**
     * <pre>
     * While no consent is required the option changes nothing at a device ID change without merge, also not that a
     * running view ends with its user.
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
        XCTAssertEqual(2, runs[0].filter { $0.hasPrefix("deviceId events") && $0.contains("Home") }.count, "\(runs[0])")
        XCTAssertFalse(runs[0].contains { $0.hasPrefix("next_user") && $0.contains("Home") }, "\(runs[0])")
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
            )
        ]
        let decisions: [(name: String, decide: () -> Void)] = [
            ("a no", { self.sdk.cancelConsentForAllFeatures() }),
            ("another user", { self.sdk.changeDeviceIDWithoutMerge("next_user") })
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
