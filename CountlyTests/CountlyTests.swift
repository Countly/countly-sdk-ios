//
//  CountlyTests.swift
//  CountlyTests
//
//  Created by Muhammad Junaid Akram on 22/12/2023.
//  Copyright © 2023 Countly. All rights reserved.
//

import XCTest
@testable import Countly

/// A logger that, once armed, keeps the first thread other than the main thread that logs a given line waiting for a
/// while.
private final class DelayingLogger: NSObject, CountlyLoggerDelegate {
    private let text: String
    private let delay: TimeInterval
    private let lock = NSLock()
    private var isArmed = false

    /// A logger that delays the line containing the text by the given seconds.
    init(delaying text: String, by delay: TimeInterval) {
        self.text = text
        self.delay = delay
    }

    /// Delays the next matching line.
    func arm() {
        lock.lock()
        isArmed = true
        lock.unlock()
    }

    /// Waits on the first matching line logged off the main thread after arm.
    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard !Thread.isMainThread, log.contains(text) else { return }
        lock.lock()
        let shouldDelay = isArmed
        isArmed = false
        lock.unlock()
        if shouldDelay {
            Thread.sleep(forTimeInterval: delay)
        }
    }
}

class CountlyTests: CountlyBaseTestCase {

    // MARK: - Configuration Tests

    func testReInitWithDeviceId() throws {
        let config = createBaseConfig()
        // No Device ID provided during init
        Countly.sharedInstance().start(with: config)

        let sdkGeneratedDeviceID = Countly.sharedInstance().deviceID()
        XCTAssertTrue(CountlyCommon.sharedInstance().hasStarted, "Countly initialization failed.")
        XCTAssertTrue(Countly.sharedInstance().deviceIDType() == TestPlatform.defaultDeviceIDType,
                      "Countly deviced id type should be the platform default (IDFV on iOS/tvOS/visionOS, NSUUID on " +
                      "watchOS/macOS) when no device id is provided during init.")
        Countly.sharedInstance().halt(false)
        XCTAssertTrue(!CountlyCommon.sharedInstance().hasStarted, "Countly halt failed.")

        let deviceID = String(Int.random(in: 0..<100))

        let newConfig = createBaseConfig()
        newConfig.deviceID = deviceID
        Countly.sharedInstance().start(with: newConfig)

        XCTAssertTrue(CountlyCommon.sharedInstance().hasStarted, "Countly initialization failed.")
        XCTAssertTrue(Countly.sharedInstance().deviceID() == sdkGeneratedDeviceID,
                      "Countly device id not match with provided device id.")
        XCTAssertTrue(Countly.sharedInstance().deviceIDType() == TestPlatform.defaultDeviceIDType,
                      "Countly deviced id type should stay the platform default when the stored id is reused.")
    }

