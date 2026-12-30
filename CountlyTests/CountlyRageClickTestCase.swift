//
//  CountlyRageClickTestCase.swift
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

/// A touch that reports what a test gives it, as an app can not make a touch itself. As a real one, it has no view any
/// more when it ends after the view left the window.
private final class FakeTouch: UITouch {
    private let fakePhase: UITouch.Phase
    private let fakeTime: TimeInterval
    private let fakePoint: CGPoint
    private let fakeView: UIView
    private let fakeWindow: UIWindow

    init(_ phase: UITouch.Phase, view: UIView, in window: UIWindow, at point: CGPoint, time: TimeInterval) {
        fakePhase = phase
        fakeTime = time
        fakePoint = point
        fakeView = view
        fakeWindow = window
        super.init()
    }

    override var phase: UITouch.Phase { fakePhase }
    override var timestamp: TimeInterval { fakeTime }
    override var view: UIView? { fakePhase == .ended && !fakeView.isDescendant(of: fakeWindow) ? nil : fakeView }
    override var window: UIWindow? { fakeWindow }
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

/// Base of the rage click tests: a window with a button, and the touches and taps a test makes on it.
class CountlyRageClickTestCase: CountlyBaseTestCase {

    let spot = CGPoint(x: 160, y: 322)
    var window: UIWindow!
    var button: UIButton!
    /// The time of the last touch, on the clock of touch events. A whole number at the start, so that sums of pauses
    /// are exact.
    var time: TimeInterval = 0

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

    func start(_ configure: (CountlyConfig) -> Void = { _ in }) {
        let config = TestUtils.createBaseConfig()
        config.manualSessionHandling = true
        config.enableRageClickTracking = true
        configure(config)
        Countly.sharedInstance().start(with: config)
    }

    /// The name of the binary whose code a method of UIApplication runs.
    func binary(of selector: Selector) throws -> String {
        let method = try XCTUnwrap(class_getInstanceMethod(UIApplication.self, selector))
        var info = Dl_info()
        dladdr(UnsafeRawPointer(method_getImplementation(method)), &info)
        return URL(fileURLWithPath: String(cString: info.dli_fname)).lastPathComponent
    }

    func touch(_ phase: UITouch.Phase, _ view: UIView, _ point: CGPoint) -> UITouch {
        FakeTouch(phase, view: view, in: window, at: point, time: time)
    }

    func follow(_ touches: [UITouch]) {
        CountlyRageClickTracker.sharedInstance()?.follow(FakeEvent(touches))
    }

    func send(_ phase: UITouch.Phase, _ view: UIView, at point: CGPoint? = nil) {
        follow([touch(phase, view, point ?? spot)])
    }

    /// One tap that ends the given time after the last touch.
    func tap(_ view: UIView, at point: CGPoint, after pause: TimeInterval = 0.25) {
        time += pause - 0.0625
        send(.began, view, at: point)
        time += 0.0625
        send(.ended, view, at: point)
    }

    func taps(_ count: Int, on view: UIView, pause: TimeInterval = 0.25) {
        for _ in 0..<count {
            tap(view, at: spot, after: pause)
        }
    }

    /// Rage clicks, each longer than a second after the one before it.
    func rageClicks(_ count: Int, on view: UIView) {
        for _ in 0..<count {
            time += 1
            taps(4, on: view)
        }
    }

    func rageClicks() -> [CountlyEvent] {
        TestUtils.getCurrentEQ()?.filter {
            $0.key == "[CLY]_action" && $0.segmentation["type"] as? String == "rage_click"
        } ?? []
    }

    func nameOfRageClick(on view: UIView) -> String? {
        rageClicks(1, on: view)
        return rageClicks().last?.segmentation["sel"] as? String
    }
}

#endif
