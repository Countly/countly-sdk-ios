//
//  CountlyConsentManagerTests.swift
//  Countly
//
//  Created by Arif Burak Demiray on 18.11.2025.
//  Copyright © 2025 Countly. All rights reserved.
//
import Foundation

import XCTest
@testable import Countly

class CountlyConsentManagerTests: CountlyBaseTestCase {

    override func setUp() {
        super.setUp()
        // Initialize or reset necessary objects here
        Countly.sharedInstance().halt(true)
    }

    override func tearDown() {
        // Ensure everything is cleaned up properly
        super.tearDown()
        Countly.sharedInstance().halt(true)
    }
    /**
     * Tests that consent requirement is properly handled when enabled.
     * Verifies that:
     * 1. Initial consent request is sent as none given
     * 2. No data is collected until consent is given
     * 3. Location is properly handled with empty value
     * 4. After giveAllConsent call, consent request sent as all given
     */
    func test_giveAllConsents() {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = true

        Countly.sharedInstance().start(with: config)
        XCTAssertEqual(2, TestUtils.getCurrentRQ()?.count)
        Countly.sharedInstance().giveAllConsents()
        XCTAssertEqual(4, TestUtils.getCurrentRQ()?.count)
        var consents: [String: Any?] = [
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

        TestUtils.validateRequest(["consent": consents], 0)
        TestUtils.validateRequest(["location": ""], 1)
        TestUtils.validateRequest(["begin_session": "1"], 2)
        for key in consents.keys {
            consents[key] = 1
        }
        TestUtils.validateRequest(["consent": consents], 3)

    }

    /**
     * <pre>
     * Behavior settings that turn the consent requirement on can land after start sent its own consent state, while
     * init is still running. The consent state and the empty location still go out, once each.
     *
     * 1- Start without the consent requirement, against a server that requires it
     * 2- Hold the answer until start has handled consent, then hold start until the answer is applied
     * 3- Verify consent is required and the consent state and the empty location are queued once each
     * </pre>
     */
    func test_consentRequiredByBehaviorSettingsAtTheEndOfStart_sendsTheConsentState() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        MockURLProtocol.requestHandler = { request in
            if request.url?.absoluteString.contains("method=sc") == true {
                return (ServerConfigBuilder().consentRequired(true).build().data(using: .utf8),
                        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil), nil)
            }
            return (#"{"result":"fail"}"#.data(using: .utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil), nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        config.urlSessionConfiguration = sessionConfig
        // the SDK holds its logger weakly
        let logger = EndOfStartAnswerLogger()
        config.loggerDelegate = logger
        withExtendedLifetime(logger) {
            Countly.sharedInstance().start(with: config)
            TestUtils
                .waitUntil("the consent state and the empty location are queued") {
                (TestUtils.getCurrentRQ()?.count ?? 0) >= 2 }
        }
        XCTAssertTrue(logger.didHoldStart, "the answer landed between start's consent handling and the end of init")
        let queue = TestUtils.getCurrentRQ() ?? []
        XCTAssertTrue(CountlyConsentManager.sharedInstance().requiresConsent, "the behavior settings require consent")
        XCTAssertEqual(1, queue.filter { $0.contains("consent=") }.count, "the consent state is queued once: \(queue)")
        XCTAssertEqual(1, queue.filter { TestUtils.parseQueryString($0)["location"] as? String == "" }.count,
                       "the empty location is queued once: \(queue)")
    }

    /**
     * <pre>
     * Behavior settings that turn the consent requirement on after start has finished send the consent state and the
     * empty location, once each.
     *
     * 1- Start without the consent requirement and hold the behavior settings answer until start has returned
     * 2- Let the answer, which requires consent, through
     * 3- Verify consent is required and the consent state and the empty location are queued once each
     * </pre>
     */
    func test_consentRequiredByBehaviorSettingsAfterStart_sendsTheConsentState() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let release = holdBehaviorSettingsAnswer(ServerConfigBuilder().consentRequired(true))
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        Countly.sharedInstance().start(with: mockedConfig())
        XCTAssertFalse(CountlyConsentManager.sharedInstance().requiresConsent,
                       "start finishes without the consent requirement")
        XCTAssertFalse(TestUtils.getCurrentRQ()?.contains { $0.contains("consent=") } ?? false,
                       "and sends no consent state")

        release.signal()
        TestUtils.waitUntil("the consent state and the empty location are queued") {
            let queue = TestUtils.getCurrentRQ() ?? []
            return queue.contains { $0.contains("consent=") } && queue
                .contains { TestUtils.parseQueryString($0)["location"] as? String == "" }
        }
        let queue = TestUtils.getCurrentRQ() ?? []
        XCTAssertTrue(CountlyConsentManager.sharedInstance().requiresConsent, "the behavior settings require consent")
        XCTAssertEqual(1, queue.filter { $0.contains("consent=") }.count, "the consent state is queued once: \(queue)")
        XCTAssertEqual(1, queue.filter { TestUtils.parseQueryString($0)["location"] as? String == "" }.count,
                       "the empty location is queued once: \(queue)")
    }

#if os(iOS) || os(tvOS)
    /**
     * <pre>
     * A consent requirement the behavior settings turned on is lifted again once they stop requiring consent, which
     * starts the features that were waiting for their consent, such as automatic view tracking.
     *
     * 1- Start without requiring consent, with built in behavior settings that require it and automatic view tracking,
     *    and hold the live behavior settings answer
     * 2- Verify consent is required and automatic view tracking waits for its consent
     * 3- Let the answer, which does not require consent, through and verify automatic view tracking starts
     * </pre>
     */
    func test_consentRequirementOfTheBehaviorSettingsLiftedAgain_startsTheFeaturesWaitingForConsent() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let release = holdBehaviorSettingsAnswer(ServerConfigBuilder().consentRequired(false))
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.requiresConsent = false
        config.enableAutomaticViewTracking = true
        config.sdkBehaviorSettings = ServerConfigBuilder().consentRequired(true).build()
        Countly.sharedInstance().start(with: config)
        XCTAssertTrue(CountlyConsentManager.sharedInstance().requiresConsent,
                      "the built in behavior settings require consent")
        XCTAssertFalse(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                       "automatic view tracking waits for its consent")

