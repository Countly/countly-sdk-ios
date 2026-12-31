//
//  CountlySessionReplayClickWordsTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// The words a recorder finds on a tapped view: what the scene it read last shows there, and never more.
final class CountlySessionReplayClickWordsTests: CountlySessionReplayTestCase {

    private func label(_ text: String, top: CGFloat = 0) -> UILabel {
        let label = UILabel(frame: CGRect(x: 0, y: top, width: 300, height: 30))
        label.text = text
        return label
    }

    /// Views on a view without a look of its own, one below the other.
    private func holder<Holder: UIView>(_ holder: Holder, of views: [UIView]) -> Holder {
        holder.frame = CGRect(x: 20, y: 100, width: 350, height: 300)
        for (index, view) in views.enumerated() {
            view.frame = CGRect(x: 0, y: index * 50, width: 300, height: 30)
            holder.addSubview(view)
        }
        return holder
    }

    /// A card with a title, an address, a masked text, a blocked one, and a field with a typed text.
    private func card() -> UIView {
        let masked = label("Secret")
        let blocked = label("Blocked")
        let typed = UITextField()
        typed.text = "Typed"
        CountlySessionReplayRecorder.setView(masked, masked: true)
        CountlySessionReplayRecorder.setView(blocked, blocked: true)
        return holder(UIView(), of: [label("Order shipped"), label("jane@example.com"), masked, blocked, typed])
    }

    /// The words are the texts of a card that takes taps, in their order and each as the recording shows it under the
    /// masking level.
    func test_theWords_areWhatTheRecordingShows() throws {
        let card = card()
        card.addGestureRecognizer(UITapGestureRecognizer())
        let recorder = try read([card]).recorder
        XCTAssertEqual("Order shipped jane@example.com ****** *****", recorder.words(on: card, at: .zero))
        XCTAssertNil(recorder.words(on: card.subviews[4], at: .zero), "what is typed is only placeholders")

        let levels: [CLYSRHides: String] = [
            .sensitive: "Order shipped [email] ****** *****", .part: "Orde* ******* [email] ****** *****"
        ]
        for (level, words) in levels {
            recorder.hidesEverywhere = level
            _ = recorder.captureFrame(true, timestamp: 2000)
            XCTAssertEqual(words, recorder.words(on: card, at: .zero))
        }

        recorder.hidesEverywhere = .text
        _ = recorder.captureFrame(true, timestamp: 3000)
        XCTAssertNil(recorder.words(on: card, at: .zero), "only placeholders")
    }

    /// The words come from the scene read last, also when the view shows other ones by now.
    func test_theWords_areNotReadFromTheView() throws {
        let shown = label(" Pay\n  now ")
        let recorder = try read([shown]).recorder
        shown.text = "Paid"
        XCTAssertEqual("Pay now", recorder.words(on: shown, at: middle(of: shown)))
        XCTAssertNil(recorder.words(on: label("New"), at: middle(of: shown)), "a view the recording does not have")
        XCTAssertNil(recorder.words(on: nil, at: middle(of: shown)), "a view that is gone")
    }

    /// At most 64 characters, and no half one at the end.
    func test_longWords_areCut() throws {
        let long = String(repeating: "a", count: 63)
        for (text, words) in [(long + "\u{1F600} and more", long), (long + "bcd", long + "b"), (long + " b", long)] {
            let shown = label(text)
            let recorder = try read([shown]).recorder
            XCTAssertEqual(words, recorder.words(on: shown, at: middle(of: shown)))
        }
    }

