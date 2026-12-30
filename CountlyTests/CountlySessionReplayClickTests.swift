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

/// What Session Replay gets of the touches, the taps and the rage clicks, and that the rage clicks an app turned on
/// stay the SDK's own.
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
     * The library gets every touch, and in an app that did not turn rage clicks on it gets those it asks for. The SDK
     * records none of them.
     *
     * 1- Start without rage clicks, tap 4 times, and verify the library got the touches and no rage click
     * 2- Have the library ask for the taps, tap 4 times, and verify it got a rage click with the words of the first tap
     * 3- Have it ask no longer, tap 4 times, and verify there is no second one, and that nothing is recorded
     * </pre>
     */
    func test_rageClicksTheAppDidNotTurnOn_goToTheLibrary() {
        start { $0.enableRageClickTracking = false }
        rageClicks(1, on: button)
        XCTAssertEqual([.began, .ended, .began, .ended, .began, .ended, .began, .ended], hooks.touches)
        XCTAssertEqual(0, hooks.rageClicks.count)

        hooks.asksForTaps = true
        time += 1
        hooks.words = "Pay now"
        tap(button, at: spot)
        hooks.words = "Please wait"
        taps(3, on: button)
        XCTAssertEqual(1, hooks.rageClicks.count)
        XCTAssertEqual("rage_click", hooks.rageClicks.first?["type"] as? String)
        XCTAssertEqual("Pay now", hooks.rageClicks.first?["txt"] as? String)
        XCTAssertEqual(hooks.tapTimes.first, hooks.rageClickTimes.first)

        hooks.asksForTaps = false
        rageClicks(1, on: button)
        XCTAssertEqual(1, hooks.rageClicks.count)
        XCTAssertEqual(0, rageClicks().count)
        XCTAssertEqual([], hooks.clicks)
    }

    /**
     * <pre>
     * The library is told of each tap it asks for as a click event has it: with the element, the view, the place and
     * its own time, also in an app that did not turn rage clicks on.
     *
     * 1- Start without rage clicks, start a view, and tap a label in a button 4 times while the library asks
     * 2- Verify it got 4 taps on the button, each with its own time, and that the rage click says the same
     * 3- Tap once more while it does not ask, and verify it got no more
     * </pre>
     */
    func test_aTap_reachesTheLibraryAsAClickEventHasIt() throws {
        start { $0.enableRageClickTracking = false }
        Countly.sharedInstance().views().startView("Checkout")
        let label = UILabel()
        button.addSubview(label)
        hooks.asksForTaps = true
        taps(4, on: label)

        let told: NSDictionary = [
            "x": 160, "y": 322, "width": 393, "height": 852, "view": "Checkout", "sel": "UIButton#pay"
        ]
        XCTAssertEqual(Array(repeating: told, count: 4), hooks.taps)
        XCTAssertEqual([button, button, button, button], hooks.tappedViews)
        let click = NSMutableDictionary(dictionary: try XCTUnwrap(hooks.rageClicks.first))
        click.removeObject(forKey: "type")
        XCTAssertEqual(told, click)

        let age = ProcessInfo.processInfo.systemUptime - time
        XCTAssertEqual(Date().timeIntervalSince1970 - age, hooks.tapTimes.last ?? 0, accuracy: 1)
        for (last, next) in zip(hooks.tapTimes, hooks.tapTimes.dropFirst()) {
            XCTAssertEqual(0.25, next - last, accuracy: 0.1)
        }

        hooks.asksForTaps = false
        tap(button, at: spot)
        XCTAssertEqual(4, hooks.taps.count)
    }

    /**
     * <pre>
     * A drag, a long press, a cancelled touch, two fingers and a tap in a window above the normal level are no taps for
     * the library either.
     *
     * 1- Do each of them while the library asks, and verify it got no tap
     * 2- Tap once, and verify it got that one
     * </pre>
     */
    func test_onlyTaps_reachTheLibrary() {
        start()
        hooks.asksForTaps = true
        send(.began, button)
        send(.moved, button, at: CGPoint(x: spot.x, y: spot.y + 11))
        send(.ended, button)
        send(.began, button)
        time += 0.5
        send(.ended, button)
        send(.began, button)
        send(.cancelled, button)
        send(.began, button)
        follow([touch(.stationary, button, spot), touch(.began, button, CGPoint(x: spot.x + 20, y: spot.y))])
        send(.ended, button)
        window.windowLevel = .statusBar
        tap(button, at: spot)
        window.windowLevel = .normal
        XCTAssertEqual(0, hooks.taps.count)

        tap(button, at: spot)
        XCTAssertEqual(1, hooks.taps.count)
    }

    /**
     * <pre>
     * A tap is one on the element the finger went down on, also when the app takes that away before the finger goes up.
     *
     * 1- Put a finger on a button, take the button off the screen and lift the finger, while the library asks
     * 2- Verify it got a tap on the button
     * </pre>
     */
    func test_aTapOnAViewTheAppTakesAway_reachesTheLibrary() {
        start()
        hooks.asksForTaps = true
        send(.began, button)
        button.removeFromSuperview()
        send(.ended, button)
        XCTAssertEqual(["UIButton#pay"], hooks.taps.map { $0["sel"] as? String })
        XCTAssertEqual([button], hooks.tappedViews)
    }

    /**
     * <pre>
     * Taps count also on a view that is left out of rage clicks.
     *
     * 1- Mark a button as tapped fast on purpose, and tap it 4 times while the library asks
     * 2- Verify the library got 4 taps, and there is no rage click
     * </pre>
     */
    func test_aViewLeftOutOfRageClicks_hasTaps() {
        start()
        hooks.asksForTaps = true
        button.accessibilityIdentifier = "plus cly_frustration_ignore"
        rageClicks(1, on: button)
        XCTAssertEqual(4, hooks.taps.count)
        XCTAssertEqual(0, rageClicks().count)
    }

    /**
     * <pre>
     * A touch the library asks for only when it starts, or only when it ends, is no tap for it.
     *
     * 1- Start without rage clicks and with them, and tap 8 times with the library asking for one half of each tap
     * 2- Verify it got no tap, and only the app's own rage click is recorded
     * </pre>
     */
    func test_aTouchThatIsHalfAskedFor_isNoTap() {
        for isTurnedOn in [false, true] {
            start { $0.enableRageClickTracking = isTurnedOn }
            for index in 0..<8 {
                time += 0.125
                hooks.asksForTaps = index % 2 == 0
                send(.began, button)
                hooks.asksForTaps = index % 2 == 1
                send(.ended, button)
            }
            XCTAssertEqual(isTurnedOn ? 1 : 0, rageClicks().count)
            XCTAssertEqual(0, hooks.taps.count)
            Countly.sharedInstance().halt(true)
        }
    }

    /**
     * <pre>
     * An app that turned rage clicks on gets the same ones whatever the library asks, and the library hears of them.
     *
     * 1- Start with rage clicks and make one while the library does not ask, one while it does, one whose words it
     *    takes out, and one whose last tap it does not ask for
     * 2- Verify all are recorded once and told, and only the second one has the words the library shows
     * </pre>
     */
    func test_rageClicksOfTheApp_doNotNeedTheLibrary() {
        start()
        rageClicks(1, on: button)
        XCTAssertEqual(1, rageClicks().count)

        hooks.asksForTaps = true
        hooks.words = "Pay now"
        rageClicks(1, on: button)
        hooks.takesWordsOut = true
        rageClicks(1, on: button)
        hooks.takesWordsOut = false
        time += 1
        taps(3, on: button)
        hooks.asksForTaps = false
        tap(button, at: spot)
        XCTAssertEqual([nil, "Pay now", nil, nil], rageClicks().map { $0.segmentation["txt"] as? String })
        XCTAssertEqual(4, hooks.clicks.count)
        XCTAssertEqual(0, hooks.rageClicks.count)
    }

    /**
     * <pre>
     * The "session-replay" consent does not stand in for the "clicks" consent, which only rage clicks need.
     *
     * 1- Start with the consent of Session Replay only and have the library ask for taps
     * 2- Make a rage click, and verify the library got its taps only
     * 3- Give the "clicks" consent, make one, and verify the library got it
     * </pre>
     */
    func test_rageClicks_needTheClicksConsent() {
        hooks.asksForTaps = true
        start {
            $0.enableRageClickTracking = false
            $0.requiresConsent = true
            $0.consents = [.sessionReplay]
        }
        rageClicks(1, on: button)
        XCTAssertEqual(0, hooks.rageClicks.count)
        XCTAssertEqual(4, hooks.taps.count)

        Countly.sharedInstance().giveConsent(forFeature: .clicks)
        rageClicks(1, on: button)
        XCTAssertEqual(1, hooks.rageClicks.count)
    }

    /**
     * <pre>
     * A rage click the library got is recorded with a recording, in a request that names what is recorded.
     *
     * 1- Start without rage clicks and with the library, which the server lets record
     * 2- Verify the touches of the app go through the SDK
     * 3- Make a rage click, and verify nothing is recorded until there is a recording
     * 4- Make a recording, and verify the request with the rage click names the stream
     * </pre>
     */
    func test_aRageClickOfARecording_namesWhatIsRecorded() throws {
        CountlySessionReplay.sharedInstance().enable(with: nil)
        start {
            $0.enableRageClickTracking = false
            $0.sdkBehaviorSettings = #"{"v": 1, "t": 1, "c": {"rec": true}}"#
        }
        let image = try XCTUnwrap(class_getImageName(CountlyRageClickTracker.self))
        let sdk = URL(fileURLWithPath: String(cString: image)).lastPathComponent
        XCTAssertEqual(sdk, try binary(of: #selector(UIApplication.sendEvent(_:))))

        // a click of before the start belongs to no recording
        time = floor(ProcessInfo.processInfo.systemUptime)
        rageClicks(1, on: button)
        XCTAssertEqual(0, rageClicks().count)
        XCTAssertNotNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))
        XCTAssertEqual(["session-replay"], rageClicks().map { $0.segmentation["source"] as? String })
        CountlyConnectionManager.sharedInstance().sendEventsWithSaveIfNeeded()
        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("rage_click") })
        let stream = try XCTUnwrap(CountlyConnectionManager.sharedInstance().recordingStreamID)
        XCTAssertEqual(stream, TestUtils.parseQueryString(request)["rsid"] as? String)
    }
}

#endif