        release.signal()
        TestUtils
            .waitUntil("automatic view tracking starts") {
            CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive }
        XCTAssertFalse(CountlyConsentManager.sharedInstance().requiresConsent,
                       "without the server's requirement the developer's applies")
        XCTAssertTrue(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive,
                      "automatic view tracking starts once nothing waits for consent")
    }
#endif

    /**
     * <pre>
     * Behavior settings that do not require consent lift the requirement the developer set. Once they no longer carry a
     * consent requirement, the developer's applies again to the consents given before the lift. Consent calls made in
     * between are not remembered.
     *
     * 1- Start requiring consent with the events consent given, then apply settings that do not require consent
     * 2- Verify features without consent work and the lift sends no consent request
     * 3- Give the views consent and withdraw the events consent, then apply settings without a consent requirement
     * 4- Verify only the events consent is given, and that this state is sent once
     * </pre>
     */
    func test_behaviorSettingsThatDoNotRequireConsent_liftTheDevelopersRequirementUntilTheyStopSayingSo() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.requiresConsent = true
        config.consents = [CLYConsent.events]
        startWithFailingRequests(config)
        XCTAssertEqual([["events"]], queuedConsentStates(), "start sends the consent state")

        TestUtils.applyBehaviorSettings(ServerConfigBuilder().consentRequired(false), to: config)
        XCTAssertFalse(CountlyConsentManager.sharedInstance().requiresConsent,
                       "the behavior settings lift the developer's requirement")
        XCTAssertNotNil(Countly.sharedInstance().views().startView("without_consent"),
                        "a feature without consent works")
        XCTAssertEqual([["events"]], queuedConsentStates(), "the lift sends no consent request")

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.viewTracking)
        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.events)
        TestUtils.applyBehaviorSettings(ServerConfigBuilder(), to: config)
        XCTAssertTrue(CountlyConsentManager.sharedInstance().requiresConsent,
                      "without the setting the developer's requirement applies again")
        XCTAssertEqual([["events"], ["events"]], queuedConsentStates(),
                       "for the consents given before the lift, sent once")
    }

    /**
     * <pre>
     * Lifting the consent requirement while the SDK runs acts like giving consent to every feature that has none, but
     * sends no consent request.
     *
     * 1- Start with built in behavior settings that require consent, automatic sessions, a location and automatic
     *    remote config downloads, and verify only the consent state and the empty location are queued
     * 2- Apply settings that do not require consent
     * 3- Verify the location is sent, a session with metrics begins, crash reporting starts and the remote config
     *    values are downloaded, once each
     * </pre>
     */
    func test_consentRequirementLiftedWhileRunning_startsTheFeaturesWithoutConsent() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        NSSetUncaughtExceptionHandler(nil)
        let config = mockedConfig()
        config.manualSessionHandling = false
        config.city = "Tokyo"
        config.isoCountryCode = "JP"
        config.enableRemoteConfigAutomaticTriggers = true
        config.sdkBehaviorSettings = ServerConfigBuilder().consentRequired(true).build()
        startWithFailingRequests(config)
        XCTAssertEqual(["consent", "location"], queuedRequestKinds())
        XCTAssertNil(NSGetUncaughtExceptionHandler(), "crash reporting waits for its consent")

        let download = expectation(description: "the remote config values are downloaded once")
        TestUtils.applyBehaviorSettings(ServerConfigBuilder().consentRequired(false), to: config) { request in
            if request.url?.absoluteString.contains("method=rc") == true {
                download.fulfill()
            }
        }
        wait(for: [download], timeout: TestUtils.asyncTimeout)
        XCTAssertEqual(["consent", "location", "city", "begin_session"], queuedRequestKinds())
        XCTAssertNotNil(TestUtils.parseQueryString(TestUtils.getCurrentRQ()?.last ?? "")["metrics"],
                        "the session begins with metrics")
        XCTAssertNotNil(NSGetUncaughtExceptionHandler(), "crash reporting starts")
    }

    /**
     * <pre>
     * Turning the consent requirement on while the SDK runs acts like removing consent for every feature that has none:
     * the running views and the session end, in this order, before the consent state is sent.
     *
     * 1- Start with automatic sessions and no consent requirement, record an event and start two views
     * 2- Apply settings that require consent
     * 3- Verify the event and the ends of both views go out before the end of the session, then the empty location and
     *    the consent state, once each, and that crash reporting stopped
     * </pre>
     */
    func test_consentRequirementTurnedOnWhileRunning_stopsTheFeaturesWithoutConsent() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        NSSetUncaughtExceptionHandler(nil)
        let config = mockedConfig()
        config.manualSessionHandling = false
        startWithFailingRequests(config)
        Countly.sharedInstance().recordEvent("before_the_requirement")
        Countly.sharedInstance().views().startView("View1")
        Countly.sharedInstance().views().startView("View2")
        XCTAssertEqual(["begin_session"], queuedRequestKinds())
        XCTAssertNotNil(NSGetUncaughtExceptionHandler())

        TestUtils.applyBehaviorSettings(ServerConfigBuilder().consentRequired(true), to: config)
        XCTAssertEqual(["begin_session", "events", "end_session", "location", "consent"], queuedRequestKinds())
        XCTAssertEqual([[]], queuedConsentStates(), "no feature has consent")
        XCTAssertEqual(["before_the_requirement", "View1 starts", "View2 starts"], Array(queuedEvents().prefix(3)))
        XCTAssertEqual(["View1 ends", "View2 ends"], queuedEvents().dropFirst(3).sorted())
        XCTAssertNil(NSGetUncaughtExceptionHandler(), "crash reporting stopped")
    }

    /**
     * <pre>
     * A view that already ended because the app went to the background gets no second end when the requirement is
     * turned on there, and it does not start again.
     *
     * 1- Start without a consent requirement, start a view and move the app to the background
     * 2- Apply settings that require consent, then settings that do not
     * 3- Return to the foreground and verify the view started once and ended once
     * </pre>
     */
    func test_consentRequirementTurnedOnInTheBackground_endsAViewOnce() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        startWithFailingRequests(config)
        Countly.sharedInstance().views().startView("View1")
        CountlyViewTrackingInternal.sharedInstance().applicationDidEnterBackground()

        TestUtils.applyBehaviorSettings(ServerConfigBuilder().consentRequired(true), to: config)
        TestUtils.applyBehaviorSettings(ServerConfigBuilder().consentRequired(false), to: config)
        CountlyViewTrackingInternal.sharedInstance().applicationWillEnterForeground()
        let recorded = queuedEvents() + (TestUtils.getCurrentEQ() ?? []).map(describe)
        XCTAssertEqual(["View1 starts", "View1 ends"], recorded)
    }

    /**
     * <pre>
     * What was pending for a feature without consent when the requirement was turned on is dropped, so it does not go
     * out when the app gives the consent later.
     *
     * 1- Start without a consent requirement, begin a session, start a timed event, set a user property without saving
     *    it and record a breadcrumb
     * 2- Apply settings that require consent and verify the session ends and the user property is not sent with it
     * 3- Give every consent, end the timed event and verify neither it nor the user property is recorded, and that the
     *    breadcrumb is gone
     * </pre>
     */
    func test_consentRequirementTurnedOnWhileRunning_dropsWhatWaitsForAFeatureWithoutConsent() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        startWithFailingRequests(config)
        Countly.sharedInstance().beginSession()
        Countly.sharedInstance().startEvent("timed")
        Countly.user().set("pending_property", value: "value")
        Countly.sharedInstance().recordCrashLog("breadcrumb")

        TestUtils.applyBehaviorSettings(ServerConfigBuilder().consentRequired(true), to: config)
        XCTAssertEqual(["begin_session", "end_session", "location", "consent"], queuedRequestKinds())

        Countly.sharedInstance().giveAllConsents()
        Countly.sharedInstance().endEvent("timed")
        XCTAssertEqual([], TestUtils.getCurrentEQ()?.map { $0.key }, "the timed event was cleared")
        XCTAssertFalse(TestUtils.getCurrentRQ()?.contains { $0.contains("pending_property") } ?? true,
                       "the pending user property was dropped")
        XCTAssertEqual(0, (CountlyCrashReporter.sharedInstance().value(forKey: "customCrashLogs") as? [Any])?.count,
                       "the breadcrumbs were cleared")
    }

    /**
     * <pre>
     * A consent requirement that returns stops only the features without consent, the ones the app gave consent to
     * before keep running.
     *
     * 1- Start requiring consent with the sessions and events consents given, with automatic sessions
     * 2- Apply settings that do not require consent, then start a view and a timed event
     * 3- Apply settings without a consent requirement, so the developer's returns
     * 4- Verify the view ends while the session and the timed event keep running
     * </pre>
     */
    func test_consentRequirementReturning_keepsTheFeaturesWithConsentRunning() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.manualSessionHandling = false
        config.requiresConsent = true
        config.consents = [CLYConsent.sessions, CLYConsent.events]
        startWithFailingRequests(config)
        XCTAssertEqual(["begin_session", "consent"], queuedRequestKinds())

        TestUtils.applyBehaviorSettings(ServerConfigBuilder().consentRequired(false), to: config)
        XCTAssertNotNil(Countly.sharedInstance().views().startView("View1"),
                        "views work while the requirement is lifted")
        Countly.sharedInstance().startEvent("timed")

        TestUtils.applyBehaviorSettings(ServerConfigBuilder(), to: config)
        XCTAssertEqual([["events", "sessions"], ["events", "sessions"]], queuedConsentStates())
        XCTAssertEqual(["begin_session", "consent", "location", "consent"], queuedRequestKinds(),
                       "the session has its consent and keeps running")
        Countly.sharedInstance().endEvent("timed")
        XCTAssertEqual(["View1 starts", "View1 ends", "timed"], TestUtils.getCurrentEQ()?.map(describe))
    }

    /**
     * <pre>
     * A device ID change without merge removes the consents also while the behavior settings lift the requirement, so
     * the next user does not inherit them once consent is required again. Until then every feature keeps working.
     *
     * 1- Start with built in behavior settings that require consent, and give the events and crash reporting consents
     * 2- Apply settings that do not require consent, then change the device ID without merge
     * 3- Verify events and crash reporting still work and no consent request goes out
     * 4- Apply settings that require consent and verify no feature has consent
     * </pre>
     */
    func test_deviceIDChangeWithoutMergeWhileTheRequirementIsLifted_removesTheConsents() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        NSSetUncaughtExceptionHandler(nil)
        let config = mockedConfig()
        config.sdkBehaviorSettings = ServerConfigBuilder().consentRequired(true).build()
        startWithFailingRequests(config)
        Countly.sharedInstance().giveConsent(forFeatures: [CLYConsent.events, CLYConsent.crashReporting])
        XCTAssertEqual([[], ["crashes", "events"]], queuedConsentStates())

        TestUtils.applyBehaviorSettings(ServerConfigBuilder().consentRequired(false), to: config)
        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        Countly.sharedInstance().recordEvent("of_the_next_user")
        XCTAssertEqual(["of_the_next_user"], TestUtils.getCurrentEQ()?.map(describe), "events need no consent")
        XCTAssertNotNil(NSGetUncaughtExceptionHandler(), "and neither does crash reporting")
        XCTAssertEqual([[], ["crashes", "events"]], queuedConsentStates(), "the change sends no consent request")

        TestUtils.applyBehaviorSettings(ServerConfigBuilder().consentRequired(true), to: config)
        XCTAssertEqual([[], ["crashes", "events"], []], queuedConsentStates(), "the next user has given no consent")
        XCTAssertFalse(CountlyConsentManager.sharedInstance().hasAnyConsent())
    }

    /**
     * <pre>
     * Removing every consent at once ends the running views and then the session, before the consent state is sent.
     *
     * 1- Give every consent, begin a session, start a view and set a user property without saving it
     * 2- Remove every consent and verify the end of the view goes out before the end of the session, once each
     * 3- Verify the user property is not sent with them
     * </pre>
     */
    func test_everyConsentRemoved_endsTheViewsAndThenTheSession() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.requiresConsent = true
        config.enableAllConsents = true
        startWithFailingRequests(config)
        Countly.sharedInstance().beginSession()
        Countly.sharedInstance().views().startView("Home")
        Countly.user().set("not_saved", value: "value")

        Countly.sharedInstance().cancelConsentForAllFeatures()
        XCTAssertEqual(["events", "end_session", "location", "consent"], Array(queuedRequestKinds().suffix(4)))
        XCTAssertEqual(["Home starts", "Home ends"], queuedEvents().filter { $0.hasPrefix("Home") })
        XCTAssertEqual([], devicesOfRequests(containing: "not_saved"))
    }

    /**
     * <pre>
     * Saving user details without their consent discards them, so they do not reach the next user.
     *
     * 1- Require consent, give none, set a user property and save
     * 2- Change the device ID without merge
     * 3- Give the consent for user details and verify nothing of the first user is sent
     * </pre>
     */
    func test_userDetailsSavedWithoutConsent_doNotReachTheNextUser() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.requiresConsent = true
        startWithFailingRequests(config)
        Countly.user().set("of_the_first_user", value: "value")
        Countly.user().save()
        XCTAssertFalse(CountlyUserDetails.sharedInstance().hasUnsyncedChanges(), "the save discarded them")

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.userDetails)
        XCTAssertEqual([], devicesOfRequests(containing: "of_the_first_user"))
    }

    /**
     * <pre>
     * User details that can not be saved do not hold back the events recorded after them.
     *
     * 1- Require consent and give it for events only
     * 2- Set a user property after an event, so the details are unsaved when the device ID changes
     * 3- Change the device ID without merge and verify the event is sent under the first user, the property not at all
     * </pre>
     */
    func test_eventsRecordedBesideUserDetailsWithoutConsent_stayWithTheirUser() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.requiresConsent = true
        config.consents = [CLYConsent.events]
        startWithFailingRequests(config)
        let firstUser = Countly.sharedInstance().deviceID()
        Countly.sharedInstance().recordEvent("event_of_the_first_user")
        Countly.user().set("of_the_first_user", value: "value")

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertEqual([], TestUtils.getCurrentEQ()?.map(describe), "nothing waits for the next user")
        XCTAssertEqual([firstUser], devicesOfRequests(containing: "event_of_the_first_user"))
        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.userDetails)
        XCTAssertEqual([], devicesOfRequests(containing: "of_the_first_user\":\"value"))
    }

    /**
     * <pre>
     * The user properties of the configuration are sent when the configuration also gives the consent for them,
     * although the consents are applied after the properties.
     *
     * 1- Start with a consent requirement, the consent for user details and a user property
     * 2- Verify the property is sent once
     * </pre>
     */
    func test_userPropertiesOfTheConfiguration_areSentWithItsConsent() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.requiresConsent = true
        config.consents = [CLYConsent.userDetails]
        config.providedUserProperties = ["given_at_start": "value"]
        startWithFailingRequests(config)
        XCTAssertEqual([Countly.sharedInstance().deviceID()], devicesOfRequests(containing: "given_at_start"))
    }

    /**
     * <pre>
     * A device ID change without merge while the app is in the background leaves the data of the previous user with
     * that user, although the SDK is already suspended.
     *
     * 1- Start without a consent requirement and suspend the SDK as the background does
     * 2- Record an event, then set a user property
     * 3- Change the device ID without merge, save, and verify both are sent under the first user
     * </pre>
     */
    func test_deviceIDChangeInTheBackground_leavesTheDataWithItsUser() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        startWithFailingRequests(mockedConfig())
        let firstUser = Countly.sharedInstance().deviceID()
        Countly.sharedInstance().perform(NSSelectorFromString("suspend"))
        Countly.sharedInstance().recordEvent("event_of_the_first_user")
        Countly.user().set("of_the_first_user", value: "value")

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertEqual([], TestUtils.getCurrentEQ()?.map(describe), "nothing waits for the next user")
        Countly.user().save()
        XCTAssertEqual([firstUser], devicesOfRequests(containing: "event_of_the_first_user"))
        XCTAssertEqual([firstUser], devicesOfRequests(containing: "of_the_first_user\":\"value"))
    }

    /**
     * <pre>
     * A session the app handles itself ends for the user who began it, when a device ID change without merge removes
     * the consents.
     *
     * 1- Require consent, give it for sessions, and begin a session
     * 2- Change the device ID without merge and verify the session end has the device ID of the first user
     * </pre>
     */
    func test_manualSession_endsForItsUserWhenTheUserChanges() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.requiresConsent = true
        config.consents = [CLYConsent.sessions]
        startWithFailingRequests(config)
        let firstUser = Countly.sharedInstance().deviceID()
        Countly.sharedInstance().beginSession()

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertEqual([firstUser], devicesOfRequests(containing: "end_session"))
    }

    #if os(iOS) || os(visionOS)
        /**
         * <pre>
         * The data of a feedback widget is asked for with the "feedback" consent only.
         *
         * 1- Require consent, give none, and ask for the data of a widget
         * 2- Give the consent, ask for the data of another widget, and verify only this one is answered
         * </pre>
         */
        func test_dataOfAFeedbackWidget_isAskedForWithTheConsentOnly() throws {
            try TestPlatform.skipUnlessHTTPInterceptable()
            defer { MockURLProtocol.replyEmptyToEveryRequest() }
            let config = mockedConfig()
            config.requiresConsent = true
            startWithFailingRequests(config)

            let without = MockFeedbackWidget(id: "without_consent", type: CLYFeedbackWidgetType.NPS)
            without.getData { _, _ in XCTFail("the data was asked for without the consent") }
            Countly.sharedInstance().giveConsent(forFeature: CLYConsent.feedback)
            let isAnswered = expectation(description: "the data was asked for with the consent")
            let with = MockFeedbackWidget(id: "with_consent", type: CLYFeedbackWidgetType.NPS)
            with.getData { _, _ in isAnswered.fulfill() }
            wait(for: [isAnswered], timeout: TestUtils.asyncTimeout)
        }
    #endif

    /// Starts the SDK against a server that fails every request, so requests stay queued.
    private func startWithFailingRequests(_ config: CountlyConfig) {
        MockURLProtocol.failEveryRequest()
        Countly.sharedInstance().start(with: config)
    }

    /// What each queued request carries, in the order of the queue.
    private func queuedRequestKinds() -> [String] {
        let kinds = ["begin_session", "end_session", "events", "user_details", "consent", "location", "city"]
        return (TestUtils.getCurrentRQ() ?? []).map { request in
            let parameters = TestUtils.parseQueryString(request)
            return kinds.first { parameters[$0] != nil } ?? request
        }
    }

    /// The device ID of each queued request that carries the given text, in the order of the queue.
    private func devicesOfRequests(containing text: String) -> [String] {
        (TestUtils.getCurrentRQ() ?? []).filter { ($0.removingPercentEncoding ?? $0).contains(text) }.map {
            TestUtils.parseQueryString($0)["device_id"] as? String ?? ""
        }
    }

    /// The features with consent in each queued consent state, sorted by name.
    private func queuedConsentStates() -> [[String]] {
        (TestUtils.getCurrentRQ() ?? []).compactMap { request in
            let state = TestUtils.parseQueryString(request)["consent"] as? [String: Bool]
            return state?.filter { $0.value }.keys.sorted()
        }
    }

    /// The events in the queued requests, as `describe` names them.
    private func queuedEvents() -> [String] {
        (TestUtils.getCurrentRQ() ?? []).flatMap { request -> [String] in
            guard let events = TestUtils.parseQueryString(request)["events"] as? String,
                let parsed = try? JSONSerialization.jsonObject(with: Data(events.utf8)) as? [[String: Any]]
            else { return [] }
            return parsed.map {
                describe(key: $0["key"] as? String, segmentation: $0["segmentation"] as? [String: Any])
            }
        }
    }

    /// The key of a recorded event, or for a view its name and whether it starts or ends.
    private func describe(_ event: CountlyEvent) -> String {
        describe(key: event.key, segmentation: event.segmentation as? [String: Any])
    }

    /// The key of an event, or for a view its name and whether it starts or ends.
    private func describe(key: String?, segmentation: [String: Any]?) -> String {
        guard key == "[CLY]_view" else { return key ?? "" }
        return "\(segmentation?["name"] ?? "") \(segmentation?["visit"] == nil ? "ends" : "starts")"
    }

    /// A configuration whose requests go to an in-process mock, with manual sessions.
    private func mockedConfig() -> CountlyConfig {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        config.urlSessionConfiguration = sessionConfig
        return config
    }

    /// Answers the behavior settings fetch with the given settings once the returned semaphore is signalled, and every
    /// other request with a failure, so requests stay queued.
    private func holdBehaviorSettingsAnswer(_ settings: ServerConfigBuilder) -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        let answer = settings.build()
        MockURLProtocol.requestHandler = { request in
            if request.url?.absoluteString.contains("method=sc") == true {
                _ = release.wait(timeout: .now() + 10)
                return (answer.data(using: .utf8),
                        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil), nil)
            }
            return (#"{"result":"fail"}"#.data(using: .utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil), nil)
        }
        return release
    }
}

/// Makes the behavior settings answer land between start's own consent handling and the end of init: it holds the
/// answer until start logs its health check request, which comes right after consent, then holds start there until the
/// answer is applied.
private final class EndOfStartAnswerLogger: NSObject, CountlyLoggerDelegate {
    private let startHandledConsent = DispatchSemaphore(value: 0)
    private let answerApplied = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var hasHeldStart = false

    /// Whether start was held, so the answer did land at the end of start.
    var didHoldStart: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasHeldStart
    }

    /// Holds the thread that logs the answer or the health check request, as described above.
    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        if log.contains("behavior settings received from network") {
            _ = startHandledConsent.wait(timeout: .now() + 5)
        } else if log.contains("fetched behavior settings replaced the stored ones and were persisted") {
            answerApplied.signal()
        } else if Thread.isMainThread && log.contains("sending health check request") && holdsStartOnce() {
            startHandledConsent.signal()
            _ = answerApplied.wait(timeout: .now() + 5)
        }
    }

    /// Whether this is the first health check request, the one start sends.
    private func holdsStartOnce() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let isFirst = !hasHeldStart
        hasHeldStart = true
        return isFirst
    }
}
