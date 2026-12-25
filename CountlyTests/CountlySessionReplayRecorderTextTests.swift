//
//  CountlySessionReplayRecorderTextTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// How the recorder reads texts and fields.
final class CountlySessionReplayRecorderTextTests: CountlySessionReplayTestCase {

    func test_recorder_aTextIsInTheMiddleOfItsLabelWithTheLinesAsFarApartAsDrawn() throws {
        let font = UIFont.systemFont(ofSize: 15)
        let plain = UILabel(frame: CGRect(x: 10, y: 10, width: 300, height: 58))
        plain.font = font
        plain.text = "One line"
        let painted = UILabel(frame: CGRect(x: 10, y: 100, width: 300, height: 58))
        painted.font = font
        painted.text = "One line"
        painted.backgroundColor = UIColor(red: 1, green: 1, blue: 1, alpha: 1)
        let spaced = UILabel(frame: CGRect(x: 10, y: 200, width: 300, height: 100))
        spaced.numberOfLines = 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 30
        spaced.attributedText = NSAttributedString(string: "One\nTwo\nThree",
            attributes: [.font: font, .paragraphStyle: paragraph])

        let read = try read([plain, painted, spaced])

        XCTAssertEqual(box(node(of: plain, read)), [10, 30, 300, 18])
        XCTAssertEqual(node(of: painted, read)?[2] as? Int, 0)
        XCTAssertEqual(box(node(of: painted, read)), [10, 100, 300, 58])
        let inside = nodes(read.frame, kind: 1).first { $0[1] as? Int == read.recorder.nodeID(for: painted) }
        XCTAssertEqual(box(inside), [0, 20, 300, 18])
        XCTAssertEqual(inside?[8] as? String, "One line")
        XCTAssertEqual(box(node(of: spaced, read)), [10, 205, 300, 90])
        XCTAssertEqual((node(of: spaced, read)?[7] as? [String])?[10], "30px")
    }

    func test_recorder_aLabelThatPlacesItsTextIsReadWhereItDrawsIt() throws {
        final class Bubble: UILabel {
            override func drawText(in rect: CGRect) {
                super.drawText(in: rect.inset(by: UIEdgeInsets(top: 8, left: 24, bottom: 8, right: 10)))
            }
        }
        let bubble = Bubble(frame: CGRect(x: 10, y: 10, width: 200, height: 36))
        bubble.font = .systemFont(ofSize: 17)
        bubble.text = "Hello there"

        let read = try read([bubble])

        let place = try XCTUnwrap(box(node(of: bubble, read)))
        XCTAssertEqual(Double(place[0]), 34, accuracy: 3)
        XCTAssertEqual(Double(place[1]), 18, accuracy: 3)
        XCTAssertEqual(Double(place[2]), Double(bubble.intrinsicContentSize.width), accuracy: 5)
        XCTAssertEqual(Double(place[3]), 20, accuracy: 1)

        bubble.attributedText = NSAttributedString(string: "Small and red", attributes: [
            .font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        ])
        let styled = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        let style = node(of: bubble, (read.recorder, styled))?[7] as? [String]
        XCTAssertEqual(style?[4], "12px")
        XCTAssertEqual(style?[1], "rgb(255, 0, 0)")
    }

    func test_recorder_aLabelLowerThanItsLineKeepsItsLettersInTheMiddle() throws {
        let low = UILabel(frame: CGRect(x: 10, y: 10, width: 300, height: 21))
        low.font = .systemFont(ofSize: 27)
        low.text = "3 hours ago"

        XCTAssertEqual((node(of: low, try read([low]))?[7] as? [String])?[10], "21px")
    }

    func test_recorder_aTextInNoColorIsNotRead() throws {
        let hidden = UILabel(frame: CGRect(x: 10, y: 10, width: 100, height: 20))
        hidden.text = "Back"
        hidden.textColor = .clear

        let read = try read([hidden])

        XCTAssertFalse("\(read.frame)".contains("Back"))
    }

    func test_recorder_anItalicTextIsItalic() throws {
        let label = UILabel(frame: CGRect(x: 10, y: 10, width: 300, height: 20))
        label.font = .italicSystemFont(ofSize: 15)
        label.text = "Note"
        let plain = UILabel(frame: CGRect(x: 10, y: 40, width: 300, height: 20))
        plain.text = "Note"

        let read = try read([label, plain])

        XCTAssertEqual((node(of: label, read)?[7] as? [String])?.last, "italic")
        XCTAssertEqual((node(of: plain, read)?[7] as? [String])?.count, 11)
    }

