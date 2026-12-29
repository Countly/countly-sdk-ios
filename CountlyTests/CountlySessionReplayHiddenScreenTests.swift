//
//  CountlySessionReplayHiddenScreenTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// The screens a project hides more of.
final class CountlySessionReplayHiddenScreenTests: CountlySessionReplayTestCase {

    private let rules: [[String: Any]] = [
        ["v": "Account*", "m": "text"], ["v": "AccountCard", "m": "all"], ["v": "Pin", "m": "a level to come"]
    ]
    private var replay: CountlySessionReplayInternal { CountlySessionReplayInternal.sharedInstance() }
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    private let label = UILabel(frame: CGRect(x: 20, y: 100, width: 300, height: 40))

    /// Shows a text on a screen and records it, under rules or none.
    private func start(_ text: String, on screen: String, rules: [[String: Any]]?) throws -> CountlyConfig {
        label.text = text
        window.addSubview(label)
        window.isHidden = false
        var settings: [String: Any] = ["rec_st": studyAnswer(collectsInteractions: true)]
        settings["rec_scr"] = rules
        let config = startRecording(settings)
        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.viewTracking)
        name(screen)
        let recorder = try XCTUnwrap(replay.value(forKey: "recorder") as? CountlySessionReplayRecorder)
        recorder.windowsOverride = [window]
        replay.perform(NSSelectorFromString("beginChunk"))
        return config
    }

    override func tearDown() {
        window.isHidden = true
        super.tearDown()
    }

    /// The app names the screen shown.
    private func name(_ screen: String) {
        Countly.sharedInstance().views().startAutoStoppedView(screen)
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// Everything recorded that is not sent yet: the chunks kept, those that wait to be sent, and the current one.
    private func recorded() -> String {
        ["buffer", "waiting", "currentChunk"].map { "\(replay.value(forKey: $0) ?? "")" }.joined()
    }

    func test_control_aScreenNoRuleNames_isRecordedAsItIs() throws {
        _ = try start("Welcome home", on: "Home", rules: rules)
        // the screen had no name when recording started, which hides its texts for a moment
        wait(1.5)
        XCTAssertTrue(recorded().contains("Welcome home"))
    }

    func test_aScreenThatIsNotRecorded_leavesNothingOfWhatItShows_alsoWhenItWasDrawnBeforeItsName() throws {
        _ = try start("Welcome home", on: "Home", rules: rules)
        // shown a moment after recording started, and long enough before the hidden screen to stay
        wait(3)
        label.text = "Card 4242"
        wait(0.5)
        XCTAssertTrue(recorded().contains("4242"), "drawn under the name of the screen before")

        name("Pin")
        wait(0.6)
        XCTAssertFalse(recorded().contains("4242"))
        XCTAssertTrue(recorded().contains("Welcome home"), "what came before stays")
        XCTAssertTrue(recorded().contains("2048"), "a box in its place")

        label.text = "Back home"
        name("Home")
        wait(0.5)
        XCTAssertFalse(recorded().contains("Back home"), "the screen left behind can still be there")
        wait(1.2)
        XCTAssertTrue(recorded().contains("Back home"))
    }

    func test_aScreenWithHiddenTexts_keepsItsLayout() throws {
        _ = try start("Order 12500", on: "AccountOrders", rules: rules)
        wait(0.4)
        XCTAssertFalse(recorded().contains("12500"))
        XCTAssertTrue(recorded().contains("***** *****"))
        XCTAssertFalse(recorded().contains("2048"))
    }

    func test_rulesThatArriveLater_dropWhatWasReadBefore() throws {
        let config = try start("Order 12500", on: "AccountOrders", rules: nil)
        wait(0.4)
        XCTAssertTrue(recorded().contains("12500"))
        let study = studyAnswer(collectsInteractions: true)
        applyBehaviorSettings(["rec_mask": "inputs", "rec_st": study, "rec_scr": rules], config: config)
        wait(0.4)
        XCTAssertFalse(recorded().contains("12500"))
    }

    /// The masking levels the open recordings tell the server, each with the seconds before a trigger and when the
    /// server gave them: the triggered one, then the one of the study.
    private func toldSettings() -> [String] {
        let triggered = (replay.value(forKey: "triggeredRecordings") as? [NSDictionary])?.first
        let study = replay.value(forKey: "studyRecording") as? NSDictionary
        return [triggered, study].map { recording -> String in
            let told = recording?["settings"] as? [String: Any]
            let values = told?["values"] as? [String: Any]
            return "\(values?["rec_mask"] ?? "") \(values?["rec_w"] ?? "") \(told?["at"] ?? "")"
        }
    }

    /// A recording tells the settings it started with, and those that hide more once they do, as what it held until
    /// then is dropped.
    func test_aRecording_tellsTheSettingsOfItsStart_andThoseThatHideMore() throws {
        let config = try start("Order 12500", on: "Home", rules: nil)
        XCTAssertNotNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "reason"))
        XCTAssertEqual(toldSettings(), ["inputs 40 1", "inputs 40 1"])

        let steps = [
            ("inputs", 20, "inputs 40 1"), ("sensitive", 30, "sensitive 30 2"), ("inputs", 20, "sensitive 30 2")
        ]
        for (level, window, told) in steps {
            let study = studyAnswer(collectsInteractions: true)
            applyBehaviorSettings(["rec": true, "rec_mask": level, "rec_w": window, "rec_st": study], config: config)
            wait(0.4)
            XCTAssertEqual(toldSettings(), [told, told], "the settings are \(level) and \(window)")
        }
    }

    func test_rulesNameScreens_asTheServerAndThePlayerReadThem() throws {
        let url = try XCTUnwrap(Bundle(for: type(of: self)).url(forResource: "screen-names", withExtension: "json"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let screens = try XCTUnwrap(file["screens"] as? [[String: Any]])
        XCTAssertFalse(screens.isEmpty)
        for screen in screens {
            let pattern = try XCTUnwrap(screen["pattern"] as? String)
            let name = try XCTUnwrap(screen["name"] as? String)
            let isNamed = CountlySessionReplayInternal.isScreenNamed(name, inPattern: pattern)
            XCTAssertEqual(isNamed, screen["holds"] as? Bool, "\(pattern) and \(name)")
        }
    }

    /// A screen another one can be put over without UIKit's presentation, which needs a running app.
    private final class Screen: UIViewController {
        var over: UIViewController?
        override var presentedViewController: UIViewController? { over }
    }

    func test_aScreenThatIsNotRecorded_staysHiddenUnderASheetWithANameOfItsOwn() throws {
        let card = Screen()
        let sheet = UIViewController()
        window.rootViewController = card
        window.isHidden = false
        window.addSubview(card.view)
        XCTAssertNotNil(card.view.window)
        _ = try start("Card 4242", on: "Pin", rules: rules)
        wait(0.4)
        XCTAssertFalse(recorded().contains("4242"))

        // named a moment before it comes up
        name("Terms")
        wait(0.4)
        card.over = sheet
        window.addSubview(sheet.view)
        wait(1.5)
        XCTAssertFalse(recorded().contains("4242"), "the sheet's name is not the name of what is under it")

        card.over = nil
        sheet.view.removeFromSuperview()
        wait(1.5)
        XCTAssertFalse(recorded().contains("4242"), "no new name is given when the sheet goes")

        name("Home")
        label.text = "Welcome home"
        wait(1.5)
        XCTAssertTrue(recorded().contains("Welcome home"))
    }

    func test_aName_hidesItsScreenWithoutTheConsentForViews() throws {
        _ = try start("Card 4242", on: "Home", rules: rules)
        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.viewTracking)
        name("Pin")
        wait(0.4)
        XCTAssertFalse(recorded().contains("4242"))
    }

    func test_whatIsNoRule_isLeftOut_andAScreenWithoutANameHidesItsTexts() {
        let sent: [Any] = [5, [:], ["v": 7], ["v": ""], ["v": "Home"]]
        let read = CountlySessionReplayInternal.hiddenScreens(of: sent) ?? []
        XCTAssertEqual(read.count, 1)
        XCTAssertEqual(CountlySessionReplayInternal.hiddenScreens(of: "Home")?.count, 0)
        XCTAssertEqual(CountlySessionReplayInternal.rules(read, hideOnScreenNamed: ["Home"]), .all)
        XCTAssertEqual(CountlySessionReplayInternal.rules(read, hideOnScreenNamed: []), .text)
        XCTAssertEqual(CountlySessionReplayInternal.rules([], hideOnScreenNamed: []), .nothing)
        XCTAssertFalse(CountlySessionReplayInternal.rules([], hideAsMuchAs: read))
    }
}
#endif
