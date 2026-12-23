//
//  CountlySessionReplayRecorderReactNativeTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// The view of a React Native text: it tells its text, and a view inside it draws the text.
@objc(RCTParagraphComponentView) final class FakeParagraphView: UIView {
    @objc var attributedText: NSAttributedString?
}

/// The view that draws a React Native text, with the space the text keeps around it.
@objc(RCTParagraphTextView) final class FakeParagraphTextView: UIView {
    var padding: CGFloat = 0
    override func draw(_ rect: CGRect) {
        (superview as? FakeParagraphView)?.attributedText?.draw(in: bounds.insetBy(dx: padding, dy: padding))
    }
}

/// A view that is not one of the system's.
final class FakeComponentView: UIView {}

/// How the recorder reads what React Native draws.
final class CountlySessionReplayRecorderReactNativeTests: CountlySessionReplayTestCase {

    private let blue = UIColor(red: 0, green: 0, blue: 1, alpha: 1)

    private func paragraph(_ frame: CGRect, _ text: String, padding: CGFloat = 0,
                           alignment: NSTextAlignment = .natural) -> FakeParagraphView {
        let view = FakeParagraphView(frame: frame)
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        view.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 16, weight: .bold), .foregroundColor: blue, .paragraphStyle: style
        ])
        let drawing = FakeParagraphTextView(frame: view.bounds)
        drawing.isOpaque = false
        drawing.padding = padding
        view.addSubview(drawing)
        drawing.layer.displayIfNeeded()
        return view
    }

    private func style(_ node: [Any]?) -> [String]? { node?[7] as? [String] }

    /// A plain layer in a view with a picture as wide as the view, or made to be stretched.
    private func layer(in view: UIView, stretched: Bool, draw: (CGRect) -> Void) -> CALayer {
        let size = stretched ? CGSize(width: 21, height: 21) : view.bounds.size
        let picture = UIGraphicsImageRenderer(size: size).image { _ in draw(CGRect(origin: .zero, size: size)) }
        let layer = CALayer()
        layer.frame = view.bounds
        layer.contents = picture.cgImage
        layer.contentsScale = picture.scale
        if stretched { layer.contentsCenter = CGRect(x: 10.0 / 21, y: 10.0 / 21, width: 1.0 / 21, height: 1.0 / 21) }
        layer.zPosition = -1023
        view.layer.addSublayer(layer)
        return layer
    }

    func test_recorder_aTextIsReadWithItsLook() throws {
        let text = paragraph(CGRect(x: 20, y: 40, width: 300, height: 20), "Add to cart", alignment: .center)

        let node = node(of: text, try read([text]))

        XCTAssertEqual(node?[2] as? Int, 1)
        XCTAssertEqual(node?[8] as? String, "Add to cart")
        XCTAssertEqual(box(node), [20, 40, 300, 20])
        XCTAssertEqual(style(node)?[1], "rgb(0, 0, 255)")
        XCTAssertEqual(style(node)?[4], "16px")
        XCTAssertEqual(style(node)?[7], "center")
    }

    func test_recorder_aTextWithSpaceAroundItIsPlacedInsideItsBox() throws {
        let text = paragraph(CGRect(x: 20, y: 40, width: 200, height: 52), "Sale", padding: 16)
        text.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

        let read = try read([text])
        let inside = try XCTUnwrap(nodes(read.frame, kind: 1).first)
        let place = try XCTUnwrap(box(inside))

        XCTAssertEqual(style(node(of: text, read))?[0], "rgb(255, 0, 0)")
        XCTAssertEqual(inside[8] as? String, "Sale")
        XCTAssertEqual(Double(place[0]), 16, accuracy: 2)
        XCTAssertEqual(Double(place[1]), 16, accuracy: 2)
        XCTAssertEqual(Double(place[3]), 19, accuracy: 1)
    }

    func test_recorder_aMaskedTextIsNotRead() throws {
        let byView = paragraph(CGRect(x: 20, y: 40, width: 300, height: 20), "Balance 1200")
        CountlySessionReplayRecorder.setView(byView, masked: true)
        let read = try read([byView])

        XCTAssertFalse("\(read.frame)".contains("Balance"))
        XCTAssertFalse("\(read.frame)".contains("1200"))

        let open = paragraph(CGRect(x: 20, y: 40, width: 300, height: 20), "Balance 1200")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.addSubview(open)
        window.isHidden = false
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        recorder.maskAllText = true
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertEqual(nodes(frame, kind: 1).count, 1)
        XCTAssertFalse("\(frame)".contains("Balance"))
    }

    func test_recorder_aTextStaysOnTheSideTheScreenStartsOn() throws {
        let text = paragraph(CGRect(x: 20, y: 40, width: 300, height: 20), "\u{0645}\u{0631}\u{062D}\u{0628}\u{0627}")

        let style = style(node(of: text, try read([text])))

        XCTAssertEqual(style?[7], "left")
        XCTAssertEqual(style?[12], "rtl")
    }

    func test_recorder_aViewBetweenWordsIsReadWithRoomInTheText() throws {
        let text = paragraph(CGRect(x: 20, y: 40, width: 300, height: 20), "")
        let attachment = NSTextAttachment()
        attachment.bounds = CGRect(x: 0, y: 0, width: 20, height: 14)
        let words = NSMutableAttributedString(string: "Rated ")
        words.append(NSAttributedString(attachment: attachment))
        words.append(NSAttributedString(string: " today"))
        let all = NSRange(location: 0, length: words.length)
        words.addAttribute(.font, value: UIFont.systemFont(ofSize: 16), range: all)
        text.attributedText = words
        let star = UIView(frame: CGRect(x: 48, y: 3, width: 20, height: 14))
        star.backgroundColor = blue
        text.addSubview(star)

        let read = try read([text])
        let said = try XCTUnwrap(node(of: text, read)?[8] as? String)

        XCTAssertTrue(said.hasPrefix("Rated \u{00A0}\u{00A0}"), said)
        XCTAssertTrue(said.hasSuffix("\u{00A0} today"), said)
        XCTAssertEqual(box(node(of: star, read)), [48, 3, 20, 14])
    }

    func test_recorder_aBorderDrawnAsAPictureIsABorderBehindTheContent() throws {
        let card = FakeComponentView(frame: CGRect(x: 10, y: 10, width: 200, height: 60))
        let title = UILabel(frame: CGRect(x: 10, y: 10, width: 100, height: 20))
        title.text = "Card"
        card.addSubview(title)
        let border = layer(in: card, stretched: true) { place in
            self.blue.setStroke()
            let line = UIBezierPath(cgPath: CGPath(
                roundedRect: place.insetBy(dx: 1, dy: 1), cornerWidth: 7, cornerHeight: 7, transform: nil))
            line.lineWidth = 2
            line.stroke()
        }

        let read = try read([card])
        let drawn = node(read.frame, id: read.recorder.nodeID(forObject: border).intValue)
        let order = (read.frame[4] as? [[Any]] ?? []).compactMap { $0[0] as? Int }

        XCTAssertEqual(drawn?[2] as? Int, 0)
        XCTAssertEqual(style(drawn)?[2], "2px solid rgb(0, 0, 255)")
        XCTAssertEqual(pixels(style(drawn)?[3]), 8, accuracy: 2)
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: read.recorder.nodeID(forObject: border).intValue)),
                          try XCTUnwrap(order.firstIndex(of: read.recorder.nodeID(for: title))))
    }

    func test_recorder_aBorderOnOneSideIsReadOnThatSideAndAnEmptyOneIsNotRead() throws {
        let row = FakeComponentView(frame: CGRect(x: 10, y: 10, width: 200, height: 60))
        let line = layer(in: row, stretched: true) { place in
            self.blue.setFill()
            UIRectFill(CGRect(x: 0, y: place.maxY - 1, width: place.width, height: 1))
        }
        let badge = FakeComponentView(frame: CGRect(x: 10, y: 100, width: 60, height: 30))
        let nothing = layer(in: badge, stretched: true) { _ in }

        let read = try read([row, badge])
        let drawn = node(read.frame, id: read.recorder.nodeID(forObject: line).intValue)

        XCTAssertEqual(style(drawn)?.last, ";;1px solid rgb(0, 0, 255);")
        XCTAssertNil(node(read.frame, id: read.recorder.nodeID(forObject: nothing).intValue))
    }

    func test_recorder_aDashedBorderIsReadAndAPictureStaysOne() throws {
        let box = FakeComponentView(frame: CGRect(x: 10, y: 10, width: 200, height: 60))
        let dashes = layer(in: box, stretched: false) { place in
            self.blue.setStroke()
            let line = UIBezierPath(rect: place.insetBy(dx: 1, dy: 1))
            line.lineWidth = 2
            line.setLineDash([6, 4], count: 2, phase: 0)
            line.stroke()
        }
        let ring = FakeComponentView(frame: CGRect(x: 10, y: 200, width: 60, height: 60))
        let round = layer(in: ring, stretched: false) { place in
            self.blue.setStroke()
            let line = UIBezierPath(ovalIn: place.insetBy(dx: 1, dy: 1))
            line.lineWidth = 2
            line.stroke()
        }
        let photo = FakeComponentView(frame: CGRect(x: 10, y: 100, width: 200, height: 60))
        let picture = layer(in: photo, stretched: false) { place in
            self.blue.setFill()
            UIRectFill(place)
        }

        let read = try read([box, photo, ring])

        XCTAssertEqual(style(node(read.frame, id: read.recorder.nodeID(forObject: dashes).intValue))?[2],
                       "2px dashed rgb(0, 0, 255)")
        XCTAssertEqual(style(node(read.frame, id: read.recorder.nodeID(forObject: round).intValue))?[2],
                       "2px solid rgb(0, 0, 255)")
        XCTAssertEqual(node(read.frame, id: read.recorder.nodeID(forObject: picture).intValue)?[2] as? Int, 4)
    }

    func test_recorder_aTextKeepsTheColorAndTheBorderBehindIt() throws {
        let text = paragraph(CGRect(x: 20, y: 40, width: 200, height: 52), "Sale", padding: 16)
        let fill = CALayer()
        fill.frame = text.bounds
        fill.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor
        fill.zPosition = -1024
        text.layer.addSublayer(fill)
        _ = layer(in: text, stretched: true) { place in
            self.blue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 4, height: place.height))
        }

        let read = try read([text])
        let look = style(node(of: text, read))

        XCTAssertEqual(look?[0], "rgb(255, 0, 0)")
        XCTAssertEqual(look?.last, ";;;4px solid rgb(0, 0, 255)")
        XCTAssertEqual(nodes(read.frame, kind: 1).first?[8] as? String, "Sale")
    }

    func test_recorder_viewsAreReadInTheOrderTheyAreDrawn() throws {
        let over = UIView(frame: CGRect(x: 10, y: 10, width: 100, height: 40))
        over.backgroundColor = blue
        over.layer.zPosition = 2
        let under = UIView(frame: CGRect(x: 10, y: 20, width: 200, height: 40))
        under.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        under.layer.zPosition = 1

        let read = try read([over, under])
        let order = (read.frame[4] as? [[Any]] ?? []).compactMap { $0[0] as? Int }

        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: read.recorder.nodeID(for: under))),
                          try XCTUnwrap(order.firstIndex(of: read.recorder.nodeID(for: over))))
    }
}
#endif
