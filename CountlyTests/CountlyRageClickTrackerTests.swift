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

/// A touch that reports what a test gives it, as an app can not make a touch itself.
private final class FakeTouch: UITouch {
    private let fakePhase: UITouch.Phase
    private let fakeTime: TimeInterval
    private let fakePoint: CGPoint
    private let fakeView: UIView?

    init(_ phase: UITouch.Phase, view: UIView?, at point: CGPoint, time: TimeInterval) {
        fakePhase = phase
        fakeTime = time
        fakePoint = point
        fakeView = view
        super.init()
    }

    override var phase: UITouch.Phase { fakePhase }
    override var timestamp: TimeInterval { fakeTime }
    override var view: UIView? { fakeView }
    override var window: UIWindow? { fakeView as? UIWindow ?? fakeView?.window }
    override func location(in view: UIView?) -> CGPoint { fakePoint }
}

/// A touch event with the touches a test gives it.
private final class FakeEvent: UIEvent {
    private let fakeTouches: Set<UITouch>

    init(_ touches: [UITouch]) {
        fakeTouches = Set(touches)
        super.init()
    }

    override var type: UIEvent.EventType { .touches }
    override var allTouches: Set<UITouch>? { fakeTouches }
}

private final class PrivateView: UIView {}

private final class GenericView<Content>: UIView {}

enum RageClickTestViews {
    final class NestedView: UIView {}
}

/// Rage clicks: 4 taps on one spot within a second are recorded once, as a "[CLY]_action" event with the first tap.
final class CountlyRageClickTrackerTests: CountlyBaseTestCase {

