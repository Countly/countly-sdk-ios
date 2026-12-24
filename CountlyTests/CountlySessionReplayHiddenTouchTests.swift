//
//  CountlySessionReplayHiddenTouchTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// Touches where a recording hides what is on the screen are not recorded, as where they are can tell what is hidden.
final class CountlySessionReplayHiddenTouchTests: CountlySessionReplayTestCase {

    /// A finger the test moves.
    private final class Finger: UITouch {
        var place = CGPoint.zero
        var now = UITouch.Phase.began
        weak var target: UIView?
        override var phase: UITouch.Phase { now }
        override var view: UIView? { target }
        override func location(in view: UIView?) -> CGPoint { place }
    }

    /// The touch event of one finger.
    private final class FingerEvent: UIEvent {
        let finger: Finger
        init(_ finger: Finger) { self.finger = finger }
        override var type: UIEvent.EventType { .touches }
        override var allTouches: Set<UITouch>? { [finger] }
    }

    /// A window named as the ones the system shows its keyboard in.
    @objc(UIRemoteKeyboardTestWindow)
    private final class KeyboardWindow: UIWindow {}

    private var window = UIWindow()
    private var pad = UIView()
    private var key = UIButton()
    private var other = UIButton()

    /// A window with a pad that holds one key, and a button below it.
    override func setUp() {
        super.setUp()
        show(in: UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)))
        startRecording(["rec_st": studyAnswer(collectsInteractions: true)])
    }

    override func tearDown() {
        window.isHidden = true
        super.tearDown()
    }

    private func show(in shown: UIWindow) {
        window = shown
        pad = UIView(frame: CGRect(x: 0, y: 100, width: 300, height: 300))
        key = UIButton(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        other = UIButton(frame: CGRect(x: 0, y: 500, width: 100, height: 100))
        pad.addSubview(key)
        window.addSubview(pad)
        window.addSubview(other)
        window.isHidden = false
    }

    private func middle(of view: UIView) -> CGPoint {
        view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }

    /// Puts a finger down on one view and lifts it on another, or on the same.
    private func touch(_ view: UIView, liftedOn last: UIView? = nil) {
        let finger = Finger()
        let event = FingerEvent(finger)
        finger.place = middle(of: view)
        finger.target = window.hitTest(finger.place, with: nil)
        send(event)
        finger.now = .moved
        finger.place = middle(of: last ?? view)
        send(event)
        finger.now = .ended
        send(event)
    }

    private func send(_ event: UIEvent) {
        CountlySessionReplayInternal.sharedInstance().handleTouch(event, in: window)
    }

    /// How many places of fingers the current chunk holds.
    private func recordedPlaces() throws -> Int {
        let replay = CountlySessionReplayInternal.sharedInstance()
        let chunk = try XCTUnwrap(replay.value(forKey: "currentChunk") as? [String: Any])
        return try XCTUnwrap(chunk["pointer"] as? [Any]).count
    }

    private func assertRecorded(_ recorded: Bool, _ message: String = "", line: UInt = #line) throws {
        XCTAssertEqual(try recordedPlaces() > 0, recorded, message, line: line)
        XCTAssertEqual(actionEvents().count, recorded ? 1 : 0, message, line: line)
    }

    func test_control_aTouchOnAPlainViewIsRecorded() throws {
        touch(key)
        try assertRecorded(true)
    }

    func test_aTouchInAMaskedView_isNotRecorded_andTheNextOneIs() throws {
        CountlySessionReplay.sharedInstance().maskView(pad)
        touch(key)
        try assertRecorded(false)
        touch(other)
        try assertRecorded(true)
    }

    func test_aTouchInABlockedView_isNotRecorded() throws {
        CountlySessionReplay.sharedInstance().blockView(pad)
        touch(key)
        try assertRecorded(false)
    }

    func test_aTouchInAnUnmaskedView_isRecorded() throws {
        CountlySessionReplay.sharedInstance().maskView(pad)
        CountlySessionReplay.sharedInstance().unmaskView(pad)
        touch(key)
        try assertRecorded(true)
    }

    func test_aTouchThatLeavesAHiddenView_isNotRecorded() throws {
        CountlySessionReplay.sharedInstance().maskView(pad)
        touch(key, liftedOn: other)
        try assertRecorded(false)
    }

    func test_aTouchOnAMaskedLabelThatTakesNoTouches_isNotRecorded() throws {
        let label = UILabel(frame: other.frame)
        window.addSubview(label)
        CountlySessionReplay.sharedInstance().maskView(label)
        touch(other)
        try assertRecorded(false, "the button below gets the touch, on the text the label hides")
    }

    func test_aTouchOnWhatCoversAHiddenView_isRecorded() throws {
        CountlySessionReplay.sharedInstance().maskView(pad)
        window.addSubview(UIView(frame: window.bounds))
        touch(key)
        try assertRecorded(true, "it is the view on top that is touched")
    }

    func test_aTouchUnderAMarker_followsWhatTheMarkerDoes() throws {
        let marker = CountlySessionReplayMarkerView(frame: pad.frame)
        window.addSubview(marker)
        touch(key)
        try assertRecorded(false, "it masks")
        marker.mode = .block
        touch(key)
        try assertRecorded(false, "it blocks")
        marker.mode = .text
        marker.text = "5"
        touch(key)
        try assertRecorded(true, "it only gives a text")
    }

    func test_aTouchUnderAMarkerThatIsOff_isRecorded() throws {
        let marker = CountlySessionReplayMarkerView(frame: pad.frame)
        marker.isActive = false
        window.addSubview(marker)
        touch(key)
        try assertRecorded(true)
    }

    func test_aTouchOnTheKeyboard_isNotRecorded() throws {
        window.isHidden = true
        show(in: KeyboardWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)))
        touch(key)
        try assertRecorded(false)
    }
}
#endif