    /**
     * <pre>
     * Remote config values never outlive "halt": a download still in flight writes nothing into the storage halt
     * cleared, and the next start in the same process does not serve the values the halted run held in memory.
     *
     * 1- Download a value, then start a second download and hold its reply
     * 2- Halt with storage cleared and start again
     * 3- Release the held reply, and verify it was not stored and neither value is served
     * </pre>
     */
    func testRemoteConfig_afterHalt_noValueOfTheHaltedRunIsStoredOrServed() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        final class Counter {
            private let lock = NSLock()
            private var value = 0
            /// Counts one more call and returns the new count.
            func next() -> Int {
                lock.lock()
                defer { lock.unlock() }
                value += 1
                return value
            }
        }
        let downloads = Counter()
        let releaseSecondDownload = DispatchSemaphore(value: 0)
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
            guard request.url?.absoluteString.contains("method=rc") == true else {
                return ("{}".data(using: .utf8), response, nil)
            }
            if downloads.next() == 1 {
                return (#"{"kept_key":"kept_value"}"#.data(using: .utf8), response, nil)
            }
            _ = releaseSecondDownload.wait(timeout: .now() + 5)
            return (#"{"held_key":"held_value"}"#.data(using: .utf8), response, nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }

        let config = createBaseConfig()
        config.manualSessionHandling = true
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig
        Countly.sharedInstance().start(with: config)

        let downloaded = XCTestExpectation(description: "the first download")
        Countly.sharedInstance().remoteConfig().downloadKeys { _, _, _, _ in downloaded.fulfill() }
        wait(for: [downloaded], timeout: 10)
        XCTAssertEqual("kept_value", Countly.sharedInstance().remoteConfig().getValue("kept_key").value as? String)

        Countly.sharedInstance().remoteConfig().downloadKeys { _, _, _, _ in }
        Countly.sharedInstance().halt(true)
        Countly.sharedInstance().start(with: config)
        XCTAssertNil(Countly.sharedInstance().remoteConfig().getValue("kept_key").value,
                     "the next start serves no value the halted run held")

        releaseSecondDownload.signal()
        TestUtils.sleep(1) {}
        XCTAssertNil(CountlyPersistency.sharedInstance().retrieveRemoteConfig()["held_key"],
                     "a reply to a request made before halt stores nothing")
        XCTAssertNil(Countly.sharedInstance().remoteConfig().getValue("held_key").value, "and is not served either")
    }

    /// A configuration whose requests go to MockURLProtocol, with manual sessions.
    private func mockedConfig() -> CountlyConfig {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.urlSessionConfiguration = sessionConfig
        return config
    }

    /**
     * <pre>
     * Remote config values downloaded for a user are not stored for the next one when the device ID changes while the
     * download is in flight.
     *
     * 1- Start, and hold the answer of a value download
     * 2- Change the device ID without merge while the download waits
     * 3- Let the answer through and verify the next user gets none of its values and the download reports an error
     * </pre>
     */
    func testRemoteConfig_answerForThePreviousDeviceID_isNotStoredForTheNextOne() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let releaseDownload = DispatchSemaphore(value: 0)
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
            guard request.url?.absoluteString.contains("method=rc") == true else {
                return ("{}".data(using: .utf8), response, nil)
            }
            _ = releaseDownload.wait(timeout: .now() + 5)
            return (#"{"previous_user_key":"previous_user_value"}"#.data(using: .utf8), response, nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.enableRemoteConfigAutomaticTriggers = false
        Countly.sharedInstance().start(with: config)

        let downloaded = XCTestExpectation(description: "the download completes")
        var downloadError: Error?
        Countly.sharedInstance().remoteConfig().downloadKeys { _, error, _, _ in
            downloadError = error
            downloaded.fulfill()
        }
        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        releaseDownload.signal()
        wait(for: [downloaded], timeout: 10)

        XCTAssertNotNil(downloadError, "the download reports that its answer is not for the current device ID")
        XCTAssertNil(Countly.sharedInstance().remoteConfig().getValue("previous_user_key").value,
                     "the next user gets none of the previous user's values")
        XCTAssertNil(CountlyPersistency.sharedInstance().retrieveRemoteConfig()["previous_user_key"],
                     "and none are stored")
    }

    /**
     * <pre>
     * The A/B testing helpers report an error body as an error instead of crashing on it.
     *
     * 1- Start against a server that answers both A/B helper requests with an error body
     * 2- Download the variants and the experiments
     * 3- Verify both callbacks report an error
     * </pre>
     */
    func testRemoteConfig_abTestingHelpers_reportAnErrorBodyAsAnError() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        MockURLProtocol.requestHandler = { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("ab_fetch_variants") || url.contains("ab_fetch_experiments") {
                return (#"{"result":"Missing parameter"}"#.data(using: .utf8),
                        HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil), nil)
            }
            return ("{}".data(using: .utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil), nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        Countly.sharedInstance().start(with: mockedConfig())

        let variants = XCTestExpectation(description: "the variants download completes")
        let experiments = XCTestExpectation(description: "the experiments download completes")
        var variantsError: Error?
        var experimentsError: Error?
        Countly.sharedInstance().remoteConfig().testingDownloadVariantInformation { _, error in
            variantsError = error
            variants.fulfill()
        }
        Countly.sharedInstance().remoteConfig().testingDownloadExperimentInformation { _, error in
            experimentsError = error
            experiments.fulfill()
        }
        wait(for: [variants, experiments], timeout: 10)

        XCTAssertNotNil(variantsError, "an error body is an error for the variants")
        XCTAssertNotNil(experimentsError, "and for the experiments")
    }

    /**
     * <pre>
     * One event with a value JSON can not represent, NaN for example, does not take the other events of its batch down:
     * the value is left out and every event goes out.
     *
     * 1- Record an event, one with a NaN segmentation value and a NaN sum, and another event
     * 2- Turn them into a request
     * 3- Verify the request carries all three events, without the NaN values
     * </pre>
     */
    func testEvents_aNaNValueDoesNotDropTheBatch() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordEvent("event_before_nan")
        Countly.sharedInstance().recordEvent("nan_event",
                                             segmentation: ["ratio": NSNumber(value: Double.nan), "kept": "value"],
                                             count: 1, sum: Double.nan)
        Countly.sharedInstance().recordEvent("event_after_nan")
        CountlyConnectionManager.sharedInstance().sendEvents()

        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("event_before_nan") },
                                    "the batch is queued")
        let events = try XCTUnwrap(TestUtils.parseQueryString(request)["events"] as? String)
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(events.utf8)) as? [[String: Any]])
        XCTAssertEqual(["event_before_nan", "nan_event", "event_after_nan"], parsed.compactMap { $0["key"] as? String },
                       "every event of the batch goes out")
        let nanEvent = try XCTUnwrap(parsed.first { $0["key"] as? String == "nan_event" })
        XCTAssertNil(nanEvent["sum"], "the NaN sum is left out")
        XCTAssertEqual(["kept": "value"], nanEvent["segmentation"] as? [String: String],
                       "and so is the NaN segmentation value")
    }

    /// The events of the queued events request.
    private func queuedEvents() throws -> [[String: Any]] {
        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("&events=") }, "the batch is queued")
        let events = try XCTUnwrap(TestUtils.parseQueryString(request)["events"] as? String)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(events.utf8)) as? [[String: Any]])
    }

    /**
     * <pre>
     * An emoji counts as two characters, so a length limit can fall inside one. The emoji is left out then, because
     * half of it can not be sent, and every event of the batch goes out.
     *
     * 1- Limit keys and values to 5 characters
     * 2- Record an event with emojis across the limit and one that just fits, and another event
     * 3- Turn them into a request
     * 4- Verify the request carries both events, and that only the emojis across the limit are left out
     * </pre>
     */
    func testEvents_aLimitInsideAnEmojiLeavesItOut() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.sdkInternalLimits().setMaxKeyLength(5)
        config.sdkInternalLimits().setMaxValueSize(5)
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordEvent("chat😀s", segmentation: ["mood😀s": "good😀!", "text": "abc😀def"])
        Countly.sharedInstance().recordEvent("next")
        CountlyConnectionManager.sharedInstance().sendEvents()

        let events = try queuedEvents()
        XCTAssertEqual(["chat", "next"], events.compactMap { $0["key"] as? String },
                       "every event of the batch goes out")
        XCTAssertEqual(["mood": "good", "text": "abc😀"], events.first?["segmentation"] as? [String: String])
    }

    /**
     * <pre>
     * A text can hold half of an emoji already, for example when the app cut it itself. Only that half is replaced, and
     * every event of the batch goes out.
     *
     * 1- Record an event, one with such a text as a segmentation value and in a list, and another event
     * 2- Turn them into a request
     * 3- Verify the request carries all three events, with a replacement character for the half
     * </pre>
     */
    func testEvents_halfAnEmojiDoesNotDropTheBatch() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        let units: [unichar] = [0x68, 0x69, 0xD83D]
        let cutByTheApp = NSString(characters: units, length: units.count)

        Countly.sharedInstance().recordEvent("event_before")
        Countly.sharedInstance().recordEvent("chat",
                                             segmentation: [
                                                 "text": cutByTheApp,
                                                 "texts": [cutByTheApp, "whole"] as [NSString]
                                             ])
        Countly.sharedInstance().recordEvent("event_after")
        CountlyConnectionManager.sharedInstance().sendEvents()

        let events = try queuedEvents()
        XCTAssertEqual(["event_before", "chat", "event_after"], events.compactMap { $0["key"] as? String },
                       "every event of the batch goes out")
        let segmentation = events.first { $0["key"] as? String == "chat" }?["segmentation"] as? [String: Any]
        XCTAssertEqual("hi\u{FFFD}", segmentation?["text"] as? String)
        XCTAssertEqual(["hi\u{FFFD}", "whole"], segmentation?["texts"] as? [String])
    }

    /**
     * <pre>
     * The system clock moving an hour forward between "startEvent" and "endEvent" does not change the timed event's
     * duration.
     *
     * 1- Start a timed event and move its stored system clock start an hour back
     * 2- End the timed event
     * 3- Verify its duration is near zero and its timestamp is still from the system clock
     * </pre>
     */
    func testTimedEvent_systemClockMovedForward_durationUnchanged() throws {
        try endTimedEventAfterSystemClockChange(by: 3600)
    }

    /**
     * <pre>
     * The system clock moving an hour back between "startEvent" and "endEvent" does not change the timed event's
     * duration.
     *
     * 1- Start a timed event and move its stored system clock start an hour forward
     * 2- End the timed event
     * 3- Verify its duration is near zero and its timestamp is still from the system clock
     * </pre>
     */
    func testTimedEvent_systemClockMovedBack_durationUnchanged() throws {
        try endTimedEventAfterSystemClockChange(by: -3600)
    }

    /// Ends a timed event right after moving its stored system clock start by `clockChange` the other way, which is how
    /// a
    /// change of the system clock between start and end looks to the SDK, and verifies the recorded event.
    private func endTimedEventAfterSystemClockChange(by clockChange: TimeInterval) throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().startEvent("clock_change_event")
        let startedEvents = try XCTUnwrap(CountlyPersistency.sharedInstance()
            .value(forKey: "startedEvents") as? NSDictionary)
        let startedEvent = try XCTUnwrap(startedEvents["clock_change_event"] as? CountlyEvent)
        startedEvent.timestamp -= clockChange

        Countly.sharedInstance().endEvent("clock_change_event")

        let event = try XCTUnwrap(TestUtils.getCurrentEQ()?.first { $0.key == "clock_change_event" },
                                  "the timed event is recorded")
        XCTAssertEqual(0, event.duration, accuracy: 0.5, "the duration does not follow the system clock")
        XCTAssertEqual(Date().timeIntervalSince1970, event.timestamp, accuracy: 5, "the timestamp does")
    }

    /**
     * <pre>
     * "halt" gives the configuration given at start its own values back. Behavior settings write their resolved values
     * into it, and its internal limits are shared by every configuration, so without this the next start would take the
     * halted run's behavior settings for the developer's values.
     *
     * 1- Start with developer supplied behavior settings that require consent and lower two values
     * 2- Verify they applied, then halt
     * 3- Verify the configuration, and a new one for the shared limits, hold the developer's values again
     * 4- Start again without behavior settings and verify the developer's values apply
     * </pre>
     */
    func testHalt_givesTheStartConfigurationItsOwnValuesBack() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.requiresConsent = false
        config.eventSendThreshold = 7
        config.sdkInternalLimits().setMaxKeyLength(64)
        config.sdkBehaviorSettings = ServerConfigBuilder()
            .consentRequired(true)
            .logging(false)
            .eventQueueSize(3)
            .limitKeyLength(20)
            .build()
        Countly.sharedInstance().start(with: config)

        XCTAssertTrue(CountlyConsentManager.sharedInstance().requiresConsent, "the behavior settings require consent")
        XCTAssertEqual(3, CountlyPersistency.sharedInstance().eventSendThreshold)
        XCTAssertEqual(20, CountlyCommon.sharedInstance().maxKeyLength)
        XCTAssertTrue(config.requiresConsent, "while the SDK runs, the resolved values live in the start configuration")

        Countly.sharedInstance().halt(true)

        XCTAssertFalse(config.requiresConsent, "halt gives back the developer's consent requirement")
        XCTAssertTrue(config.enableDebug, "and the developer's logging")
        XCTAssertEqual(7, config.eventSendThreshold, "and the developer's event threshold")
        XCTAssertEqual(64, config.sdkInternalLimits().getMaxKeyLength(), "and the developer's key length limit")
        XCTAssertEqual(64, CountlyConfig().sdkInternalLimits().getMaxKeyLength(),
                       "which every configuration in the process shares")

        // the property is nonnull in Swift, so the provided settings are cleared through KVC
        config.setValue(nil, forKey: "sdkBehaviorSettings")
        Countly.sharedInstance().start(with: config)

        XCTAssertFalse(CountlyConsentManager.sharedInstance().requiresConsent,
                       "without behavior settings the developer's consent requirement applies")
        XCTAssertEqual(7, CountlyPersistency.sharedInstance().eventSendThreshold, "and the developer's event threshold")
        XCTAssertEqual(64, CountlyCommon.sharedInstance().maxKeyLength, "and the developer's key length limit")
        Countly.sharedInstance().halt(true)
    }

    /**
     * <pre>
     * "halt" forgets the given consents without telling the server they were withdrawn, and "halt(false)" keeps every
     * request queued before it for the next start, also the ones queued since the last save.
     *
     * 1- Start requiring consent with every consent given, against a server whose answers keep requests queued
     * 2- Record an event and turn it into a request, then halt without clearing the storage
     * 3- Start again and verify the event request is still queued and no consent request withdraws a consent
     * </pre>
     */
    func testHalt_forgetsConsentsWithoutWithdrawingThemAndKeepsTheQueue() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        MockURLProtocol.requestHandler = { request in
            (#"{"result":"fail"}"#.data(using: .utf8),
             HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil), nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]

        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.requiresConsent = true
        config.enableAllConsents = true
        config.disableSDKBehaviorSettingsUpdates = true
        config.urlSessionConfiguration = sessionConfig
        Countly.sharedInstance().start(with: config)
        Countly.sharedInstance().recordEvent("event_before_halt")
        CountlyConnectionManager.sharedInstance().sendEvents()
        Countly.sharedInstance().halt(false)

        let next = createBaseConfig()
        next.manualSessionHandling = true
        next.disableSDKBehaviorSettingsUpdates = true
        next.urlSessionConfiguration = sessionConfig
        Countly.sharedInstance().start(with: next)
        let requestQueue = TestUtils.getCurrentRQ() ?? []
        XCTAssertTrue(requestQueue.contains { $0.contains("event_before_halt") },
                      "the request queued before halt is kept: \(requestQueue)")
        let consentStates = requestQueue.compactMap { TestUtils.parseQueryString($0)["consent"] as? [String: Any] }
        XCTAssertFalse(consentStates.isEmpty, "the consent state of the first start is kept too: \(requestQueue)")
        XCTAssertFalse(consentStates.contains { $0.values.contains { ($0 as? Bool) == false } },
                       "halt withdraws no consent: \(consentStates)")
        Countly.sharedInstance().halt(true)
    }

    /**
     * <pre>
     * "halt" resets the location state, so location info disabled before it does not hold for the next start.
     *
     * 1- Start and disable location info
     * 2- Halt and start again with consent required and all consents given
     * 3- Verify location info is enabled and no request carries the empty location sent for disabled location info
     * </pre>
     */
    func testHalt_resetsTheLocationState() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        Countly.sharedInstance().disableLocationInfo()
        XCTAssertEqual(true, CountlyLocationManager.sharedInstance()?.isLocationInfoDisabled,
                       "location info is disabled before halt")

        Countly.sharedInstance().halt(true)
        let restart = createBaseConfig()
        restart.requiresConsent = true
        restart.enableAllConsents = true
        Countly.sharedInstance().start(with: restart)

        XCTAssertEqual(false, CountlyLocationManager.sharedInstance()?.isLocationInfoDisabled,
                       "halt must reset the location state")
        let requestQueue = TestUtils.getCurrentRQ() ?? []
        XCTAssertTrue(requestQueue.first?.contains("begin_session=1") == true,
                      "the session begin must be the first request, got: \(requestQueue)")
        for request in requestQueue {
            let location = TestUtils.parseQueryString(request)["location"] as? String
            XCTAssertNotEqual("", location,
                              "no request may carry the empty location of disabled location info: \(request)")
        }
    }

    /**
     * <pre>
     * "halt" gives back only what behavior settings wrote into the configuration. A value the app set itself before
     * halt stays, on the configuration given at start and on a newer one, which shares its internal limits and content
     * parts.
     *
     * 1- Start without the consent requirement and with behavior settings that lower the key length limit
     * 2- Require consent on that configuration, and prepare a newer one with its own key length limit and content zone
     * interval
     * 3- Halt and verify the app's values stayed, then start with each configuration and verify the app's values apply
     * </pre>
     */
    func testHalt_keepsTheValuesTheAppSetBeforeHalt() throws {
#if os(iOS)
        // the content parts are shared by every configuration in the process, like the limits the base class resets
        CountlyConfig().content().restoreZoneTimerInterval(0)
        defer { CountlyConfig().content().restoreZoneTimerInterval(0) }
#endif
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.requiresConsent = false
        config.sdkBehaviorSettings = ServerConfigBuilder().limitKeyLength(20).build()
        Countly.sharedInstance().start(with: config)
        XCTAssertEqual(20, CountlyCommon.sharedInstance().maxKeyLength,
                       "the behavior settings lower the key length limit")

        config.requiresConsent = true
        let next = createBaseConfig()
        next.manualSessionHandling = true
        next.sdkInternalLimits().setMaxKeyLength(50)
#if os(iOS)
        next.content().setZoneTimerInterval(60)
#endif
        Countly.sharedInstance().halt(true)

        XCTAssertTrue(config.requiresConsent, "the consent requirement the app set before halt stays")
        XCTAssertEqual(50, CountlyConfig().sdkInternalLimits().getMaxKeyLength(),
                       "and so does the key length limit of the newer configuration")
#if os(iOS)
        XCTAssertEqual(60, next.content().getZoneTimerInterval(), "and its content zone interval")
#endif

        // the property is nonnull in Swift, so the provided settings are cleared through KVC
        config.setValue(nil, forKey: "sdkBehaviorSettings")
        Countly.sharedInstance().start(with: config)
        XCTAssertTrue(CountlyConsentManager.sharedInstance().requiresConsent,
                      "the next start requires consent, as the app asked")
        Countly.sharedInstance().halt(true)

        Countly.sharedInstance().start(with: next)
        XCTAssertEqual(50, CountlyCommon.sharedInstance().maxKeyLength,
                       "a start with the newer configuration applies its key length limit")
#if os(iOS)
        XCTAssertEqual(60, CountlyContentBuilderInternal.sharedInstance().zoneTimerInterval, accuracy: 0.001,
                       "and its content zone interval")
#endif
        Countly.sharedInstance().halt(true)
    }

