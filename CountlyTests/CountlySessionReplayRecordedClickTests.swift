//
//  CountlySessionReplayRecordedClickTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import SwiftUI
import XCTest
@testable import Countly

#if os(iOS)
/// Which taps and rage clicks are recorded because the screen is, when, and for whom.
final class CountlySessionReplayRecordedClickTests: CountlySessionReplayTestCase {

    private var replay: CountlySessionReplayInternal { CountlySessionReplayInternal.sharedInstance() }
    private var recorder: CountlySessionReplayRecorder? {
        replay.value(forKey: "recorder") as? CountlySessionReplayRecorder
    }
    private var study: [String: Any] { studyAnswer(collectsInteractions: true) }
    private let pinIsHidden: [[String: Any]] = [["v": "Pin", "m": "all"]]
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    /// Longer than what is on the screen waits in case it turns out to be hidden, in seconds.
    private let aMoment: TimeInterval = 1.6

    override func tearDown() {
        window.isHidden = true
        super.tearDown()
    }

    /// Starts with the given behavior settings, and has the recorder read the window of the test.
    @discardableResult
    private func record(_ settings: [String: Any], requiresConsent: Bool = false,
                        configure: (CountlyConfig) -> Void = { _ in }) throws -> CountlyConfig {
        window.isHidden = false
        let config = start(with: settings, requiresConsent: requiresConsent, configure: configure)
        let recorder = try XCTUnwrap(self.recorder)
        recorder.windowsOverride = [window]
        return config
    }

    /// Reads the screen as the timer of the recorder does.
    private func readScreen() {
        replay.perform(NSSelectorFromString("onCaptureTimer:"), with: nil)
    }

    /// Shows a button in place of what is on the screen, or in another view, and has it read.
    private func showButton(_ title: String, at origin: CGPoint = CGPoint(x: 40, y: 300),
                            in view: UIView? = nil) -> UIButton {
        let view = view ?? window
        view.subviews.forEach { $0.removeFromSuperview() }
        let button = UIButton(type: .system)
        button.frame = CGRect(origin: origin, size: CGSize(width: 200, height: 44))
        button.setTitle(title, for: .normal)
        view.addSubview(button)
        (view.window ?? view).layoutIfNeeded()
        readScreen()
        return button
    }

    /// Taps the middle of a view, now or at a time on the clock of touches, as the SDK gets it from the system.
    private func tap(_ view: UIView, at time: TimeInterval? = nil) {
        let finger = Finger()
        finger.shownIn = view.window
        finger.place = middle(of: view)
        finger.target = view.window?.hitTest(finger.place, with: nil)
        finger.time = time ?? finger.time
        let event = FingerEvent(finger)
        CountlyRageClickTracker.sharedInstance()?.follow(event)
        finger.now = .ended
        finger.time = time ?? ProcessInfo.processInfo.systemUptime
        CountlyRageClickTracker.sharedInstance()?.follow(event)
    }

    /// The SDK finds a rage click that the app did not turn on, now, and whose first tap was at the given time.
    private func findRageClick(_ words: String, since firstTap: TimeInterval) {
        let told = NSMutableDictionary(dictionary: ["type": "rage_click", "txt": words])
        replay.rageClickReceived(told, timestamp: firstTap, isRecordedBySDK: false)
    }

