//
//  CountlySessionReplayCoreTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// What the SDK tells a Session Replay library that the app turned on, without the library itself.
final class RecordingHooks: NSObject, CountlySessionReplayHooks {
    private(set) var changes: [String] = []
    private(set) var consents: [Bool] = []
    private(set) var clicks: [NSDictionary] = []

    func sdkDidStart() {}
    func ensureCapture() {}

    func consentChanged(_ given: Bool) {
        consents.append(given)
    }

    func deviceIDMerged(_ oldDeviceID: String, into newDeviceID: String) {
        changes.append("\(oldDeviceID) merged into \(newDeviceID)")
    }

    func deviceIDChangedWithoutMerge(_ withoutMerge: Bool) {
        changes.append(withoutMerge ? "another user" : "same user")
    }

    func eventRecorded(_ key: String, segmentation: [AnyHashable: Any]?) {
        if key == "[CLY]_action" {
            clicks.append(NSDictionary(dictionary: segmentation ?? [:]))
        }
    }

    func errorRecorded(_ isFatal: Bool) {}
    func resetInstance(_ clearStorage: Bool) {}

    #if os(iOS)
    var asksForTaps = false
    var words: String?
    var takesWordsOut = false
    private(set) var touches: [UITouch.Phase] = []
    private(set) var taps: [NSDictionary] = []
    private(set) var tapTimes: [TimeInterval] = []
    private(set) var tappedViews: [UIView?] = []
    private(set) var rageClicks: [NSDictionary] = []
    private(set) var rageClickTimes: [TimeInterval] = []

    func touchesReceived(_ event: UIEvent) -> Bool {
        touches += (event.allTouches ?? []).map { $0.phase }
        return asksForTaps
    }

    func tapReceived(_ element: UIView?, segmentation: [AnyHashable: Any], timestamp: TimeInterval) -> String? {
        taps.append(NSDictionary(dictionary: segmentation))
        tapTimes.append(timestamp)
        tappedViews.append(element)
        return words
    }

    func rageClickReceived(_ segmentation: NSMutableDictionary, timestamp: TimeInterval, isRecordedBySDK: Bool) {
        if takesWordsOut {
            segmentation.removeObject(forKey: "txt")
        }
        if !isRecordedBySDK {
            rageClicks.append(NSDictionary(dictionary: segmentation))
            rageClickTimes.append(timestamp)
        }
    }
    #endif
}

/// The part of Session Replay in the SDK itself: its consent, its settings, and what the SDK tells the library of the
/// user and of events.
final class CountlySessionReplayCoreTests: CountlyBaseTestCase {

    override func tearDownWithError() throws {
        Countly.sharedInstance().halt(true)
        CountlySessionReplayHooksRegister(nil)
        try super.tearDownWithError()
    }

    private var hasConsent: Bool { CountlyConsentManager.sharedInstance().consentForSessionReplay }

    /// The consent states sent to the server, oldest first.
    private func sentConsents() -> [[String: Int]] {
        (TestUtils.getCurrentRQ() ?? []).compactMap { TestUtils.parseQueryString($0)["consent"] as? [String: Int] }
    }

    /// The gathered log lines that wait for the consent of their feature.
    private func waitingLogLines() -> [String] {
        let common: CountlyCommon = CountlyCommon.sharedInstance()
        let lock = common.value(forKey: "sdkLogsLock") as AnyObject
        objc_sync_enter(lock)
        defer { objc_sync_exit(lock) }
        let lines = common.value(forKey: "sdkLogsAwaitingConsent") as? [[String: Any]] ?? []
        return lines.compactMap { $0["m"] as? String }
    }

    /// The settings kept on the device, "c" of the server's answer.
    private func storedSettings() -> [String: Any] {
        CountlyPersistency.sharedInstance().retrieveServerConfig()?["c"] as? [String: Any] ?? [:]
    }

    /// How many wrong settings the health check will report.
    private func reportedWrongSettings() -> Int {
        let tracker: CountlyHealthTracker = CountlyHealthTracker.sharedInstance()
        return tracker.hcQueue.sync { (tracker.logCodes["w121"] as? NSNumber)?.intValue ?? 0 }
    }

