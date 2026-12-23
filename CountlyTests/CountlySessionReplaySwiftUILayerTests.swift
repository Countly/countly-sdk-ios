//
//  CountlySessionReplaySwiftUILayerTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// The look of what SwiftUI draws: its texts, pictures, icons, shapes and shadows.
final class CountlySessionReplaySwiftUILayerTests: CountlySessionReplayTestCase {

    func test_recorder_aShapeIsPaintedWhereItsPathIsAndAFreeShapeIsNot() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)

        // a box drawn inside a larger layer
        let box = CAShapeLayer()
        box.frame = CGRect(x: 10, y: 100, width: 300, height: 300)
        box.path = UIBezierPath(rect: CGRect(x: 20, y: 30, width: 100, height: 50)).cgPath
        box.fillColor = UIColor.red.cgColor
        hosting.layer.addSublayer(box)
        let circle = CAShapeLayer()
        circle.frame = CGRect(x: 10, y: 450, width: 80, height: 80)
        circle.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 80, height: 80)).cgPath
        circle.fillColor = UIColor.blue.cgColor
        hosting.layer.addSublayer(circle)
        // a thin diagonal stroke of a drawing: its box would cover what it does not
        let free = CAShapeLayer()
        free.frame = CGRect(x: 10, y: 550, width: 200, height: 200)
        let stroke = UIBezierPath()
        stroke.move(to: CGPoint(x: 0, y: 0))
        stroke.addLine(to: CGPoint(x: 10, y: 0))
        stroke.addLine(to: CGPoint(x: 200, y: 190))
        stroke.addLine(to: CGPoint(x: 200, y: 200))
        stroke.addLine(to: CGPoint(x: 190, y: 200))
        stroke.addLine(to: CGPoint(x: 0, y: 10))
        stroke.close()
        free.path = stroke.cgPath
        hosting.layer.addSublayer(free)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let boxNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: box).intValue))
        XCTAssertEqual(Array(boxNode[3...6]) as? [Int], [30, 130, 100, 50])
        XCTAssertEqual((boxNode[7] as? [String])?[0], "rgb(255, 0, 0)")
        XCTAssertEqual((boxNode[7] as? [String])?[3], "")
        let circleNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: circle).intValue))
        XCTAssertEqual((circleNode[7] as? [String])?[3], "40px")
        XCTAssertNil(node(frame, id: recorder.nodeID(forObject: free).intValue))
    }

    func test_recorder_aSpaceBetweenTextsIsNotAText() throws {
        let space = FakeTextView(frame: CGRect(x: 100, y: 10, width: 4, height: 23))
        let word = FakeTextView(frame: CGRect(x: 10, y: 10, width: 90, height: 23))

        let read = try readHosted([word, space])

        XCTAssertNotNil(node(read.frame, id: read.recorder.nodeID(forObject: word).intValue))
        XCTAssertNil(node(read.frame, id: read.recorder.nodeID(forObject: space).intValue))
    }

    func test_recorder_aSwiftUIPictureHasTheShapeItCoversAndAnIconAGrey() throws {
        let photo = FakeImageView(frame: CGRect(x: 10, y: 10, width: 40, height: 40))
        photo.layer.contents = drawn(CGSize(width: 80, height: 80)) {
            UIColor.red.setFill()
            UIBezierPath(ovalIn: CGRect(x: 10, y: 10, width: 60, height: 60)).fill()
        }
        photo.layer.shadowOpacity = 0.5
        let square = FakeImageView(frame: CGRect(x: 60, y: 10, width: 40, height: 40))
        square.layer.contents = drawn(CGSize(width: 80, height: 80)) {
            UIColor.red.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }
        let oval = FakeImageView(frame: CGRect(x: 10, y: 60, width: 40, height: 40))
        oval.layer.contents = drawn(CGSize(width: 80, height: 80)) {
            UIColor.red.setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 10, width: 80, height: 60)).fill()
        }
        let icon = FakeImageView(frame: CGRect(x: 110, y: 10, width: 24, height: 24))
        icon.layer.contents = try oneTone(size: 48)
        let large = FakeImageView(frame: CGRect(x: 10, y: 100, width: 200, height: 200))
        large.layer.contents = icon.layer.contents

        let read = try readHosted([photo, square, oval, icon, large])
        func style(_ view: UIView) -> [String]? {
            node(read.frame, id: read.recorder.nodeID(forObject: view).intValue)?[7] as? [String]
        }

        let photoNode = try XCTUnwrap(node(read.frame, id: read.recorder.nodeID(forObject: photo).intValue))
        XCTAssertEqual(photoNode[2] as? Int, 4)
        XCTAssertEqual(Array(photoNode[3...6]) as? [Int], [15, 15, 30, 30], "without the margins around it")
        XCTAssertEqual(style(photo)?[0], "", "its colors are not read")
        XCTAssertEqual(style(photo)?[3], "15px")
        XCTAssertEqual(style(photo)?[9], "", "no shadow around the margins")
        XCTAssertEqual(style(square)?[3], "")
        XCTAssertEqual(style(oval)?[3], "", "an oval is what the picture shows, not its frame")
        XCTAssertEqual(style(icon)?[0], "rgba(115, 115, 115, 0.45)")
        XCTAssertEqual(style(large)?[0], "", "a large picture of one tone is a picture")
    }

    func test_recorder_aLongSwiftUITextIsABarForEachLine() throws {
        let text = FakeTextView(frame: CGRect(x: 10, y: 10, width: 300, height: 100))
        let symbol = FakeTextView(frame: CGRect(x: 10, y: 200, width: 40, height: 40))

        let read = try readHosted([text, symbol])
        let textNode = try XCTUnwrap(node(read.frame, id: read.recorder.nodeID(forObject: text).intValue))
        let symbolNode = try XCTUnwrap(node(read.frame, id: read.recorder.nodeID(forObject: symbol).intValue))

        XCTAssertEqual(Array(textNode[3...6]) as? [Int], [10, 13, 300, 94])
        XCTAssertEqual((textNode[7] as? [String])?[0],
                       "repeating-linear-gradient(180deg, \(textSkeleton) 0px 14px, rgba(0, 0, 0, 0) 14px 20px)")
        XCTAssertEqual(Array(symbolNode[3...6]) as? [Int], [10, 200, 40, 40])
        XCTAssertEqual((symbolNode[7] as? [String])?[3], "10px")
    }

    func test_recorder_aPictureOfAnAnimationIsWhereItCoversItsLayer() throws {
        let holder = ImageLayer()
        holder.frame = CGRect(x: 10, y: 10, width: 300, height: 600)
        let picture = CALayer()
        picture.frame = holder.bounds
        picture.contents = drawn(CGSize(width: 64, height: 64)) {
            UIColor.red.setFill()
            UIRectFill(CGRect(x: 16, y: 0, width: 32, height: 32))
        }
        holder.addSublayer(picture)
        let clear = CALayer()
        clear.frame = CGRect(x: 0, y: 700, width: 100, height: 100)
        clear.contents = drawn(CGSize(width: 64, height: 64)) {}

        let read = try readHosted([], layers: [holder, clear])

        let pictureNode = node(read.frame, id: read.recorder.nodeID(forObject: picture).intValue)
        XCTAssertEqual(nodes(read.frame, kind: 4).count, 1)
        XCTAssertEqual(pictureNode?[2] as? Int, 4)
        XCTAssertEqual(Array(pictureNode?[3...6] ?? []) as? [Int], [85, 10, 150, 300])
    }

    func test_recorder_aSliceOfAPieIsAPartOfACircle() throws {
        func shape(_ frame: CGRect, _ path: UIBezierPath) -> CAShapeLayer {
            let layer = CAShapeLayer()
            layer.frame = frame
            layer.path = path.cgPath
            layer.fillColor = UIColor.red.cgColor
            return layer
        }
        func slice(from start: CGFloat, to end: CGFloat) -> UIBezierPath {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 100, y: 100))
            path.addArc(withCenter: CGPoint(x: 100, y: 100), radius: 100,
                        startAngle: (start - 90) * .pi / 180, endAngle: (end - 90) * .pi / 180, clockwise: true)
            path.close()
            return path
        }
        let frame = CGRect(x: 10, y: 10, width: 200, height: 200)
        let first = shape(frame, slice(from: 0, to: 36))
        let overTheTop = shape(frame, slice(from: 300, to: 380))
        let triangle = UIBezierPath()
        triangle.move(to: CGPoint(x: 100, y: 0))
        triangle.addLine(to: CGPoint(x: 200, y: 200))
        triangle.addLine(to: CGPoint(x: 0, y: 200))
        triangle.close()
        let other = shape(frame, triangle)

        let read = try readHosted([], layers: [first, overTheTop, other])
        func style(_ layer: CALayer) -> [String]? {
            node(read.frame, id: read.recorder.nodeID(forObject: layer).intValue)?[7] as? [String]
        }

        XCTAssertEqual(style(first)?[0], "conic-gradient(from 0deg, rgb(255, 0, 0) 0deg 36deg, rgba(0, 0, 0, 0) 36deg)")
        XCTAssertEqual(style(first)?[3], "100px")
        XCTAssertEqual(style(overTheTop)?[0],
                       "conic-gradient(from 300deg, rgb(255, 0, 0) 0deg 80deg, rgba(0, 0, 0, 0) 80deg)")
        XCTAssertNil(style(other))
    }

    func test_recorder_aShadowIsAroundTheRoundBoxThatFillsItsLayer() throws {
        let holder = UIView(frame: CGRect(x: 10, y: 10, width: 300, height: 100))
        holder.layer.shadowOpacity = 0.5
        let card = UIView(frame: holder.bounds)
        card.backgroundColor = .white
        card.layer.cornerRadius = 12
        holder.addSubview(card)

        let read = try readHosted([holder])

        XCTAssertEqual((node(read.frame, id: read.recorder.nodeID(for: holder))?[7] as? [String])?[3], "12px")
    }

    /// A cross in black on nothing, in one tone as SwiftUI keeps an icon.
    private func oneTone(size: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 2,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill([
            CGRect(x: 0, y: size / 2 - 2, width: size, height: 4), CGRect(x: size / 2 - 2, y: 0, width: 4, height: size)
        ])
        return try XCTUnwrap(context.makeImage())
    }

    private func drawn(_ size: CGSize, _ draw: @escaping () -> Void) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw() }.cgImage
    }
}
#endif