    /// A tap on a background has the words of the text under the finger, which takes no touches itself, and none beside
    /// it. What scrolls, the view of a view controller and what takes up half of the window are backgrounds, also when
    /// they take taps to close the keyboard.
    func test_aBackground_hasOnlyTheWordsUnderTheFinger() throws {
        let page = UIViewController()
        let half = UIView()
        let backgrounds: [UIView] = [UIView(), UIScrollView(), page.view, half]
        for background in backgrounds {
            let details = label("Details")
            _ = holder(background, of: [label("Order shipped"), details])
            half.frame = CGRect(x: 0, y: 100, width: 390, height: 422)
            if background !== backgrounds[0] {
                background.addGestureRecognizer(UITapGestureRecognizer())
            }
            let recorder = try read([background]).recorder
            let name = "\(type(of: background))"
            XCTAssertEqual("Details", recorder.words(on: background, at: middle(of: details)), name)
            XCTAssertNil(recorder.words(on: background, at: CGPoint(x: 350, y: 350)), name)
        }
        withExtendedLifetime(page) {}
    }

    /// What covers a text is what is tapped, not the text.
    func test_aTextThatIsCovered_isNotTheOneTapped() throws {
        let cover = UIView()
        cover.backgroundColor = .red
        let background = holder(UIView(), of: [label("Order shipped"), cover])
        cover.frame = background.subviews[0].frame
        let recorder = try read([background]).recorder
        XCTAssertNil(recorder.words(on: background, at: middle(of: cover)))
        cover.backgroundColor = nil
        _ = recorder.captureFrame(true, timestamp: 2000)
        XCTAssertEqual("Order shipped", recorder.words(on: background, at: middle(of: cover)), "a cover nobody sees")
    }

    /// A row, a control and a button of React Native, which has no controls, have all the words in them.
    func test_whatIsTappedAsOne_hasAllWordsInIt() throws {
        let row = UITableViewCell(style: .default, reuseIdentifier: nil)
        row.frame = CGRect(x: 0, y: 0, width: 390, height: 80)
        row.contentView.addSubview(label("Order 12"))
        row.contentView.addSubview(label("Shipped", top: 40))
        let control = holder(UIControl(), of: [label("Add"), label("to cart")])
        let pressable = holder(UIView(), of: [label("Continue"), label("to payment")])
        pressable.isAccessibilityElement = true
        let empty = UITextField(frame: CGRect(x: 0, y: 500, width: 300, height: 40))
        empty.placeholder = "Email"

        let recorder = try read([row, control, pressable, empty]).recorder
        XCTAssertEqual("Order 12 Shipped", recorder.words(on: row, at: .zero))
        XCTAssertEqual("Add to cart", recorder.words(on: control, at: .zero))
        XCTAssertEqual("Continue to payment", recorder.words(on: pressable, at: .zero))
        XCTAssertEqual("Email", recorder.words(on: empty, at: .zero))
    }

    /// A SwiftUI screen is one view, so a tap on it has only the words the app gives for the text under the finger.
    func test_aSwiftUIScreen_hasOnlyTheWordsTheAppGives() throws {
        let given = CountlySessionReplayMarkerView(frame: CGRect(x: 100, y: 100, width: 100, height: 30))
        given.mode = .text
        given.text = "Pay now"
        let recorder = try readHosted([given]).recorder
        let screen = try XCTUnwrap(given.superview)
        XCTAssertEqual("Pay now", recorder.words(on: screen, at: CGPoint(x: 150, y: 115)))
        XCTAssertNil(recorder.words(on: screen, at: CGPoint(x: 150, y: 300)))
    }

    /// On iOS 17 SwiftUI hands a touch to the view it draws a text into, and the words the app gives are beside it.
    func test_aSwiftUITextThatTakesTheTouch_hasTheWordsTheAppGives() throws {
        let drawn = FakeTextView(frame: CGRect(x: 100, y: 100, width: 100, height: 30))
        let given = CountlySessionReplayMarkerView(frame: drawn.frame)
        given.mode = .text
        given.text = "Pay now"
        let recorder = try readHosted([drawn, given]).recorder
        XCTAssertEqual("Pay now", recorder.words(on: drawn, at: CGPoint(x: 150, y: 115)))
        XCTAssertNil(recorder.words(on: drawn, at: CGPoint(x: 150, y: 300)))
    }
}
#endif