    /// Starts the SDK of an app that turned the library on.
    @discardableResult
    private func startWithHooks(_ configure: (CountlyConfig) -> Void = { _ in }) -> RecordingHooks {
        let hooks = RecordingHooks()
        CountlySessionReplayHooksRegister(hooks)
        let config = TestUtils.createBaseConfig()
        configure(config)
        Countly.sharedInstance().start(with: config)
        return hooks
    }

    /**
     * <pre>
     * The library hears of every change of the device ID and whether another user goes on, also at both ends of the
     * offline mode.
     *
     * 1- Start the SDK, and verify the start is no change
     * 2- Change the device ID with merge, and verify the merge comes first and the user stays
     * 3- Change it without merge, start the offline mode and end it, and verify each brings another user
     * </pre>
     */
    func test_deviceIDChange_saysWhetherAnotherUserGoesOn() {
        let hooks = startWithHooks()
        XCTAssertEqual([], hooks.changes)

        Countly.sharedInstance().changeDeviceID(withMerge: "same_user")
        XCTAssertEqual(["deviceId merged into same_user", "same user"], hooks.changes)

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertEqual(["another user"], Array(hooks.changes.dropFirst(2)))

        Countly.sharedInstance().enableTemporaryDeviceIDMode()
        XCTAssertEqual(["another user", "another user"], Array(hooks.changes.dropFirst(2)))

        Countly.sharedInstance().changeDeviceIDWithoutMerge("user_after_offline")
        XCTAssertEqual(["another user", "another user", "another user"], Array(hooks.changes.dropFirst(2)))
    }

    /**
     * <pre>
     * The requests of a user name the stream they are recorded in, those of the next user do not, from the first one.
     *
     * 1- Start the SDK and set a stream, as the library does while it records
     * 2- Change the device ID without merge, which ends a session and begins one
     * 3- Verify the end names the stream and no request of the next user does
     * </pre>
     */
    func test_anotherUser_isNoPartOfTheStreamOfTheUserBefore() {
        startWithHooks()
        CountlyConnectionManager.sharedInstance().recordingStreamID = "stream-before"

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        let requests = (TestUtils.getCurrentRQ() ?? []).map { TestUtils.parseQueryString($0) }
        let sessionEnd = requests.first { $0["end_session"] != nil }
        XCTAssertEqual(TestUtils.commonDeviceId, sessionEnd?["device_id"] as? String)
        XCTAssertEqual("stream-before", sessionEnd?["rsid"] as? String)

        let ofNextUser = requests.filter { $0["device_id"] as? String == "next_user" }
        XCTAssertEqual([], ofNextUser.compactMap { $0["rsid"] as? String })
        // watchOS skips the first session that would begin again
        #if !os(watchOS)
            XCTAssertFalse(ofNextUser.isEmpty)
        #endif
    }

    /**
     * <pre>
     * Session Replay is implied like every other feature while consent is not required, also for the next user.
     *
     * 1- Start without the consent requirement, and verify it has its consent
     * 2- Change the device ID without merge, and verify it still has it and no change was told
     * </pre>
     */
    func test_consentNotRequired_sessionReplayIsImplied() {
        let hooks = startWithHooks()
        XCTAssertTrue(hasConsent)

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertTrue(hasConsent)
        XCTAssertEqual([], hooks.consents)
    }

    /**
     * <pre>
     * While consent is not required, giving or removing it sends nothing, with and without the library.
     *
     * 1- Start without the consent requirement and with all consents, then give and remove them, all and one by one
     * 2- Verify no consent state is sent and the feature keeps its consent
     * </pre>
     */
    func test_consentNotRequired_noConsentRequestIsSent() {
        for hooks in [nil, RecordingHooks()] {
            CountlySessionReplayHooksRegister(hooks)
            let config = TestUtils.createBaseConfig()
            config.enableAllConsents = true
            Countly.sharedInstance().start(with: config)

            Countly.sharedInstance().giveAllConsents()
            Countly.sharedInstance().giveConsent(forFeature: .sessionReplay)
            Countly.sharedInstance().cancelConsent(forFeature: .sessionReplay)
            Countly.sharedInstance().cancelConsentForAllFeatures()
            XCTAssertEqual([], sentConsents())
            XCTAssertTrue(hasConsent)
            Countly.sharedInstance().halt(true)
        }
    }

