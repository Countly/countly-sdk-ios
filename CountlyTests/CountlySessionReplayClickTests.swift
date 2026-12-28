//
//  CountlySessionReplayClickTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

#if os(iOS)

import UIKit
import XCTest
@testable import Countly

/// What Session Replay gets of the touches and the rage clicks, and that they stay the SDK's own.
final class CountlySessionReplayClickTests: CountlyRageClickTestCase {

    private let hooks = RecordingHooks()

    override func setUpWithError() throws {
        try super.setUpWithError()
        CountlySessionReplayHooksRegister(hooks)
    }

    override func tearDownWithError() throws {
        try super.tearDownWithError()
        CountlySessionReplayHooksRegister(nil)
    }

    /**
     * <pre>
     * The library gets every touch, and in an app that did not turn rage clicks on they are recorded only while the
     * library asks for them.
     *
     * 1- Start without rage clicks, tap 4 times, and verify the library got the touches and nothing is recorded
     * 2- Have the library ask for rage clicks, tap 4 times, and verify a rage click that the library hears of
     * 3- Have it ask no longer, tap 4 times, and verify there is no second one
     * </pre>
     */
    func test_rageClicks_areRecordedWhileTheLibraryAsks() throws {
        start { $0.enableRageClickTracking = false }
        rageClicks(1, on: button)
        XCTAssertEqual([.began, .ended, .began, .ended, .began, .ended, .began, .ended], hooks.touches)
        XCTAssertEqual(0, rageClicks().count)

        hooks.asksForRageClicks = true
        rageClicks(1, on: button)
        XCTAssertEqual(1, rageClicks().count)
        let click = NSDictionary(dictionary: try XCTUnwrap(rageClicks().first?.segmentation))
        XCTAssertEqual("rage_click", click["type"] as? String)
        XCTAssertEqual([click], hooks.clicks)

        hooks.asksForRageClicks = false
        rageClicks(1, on: button)
        XCTAssertEqual(1, rageClicks().count)
    }

    /**
     * <pre>
     * A touch the library asks for only when it starts, or only when it ends, is no tap.
     *
     * 1- Start without rage clicks and tap 8 times, with the library asking for one half of each tap
     * 2- Verify nothing is recorded
     * </pre>
     */
    func test_aTouchThatIsHalfAskedFor_isNoTap() {
        start { $0.enableRageClickTracking = false }
        for index in 0..<8 {
            time += 0.125
            hooks.asksForRageClicks = index % 2 == 0
            send(.began, button)
            hooks.asksForRageClicks = index % 2 == 1
            send(.ended, button)
        }
        XCTAssertEqual(0, rageClicks().count)
    }

    /**
     * <pre>
     * An app that turned rage clicks on gets the same ones whatever the library asks, and the library hears of them.
     *
     * 1- Start with rage clicks and make one while the library does not ask and one while it does
     * 2- Verify both are recorded once and told
     * </pre>
     */
    func test_rageClicksOfTheApp_doNotNeedTheLibrary() {
        start()
        rageClicks(1, on: button)
        XCTAssertEqual(1, rageClicks().count)

        hooks.asksForRageClicks = true
        rageClicks(1, on: button)
        XCTAssertEqual(2, rageClicks().count)
        XCTAssertEqual(2, hooks.clicks.count)
    }

    /**
     * <pre>
     * The "session-replay" consent does not stand in for the "clicks" consent.
     *
     * 1- Start with the consent of Session Replay only and have the library ask for rage clicks
     * 2- Make one, and verify nothing is recorded
     * 3- Give the "clicks" consent, make one, and verify it is recorded
     * </pre>
     */
    func test_rageClicks_needTheClicksConsent() {
        hooks.asksForRageClicks = true
        start {
            $0.enableRageClickTracking = false
            $0.requiresConsent = true
            $0.consents = [.sessionReplay]
        }
        rageClicks(1, on: button)
        XCTAssertEqual(0, rageClicks().count)

        Countly.sharedInstance().giveConsent(forFeature: .clicks)
        rageClicks(1, on: button)
        XCTAssertEqual(1, rageClicks().count)
    }

    /**
     * <pre>
     * A rage click while the library records the screen is an event of the SDK, in a request that names what is
     * recorded.
     *
     * 1- Start without rage clicks and with the library, which the server lets record
     * 2- Verify the touches of the app go through the SDK
     * 3- Make a rage click, and verify the request with it names the stream
     * </pre>
     */
    func test_rageClickWhileRecording_isAnEventOfTheSDK() throws {
        CountlySessionReplay.sharedInstance().enable(with: nil)
        start {
            $0.enableRageClickTracking = false
            $0.sdkBehaviorSettings = #"{"v": 1, "t": 1, "c": {"rec": true}}"#
        }
        let image = try XCTUnwrap(class_getImageName(CountlyRageClickTracker.self))
        let sdk = URL(fileURLWithPath: String(cString: image)).lastPathComponent
        XCTAssertEqual(sdk, try binary(of: #selector(UIApplication.sendEvent(_:))))

        rageClicks(1, on: button)
        XCTAssertEqual(1, rageClicks().count)
        CountlyConnectionManager.sharedInstance().sendEventsWithSaveIfNeeded()
        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("rage_click") })
        let stream = try XCTUnwrap(CountlyConnectionManager.sharedInstance().recordingStreamID)
        XCTAssertEqual(stream, TestUtils.parseQueryString(request)["rsid"] as? String)
    }
}

#endif