#if os(iOS)
    /**
     * <pre>
     * The content zone interval that behavior settings gave does not outlive "halt", so a next start that applies no
     * behavior settings polls content at the default interval.
     *
     * 1- Start with behavior settings that set the content zone interval
     * 2- Halt with storage cleared and start again with behavior settings updates disabled, so none apply
     * 3- Verify content is polled at the default interval again
     * </pre>
     */
    func testHalt_contentZoneIntervalOfBehaviorSettingsDoesNotOutliveHalt() throws {
        // the content parts are shared by every configuration in the process, so an interval an earlier test set is
        // cleared
        CountlyConfig().content().restoreZoneTimerInterval(0)
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.sdkBehaviorSettings = ServerConfigBuilder().contentZoneInterval(60).build()
        Countly.sharedInstance().start(with: config)
        XCTAssertEqual(60, CountlyContentBuilderInternal.sharedInstance().zoneTimerInterval, accuracy: 0.001,
                       "the behavior settings set the interval")

        Countly.sharedInstance().halt(true)
        let restart = createBaseConfig()
        restart.manualSessionHandling = true
        restart.disableSDKBehaviorSettingsUpdates = true
        Countly.sharedInstance().start(with: restart)

        XCTAssertEqual(30, CountlyContentBuilderInternal.sharedInstance().zoneTimerInterval, accuracy: 0.001,
                       "without behavior settings the default interval applies")
    }