    /**
     * <pre>
     * While consent is required, Session Replay is given and removed with all consents, or on its own as one part of
     * the consent state.
     *
     * 1- Start with the consent requirement, give all consents and remove the one of Session Replay
     * 2- Verify the library hears of both changes
     * 3- Verify each consent state that is sent has every feature, and what it says of this one
     * </pre>
     */
    func test_consentRequired_sessionReplayIsGivenAndRemovedLikeTheOthers() {
        let hooks = startWithHooks { $0.requiresConsent = true }
        XCTAssertFalse(hasConsent)

        Countly.sharedInstance().giveAllConsents()
        XCTAssertTrue(hasConsent)
        Countly.sharedInstance().cancelConsent(forFeature: .sessionReplay)
        XCTAssertFalse(hasConsent)
        XCTAssertEqual([true, false], hooks.consents)

        XCTAssertEqual([0, 1, 0], sentConsents().map { $0["session-replay"] })
        XCTAssertEqual([0, 1, 1], sentConsents().map { $0["events"] })
        XCTAssertEqual([15, 15, 15], sentConsents().map { $0.count })
    }

    /**
     * <pre>
     * In temporary consent mode nothing is recorded of the screen before the user decided, also of the next user.
     *
     * 1- Start undecided, and verify another feature records in memory while Session Replay waits
     * 2- Give all consents, and verify it goes on
     * 3- Change the device ID without merge, and verify it waits for the next user, who then says no
     * </pre>
     */
    func test_undecidedConsent_sessionReplayWaitsForTheDecision() {
        let hooks = startWithHooks {
            $0.requiresConsent = true
            $0.enableTempConsentMode = true
        }
        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForEvents)
        XCTAssertFalse(hasConsent)

