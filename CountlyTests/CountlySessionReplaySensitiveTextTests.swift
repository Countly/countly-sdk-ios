//
//  CountlySessionReplaySensitiveTextTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// What reads as an email, a card number, an IBAN or a phone number, in projects that hide it.
final class CountlySessionReplaySensitiveTextTests: CountlySessionReplayTestCase {

    private var replay: CountlySessionReplayInternal { CountlySessionReplayInternal.sharedInstance() }
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

    override func tearDown() {
        window.isHidden = true
        super.tearDown()
    }

    /// The examples every SDK that records shares.
    func test_theSharedExamples() throws {
        struct Example: Decodable { let text: String; let shown: String }
        struct Examples: Decodable { let texts: [Example] }
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "sensitive-texts", withExtension: "json"))
        let examples = try JSONDecoder().decode(Examples.self, from: Data(contentsOf: file)).texts
        XCTAssertGreaterThan(examples.count, 40)
        for example in examples {
            let shown = CountlySessionReplaySensitiveTexts.textHidingSensitive(in: example.text)
            XCTAssertEqual(shown, example.shown, example.text)
        }
    }

    private func node(_ id: Int, _ parent: Int, _ text: String?) -> [Any] {
        [id, parent, 1, 0, 0, 10, 10, [String](), text ?? NSNull(), 0] as [Any]
    }

    /// A row of texts, each this far from the one before.
    private func row(_ texts: [String], gap: Int) -> [[Any]] {
        texts.enumerated().map { [$0 + 1, 0, 1, $0 * (40 + gap), 0, 40, 20, [String](), $1, 0] as [Any] }
    }

    private func textsAfterHiding(_ nodes: [[Any]], typed: String = "", hint: String? = nil) -> [String?] {
        let scene = NSMutableArray(array: nodes)
        let texts = CountlySessionReplaySensitiveTexts()
        texts.begin()
        texts.noteTyped(typed, hint: hint)
        texts.hide(inScene: scene, longestText: 300, showsEnd: false)
        return scene.map { ($0 as? [Any])?[8] as? String }
    }

    func test_aCardInFourBoxes_isHiddenInAllOfThem_andATableIsNot() {
        XCTAssertEqual(textsAfterHiding(row(["Card", "4111", "1111", "1111", "1111"], gap: 30)),
                       ["Card", "[card]", nil, nil, nil])
        XCTAssertEqual(textsAfterHiding(row(["4111", "1111", "1111", "1111"], gap: 90)),
                       ["4111", "1111", "1111", "1111"])
    }

    func test_aCopyOfWhatIsTyped_isHiddenWholeOrInParts_andNoOtherText() {
        let texts = ["Card 4111-1111-111", "1111", "Total 1111", "2026", "411111111112"]
        let card = texts.enumerated().map { node($0 + 1, 0, $1) }
        XCTAssertEqual(textsAfterHiding(card, typed: "41111111111"),
                       ["Card [card]", "[card]", "Total 1111", "2026", "411111111112"])
        let email = [node(1, 0, "Hello Jan!"), node(2, 0, "January")]
        XCTAssertEqual(textsAfterHiding(email, typed: "jan", hint: UITextContentType.emailAddress.rawValue),
                       ["Hello [email]!", "January"])
        XCTAssertEqual(textsAfterHiding([node(1, 0, "Pay 12500 TL")], typed: "12500"), ["Pay 12500 TL"])
    }

    func test_theStartOfANumberThatWasCut_isHidden() throws {
        XCTAssertEqual(textsAfterHiding([node(1, 0, "Card 4111 1111 11…")]), ["Card…"])
        XCTAssertEqual(textsAfterHiding([node(1, 0, "Order 12…")]), ["Order 12…"])
        let long = String((String(repeating: "abcd ", count: 57) + " 4111 1111 1111 1111").prefix(300))
        let shown = try XCTUnwrap(textsAfterHiding([node(1, 0, long)])[0])
        XCTAssertFalse(shown.contains("4111"))
        XCTAssertGreaterThan(shown.count, 200)
    }

    private func button(_ title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.frame = CGRect(x: 20, y: 200, width: 300, height: 44)
        button.setTitle(title, for: .normal)
        return button
    }

    /// What is recorded of a screen.
    private struct Recorded {
        let config: CountlyConfig
        let shown: String
    }

    private func record(_ settings: [String: Any]) throws -> Recorded {
        let label = UILabel(frame: CGRect(x: 20, y: 100, width: 350, height: 40))
        label.text = "Order 12500 was sent to jane@example.com"
        let field = UITextField(frame: CGRect(x: 20, y: 150, width: 300, height: 40))
        field.placeholder = "you@example.com"
        let call = button("Call 0532 123 45 67")
        let card = UIView(frame: CGRect(x: 20, y: 260, width: 350, height: 44))
        for (index, part) in ["4111", "1111", "1111", "1111"].enumerated() {
            let box = UILabel(frame: CGRect(x: 82 * index, y: 0, width: 72, height: 44))
            box.text = part
            box.textAlignment = .center
            card.addSubview(box)
        }
        [label, field, call, card].forEach(window.addSubview)
        window.isHidden = false
        window.layoutIfNeeded()
        let study: [String: Any] = ["rec_st": studyAnswer(collectsInteractions: true)]
        let config = startRecording(settings.merging(study) { own, _ in own })
        Countly.sharedInstance().views().startAutoStoppedView("OrderDone")
        let recorder = try XCTUnwrap(replay.value(forKey: "recorder") as? CountlySessionReplayRecorder)
        recorder.windowsOverride = [window]
        replay.perform(NSSelectorFromString("beginChunk"))
        let chunk = try XCTUnwrap(replay.value(forKey: "currentChunk") as? [String: Any])
        return Recorded(config: config, shown: "\(chunk["frames"] ?? "")")
    }

    func test_control_withoutTheSetting_textsAreRecordedAsTheyAre() throws {
        let screen = try record([:])
        XCTAssertTrue(screen.shown.contains("jane@example.com"))
        XCTAssertTrue(screen.shown.contains("Call 0532 123 45 67"))
    }

    func test_aScreen_showsOnlyWhatItWas() throws {
        let screen = try record(["rec_mask": "sensitive"])
        XCTAssertTrue(screen.shown.contains("Order 12500 was sent to [email]"), screen.shown)
        XCTAssertTrue(screen.shown.contains("Call [phone]"))
        XCTAssertTrue(screen.shown.contains("[card]"))
        XCTAssertFalse(screen.shown.contains("1111"), screen.shown)
        XCTAssertFalse(screen.shown.contains("@example"))
    }

    func test_aRuleOfTheScreen_hidesTheSame() throws {
        let screen = try record(["rec_scr": [["v": "Order*", "m": "sensitive"]]])
        XCTAssertTrue(screen.shown.contains("Order 12500 was sent to [email]"), screen.shown)
        XCTAssertFalse(screen.shown.contains("@example"))
    }

    func test_aSettingThatArrivesLater_dropsWhatWasReadBefore() throws {
        let screen = try record([:])
        applyBehaviorSettings(["rec_mask": "sensitive", "rec_st": studyAnswer(collectsInteractions: true)],
                              config: screen.config)
        let kept = ["buffer", "waiting", "currentChunk"].map { "\(replay.value(forKey: $0) ?? "")" }.joined()
        XCTAssertFalse(kept.contains("@example"))
        XCTAssertTrue(kept.contains("[email]"))
    }

    /// Settings that name no masking level hide only what is sensitive.
    func test_settingsWithoutAMaskingLevel_hideOnlyWhatIsSensitive() throws {
        let screen = try record([:])
        applyBehaviorSettings(["rec_st": studyAnswer(collectsInteractions: true)], config: screen.config)
        let recorder = try XCTUnwrap(replay.value(forKey: "recorder") as? CountlySessionReplayRecorder)
        let shown = "\(recorder.captureFrame(true, timestamp: 1) ?? [])"
        XCTAssertTrue(shown.contains("Order 12500 was sent to [email]"), shown)
        XCTAssertTrue(shown.contains("Call [phone]"), shown)
        XCTAssertFalse(shown.contains("1111") || shown.contains("@example"), shown)
    }

    /// At the level that hides every text, that of a view the app shows is not hidden.
    func test_theStrictLevel_hidesEveryTextButWhatTheAppShows() throws {
        _ = try record(["rec_mask": "strict"])
        let recorder = try XCTUnwrap(replay.value(forKey: "recorder") as? CountlySessionReplayRecorder)
        let read = { "\(recorder.captureFrame(true, timestamp: 1) ?? [])" }
        let hidden = read()
        XCTAssertTrue(hidden.contains("***** ***** *** **** **"), hidden)
        for text in ["Order", "Call", "4111", "you@example"] {
            XCTAssertFalse(hidden.contains(text), "\(text): \(hidden)")
        }

        CountlySessionReplay.sharedInstance().showView(try XCTUnwrap(window.subviews.first))
        let shown = read()
        XCTAssertTrue(shown.contains("Order 12500 was sent to [email]"), shown)
        XCTAssertFalse(shown.contains("Call"), shown)
    }

    private func label(_ text: String, _ top: CGFloat) -> UILabel {
        let label = UILabel(frame: CGRect(x: 0, y: top, width: 350, height: 30))
        label.text = text
        return label
    }

    /// Where every text is masked, a marked view shows its texts, but nothing a mask, a rule or the person typing
    /// hides.
    func test_aMarkedView_isShownWhereEveryTextIsMasked() throws {
        let marks = CountlySessionReplay.sharedInstance()
        let prices = UIView(frame: CGRect(x: 20, y: 60, width: 350, height: 300))
        let masked = label("Secret one", 60)
        let typed = UITextField(frame: CGRect(x: 0, y: 90, width: 300, height: 40))
        typed.text = "Typed"
        let buy = button("Buy now")
        let given = CountlySessionReplayMarkerView(frame: CGRect(x: 20, y: 500, width: 200, height: 30))
        given.mode = .text
        given.text = "Given plan"
        given.showsText = true
        let notShown = CountlySessionReplayMarkerView(frame: CGRect(x: 20, y: 540, width: 200, height: 30))
        notShown.mode = .text
        notShown.text = "Given name"
        [label("Our prices", 0), label("Write to jane@example.com", 30), masked, typed, buy].forEach(prices.addSubview)
        let hidden = UIView(frame: CGRect(x: 20, y: 420, width: 350, height: 40))
        let inside = label("Secret two", 0)
        hidden.addSubview(inside)
        [prices, label("Balance 512", 380), hidden, given, notShown].forEach(window.addSubview)
        marks.showView(prices)
        marks.showView(masked)
        marks.maskView(masked)
        marks.showView(inside)
        marks.maskView(hidden)
        window.isHidden = false
        window.layoutIfNeeded()

        startRecording(["rec_mask": "strict"])
        let recorder = try XCTUnwrap(replay.value(forKey: "recorder") as? CountlySessionReplayRecorder)
        recorder.windowsOverride = [window]
        let read = { "\(recorder.captureFrame(true, timestamp: 1) ?? [])" }
        let shown = read()
        for text in ["Our prices", "Write to [email]", "Buy now", "Given plan"] {
            XCTAssertTrue(shown.contains(text), "\(text): \(shown)")
        }
        for text in ["Secret", "Typed", "Balance", "jane", "Given name"] {
            XCTAssertFalse(shown.contains(text), "\(text): \(shown)")
        }

        recorder.hides = .text
        let ruled = read()
        XCTAssertFalse(ruled.contains("prices") || ruled.contains("Given"), ruled)
        recorder.hides = .nothing
        marks.unshowView(prices)
        XCTAssertFalse(read().contains("prices"))
    }

    /// The same for texts of which only a part shows.
    func test_theSharedExamplesOfParts() throws {
        struct Example: Decodable { let text: String; let start: String; let end: String }
        struct Examples: Decodable { let texts: [Example] }
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "partial-texts", withExtension: "json"))
        let examples = try JSONDecoder().decode(Examples.self, from: Data(contentsOf: file)).texts
        XCTAssertGreaterThan(examples.count, 10)
        for example in examples {
            XCTAssertEqual(CountlySessionReplaySensitiveTexts.part(ofText: example.text, fromEnd: false), example.start)
            XCTAssertEqual(CountlySessionReplaySensitiveTexts.part(ofText: example.text, fromEnd: true), example.end)
        }
    }

    /// Only the start or the end of the texts shows, but of what the app marked, what is typed and what a rule hides.
    func test_aPartOfTheTexts_showsWhereTheProjectAsksForIt() throws {
        let marks = CountlySessionReplay.sharedInstance()
        let whole = label("Shown in whole", 180)
        let masked = label("Private words", 210)
        let typed = UITextField(frame: CGRect(x: 0, y: 240, width: 300, height: 30))
        typed.text = "Typed words"
        let empty = UITextField(frame: CGRect(x: 0, y: 270, width: 300, height: 30))
        empty.placeholder = "Search the shop"
        let pay = button("Continue to payment")
        pay.frame.origin.y = 310
        let given = CountlySessionReplayMarkerView(frame: CGRect(x: 0, y: 400, width: 300, height: 30))
        given.mode = .text
        given.text = "Given by the app"
        [label("Your order is on its way", 60), label("Balance 98765", 90), label("Write to jane@example.com", 120),
         whole, masked, typed, empty, pay, given].forEach(window.addSubview)
        marks.showView(whole)
        marks.maskView(masked)
        window.isHidden = false
        window.layoutIfNeeded()

        let study = studyAnswer(collectsInteractions: true)
        let config = startRecording(["rec_mask": "partial", "rec_st": study])
        let recorder = try XCTUnwrap(replay.value(forKey: "recorder") as? CountlySessionReplayRecorder)
        recorder.windowsOverride = [window]
        let read = { "\(recorder.captureFrame(true, timestamp: 1) ?? [])" }
        let shown = read()
        for text in ["Your or*** ** ** *** ***", "Bala*** *****", "Write to [email]", "Shown in whole",
                     "Sear** *** ****", "Conti*** ** *******", "Give* ** *** ***"] {
            XCTAssertTrue(shown.contains(text), "\(text): \(shown)")
        }
        for text in ["98765", "jane", "Private", "Typed"] {
            XCTAssertFalse(shown.contains(text), "\(text): \(shown)")
        }

        applyBehaviorSettings(["rec_mask": "partial", "rec_part": "end", "rec_st": study], config: config)
        let kept = ["buffer", "waiting", "currentChunk"].map { "\(replay.value(forKey: $0) ?? "")" }.joined()
        XCTAssertFalse(kept.contains("Your or"), "what showed before is dropped")
        XCTAssertTrue(kept.contains("**** ***** ** ** its way"))
        recorder.hides = .text
        let ruled = read()
        XCTAssertFalse(ruled.contains("way") || ruled.contains("whole"), ruled)
    }

    func test_whatTheSettingsAskFor() {
        let partial = CountlySessionReplayInternal.resolvedSettings(["rec_mask": "partial"], options: nil, now: 0)
        XCTAssertEqual(partial[kCountlySRSettingMaskTextPart] as? Bool, true)
        XCTAssertEqual(partial[kCountlySRSettingMaskAllText] as? Bool, false)
        let sensitive = CountlySessionReplayInternal.resolvedSettings(["rec_mask": "sensitive"], options: nil, now: 0)
        XCTAssertEqual(sensitive[kCountlySRSettingMaskSensitiveText] as? Bool, true)
        XCTAssertEqual(sensitive[kCountlySRSettingMaskAllText] as? Bool, false)
        let rules = CountlySessionReplayInternal.hiddenScreens(of: [["v": "Help", "m": "sensitive"]])
        XCTAssertEqual(CountlySessionReplayInternal.rules(rules, hideOnScreenNamed: ["Help"]), .sensitive)
        XCTAssertEqual(CountlySessionReplayInternal.rules(rules, hideOnScreenNamed: []), .sensitive,
                       "a screen without a name")
        XCTAssertEqual(CountlySessionReplayInternal.rules(rules, hideOnScreenNamed: ["Home"]), .nothing)
    }
}
#endif