#endif

    /**
     * <pre>
     * A header added at runtime belongs to that run. It is not written into the app's URL session configuration, so a
     * next start with the same configuration, for the next user after a logout for example, does not send it.
     *
     * 1- Start with a URL session configuration and add an authorization header at runtime
     * 2- Verify the URL session configuration the start configuration holds was left as the app set it
     * 3- Halt with storage cleared, start again with the same configuration, and verify an immediate request goes
     * without the header
     * </pre>
     */
    func testHalt_headersAddedAtRuntimeAreNotSentByTheNextStart() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        TestURLProtocol.reset()
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [TestURLProtocol.self]
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.urlSessionConfiguration = sessionConfig
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().addCustomNetworkRequestHeaders(["Authorization": "Bearer user-a"])
        XCTAssertEqual("Bearer user-a",
                       CountlyConnectionManager.sharedInstance().urlSessionConfiguration?
                       .httpAdditionalHeaders?["Authorization"] as? String,
                       "the header applies to this run")
        XCTAssertNil(config.urlSessionConfiguration.httpAdditionalHeaders?["Authorization"],
                     "the URL session configuration of the start configuration is left as the app set it")

        Countly.sharedInstance().halt(true)
        TestURLProtocol.reset()
        Countly.sharedInstance().start(with: config)
        let downloaded = XCTestExpectation(description: "the remote config download")
        Countly.sharedInstance().remoteConfig().downloadKeys { _, _, _, _ in downloaded.fulfill() }
        wait(for: [downloaded], timeout: TestUtils.asyncTimeout)

        let headers = try XCTUnwrap(TestURLProtocol.capturedHeaders(forRequestContaining: "method=rc"),
                                    "the download must be intercepted")
        XCTAssertNil(headers["Authorization"], "the next start must not send the previous run's header")
    }

    /**
     * <pre>
     * "halt" with storage cleared removes only the SDK's own values from the standard user defaults: the current ones
     * and those older SDK versions kept, which an app updated from such a version still has. The app's own values stay,
     * and so does the PLCrashReporter suppression marker, so a crash between halt and the next start is still
     * discarded.
     * </pre>
     */
    func testHalt_clearingStorageRemovesOnlyTheSDKsOwnUserDefaults() throws {
        let appKey = "ly.count.tests.appOwnValue"
        let markerKey = "kCountlyPLCrashCaptureSuppressedSinceKey"
        let olderVersionKeys = [
            "kCountlyRemoteConfigPersistencyKey",
            "kCountlyRemoteConfigPersistencyKeyMeta",
            "kCountlyTVOSNSUDKey"
        ]
        UserDefaults.standard.set("app value", forKey: appKey)
        UserDefaults.standard.set(Date(), forKey: markerKey)
        olderVersionKeys.forEach { UserDefaults.standard.set(Data("stored by an older version".utf8), forKey: $0) }
        defer { ([appKey, markerKey] + olderVersionKeys).forEach { UserDefaults.standard.removeObject(forKey: $0) } }

        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        XCTAssertNotNil(UserDefaults.standard.object(forKey: "kCountlyStoredDeviceIDKey"),
                        "the SDK stores its device ID in the standard user defaults")

        Countly.sharedInstance().halt(true)

        XCTAssertEqual("app value", UserDefaults.standard.string(forKey: appKey),
                       "the app's own value must survive halt")
        XCTAssertNotNil(UserDefaults.standard.object(forKey: markerKey),
                        "the PLCrashReporter suppression marker must survive halt")
        XCTAssertNil(UserDefaults.standard.object(forKey: "kCountlyStoredDeviceIDKey"),
                     "the SDK's own values must be removed")
        for key in olderVersionKeys {
            XCTAssertNil(UserDefaults.standard.object(forKey: key),
                         "[\(key)] was stored by an older SDK version, so halt must remove it too")
        }
    }

    /**
     * <pre>
     * "halt" finishes resetting the health tracker before it returns. The reset runs on the tracker's own queue, and
     * one still running while halt drops the shared state uses objects halt has already freed.
     *
     * 1- Start and count a warning in the health tracker
     * 2- Halt while a logger holds the tracker's reset for a moment
     * 3- Verify the count is cleared by the time halt returns
     * </pre>
     */
    func testHalt_waitsForTheHealthTrackerReset() throws {
        let logger = DelayingLogger(delaying: "clearing counters", by: 0.5)
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.loggerDelegate = logger
        Countly.sharedInstance().start(with: config)
        let tracker = try XCTUnwrap(CountlyHealthTracker.sharedInstance())
        tracker.logWarning()
        TestUtils.waitUntil("the warning is counted") { (tracker.value(forKey: "countLogWarning") as? Int ?? 0) > 0 }

        logger.arm()
        Countly.sharedInstance().halt(true)

        XCTAssertEqual(0, tracker.value(forKey: "countLogWarning") as? Int,
                       "the health tracker is reset by the time halt returns")
    }