        Countly.sharedInstance().giveAllConsents()
        XCTAssertTrue(hasConsent)
        XCTAssertEqual([true], hooks.consents)

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertFalse(hasConsent)
        XCTAssertEqual([true, false], hooks.consents)
        Countly.sharedInstance().cancelConsentForAllFeatures()
        XCTAssertFalse(hasConsent)
    }

    /**
     * <pre>
     * "session-replay" is a consent feature of its own, which the gathered log lines of the library need too.
     *
     * 1- Start with the consent requirement, gather the log lines and log one of each class of the library
     * 2- Give the consents a line of no feature needs, and verify the lines still wait
     * 3- Give the consent of Session Replay, and verify they do no longer
     * </pre>
     */
    func test_consent_isAFeatureOfItsOwn_alsoForTheLogLines() {
        XCTAssertEqual("session-replay", CLYConsent.sessionReplay.rawValue)
        startWithHooks {
            $0.requiresConsent = true
            $0.disableSDKBehaviorSettingsUpdates = true
        }
        let common: CountlyCommon = CountlyCommon.sharedInstance()
        common.updateLogGatheringState(true, levels: "ewidv", batch: 500, lgid: "session_replay_lines")
        defer { common.updateLogGatheringState(false, levels: "", batch: 0, lgid: "") }

        let classes = ["CountlySessionReplay", "CountlySessionReplayInternal", "CountlySessionReplayUploader"]
        let lines = Set(classes.map { "-[\($0) method] a line" })
        lines.forEach { common.captureSdkLogLine($0, level: CChar(UInt8(ascii: "d"))) }
        Countly.sharedInstance().giveConsent(forFeatures: [.events, .userDetails])
        XCTAssertEqual(lines, lines.intersection(waitingLogLines()))

        Countly.sharedInstance().giveConsent(forFeature: .sessionReplay)
        XCTAssertEqual([], lines.intersection(waitingLogLines()))
    }

    /**
     * <pre>
     * A click event needs the "clicks" consent, also with Session Replay, which hears of the ones that are recorded.
     *
     * 1- Start with the consent of Session Replay only, record a click event, and verify it is dropped and not told
     * 2- Give the "clicks" consent, record it again, and verify it is recorded and told
     * </pre>
     */
    func test_clickEvents_keepTheirConsentAndReachTheLibrary() {
        let hooks = startWithHooks {
            $0.requiresConsent = true
            $0.consents = [.sessionReplay]
        }
        let click: [String: Any] = ["type": "click", "x": 10, "y": 20]
        let recordedClicks = { TestUtils.getCurrentEQ()?.filter { $0.key == "[CLY]_action" }.count }

        Countly.sharedInstance().recordEvent("[CLY]_action", segmentation: click)
        XCTAssertEqual(0, recordedClicks())
        XCTAssertEqual([], hooks.clicks)

        Countly.sharedInstance().giveConsent(forFeature: .clicks)
        Countly.sharedInstance().recordEvent("[CLY]_action", segmentation: click)
        XCTAssertEqual(1, recordedClicks())
        XCTAssertEqual([NSDictionary(dictionary: click)], hooks.clicks)
    }

    /**
     * <pre>
     * The recording settings are handed to the library. In an app without it they change nothing: they are not stored,
     * a wrong one is not reported, and the next user does not ask for settings of their own.
     *
     * 1- Start without and with the library, and have the server send recording settings with one out of its range
     * 2- Verify what is stored and what is reported
     * 3- Change the device ID without merge, and verify whether the settings are asked for again
     * </pre>
     */
    func test_serverSettings_doNothingWithoutTheLibrary() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let study: [String: Any] = ["id": "study", "until": 4_102_444_800_000]
        let settings: [String: Any] = ["rec": true, "rec_w": 1, "rec_st": study, "tracking": true]
        let reply: [String: Any] = ["v": 2, "t": 2, "c": settings]
        let answer = try JSONSerialization.data(withJSONObject: reply)
        let lock = NSLock()
        var fetches = 0
        let fetchCount = { () -> Int in
            lock.lock()
            defer { lock.unlock() }
            return fetches
        }
        MockURLProtocol.requestHandler = { request in
            let isFetch = request.url?.absoluteString.contains("method=sc") == true
            lock.lock()
            fetches += isFetch ? 1 : 0
            lock.unlock()
            let url = request.url ?? URL(fileURLWithPath: "/")
            let response = HTTPURLResponse(url: url, statusCode: isFetch ? 200 : 400, httpVersion: nil,
                                           headerFields: nil)
            return (isFetch ? answer : Data("{}".utf8), response, nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }

        for hooks in [nil, RecordingHooks()] {
            CountlySessionReplayHooksRegister(hooks)
            let config = TestUtils.createBaseConfig()
            config.disableHealthCheck = true
            let sessionConfig = URLSessionConfiguration.ephemeral
            sessionConfig.protocolClasses = [MockURLProtocol.self]
            config.urlSessionConfiguration = sessionConfig
            Countly.sharedInstance().start(with: config)
            XCTAssertTrue(TestUtils.waitUntil("the settings are stored") { storedSettings()["tracking"] != nil })

            let hasLibrary = hooks != nil
            XCTAssertEqual(hasLibrary ? ["rec", "rec_st", "tracking"] : ["tracking"], storedSettings().keys.sorted())
            XCTAssertEqual(hasLibrary ? 1 : 0, reportedWrongSettings())

            let fetchesBefore = fetchCount()
            Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
            TestUtils.waitUntil("a settings request", timeout: 1) { fetchCount() > fetchesBefore }
            XCTAssertEqual(hasLibrary ? 1 : 0, fetchCount() - fetchesBefore)
            Countly.sharedInstance().halt(true)
        }
    }

    /// The names of the recording settings in use, and of those the next start uses.
    private func settingsInUseAndStored() -> [[String]] {
        let inUse = CountlyServerConfig.sharedInstance().sessionReplaySettings() as? [String: Any] ?? [:]
        return [inUse.keys.sorted(), storedSettings().keys.sorted()]
    }

    /**
     * <pre>
     * The server chooses a study for one user: the next one has none, also at the next start. A merge keeps the user,
     * and so the study.
     *
     * 1- Start with settings that have a study, and change the device ID with and without merge
     * 2- Verify the settings in use and the stored ones
     * </pre>
     */
    func test_theStudyOfAUser_isNotTheOneOfTheNext() {
        for isMerge in [true, false] {
            startWithHooks {
                $0.sdkBehaviorSettings =
                    #"{"v":1,"t":1,"c":{"rec":true,"rec_st":{"id":"study","until":4102444800000}}}"#
            }
            XCTAssertEqual([["rec", "rec_st"], ["rec", "rec_st"]], settingsInUseAndStored())
            if isMerge {
                Countly.sharedInstance().changeDeviceID(withMerge: "same_user")
            } else {
                Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
            }
            let names = isMerge ? ["rec", "rec_st"] : ["rec"]
            XCTAssertEqual([names, names], settingsInUseAndStored(), "a merge: \(isMerge)")
            Countly.sharedInstance().halt(true)
        }
    }

    /**
     * <pre>
     * An answer to the user before brings the next one no study, and they ask for their own.
     *
     * 1- Have the server answer the first settings request, with a study, only after the device ID was changed
     * 2- Verify the settings are asked for again, and those in use and the stored ones have no study
     * </pre>
     */
    func test_anAnswerToTheUserBefore_bringsNoStudy() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let isAsked = DispatchSemaphore(value: 0)
        let isAnotherUser = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var requests = 0
        let countRequest = { (added: Int) -> Int in
            lock.lock()
            defer { lock.unlock() }
            requests += added
            return requests
        }
        MockURLProtocol.requestHandler = { request in
            let isFetch = request.url?.absoluteString.contains("method=sc") == true
            let isFirst = isFetch && countRequest(1) == 1
            if isFirst {
                isAsked.signal()
                _ = isAnotherUser.wait(timeout: .now() + 15)
            }
            let settings = isFirst ? #""rec":true,"rec_st":{"id":"study","until":4102444800000}"# : #""rec":true"#
            let url = request.url ?? URL(fileURLWithPath: "/")
            let response = HTTPURLResponse(url: url, statusCode: isFetch ? 200 : 400, httpVersion: nil,
                                           headerFields: nil)
            return (Data((isFetch ? #"{"v":2,"t":2,"c":{"# + settings + "}}" : "{}").utf8), response, nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        startWithHooks {
            $0.disableHealthCheck = true
            $0.urlSessionConfiguration.protocolClasses = [MockURLProtocol.self]
        }
        XCTAssertEqual(.success, isAsked.wait(timeout: .now() + TestUtils.asyncTimeout))

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        isAnotherUser.signal()
        XCTAssertTrue(TestUtils.waitUntil("the next user asks") { countRequest(0) == 2 })
        XCTAssertTrue(TestUtils.waitUntil("the settings are stored") { storedSettings()["rec"] != nil })
        XCTAssertEqual([["rec"], ["rec"]], settingsInUseAndStored())
    }

    /**
     * <pre>
     * An answer without settings, such as the one of a proxy, changes nothing: a recording goes on.
     *
     * 1- Start with recording settings and a server that answers without any, and verify they apply and stay stored
     * </pre>
     */
    func test_anAnswerWithoutSettings_keepsTheRecordingSettings() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let asked = XCTestExpectation(description: "the settings are asked for")
        MockURLProtocol.requestHandler = { request in
            if request.url?.absoluteString.contains("method=sc") == true { asked.fulfill() }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
            return (Data(#"{"result":"Success"}"#.utf8), response, nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        startWithHooks {
            $0.sdkBehaviorSettings = #"{"v": 1, "t": 1, "c": {"rec": true}}"#
            $0.urlSessionConfiguration.protocolClasses = [MockURLProtocol.self]
        }

        wait(for: [asked], timeout: TestUtils.asyncTimeout)
        let settings = { CountlyServerConfig.sharedInstance().sessionReplaySettings() as? [String: Bool] }
        TestUtils.waitUntil("a change of the settings", timeout: 1) { settings() != ["rec": true] }
        XCTAssertEqual(settings(), ["rec": true])
        XCTAssertEqual(storedSettings()["rec"] as? Bool, true)
        XCTAssertEqual(CountlyServerConfig.sharedInstance().timestamp(), 1, "nor does it change their time")
    }

    /**
     * <pre>
     * The library can ask when the server gave the settings in use, also when an answer changes nothing else.
     *
     * 1- Start without settings, and verify there is no time
     * 2- Have the server answer the same settings at two times, and verify each time is the one in use
     * </pre>
     */
    func test_serverSettings_comeWithTheirTime() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        MockURLProtocol.replyEmptyToEveryRequest()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        var config = CountlyConfig()
        startWithHooks {
            $0.urlSessionConfiguration.protocolClasses = [MockURLProtocol.self]
            config = $0
        }
        let settings: CountlyServerConfig = CountlyServerConfig.sharedInstance()
        XCTAssertEqual(settings.timestamp(), 0)

        for time in [1_681_808_287_464, 1_681_808_297_464] as [Int64] {
            MockURLProtocol.requestHandler = { request in
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
                return (Data(#"{"v": 2, "t": \#(time), "c": {"rec": true}}"#.utf8), response, nil)
            }
            settings.fetch(config)
            XCTAssertTrue(TestUtils.waitUntil("the answer is applied") { settings.timestamp() == time })
        }
    }
}