    func test_recorder_theTextOfATextViewIsInsideItsMarginsAndCutWhereItIsScrolled() throws {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let font = UIFont.systemFont(ofSize: 15)
        let still = UITextView(frame: CGRect(x: 10, y: 10, width: 300, height: 100))
        still.isEditable = false
        still.isScrollEnabled = false
        still.backgroundColor = .clear
        still.attributedText = NSAttributedString(string: "A comment",
            attributes: [.font: font, .paragraphStyle: paragraph])
        let long = UITextView(frame: CGRect(x: 10, y: 200, width: 300, height: 100))
        long.isEditable = false
        long.text = Array(repeating: "A line", count: 40).joined(separator: "\n")
        long.layoutIfNeeded()
        long.contentOffset = CGPoint(x: 0, y: 50)

        let read = try read([still, long])

        XCTAssertEqual(box(node(of: still, read)), [15, 18, 290, 84])
        let height = pixels((node(of: still, read)?[7] as? [String])?[10])
        XCTAssertEqual(height, Double(font.lineHeight) + 4, accuracy: 0.1)

        let style = UIFont.preferredFont(forTextStyle: .subheadline)
        still.attributedText = NSAttributedString(string: "A comment", attributes: [.font: style])
        let restyled = (read.recorder, try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000)))
        let styled = pixels((node(of: still, restyled)?[7] as? [String])?[10])
        XCTAssertEqual(styled, Double(style.lineHeight + style.leading), accuracy: 0.1)
        XCTAssertEqual(box(node(of: long, read)), [10, 200, 300, 100])
        let inside = nodes(read.frame, kind: 1).first { $0[1] as? Int == read.recorder.nodeID(for: long) }
        XCTAssertEqual(inside?[4] as? Int, -42)
        XCTAssertGreaterThan(inside?[6] as? Int ?? 0, 300)
    }

    func test_recorder_theHintOfATextViewIsReadUntilSomethingIsTyped() throws {
        let input = UITextView(frame: CGRect(x: 10, y: 10, width: 200, height: 40))
        let hint = UILabel(frame: CGRect(x: 5, y: 8, width: 100, height: 20))
        hint.text = "Message"
        input.addSubview(hint)

        let read = try read([input])
        XCTAssertEqual(nodes(read.frame, kind: 1).map { $0[8] as? String }, ["Message"])
        XCTAssertEqual((node(of: input, read)?[7] as? [String])?[2], "none")

        input.text = "typed"
        let typed = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        XCTAssertEqual(nodes(typed, kind: 1).count, 0)
        XCTAssertFalse("\(typed)".contains("typed"))
    }

    func test_recorder_aScreenThatStartsOnTheRightIsReadFromTheRight() throws {
        let label = UILabel(frame: CGRect(x: 10, y: 10, width: 300, height: 20))
        label.text = "Text"
        let left = UILabel(frame: CGRect(x: 10, y: 40, width: 300, height: 20))
        left.text = "Text"
        left.textAlignment = .left
        let arabic = UILabel(frame: CGRect(x: 10, y: 70, width: 300, height: 20))
        arabic.text = "\u{0645}\u{0631}\u{062D}\u{0628}\u{0627} 2"
        let field = UITextField(frame: CGRect(x: 10, y: 100, width: 300, height: 30))
        field.placeholder = "Hint"
        let segments = UISegmentedControl(items: ["One", "Two", "Three"])
        segments.frame = CGRect(x: 10, y: 140, width: 300, height: 32)
        segments.selectedSegmentIndex = 0
        let bar = UIProgressView(frame: CGRect(x: 10, y: 200, width: 200, height: 4))
        bar.progress = 0.25
        let views: [UIView] = [label, left, arabic, field, segments, bar]
        views.forEach { $0.semanticContentAttribute = .forceRightToLeft }

        let read = try read(views)
        let style = { (view: UIView) in self.node(of: view, read)?[7] as? [String] }

        XCTAssertEqual(style(label)?[7], "right")
        XCTAssertEqual(style(label)?.count, 11, "a text of Latin letters still runs from left to right")
        XCTAssertEqual(style(left)?[7], "left", "an alignment the app chose stays")
        XCTAssertEqual(style(arabic)?[7], "right")
        XCTAssertEqual(style(arabic)?.last, "rtl")
        XCTAssertEqual(style(field)?[7], "right")
        let inside = { (view: UIView) in
            (read.frame[4] as? [[Any]])?.first { $0[1] as? Int == read.recorder.nodeID(for: view) }
        }
        XCTAssertEqual(box(inside(segments))?[0], 202)
        XCTAssertEqual(box(inside(bar))?[0], 150)
    }

    func test_recorder_neverReadsWhatWasTyped() throws {
        let screen = CountlySessionReplayTestScreen.make()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let fieldNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.field)))
        XCTAssertEqual(fieldNode[2] as? Int, 3)
        XCTAssertEqual(fieldNode[8] as? String, "*********", "only the length of the typed text")
        XCTAssertEqual((fieldNode[9] as? Int ?? 0) & 2, 2, "marked as masked")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("4111"))
    }

    func test_recorder_aSecretFieldNeverTellsHowLongItIs() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        func makeField(_ top: CGFloat, _ text: String, _ configure: (UITextField) -> Void = { _ in }) -> UITextField {
            let field = UITextField(frame: CGRect(x: 20, y: top, width: 300, height: 40))
            field.text = text
            configure(field)
            window.addSubview(field)
            return field
        }
        let short = makeField(100, "pw") { $0.isSecureTextEntry = true }
        let long = makeField(150, "a much longer password 1234567890") { $0.isSecureTextEntry = true }
        let shownCode = makeField(200, "123456") { $0.textContentType = .oneTimeCode }
        let shownPassword = makeField(250, "correct horse battery staple") { $0.textContentType = .newPassword }
        let plain = makeField(300, "4111 1111")
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let secret = String(repeating: "*", count: 8)
        for field in [short, long, shownCode, shownPassword] {
            XCTAssertEqual(node(frame, id: recorder.nodeID(for: field))?[8] as? String, secret)
        }
        let plainNode = node(frame, id: recorder.nodeID(for: plain))
        XCTAssertEqual(plainNode?[8] as? String, "*********", "an ordinary field keeps the length")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        let json = String(decoding: data, as: UTF8.self)
        for typed in ["pw", "longer", "correct", "123456", "4111"] {
            XCTAssertFalse(json.contains(typed), typed)
        }
    }

    func test_recorder_aFieldKeepsTheViewsBesideItsTextAndHidesWhatTheySay() throws {
        let field = UITextField(frame: CGRect(x: 10, y: 10, width: 300, height: 40))
        field.text = "typed"
        let code = UILabel(frame: CGRect(x: 0, y: 0, width: 50, height: 40))
        code.text = "+90"
        field.leftView = code
        field.leftViewMode = .always

        let read = try read([field])

        let node = try XCTUnwrap(node(of: field, read))
        XCTAssertEqual(node[8] as? String, "*****")
        let start = Int(field.textRect(forBounds: field.bounds).minX.rounded())
        XCTAssertGreaterThan(start, 0)
        XCTAssertEqual((node[7] as? [String])?.last, "\(start) 0")
        let inside = nodes(read.frame, kind: 1)
        XCTAssertEqual(inside.map { $0[8] as? String }, ["***"])
        XCTAssertFalse("\(read.frame)".contains("typed"))
    }

    func test_recorder_aFieldSaysWhenItHasNoBorder() throws {
        let plain = UITextField(frame: CGRect(x: 10, y: 10, width: 200, height: 40))
        let framed = UITextField(frame: CGRect(x: 10, y: 60, width: 200, height: 40))
        framed.borderStyle = .roundedRect

        let read = try read([plain, framed])

        XCTAssertEqual((node(of: plain, read)?[7] as? [String])?[2], "none")
        XCTAssertEqual((node(of: framed, read)?[7] as? [String])?[2], "")
    }

    func test_recorder_aPlaceholderHasTheLookTheAppGaveIt() throws {
        let field = UITextField(frame: CGRect(x: 10, y: 10, width: 200, height: 40))
        field.attributedPlaceholder = NSAttributedString(string: "Email", attributes: [
            .foregroundColor: UIColor(red: 1, green: 0, blue: 0, alpha: 1), .font: UIFont.systemFont(ofSize: 12)
        ])

        let read = try read([field])

        XCTAssertEqual((node(of: field, read)?[7] as? [String])?[1], "rgb(255, 0, 0)")
        XCTAssertEqual((node(of: field, read)?[7] as? [String])?[4], "12px")
    }
}
#endif