#if os(iOS)
    /**
     * <pre>
     * Every session begin records the current orientation, also when it did not change, and the start records it only
     * through a session it begins. Orientation tracking off records none.
     *
     * 1- Make the orientation the SDK reads portrait, since a test run without a host app has no window scene
     * 2- Start with automatic sessions and verify one portrait event
     * 3- Start with manual sessions and verify there is no orientation event before "beginSession"
     * 4- Begin a session, end it and begin another, and verify one portrait event for each session begin
     * 5- Start with orientation tracking off, begin a session and verify there is no orientation event
     * </pre>
     */
    func testOrientation_everySessionBeginRecordsTheCurrentOrientation() throws {
        let orientationSelector = NSSelectorFromString("currentInterfaceOrientation")
        let orientationRead = try XCTUnwrap(class_getInstanceMethod(CountlyCommon.self, orientationSelector))
        let portrait: @convention(block) (AnyObject) -> Int = { _ in UIInterfaceOrientation.portrait.rawValue }
        let originalOrientationRead = method_setImplementation(orientationRead, imp_implementationWithBlock(portrait))
        defer { method_setImplementation(orientationRead, originalOrientationRead) }

        let automatic = createBaseConfig()
        automatic.enableOrientationTracking = true
        Countly.sharedInstance().start(with: automatic)
        XCTAssertEqual(["portrait"], recordedOrientationModes(),
                       "the automatic session that begins at start records the orientation")
        Countly.sharedInstance().halt(true)

        let manual = createBaseConfig()
        manual.enableOrientationTracking = true
        manual.manualSessionHandling = true
        Countly.sharedInstance().start(with: manual)
        XCTAssertEqual([], recordedOrientationModes(), "with manual sessions the start records none")
        Countly.sharedInstance().beginSession()
        XCTAssertEqual(["portrait"], recordedOrientationModes(), "beginSession records the orientation")
        Countly.sharedInstance().endSession()
        Countly.sharedInstance().beginSession()
        XCTAssertEqual(["portrait", "portrait"], recordedOrientationModes(),
                       "every session begin records it, also when it did not change")
        Countly.sharedInstance().halt(true)

        let trackingOff = createBaseConfig()
        trackingOff.manualSessionHandling = true
        Countly.sharedInstance().start(with: trackingOff)
        Countly.sharedInstance().beginSession()
        XCTAssertEqual([], recordedOrientationModes(), "orientation tracking off records none")
        Countly.sharedInstance().halt(true)
    }

    /**
     * The modes of the orientation events in the events requests of the request queue and in the event queue, oldest
     * first.
     * @return the "mode" segmentation of each "[CLY]_orientation" event
     */
    private func recordedOrientationModes() -> [String] {
        var modes: [String] = []
        for request in TestUtils.getCurrentRQ() ?? [] {
            guard let events = TestUtils.parseQueryString(request)["events"] as? String,
                  let data = events.data(using: .utf8),
                  let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
                continue
            }
            modes += array.filter { $0["key"] as? String == "[CLY]_orientation" }
                .compactMap { ($0["segmentation"] as? [String: Any])?["mode"] as? String }
        }
        modes += (TestUtils.getCurrentEQ() ?? []).filter { $0.key == "[CLY]_orientation" }
            .compactMap { $0.segmentation?["mode"] as? String }
        return modes
    }
