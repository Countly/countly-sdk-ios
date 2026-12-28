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
/// What a recorder does with the touches the SDK hands it: it keeps where the finger is and asks for rage clicks. It
/// does neither where a recording hides what is on the screen, as where a finger is can tell what is hidden, and what
/// is hidden looks the same while it is pressed.
final class CountlySessionReplayHiddenTouchTests: CountlySessionReplayTestCase {

    /// A finger the test moves.
    private final class Finger: UITouch {
        var place = CGPoint.zero
        var now = UITouch.Phase.began
        weak var target: UIView?
        weak var shownIn: UIWindow?
        override var phase: UITouch.Phase { now }
        override var view: UIView? { target }
        override var window: UIWindow? { shownIn }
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
    /// Whether rage clicks were asked for with each event of the last finger.
    private var askedFor: [Bool] = []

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

    /// Puts a finger down on one view and lifts it on another, or on the same. It is a new finger unless one is given.
    private func touch(_ view: UIView, liftedOn last: UIView? = nil, with usedFinger: Finger? = nil) {
        let finger = usedFinger ?? Finger()
        let event = FingerEvent(finger)
        finger.now = .began
        finger.place = middle(of: view)
        finger.shownIn = window
        finger.target = window.hitTest(finger.place, with: nil)
        askedFor = [send(event)]
        finger.now = .moved
        finger.place = middle(of: last ?? view)
        askedFor.append(send(event))
        finger.now = .ended
        askedFor.append(send(event))
    }

    private func send(_ event: UIEvent) -> Bool {
        CountlySessionReplayInternal.sharedInstance().touchesReceived(event)
    }

    /// When fingers went down, 3, and up, 5, in the current chunk.
    private func recordedFingers() throws -> [Int] {
        let replay = CountlySessionReplayInternal.sharedInstance()
        let chunk = try XCTUnwrap(replay.value(forKey: "currentChunk") as? [String: Any])
        return try XCTUnwrap(chunk["pointer"] as? [[Any]]).compactMap { $0[3] as? Int }.filter { $0 != 4 }
    }

    private func assertRecorded(_ recorded: Bool, _ message: String = "", line: UInt = #line) throws {
        XCTAssertEqual(try recordedFingers(), recorded ? [3, 5] : [], message, line: line)
        XCTAssertEqual(askedFor, [recorded, recorded, recorded], message, line: line)
    }

    /// Records with other settings than the ones the tests start with.
    private func restart(with behaviorSettings: [String: Any]) {
        Countly.sharedInstance().halt(true)
        start(with: behaviorSettings)
    }

    func test_aScreenKeptForATrigger_asksForRageClicksAndRecordsNoneItself() throws {
        restart(with: ["rec": true])
        for _ in 0..<4 {
            touch(key)
            XCTAssertEqual(askedFor, [true, true, true])
        }
        XCTAssertEqual(try recordedFingers(), [3, 5, 3, 5, 3, 5, 3, 5])
        XCTAssertEqual(actionEvents().count, 0)
    }

    func test_aScreenThatIsNotRecorded_asksForNothing() {
        restart(with: ["rec": false])
        touch(key)
        XCTAssertEqual(askedFor, [false, false, false])
    }

    func test_aStudyOfInteractions_asksForRageClicks() throws {
        restart(with: ["rec_st": studyAnswer(collectsInteractions: true)])
        touch(key)
        try assertRecorded(true)
    }

    func test_aStudyWithoutInteractions_asksForNoRageClicks() throws {
        for flag in [false, "yes", NSNull()] as [Any] {
            restart(with: ["rec_st": studyAnswer(collectsInteractions: flag)])
            touch(key)
            XCTAssertEqual(askedFor, [false, false, false], "\(flag)")
            XCTAssertEqual(try recordedFingers(), [3, 5], "\(flag)")
        }
    }