    private let spot = CGPoint(x: 160, y: 322)
    private var window: UIWindow!
    private var button: UIButton!
    /// The time of the last touch, on the clock of touch events. A whole number at the start, so that sums of pauses are exact.
    private var time: TimeInterval = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        button = UIButton(frame: CGRect(x: 100, y: 300, width: 120, height: 44))
        button.accessibilityIdentifier = "pay"
        window.addSubview(button)
        time = floor(ProcessInfo.processInfo.systemUptime) - 60
    }

    override func tearDownWithError() throws {
        Countly.sharedInstance().halt(true)
        window = nil
        button = nil
        try super.tearDownWithError()
    }

    /**
     * <pre>
     * Four taps on a button within a second are one rage click, with the place, time, element and view of the first tap.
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
     * The limits of a rage click are 4 taps, a second from the oldest to the newest of them, and 30 points from the first.
     *
     * 1- Tap 3 times, tap 4 times in more than a second, and tap 4 times with one tap 31 points away, with a pause between
     *    them, and verify nothing is recorded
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
     * An element is named by its class and ID, or after up to two views it is in. A control or a cell stands for what is in it.
     *
     * 1- Tap views with and without IDs, in containers, in a cell and in a button, 4 times each
     * 2- Verify their names: an ID that looks generated or like a text is left out, and a name ends at 128 characters
     * </pre>
     */
    func test_elementNames() {
        start()

        let label = UILabel()
        button.addSubview(label)
        XCTAssertEqual("UIButton#pay", nameOfRageClick(on: label))

        let cell = UITableViewCell()
        let cellImage = UIImageView()
        cell.contentView.addSubview(cellImage)
        window.addSubview(cell)
        cell.accessibilityIdentifier = "cart.row"
        XCTAssertEqual("UITableViewCell#cart.row", nameOfRageClick(on: cellImage))

        let image = UIImageView()
        let scrollView = UIScrollView()
        let stack = UIStackView()
        scrollView.addSubview(image)
        stack.addSubview(scrollView)
        window.addSubview(stack)
        XCTAssertEqual("UIStackView > UIScrollView > UIImageView", nameOfRageClick(on: image))

        image.accessibilityIdentifier = "item-4711"
        scrollView.accessibilityIdentifier = "Jane Doe"
        XCTAssertEqual("UIStackView > UIScrollView > UIImageView", nameOfRageClick(on: image))

        scrollView.accessibilityIdentifier = "photos"
        XCTAssertEqual("UIScrollView#photos > UIImageView", nameOfRageClick(on: image))

        image.accessibilityIdentifier = String(repeating: "a", count: 200)
        XCTAssertEqual("UIImageView#" + String(repeating: "a", count: 116), nameOfRageClick(on: image))

        XCTAssertEqual("UIWindow", nameOfRageClick(on: window))
    }

    /**
     * <pre>
     * A Swift class is named without its module and without the parts the runtime adds for a private, generic or nested class.
     *
     * 1- Tap a view of a private, a generic and a nested class 4 times each
     * 2- Verify the names are the ones in the code
     * </pre>
     */
    func test_elementNames_ofSwiftClasses() {
        start()

        for (view, name) in [
            (PrivateView(), "PrivateView"), (GenericView<[String: Int]>(), "GenericView"),
            (RageClickTestViews.NestedView(), "NestedView")
        ] {
            window.addSubview(view)
            XCTAssertEqual("UIWindow > " + name, nameOfRageClick(on: view))
        }
    }

    /**
     * <pre>
     * A view marked as tapped fast on purpose is left out with the views inside it, and so is a stepper.
     *
     * 1- Mark a container and tap a button in it 4 times, and tap a stepper and a view inside it 4 times
     * 2- Verify nothing is recorded
     * </pre>
     */
    func test_ignoredViews() {
        start()

        let container = UIView()
        container.accessibilityIdentifier = "quantity cly_frustration_ignore"
        container.addSubview(button)
        window.addSubview(container)
        taps(4, on: button)

        let stepper = UIStepper()
        let stepperPart = UIView()
        stepper.addSubview(stepperPart)
        window.addSubview(stepper)
        time += 2
        taps(4, on: stepper)
        time += 2
        taps(4, on: stepperPart)

        XCTAssertEqual(0, rageClicks().count)
    }

    /**
     * <pre>
     * Taps in a window above the normal level, such as the keyboard, are left out.
     *
     * 1- Raise the window and tap 4 times
     * 2- Verify nothing is recorded
     * </pre>
     */
    func test_windowsAboveTheNormalLevel_areNotFollowed() {
        start()

        window.windowLevel = .statusBar
        taps(4, on: button)
        XCTAssertEqual(0, rageClicks().count)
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
     * 2- Verify the method of UIApplication runs code of the SDK, and that the one of the SDK runs the code of UIKit
     * </pre>
     */
    func test_theEventsOfTheApp_goThroughTheSDK() throws {
        start()

        XCTAssertFalse(try binary(of: #selector(UIApplication.sendEvent(_:))).hasPrefix("UIKit"))
        XCTAssertTrue(try binary(of: NSSelectorFromString("Countly_sendEvent:")).hasPrefix("UIKit"))
    }

    // MARK: - Helpers

    private func start(_ configure: (CountlyConfig) -> Void = { _ in }) {
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        config.enableRageClickTracking = true
        configure(config)
        Countly.sharedInstance().start(with: config)
    }

    /// The name of the binary whose code a method of UIApplication runs.
    private func binary(of selector: Selector) throws -> String {
        let method = try XCTUnwrap(class_getInstanceMethod(UIApplication.self, selector))
        var info = Dl_info()
        dladdr(UnsafeRawPointer(method_getImplementation(method)), &info)
        return URL(fileURLWithPath: String(cString: info.dli_fname)).lastPathComponent
    }

    private func touch(_ phase: UITouch.Phase, _ view: UIView, _ point: CGPoint) -> UITouch {
        FakeTouch(phase, view: view, at: point, time: time)
    }

    private func follow(_ touches: [UITouch]) {
        CountlyRageClickTracker.sharedInstance()?.follow(FakeEvent(touches))
    }

    private func send(_ phase: UITouch.Phase, _ view: UIView, at point: CGPoint? = nil) {
        follow([touch(phase, view, point ?? spot)])
    }

    /// One tap that ends the given time after the last touch.
    private func tap(_ view: UIView, at point: CGPoint, after pause: TimeInterval = 0.25) {
        time += pause - 0.0625
        send(.began, view, at: point)
        time += 0.0625
        send(.ended, view, at: point)
    }

    private func taps(_ count: Int, on view: UIView, pause: TimeInterval = 0.25) {
        for _ in 0..<count {
            tap(view, at: spot, after: pause)
        }
    }

    /// Rage clicks, each longer than a second after the one before it.
    private func rageClicks(_ count: Int, on view: UIView) {
        for _ in 0..<count {
            time += 1
            taps(4, on: view)
        }
    }

    private func rageClicks() -> [CountlyEvent] {
        TestUtils.getCurrentEQ()?.filter { $0.key == "[CLY]_action" } ?? []
    }

    private func nameOfRageClick(on view: UIView) -> String? {
        rageClicks(1, on: view)
        return rageClicks().last?.segmentation["sel"] as? String
    }
}

#endif