#endif

    func testPerformanceExample() async throws {
        // This is an example of a performance test case.
        measure {
            // Put the code you want to measure the time of here.
        }
    }

    func checkPersistentValues() {
        let countlyPersistency =  CountlyPersistency.sharedInstance()
        if countlyPersistency != nil {
            if let queuedRequests = CountlyPersistency.sharedInstance()
                .value(forKey: "queuedRequests") as? NSMutableArray,
               let recordedEvents =  CountlyPersistency.sharedInstance()
               .value(forKey: "recordedEvents") as? NSMutableArray,
               let startedEvents =  CountlyPersistency.sharedInstance()
               .value(forKey: "startedEvents") as? NSMutableDictionary,
               let isQueueBeingModified =  CountlyPersistency.sharedInstance()
               .value(forKey: "isQueueBeingModified") as? Bool {
                print("Successfully access private properties.")

            }
            else {
                print("Failed to access private properties.")
            }
        }

    }
}

#if os(iOS) || os(visionOS)
/// Which widget presentNPS, presentSurvey and presentRating show for a given name, ID or tag.
class CountlyFeedbackWidgetChoiceTests: XCTestCase {

    func test_widgetChoice_takesTheIDMatch_beforeAWidgetWithThatName() {
        let byName = MockFeedbackWidget(id: "w2", type: .NPS, name: "w1")
        let byID = MockFeedbackWidget(id: "w1", type: .NPS, name: "Checkout NPS")
        XCTAssertEqual(CountlyFeedbacksInternal.widget(in: [byName, byID], matching: "w1")?.id, "w1")
    }

