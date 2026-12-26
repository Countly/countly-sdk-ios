//
//  CountlyRageClickTrackerTests.swift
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

/// Rage clicks: 4 taps on one spot within a second are recorded once, as a "[CLY]_action" event with the first tap.
final class CountlyRageClickTrackerTests: CountlyRageClickTestCase {

    /**
     * <pre>
     * Four taps on a button within a second are one rage click, with the place, time, element and view of the first
     * tap.
     *
     * 1- Start the SDK with rage clicks and start a view
     * 2- Tap a button 4 times, each tap a little further
     * 3- Verify one "[CLY]_action" event with the first tap, and that it can be sent as JSON
     * </pre>
     */
    func test_fourQuickTaps_recordTheFirstTapOnce() throws {
        start()
        Countly.sharedInstance().views().startView("Checkout")

        let firstTapTime = time + 0.25
        for step in 0..<4 {
            tap(button, at: CGPoint(x: spot.x + 0.4 + CGFloat(step), y: spot.y))
        }

        let event = try XCTUnwrap(rageClicks().first)
        XCTAssertEqual(1, rageClicks().count)
        XCTAssertEqual(
            [
                "type": "rage_click", "x": 160, "y": 322, "width": 393, "height": 852, "view": "Checkout",
                "sel": "UIButton#pay"
            ] as NSDictionary, try XCTUnwrap(event.segmentation) as NSDictionary)
        XCTAssertEqual(1, event.count)
        XCTAssertEqual(0, event.sum)
        XCTAssertEqual(0, event.duration)
        let age = ProcessInfo.processInfo.systemUptime - firstTapTime
        XCTAssertEqual(Date().timeIntervalSince1970 - age, event.timestamp, accuracy: 1)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(event.dictionaryRepresentation() as Any))
    }

    /**
     * <pre>
     * The taps that follow a rage click without a pause belong to it, and the next row of taps is a new one.
     *
     * 1- Tap 9 times without a pause, and verify one rage click
     * 2- Wait longer than a second and tap 4 times, and verify the second one
     * </pre>
     */
    func test_moreTaps_belongToTheSameRageClickUntilAPause() {
        start()

        taps(9, on: button)
        XCTAssertEqual(1, rageClicks().count)

        time += 1
        taps(4, on: button)
        XCTAssertEqual(2, rageClicks().count)
    }

    /**
     * <pre>
     * The limits of a rage click are 4 taps, a second from the oldest to the newest of them, and 30 points from the
     * first.
     *
     * 1- Tap 3 times, tap 4 times in more than a second, and tap 4 times with one tap 31 points away, with a pause
     *    between them, and verify nothing is recorded
     * 2- Tap 4 times in exactly a second with one tap 30 points away, and verify it is recorded
     * </pre>
     */
    func test_limits() {
        start()

        taps(3, on: button)
        time += 2
        taps(4, on: button, pause: 0.375)
        time += 2
        taps(3, on: button)
        tap(button, at: CGPoint(x: spot.x, y: spot.y + 31))
        time += 2
        XCTAssertEqual(0, rageClicks().count)

        taps(3, on: button)
        tap(button, at: CGPoint(x: spot.x + 30, y: spot.y), after: 0.5)
        XCTAssertEqual(1, rageClicks().count)
    }

    /**
     * <pre>
     * A drag, a long press, a cancelled touch and two fingers are no taps.
     *
     * 1- Do each of them 4 times in quick succession
     * 2- Verify nothing is recorded, and that 4 taps afterwards are
     * </pre>
     */
    func test_otherGestures_areNoTaps() {
        start()

        for _ in 0..<4 {
            time += 0.125
            send(.began, button)
            send(.moved, button, at: CGPoint(x: spot.x, y: spot.y + 11))
            send(.ended, button)
        }
        for _ in 0..<4 {
            send(.began, button)
            time += 0.5
            send(.ended, button)
        }
        for _ in 0..<4 {
            time += 0.125
            send(.began, button)
            send(.cancelled, button)
        }
        for _ in 0..<4 {
            time += 0.125
            send(.began, button)
            follow([touch(.stationary, button, spot), touch(.began, button, CGPoint(x: spot.x + 20, y: spot.y))])
            follow([touch(.ended, button, spot), touch(.stationary, button, CGPoint(x: spot.x + 20, y: spot.y))])
            send(.ended, button)
        }
        XCTAssertEqual(0, rageClicks().count)

        taps(4, on: button)
        XCTAssertEqual(1, rageClicks().count)
    }

    /**
     * <pre>
     * Rage clicks are off by default, and stopping the SDK ends them.
     *
     * 1- Verify the option is off in a new configuration, start with it and tap 4 times
     * 2- Verify nothing is recorded
     * 3- Start with the option, stop the SDK, tap 4 times, start without the option again and tap 4 times
     * 4- Verify nothing is recorded
     * </pre>
     */
    func test_offByDefault_andAfterHalt() {
        XCTAssertFalse(CountlyConfig().enableRageClickTracking)
        start { $0.enableRageClickTracking = false }
        taps(4, on: button)
        XCTAssertEqual(0, rageClicks().count)
        Countly.sharedInstance().halt(true)

        start()
        taps(2, on: button)
        Countly.sharedInstance().halt(true)
        taps(4, on: button)
        start { $0.enableRageClickTracking = false }
        taps(4, on: button)
        XCTAssertEqual(0, rageClicks().count)
    }

    /**
     * <pre>
     * With consent required, rage clicks need the "clicks" consent, and no other one.
     *
     * 1- Start with every consent but "clicks" and tap 4 times, and verify nothing is recorded
     * 2- Give the consent and tap 4 times, and verify a rage click
     * 3- Take it back and tap 4 times, and verify there is no second one
     * </pre>
     */
    func test_consent() {
        start {
            $0.requiresConsent = true
            $0.consents = [.events, .viewTracking, .sessions, .userDetails]
        }
        taps(4, on: button)
        XCTAssertEqual(0, rageClicks().count)

        time += 2
        Countly.sharedInstance().giveConsent(forFeature: .clicks)
        taps(4, on: button)
        XCTAssertEqual(1, rageClicks().count)

        time += 2
        Countly.sharedInstance().cancelConsent(forFeature: .clicks)
        taps(4, on: button)
        XCTAssertEqual(1, rageClicks().count)
    }

    /**
     * <pre>
     * In temporary consent mode rage clicks are recorded before the user decides and after a yes, but not after a no.
     *
     * 1- Require consent with the mode on, tap 4 times, and verify a rage click before the decision
     * 2- Give all consents, tap 4 times, and verify the next rage click
     * 3- Change the device ID without merge, remove all consents, tap 4 times, and verify there is none
     * </pre>
     */
    func test_consent_inTemporaryConsentMode() {
        start {
            $0.requiresConsent = true
            $0.enableTempConsentMode = true
        }
        rageClicks(1, on: button)
        XCTAssertEqual(1, rageClicks().count, "before the decision")

        Countly.sharedInstance().giveAllConsents()
        XCTAssertEqual(0, rageClicks().count, "the one before the decision is in a request now")
        rageClicks(1, on: button)
        XCTAssertEqual(1, rageClicks().count, "after a yes")

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        Countly.sharedInstance().cancelConsentForAllFeatures()
        rageClicks(1, on: button)
        XCTAssertEqual(0, rageClicks().count, "after the no of the next user")
    }

    /**
     * <pre>
     * At most 10 rage clicks are recorded in one stay on a view, and coming back to it counts again.
     *
     * 1- Start a view and make 11 rage clicks, and verify 10 are recorded
     * 2- Start the same view again and make another one, and verify it is recorded
     * </pre>
     */
    func test_tenInOneStayOnAView() {
        start()

        Countly.sharedInstance().views().startAutoStoppedView("Cart")
        rageClicks(11, on: button)
        XCTAssertEqual(10, rageClicks().count)

        Countly.sharedInstance().views().startAutoStoppedView("Cart")
        rageClicks(1, on: button)
        XCTAssertEqual(11, rageClicks().count)
    }

    /**
     * <pre>
     * In an app that records no views, the 10 rage clicks count for the screen that is shown.
     *
     * 1- Make 11 rage clicks on the screen of one view controller, and verify 10 are recorded, without a view name
     * 2- Make another one on the screen of a second view controller, and verify it is recorded
     * </pre>
     */
    func test_tenOnOneScreen_withoutViews() throws {
        start()

        let screens = [UIViewController(), UIViewController()]
        for screen in screens {
            window.addSubview(screen.view)
        }
        rageClicks(11, on: screens[0].view)
        XCTAssertEqual(10, rageClicks().count)
        XCTAssertNil(try XCTUnwrap(rageClicks().first).segmentation["view"])

        rageClicks(1, on: screens[1].view)
        XCTAssertEqual(11, rageClicks().count)
    }

    /**
     * <pre>
     * The SDK gets the touches from the method that every event of an app goes through.
     *
     * 1- Start with rage clicks
     * 2- Verify the method of UIApplication runs code of the SDK, and that the one of the SDK runs the code that was
     *    there before.
     *    That is not always code of UIKit, as the main thread checker of Xcode puts its own in front of it.
     * </pre>
     */
    func test_theEventsOfTheApp_goThroughTheSDK() throws {
        start()

        let image = try XCTUnwrap(class_getImageName(CountlyRageClickTracker.self))
        let sdk = URL(fileURLWithPath: String(cString: image)).lastPathComponent
        XCTAssertEqual(sdk, try binary(of: #selector(UIApplication.sendEvent(_:))))
        XCTAssertNotEqual(sdk, try binary(of: NSSelectorFromString("Countly_sendEvent:")))
    }
}

#endif