    func test_aTouchOnAScreenThatIsHidden_isNotRecorded() throws {
        restart(with: ["rec": true, "rec_scr": [["v": "Pin", "m": "all"]]])
        Countly.sharedInstance().views().startAutoStoppedView("Pin")
        touch(key)
        try assertRecorded(false)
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

    func test_theNextTouchOfAFingerThatWasOnAHiddenView_isRecorded() throws {
        CountlySessionReplay.sharedInstance().maskView(pad)
        let finger = Finger()
        touch(key, with: finger)
        try assertRecorded(false)
        touch(other, with: finger)
        try assertRecorded(true, "the system can use the object of a finger again")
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

    /// A key as a keypad of an app has it.
    private func padKey(_ title: String, at left: CGFloat) -> UIButton {
        let key = UIButton(type: .system)
        key.frame = CGRect(x: left, y: 0, width: 80, height: 60)
        key.backgroundColor = .white
        key.setTitle(title, for: .normal)
        return key
    }

    /// Shows a key as pressed: dimmed, smaller, in another color and with a box laid over it.
    private func press(_ key: UIButton) {
        key.isHighlighted = true
        key.backgroundColor = .blue
        key.titleLabel?.alpha = 0.2
        key.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        let glow = UIView(frame: CGRect(x: 10, y: 10, width: 20, height: 20))
        glow.backgroundColor = .red
        key.addSubview(glow)
    }

    private func isUnchanged(_ hide: (UIView) -> Void) throws -> Bool {
        let pad = UIView(frame: CGRect(x: 0, y: 100, width: 300, height: 60))
        let pressed = padKey("5", at: 0)
        pad.addSubview(pressed)
        pad.addSubview(padKey("6", at: 100))
        hide(pad)
        let read = try read([pad])
        press(pressed)
        let after = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        return NSArray(array: read.frame[4] as? [[Any]] ?? []).isEqual(to: after[4] as? [[Any]] ?? [])
    }

    func test_recorder_aHiddenKeyDoesNotTellThatItIsPressed() throws {
        XCTAssertFalse(try isUnchanged { _ in }, "a key that is not hidden")
        XCTAssertTrue(try isUnchanged { CountlySessionReplayRecorder.setView($0, masked: true) })
        XCTAssertTrue(try isUnchanged { CountlySessionReplayRecorder.setView($0, blocked: true) })
        XCTAssertTrue(try isUnchanged { pad in
            pad.subviews.forEach { CountlySessionReplayRecorder.setView($0, masked: true) }
        })
        XCTAssertTrue(try isUnchanged { pad in
            let marker = CountlySessionReplayMarkerView(frame: pad.bounds)
            marker.isActive = true
            pad.addSubview(marker)
        })
    }

    func test_recorder_aHiddenKeyThatHasNoBoxUntilItIsPressed_doesNotTellIt() throws {
        let pad = UIView(frame: CGRect(x: 0, y: 100, width: 300, height: 60))
        let keys = [0, 100].map { left -> UIView in
            let key = UIView(frame: CGRect(x: left, y: 0, width: 60, height: 40))
            let label = UILabel(frame: CGRect(x: 20, y: 10, width: 20, height: 20))
            label.text = "5"
            key.addSubview(label)
            pad.addSubview(key)
            return key
        }
        CountlySessionReplayRecorder.setView(pad, masked: true)
        let read = try read([pad])
        keys[0].backgroundColor = .blue
        let after = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        XCTAssertTrue(NSArray(array: read.frame[4] as? [[Any]] ?? []).isEqual(to: after[4] as? [[Any]] ?? []))
    }

    func test_recorder_theCellsOfACodeTypedInAFieldNobodySees_areHidden() throws {
        let holder = UIView(frame: CGRect(x: 0, y: 100, width: 300, height: 60))
        let field = UITextField(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        holder.addSubview(field)
        ["4", "8", "2", "9"].enumerated().forEach { place, digit in
            let cell = UILabel(frame: CGRect(x: 20 + place * 50, y: 0, width: 40, height: 40))
            cell.text = digit
            holder.addSubview(cell)
        }
        let read = try read([holder])
        XCTAssertTrue("\(read.frame)".contains("4"), "control: nothing is typed")
        field.text = "4829"
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)
        let after = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        let texts = (after[4] as? [[Any]] ?? []).compactMap { $0[8] as? String }
        XCTAssertEqual(texts.filter { text in text.contains { $0 != "*" } }, [])
    }

    func test_recorder_whatIsMaskedStillFollowsItsTextItsPlaceAndAFadeIn() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        label.text = "12"
        label.alpha = 0.3
        CountlySessionReplayRecorder.setView(label, masked: true)
        let read = try read([label])
        label.text = "12345"
        label.alpha = 1
        label.frame.origin.y = 200

        let after = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        let shown = try XCTUnwrap(node(after, id: read.recorder.nodeID(for: label)))
        XCTAssertEqual(shown[8] as? String, "*****")
        XCTAssertEqual(shown[4] as? Int, (node(of: label, read)?[4] as? Int).map { $0 + 200 })
        XCTAssertEqual((shown[7] as? [String])?[8], "1")
    }
}
#endif