    func test_widgetChoice_takesTheNameMatch_beforeAWidgetWithThatTag() {
        let byTag = MockFeedbackWidget(id: "w1", type: .NPS, name: "Home NPS", tags: ["Checkout NPS"])
        let byName = MockFeedbackWidget(id: "w2", type: .NPS, name: "Checkout NPS")
        XCTAssertEqual(CountlyFeedbacksInternal.widget(in: [byTag, byName], matching: "Checkout NPS")?.id, "w2")
    }

    func test_widgetChoice_takesTheFirstWidgetWithThatTag() {
        let untagged = MockFeedbackWidget(id: "w1", type: .NPS, name: "Home NPS")
        let tagged = MockFeedbackWidget(id: "w2", type: .NPS, name: "Checkout NPS", tags: ["checkout"])
        let alsoTagged = MockFeedbackWidget(id: "w3", type: .NPS, name: "Cart NPS", tags: ["checkout"])
        XCTAssertEqual(CountlyFeedbacksInternal.widget(in: [untagged, tagged, alsoTagged], matching: "checkout")?.id,
                       "w2")
    }

    func test_widgetChoice_givesNoWidget_whenNoWidgetMatches() {
        let widget = MockFeedbackWidget(id: "w1", type: .NPS, name: "Home NPS", tags: ["home"])
        XCTAssertNil(CountlyFeedbacksInternal.widget(in: [widget], matching: "Checkout NPS"))
    }

    func test_widgetChoice_givesTheFirstWidget_whenNoNameIDOrTagIsGiven() {
        let first = MockFeedbackWidget(id: "w1", type: .NPS, name: "Home NPS")
        let second = MockFeedbackWidget(id: "w2", type: .NPS, name: "Checkout NPS")
        XCTAssertEqual(CountlyFeedbacksInternal.widget(in: [first, second], matching: nil)?.id, "w1")
        XCTAssertEqual(CountlyFeedbacksInternal.widget(in: [first, second], matching: "")?.id, "w1")
    }
}
#endif