    /// Makes a recording, as the app or a trigger does.
    private func trigger() {
        XCTAssertNotNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))
    }

    private func openRecordings() -> Int {
        (replay.value(forKey: "triggeredRecordings") as? [Any] ?? []).count
    }

    /// The app names the screen shown.
    private func name(_ screen: String) {
        Countly.sharedInstance().views().startAutoStoppedView(screen)
    }

    /// The app names a screen that is not hidden, as if a moment ago: until then more of it is hidden.
    private func nameHome() {
        name("Home")
        recorder?.hides = .nothing
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// The click events of a type in the event queue, oldest first: the taps, or the rage clicks.
    private func clicks(_ type: String = "click") -> [CountlyEvent] {
        (TestUtils.getCurrentEQ() ?? []).filter {
            $0.key == "[CLY]_action" && $0.segmentation["type"] as? String == type
        }
    }

    /// The words of the taps in the event queue.
    private func words() -> [String?] {
        clicks().map { $0.segmentation["txt"] as? String }
    }

    /// The requests with a tap.
    private func requestsWithClicks() -> [String] {
        (TestUtils.getCurrentRQ() ?? []).filter { ($0.removingPercentEncoding ?? "").contains(#""click""#) }
    }

    /// While a study collects interactions each tap is recorded at once, with what a click event says, the words and
    /// its time.
    func test_aStudyOfInteractions_recordsEachTapAtOnce() throws {
        try record(["rec_st": study])
        Countly.sharedInstance().views().startView("Checkout")
        let button = showButton("Pay now")
        button.accessibilityIdentifier = "pay"
        tap(button)

        let click = try XCTUnwrap(clicks().first)
        let told: NSDictionary = [
            "type": "click", "x": 140, "y": 322, "width": 390, "height": 844, "view": "Checkout",
            "sel": "UIButton#pay", "txt": "Pay now", "source": "session-replay"
        ]
        XCTAssertEqual(told, NSDictionary(dictionary: click.segmentation))
        XCTAssertEqual(1, click.count)
        XCTAssertEqual(0, click.sum)
        XCTAssertEqual(0, click.duration)
        XCTAssertEqual(Date().timeIntervalSince1970, click.timestamp, accuracy: 1)

        tap(showButton("Sign out"))
        XCTAssertEqual(["Pay now", "Sign out"], words())
    }

    /// A tap after the screen turned, or after the app replaced its view controller or its window, is recorded once,
    /// with its place and the words that show now.
    func test_aTapAfterTheScreenWasReplaced_isRecordedOnce() throws {
        try record(["rec_st": study])
        tap(showButton("Log in"))
        window.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
        tap(showButton("Continue", at: CGPoint(x: 120, y: 100)))

        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.subviews.forEach { $0.removeFromSuperview() }
        let home = UIViewController()
        window.rootViewController = home
        home.view.frame = window.bounds
        tap(showButton("Buy", at: CGPoint(x: 100, y: 200), in: home.view))

        let next = UIWindow(frame: CGRect(x: 0, y: 0, width: 500, height: 900))
        next.isHidden = false
        defer { next.isHidden = true }
        window.isHidden = true
        recorder?.windowsOverride = [next]
        tap(showButton("Pay", at: CGPoint(x: 150, y: 500), in: next))

        let told = clicks().map { click -> String in
            ["x", "y", "width", "height", "txt"].map { "\(click.segmentation[$0] ?? "")" }.joined(separator: " ")
        }
        XCTAssertEqual(told, [
            "140 322 390 844 Log in", "220 122 844 390 Continue", "200 222 390 844 Buy", "250 522 500 900 Pay"
        ])
    }

    /// A study that does not collect interactions records no tap.
    func test_aStudyWithoutInteractions_recordsNoTap() throws {
        for collectsInteractions in [false, true] {
            try record(["rec_st": studyAnswer(collectsInteractions: collectsInteractions)])
            tap(showButton("Pay now"))
            XCTAssertEqual(collectsInteractions ? ["Pay now"] : [], words())
            Countly.sharedInstance().halt(true)
        }
    }

    /// A recording that a trigger opens starts with the taps kept, each with its own time. It takes the next ones at
    /// once, and none after its end.
    func test_aTrigger_recordsTheKeptTapsAndThenEachUntilTheEnd() throws {
        try record(["rec": true, "rec_a": 1])
        tap(showButton("First"))
        replay.seal()
        let second = showButton("Second")
        tap(second)
        XCTAssertEqual([], words(), "nothing is recorded yet")

        let triggered = Date().timeIntervalSince1970
        trigger()
        XCTAssertEqual(["First", "Second"], words())
        let times = clicks().map { $0.timestamp }
        XCTAssertEqual(times.sorted(), times)
        XCTAssertEqual(2, Set(times).count)
        XCTAssertLessThanOrEqual(times.last ?? .infinity, triggered)

        tap(second)
        XCTAssertEqual(["First", "Second", "Second"], words())
        XCTAssertTrue(TestUtils.waitUntil("the recording ends") { openRecordings() == 0 })
        tap(second)
        XCTAssertEqual(["First", "Second", "Second"], words())
    }

    /// Four fast taps are a rage click too. In an app that did not turn those on it goes the way of the taps, with what
    /// its first tap says: at once in a study, and for a trigger only with the recording.
    func test_aRageClick_isRecordedWithTheTaps() throws {
        for isStudy in [true, false] {
            try record(isStudy ? ["rec_st": study] : ["rec": true, "rec_a": 60])
            let button = showButton("Pay now")
            (0..<4).forEach { _ in tap(button) }
            if !isStudy {
                XCTAssertEqual(0, clicks().count + clicks("rage_click").count, "nothing is recorded yet")
                trigger()
                trigger()
            }
            XCTAssertEqual(4, clicks().count)
            XCTAssertEqual(1, clicks("rage_click").count, "a study: \(isStudy)")

            let first = try XCTUnwrap(clicks().first)
            let rageClick = try XCTUnwrap(clicks("rage_click").first)
            let told = NSMutableDictionary(dictionary: first.segmentation)
            told["type"] = "rage_click"
            XCTAssertEqual("Pay now", told["txt"] as? String)
            XCTAssertEqual(told, NSDictionary(dictionary: rageClick.segmentation))
            XCTAssertEqual(first.timestamp, rageClick.timestamp)
            Countly.sharedInstance().halt(true)
        }
    }

    /// An app that turned rage clicks on gets them at once, with the words the recording shows, and none twice.
    func test_aRageClickOfTheApp_isRecordedAtOnce() throws {
        try record(["rec": true, "rec_a": 60]) { $0.enableRageClickTracking = true }
        let button = showButton("Pay now")
        (0..<4).forEach { _ in tap(button) }
        XCTAssertEqual(0, clicks().count, "the taps wait")
        let told = try XCTUnwrap(clicks("rage_click").first?.segmentation)
        XCTAssertEqual("Pay now", told["txt"] as? String)
        XCTAssertNil(told["source"])

        trigger()
        XCTAssertEqual(4, clicks().count)
        XCTAssertEqual(1, clicks("rage_click").count)
    }

    /// While the project hides screens, a rage click of the app has no words: it does not wait until it is sure that
    /// the screen is not one of them.
    func test_aRageClickOfTheApp_hasNoWordsWhereScreensAreHidden() throws {
        try record(["rec": true, "rec_scr": pinIsHidden]) { $0.enableRageClickTracking = true }
        nameHome()
        let button = showButton("Pay now")
        (0..<4).forEach { _ in tap(button) }
        let told = try XCTUnwrap(clicks("rage_click").first?.segmentation)
        XCTAssertNil(told["txt"])
        XCTAssertNotNil(told["sel"])
    }

    /// A rage click that began before its words are hidden, or before another user went on, is not recorded with the
    /// taps, and one of the app has no words.
    func test_aRageClickThatBeganBeforeAChange_hasNoWords() throws {
        let titleIsHidden: [String: Any] = ["rec_st": study, "rec_scr": [["v": "Pin", "m": "strict"]]]
        let changes: [String: (CountlyConfig) -> Void] = [
            "settings": { self.applyBehaviorSettings(["rec_st": self.study, "rec_mask": "strict"], config: $0) },
            "screen": { _ in self.name("Pin") },
            "user": { _ in Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user") }
        ]
        for (what, change) in changes {
            for isOfTheApp in [false, true] {
                let config = try record(what == "screen" ? titleIsHidden : ["rec_st": study]) {
                    $0.enableRageClickTracking = isOfTheApp
                }
                nameHome()
                let button = showButton("Order 12500")
                let first = ProcessInfo.processInfo.systemUptime
                tap(button, at: first)
                wait(0.01)
                change(config)
                recorder?.windowsOverride = [window]
                (1...3).forEach { tap(button, at: first + 0.2 * Double($0)) }
                wait(what == "screen" ? aMoment : 0)
                let told = clicks("rage_click").map { $0.segmentation["txt"] as? String }
                XCTAssertEqual(isOfTheApp ? [nil] : [], told, "\(what), of the app: \(isOfTheApp)")
                Countly.sharedInstance().halt(true)
            }
        }
    }

    /// A tap that is in a study and in several triggered recordings is recorded once.
    func test_aTapInSeveralRecordings_isRecordedOnce() throws {
        try record(["rec": true, "rec_a": 60, "rec_st": study])
        tap(showButton("Pay now"))
        trigger()
        trigger()
        tap(showButton("Sign out"))
        trigger()
        XCTAssertEqual(3, openRecordings())
        XCTAssertEqual(["Pay now", "Sign out"], words())
    }

    /// A chunk takes fifty taps, and the next one takes taps again.
    func test_aChunk_takesFiftyTaps() throws {
        try record(["rec_st": study])
        let button = showButton("Pay now")
        for _ in 0..<60 {
            replay.tapReceived(button, segmentation: [:], timestamp: Date().timeIntervalSince1970)
        }
        XCTAssertEqual(50, clicks().count)

        replay.seal()
        tap(button)
        XCTAssertEqual(51, clicks().count)
    }

    /// The tap that signs a user out is sent as theirs, in the stream it was made in.
    func test_aTapThatSignsOut_belongsToTheUserWhoMadeIt() throws {
        try record(["rec_st": study])
        let stream = try XCTUnwrap(CountlyConnectionManager.sharedInstance().recordingStreamID)
        tap(showButton("Sign out"))
        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")

        let request = TestUtils.parseQueryString(try XCTUnwrap(requestsWithClicks().first))
        XCTAssertEqual(TestUtils.commonDeviceId, request["device_id"] as? String)
        XCTAssertEqual(stream, request["rsid"] as? String)
        XCTAssertEqual([], words())
    }

    /// A tap kept for a trigger is not recorded for the next user.
    func test_aKeptTap_isNotRecordedForTheNextUser() throws {
        try record(["rec": true, "rec_a": 60])
        tap(showButton("Sign out"))
        // when the app changes the user on another thread, a trigger can come before Session Replay hears of it
        CountlySessionReplayHooksRegister(nil)
        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        CountlySessionReplayHooksRegister(replay)
        trigger()
        XCTAssertEqual([], words())

        tap(showButton("Buy"))
        XCTAssertEqual(["Buy"], words(), "the one of the next user is")
    }

    /// A tap that waits when the device ID or the app key changes is recorded only when the same user goes on.
    func test_aTapThatWaits_isRecordedOnlyForTheUserWhoMadeIt() throws {
        let changes: [String: () -> Void] = [
            "same user": { Countly.sharedInstance().changeDeviceID(withMerge: "same_user") },
            "another user": { Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user") },
            "another app": { Countly.sharedInstance().setNewAppKey("next_app") }
        ]
        for (whoGoesOn, change) in changes {
            try record(["rec_st": study, "rec_scr": pinIsHidden])
            tap(showButton("Sign out"))
            XCTAssertEqual(0, clicks().count, "it waits")
            change()
            wait(aMoment)
            XCTAssertEqual(whoGoesOn == "same user" ? 1 : 0, clicks().count, whoGoesOn)
            XCTAssertEqual([], requestsWithClicks(), whoGoesOn)
            Countly.sharedInstance().halt(true)
        }
    }

    /// Taps need the "session-replay" consent and the one for clicks, also when they are recorded a moment later.
    func test_aTap_needsTheConsentsOfSessionReplayAndClicks() throws {
        for removed in [nil, CLYConsent.sessionReplay, CLYConsent.clicks] {
            try record(["rec_st": study, "rec_scr": pinIsHidden], requiresConsent: true) {
                $0.consents = [.sessionReplay, .clicks]
            }
            tap(showButton("Pay now"))
            if let removed = removed {
                Countly.sharedInstance().cancelConsent(forFeature: removed)
            }
            wait(aMoment)
            XCTAssertEqual(removed == nil ? 1 : 0, clicks().count, removed?.rawValue ?? "none is removed")
            Countly.sharedInstance().halt(true)
        }
    }

    /// A tap needs the consent for clicks when it is made: with one given before the trigger only the taps after it are
    /// recorded.
    func test_aKeptTap_needsTheConsentForClicksWhenItIsMade() throws {
        try record(["rec": true, "rec_a": 60], requiresConsent: true)
        tap(showButton("Before"))
        Countly.sharedInstance().giveConsent(forFeature: .clicks)
        tap(showButton("After"))
        trigger()
        XCTAssertEqual(["After"], words())
    }

    /// Who wants the tap on a screen that turns out to be hidden.
    private enum Wanted: CaseIterable {
        case byAStudy, byATriggerBeforeTheName, byATriggerAfterTheName
    }

    /// While the project hides screens a tap or a rage click waits as chunks do. One on a screen that turns out to be
    /// hidden goes with what the recording showed of it, also when only the last tap of a rage click was there. The others
    /// are recorded with their own time.
    func test_aTapOnAScreenThatTurnsOutToBeHidden_isNotRecorded() throws {
        for wanted in Wanted.allCases {
            let wants: [String: Any] = wanted == .byAStudy ? ["rec_st": study] : ["rec": true, "rec_a": 60]
            try record(wants.merging(["rec_scr": pinIsHidden]) { own, _ in own })
            nameHome()
            tap(showButton("Open"))
            let tapped = Date().timeIntervalSince1970
            findRageClick("Open fast", since: tapped)
            XCTAssertEqual(0, clicks().count + clicks("rage_click").count, "they wait")
            wait(aMoment)

            // drawn and tapped before the app names it
            tap(showButton("Digit 5"))
            findRageClick("Open and digit 5", since: tapped)
            if wanted == .byATriggerBeforeTheName {
                trigger()
            }
            name("Pin")
            wait(0.3)
            if wanted == .byATriggerAfterTheName {
                trigger()
            }
            wait(aMoment)
            XCTAssertEqual(["Open"], words(), "\(wanted)")
            let rageClicks = clicks("rage_click").map { $0.segmentation["txt"] as? String }
            XCTAssertEqual(["Open fast"], rageClicks, "\(wanted)")
            XCTAssertLessThanOrEqual(clicks().first?.timestamp ?? .infinity, tapped)
            Countly.sharedInstance().halt(true)
        }
    }

    /// A tap on a hidden screen is no event.
    func test_aTapOnAHiddenScreen_isNotRecorded() throws {
        try record(["rec_st": study, "rec_scr": pinIsHidden])
        name("Pin")
        tap(showButton("Digit 5"))
        nameHome()
        tap(showButton("Open"))
        wait(aMoment)
        XCTAssertEqual(["Open"], words())
    }

    /// A tap on something masked or blocked, or on the keyboard, is no event.
    func test_aTapOnSomethingHidden_isNotRecorded() throws {
        try record(["rec_st": study])
        let key = showButton("5")
        let marks = CountlySessionReplay.sharedInstance()
        marks.maskView(key)
        tap(key)
        marks.unmaskView(key)
        marks.blockView(key)
        tap(key)
        marks.unblockView(key)
        let marker = CountlySessionReplayMarkerView(frame: key.frame)
        window.addSubview(marker)
        tap(key)
        marker.removeFromSuperview()

        let keyboard = KeyboardWindow(frame: window.bounds)
        let letter = UIButton(frame: key.frame)
        keyboard.addSubview(letter)
        keyboard.isHidden = false
        tap(letter)
        keyboard.isHidden = true
        XCTAssertEqual(0, clicks().count)

        tap(key)
        XCTAssertEqual(["5"], words(), "nothing hides it now")
    }

    /// Settings that hide more drop the taps kept with what was read without them.
    func test_settingsThatHideMore_dropTheKeptTaps() throws {
        let config = try record(["rec": true, "rec_a": 60])
        tap(showButton("Order 12500"))
        applyBehaviorSettings(["rec": true, "rec_a": 60, "rec_mask": "strict"], config: config)
        trigger()
        XCTAssertEqual(0, clicks().count)

        tap(showButton("Order 12500"))
        XCTAssertEqual([nil], words(), "one without words")
    }

    /// While the screen can not be read under settings that hide more, a tap has no words of what was read before.
    func test_aScreenThatCanNotBeRead_hasNoWordsOfBefore() throws {
        let config = try record(["rec_st": study])
        let button = showButton("Order 12500")
        tap(button)
        let unreadable = CountlySessionReplayMarkerView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        unreadable.mode = .text
        unreadable.setValue(5, forKey: "text")
        window.addSubview(unreadable)
        applyBehaviorSettings(["rec_st": study, "rec_mask": "strict"], config: config)
        tap(button)
        unreadable.removeFromSuperview()
        XCTAssertEqual(["Order 12500", nil], words())
    }

    /// The marker a SwiftUI modifier lays over its content.
    private func marker(in view: UIView) -> CountlySessionReplayMarkerView? {
        if let marker = view as? CountlySessionReplayMarkerView {
            return marker
        }
        return view.subviews.compactMap { marker(in: $0) }.first
    }

    /// Shows a SwiftUI button whose text the app gives for recordings, and taps it once the text was read.
    private func tapSwiftUIButton(recordedAs text: String, alwaysShown: Bool = false) throws {
        let host = UIHostingController(rootView: SwiftUIButtonFixture(alwaysShown: alwaysShown))
        window.rootViewController = host
        host.view.frame = window.bounds
        let isRead = TestUtils.waitUntil("SwiftUI has laid out its button", timeout: 5) {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            CATransaction.flush()
            readScreen()
            return "\(recorder?.value(forKey: "lastScene") ?? "")".contains(text)
        }
        XCTAssertTrue(isRead)
        tap(try XCTUnwrap(marker(in: host.view)))
    }

    /// A tap on a SwiftUI button has the words the app gives for its text, as nothing else tells them.
    func test_aSwiftUIButton_hasTheWordsTheAppGives() throws {
        try record(["rec_st": study])
        try tapSwiftUIButton(recordedAs: "Pay now")
        XCTAssertEqual(["Pay now"], words())
    }

    /// Settings that name no masking level show the words of a tap, but for what is sensitive in them.
    func test_withoutAMaskingLevel_aTapHasItsWords() throws {
        let config = try record(["rec_st": study])
        applyBehaviorSettings(["rec_st": study], config: config)
        tap(showButton("Pay now"))
        tap(showButton("Write to jane@example.com"))
        XCTAssertEqual(["Pay now", "Write to [email]"], words())
    }

    /// Where every text is hidden a tap has only the words the app shows: those of a view it marks, and of a SwiftUI
    /// text it gives as always shown.
    func test_whereEveryTextIsHidden_aTapHasOnlyTheWordsTheAppShows() throws {
        try record(["rec_st": study, "rec_mask": "strict"])
        let button = showButton("Sign out")
        tap(button)
        CountlySessionReplay.sharedInstance().showView(button)
        readScreen()
        tap(button)
        button.removeFromSuperview()
        XCTAssertEqual([nil, "Sign out"], words())

        try tapSwiftUIButton(recordedAs: "*** ***")
        try tapSwiftUIButton(recordedAs: "Pay now", alwaysShown: true)
        XCTAssertEqual([nil, "Sign out", nil, "Pay now"], words())
    }
}

/// A SwiftUI screen with a button, whose text the app gives for recordings.
private struct SwiftUIButtonFixture: View {
    let alwaysShown: Bool

    /// The screen.
    var body: some View {
        Button(action: {}, label: { Text("Pay now").countlyText("Pay now", alwaysShown: alwaysShown) })
    }
}
#endif
