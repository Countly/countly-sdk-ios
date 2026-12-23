//
//  CountlySessionReplaySwiftUITests.swift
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
/// How the recorder reads SwiftUI screens, and how markers mask and block a part of the screen.
final class CountlySessionReplaySwiftUITests: CountlySessionReplayTestCase {

    func test_recorder_swiftUIDrawnViewsAreReadAsWhereTheyAreNeverWhatTheyAre() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)
        let card = UIView(frame: CGRect(x: 20, y: 100, width: 350, height: 160))
        card.backgroundColor = .white
        hosting.addSubview(card)
        let text = FakeTextView(frame: CGRect(x: 16, y: 16, width: 200, height: 20))
        card.addSubview(text)
        let picture = FakeImageView(frame: CGRect(x: 16, y: 50, width: 90, height: 90))
        card.addSubview(picture)
        let canvas = FakeCanvasView(frame: CGRect(x: 120, y: 50, width: 90, height: 40))
        card.addSubview(canvas)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertEqual(nodes(frame, kind: 6).count, 0, "a SwiftUI root is not one blocked box")
        let textNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: text).intValue))
        XCTAssertEqual(textNode[2] as? Int, 0)
        XCTAssertEqual(textNode[1] as? Int, recorder.nodeID(for: card))
        XCTAssertEqual(Array(textNode[3...6]) as? [Int], [16, 19, 200, 14], "where the letters are")
        XCTAssertEqual((textNode[7] as? [String])?[0], textSkeleton)
        XCTAssertTrue(textNode[8] is NSNull, "no text is read")
        let pictureNode = node(frame, id: recorder.nodeID(forObject: picture).intValue)
        XCTAssertEqual(pictureNode?[2] as? Int, 4, "a picture is a picture box")
        XCTAssertEqual(node(frame, id: recorder.nodeID(for: canvas))?[2] as? Int, 4, "a canvas is a picture box")
    }

    func test_recorder_swiftUILayersWithoutViewsAreReadInTheOrderTheyAreDrawn() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)

        let background = CALayer()
        background.frame = CGRect(x: 0, y: 100, width: 390, height: 300)
        background.backgroundColor = UIColor.blue.cgColor
        background.cornerRadius = 12
        hosting.layer.addSublayer(background)
        let text = CGDrawingLayer()
        text.frame = CGRect(x: 16, y: 16, width: 120, height: 20)
        background.addSublayer(text)
        let gradient = CAGradientLayer()
        gradient.frame = CGRect(x: 16, y: 50, width: 200, height: 20)
        gradient.colors = [UIColor.red.cgColor, UIColor.yellow.cgColor]
        background.addSublayer(gradient)
        let picture = ImageLayer()
        picture.frame = CGRect(x: 16, y: 80, width: 40, height: 40)
        background.addSublayer(picture)
        let field = UITextField(frame: CGRect(x: 16, y: 420, width: 300, height: 30))
        field.text = "secret words"
        hosting.addSubview(field)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let backgroundNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: background).intValue))
        XCTAssertEqual(Array(backgroundNode[3...6]) as? [Int], [0, 100, 390, 300])
        XCTAssertEqual((backgroundNode[7] as? [String])?[0], "rgb(0, 0, 255)")
        XCTAssertEqual((backgroundNode[7] as? [String])?[3], "12px")
        let textNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: text).intValue))
        let backgroundID = recorder.nodeID(forObject: background).intValue
        XCTAssertEqual(textNode[1] as? Int, backgroundID, "placed in the layer it is drawn in")
        XCTAssertEqual((textNode[7] as? [String])?[0], textSkeleton)
        let gradientNode = node(frame, id: recorder.nodeID(forObject: gradient).intValue)
        XCTAssertEqual((gradientNode?[7] as? [String])?[0], "linear-gradient(180deg, rgb(255, 0, 0) 0%, rgb(255, 255, 0) 100%)", "a gradient is all its colors")
        XCTAssertEqual(node(frame, id: recorder.nodeID(forObject: picture).intValue)?[2] as? Int, 4)

        let fieldNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: field)))
        XCTAssertEqual(fieldNode[8] as? String, "************", "a field among the layers is still never read")
        let order = (frame[4] as? [[Any]] ?? []).compactMap { $0[0] as? Int }
        let backgroundIndex = try XCTUnwrap(order.firstIndex(of: recorder.nodeID(forObject: background).intValue))
        let fieldIndex = try XCTUnwrap(order.firstIndex(of: recorder.nodeID(for: field)))
        XCTAssertLessThan(backgroundIndex, fieldIndex, "the layer drawn first comes first")
    }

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
        photo.layer.contents = drawn(CGSize(width: 80, height: 80)) { UIColor.red.setFill(); UIBezierPath(ovalIn: CGRect(x: 10, y: 10, width: 60, height: 60)).fill() }
        photo.layer.shadowOpacity = 0.5
        let square = FakeImageView(frame: CGRect(x: 60, y: 10, width: 40, height: 40))
        square.layer.contents = drawn(CGSize(width: 80, height: 80)) { UIColor.red.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 80, height: 80)) }
        let oval = FakeImageView(frame: CGRect(x: 10, y: 60, width: 40, height: 40))
        oval.layer.contents = drawn(CGSize(width: 80, height: 80)) { UIColor.red.setFill(); UIBezierPath(ovalIn: CGRect(x: 0, y: 10, width: 80, height: 60)).fill() }
        let icon = FakeImageView(frame: CGRect(x: 110, y: 10, width: 24, height: 24))
        icon.layer.contents = try oneTone(size: 48)
        let large = FakeImageView(frame: CGRect(x: 10, y: 100, width: 200, height: 200))
        large.layer.contents = icon.layer.contents

        let read = try readHosted([photo, square, oval, icon, large])
        func style(_ view: UIView) -> [String]? { node(read.frame, id: read.recorder.nodeID(forObject: view).intValue)?[7] as? [String] }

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
        XCTAssertEqual((textNode[7] as? [String])?[0], "repeating-linear-gradient(180deg, \(textSkeleton) 0px 14px, rgba(0, 0, 0, 0) 14px 20px)")
        XCTAssertEqual(Array(symbolNode[3...6]) as? [Int], [10, 200, 40, 40])
        XCTAssertEqual((symbolNode[7] as? [String])?[3], "10px")
    }

    func test_recorder_aPictureOfAnAnimationIsWhereItCoversItsLayer() throws {
        let holder = ImageLayer()
        holder.frame = CGRect(x: 10, y: 10, width: 300, height: 600)
        let picture = CALayer()
        picture.frame = holder.bounds
        picture.contents = drawn(CGSize(width: 64, height: 64)) { UIColor.red.setFill(); UIRectFill(CGRect(x: 16, y: 0, width: 32, height: 32)) }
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
            path.addArc(withCenter: CGPoint(x: 100, y: 100), radius: 100, startAngle: (start - 90) * .pi / 180, endAngle: (end - 90) * .pi / 180, clockwise: true)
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
        func style(_ layer: CALayer) -> [String]? { node(read.frame, id: read.recorder.nodeID(forObject: layer).intValue)?[7] as? [String] }

        XCTAssertEqual(style(first)?[0], "conic-gradient(from 0deg, rgb(255, 0, 0) 0deg 36deg, rgba(0, 0, 0, 0) 36deg)")
        XCTAssertEqual(style(first)?[3], "100px")
        XCTAssertEqual(style(overTheTop)?[0], "conic-gradient(from 300deg, rgb(255, 0, 0) 0deg 80deg, rgba(0, 0, 0, 0) 80deg)")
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

    /// Reads views and layers in a SwiftUI root.
    private func readHosted(_ views: [UIView], layers: [CALayer] = []) throws -> (recorder: CountlySessionReplayRecorder, frame: [Any]) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)
        views.forEach(hosting.addSubview)
        layers.forEach(hosting.layer.addSublayer)
        window.isHidden = false
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        return (recorder, try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000)))
    }

    private func drawn(_ size: CGSize, _ draw: @escaping () -> Void) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw() }.cgImage
    }

    /// A cross in black on nothing, in one tone as SwiftUI keeps an icon.
    private func oneTone(size: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 2, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill([CGRect(x: 0, y: size / 2 - 2, width: size, height: 4), CGRect(x: size / 2 - 2, y: 0, width: 4, height: size)])
        return try XCTUnwrap(context.makeImage())
    }

    func test_recorder_aRealSwiftUIScreenIsReadWithoutItsTexts() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: SwiftUIFixture())
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        var frame: [Any] = []
        TestUtils.waitUntil("SwiftUI has drawn the screen", timeout: 5) {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            CATransaction.flush()
            frame = recorder.captureFrame(true, timestamp: 1000) ?? []
            return nodes(frame, kind: 4).count >= 2
        }

        let allNodes = frame.count > 4 ? frame[4] as? [[Any]] ?? [] : []
        let textBoxes = allNodes.filter { ($0[7] as? [String])?[0] == textSkeleton }
        XCTAssertGreaterThanOrEqual(textBoxes.count, 2, "each SwiftUI text is a light box")
        XCTAssertGreaterThanOrEqual(nodes(frame, kind: 4).count, 2, "the picture and the canvas")
        XCTAssertEqual(nodes(frame, kind: 5).count, 0, "nothing is a video")
        XCTAssertTrue(allNodes.contains { ($0[7] as? [String])?[3] == "12px" }, "the rounded rectangle")
        let fieldNode = nodes(frame, kind: 3).first
        XCTAssertEqual(fieldNode?[8] as? String, "*****", "the field shows one placeholder a character")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("typed"))
        XCTAssertFalse(json.contains("Payment due"))
    }

    func test_marker_blocksWhatItCoversAndMasksOnlyWhatOverlapsIt() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let covered = addLabel("Card holder", frame: CGRect(x: 20, y: 110, width: 150, height: 20), to: window)
        let overlapping = addLabel("Secret label", frame: CGRect(x: 20, y: 300, width: 200, height: 20), to: window)
        let open = addLabel("Open label", frame: CGRect(x: 20, y: 500, width: 200, height: 20), to: window)
        let block = addMarker(.block, frame: CGRect(x: 10, y: 100, width: 300, height: 100), to: window)
        _ = addMarker(.mask, frame: CGRect(x: 0, y: 290, width: 100, height: 40), to: window)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertNil(node(frame, id: recorder.nodeID(forObject: covered).intValue), "what a block covers is not read")
        let blockNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: block).intValue))
        XCTAssertEqual(blockNode[2] as? Int, 6)
        XCTAssertEqual(blockNode[1] as? Int, 0, "a block is drawn over the screen")
        XCTAssertEqual(Array(blockNode[3...6]) as? [Int], [10, 100, 300, 100])
        XCTAssertEqual(node(frame, id: recorder.nodeID(for: overlapping))?[8] as? String, "****** *****")
        let openNode = node(frame, id: recorder.nodeID(for: open))
        XCTAssertEqual(openNode?[8] as? String, "Open label", "a marker does not mask the whole window")
        XCTAssertTrue(recorder.isViewUnderMarker(overlapping))
        XCTAssertFalse(recorder.isViewUnderMarker(open))
    }

    func test_marker_doesNothingWhileItIsNotActive() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let label = addLabel("Card holder", frame: CGRect(x: 20, y: 110, width: 150, height: 20), to: window)
        let marker = addMarker(.block, frame: CGRect(x: 10, y: 100, width: 300, height: 100), to: window)
        marker.isActive = false
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertEqual(node(frame, id: recorder.nodeID(for: label))?[8] as? String, "Card holder")
        XCTAssertEqual(nodes(frame, kind: 6).count, 0)
    }

    func test_marker_notLaidOutYetMasksEveryTextOfTheFrame() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let label = addLabel("Card holder", frame: CGRect(x: 20, y: 500, width: 150, height: 20), to: window)
        _ = addMarker(.block, frame: .zero, to: window)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertEqual(node(frame, id: recorder.nodeID(for: label))?[8] as? String, "**** ******")
    }

    func test_marker_swiftUIModifiersBlockAndMaskWhatTheyAreOn() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: SwiftUIMarkerFixture())
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        var frame: [Any] = []
        TestUtils.waitUntil("SwiftUI has laid out the markers", timeout: 5) {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            CATransaction.flush()
            frame = recorder.captureFrame(true, timestamp: 1000) ?? []
            return nodes(frame, kind: 6).count == 1
        }

        let block = try XCTUnwrap(nodes(frame, kind: 6).first)
        XCTAssertEqual(Array(block[5...6]) as? [Int], [200, 80], "the blocked card is one box")
        let allNodes = frame[4] as? [[Any]] ?? []
        XCTAssertFalse(allNodes.contains { ($0[7] as? [String])?[3] == "12px" }, "nothing inside the block is read")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("Secret label"))
        XCTAssertTrue(json.contains("****** *****"), "the masked label is placeholders")
        XCTAssertTrue(json.contains("Open label"))
    }

}

/// A label with a text, placed in a window.
func addLabel(_ text: String, frame: CGRect, to window: UIWindow) -> UILabel {
    let label = UILabel(frame: frame)
    label.text = text
    window.addSubview(label)
    return label
}

/// A marker laid over a part of a window.
func addMarker(
    _ mode: CountlySessionReplayMarkerMode, frame: CGRect, to window: UIWindow
) -> CountlySessionReplayMarkerView {
    let marker = CountlySessionReplayMarkerView(frame: frame)
    marker.mode = mode
    window.addSubview(marker)
    return marker
}

/// Stand-ins for the classes SwiftUI uses, which the recorder knows by the end of their names.
final class FakeUIHostingView: UIView {}
final class CGDrawingLayer: CALayer {}
private final class ImageLayer: CALayer {}
private final class RBDrawingLayer: CALayer {}

/// A view SwiftUI draws a text into, before iOS 26.
private final class FakeTextView: UIView {
    override class var layerClass: AnyClass { CGDrawingLayer.self }
}

/// A view SwiftUI draws a picture into, before iOS 26.
private final class FakeImageView: UIView {
    override class var layerClass: AnyClass { ImageLayer.self }
}

/// A view SwiftUI draws a canvas into, before iOS 26.
private final class FakeCanvasView: UIView {
    override class var layerClass: AnyClass { RBDrawingLayer.self }
}

/// A UIKit label in SwiftUI.
private struct LabelRepresentable: UIViewRepresentable {
    let text: String

    /// Makes the label.
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.text = text
        return label
    }

    /// Keeps the label as it is.
    func updateUIView(_ label: UILabel, context: Context) {}
}

/// A SwiftUI screen with a blocked card, a masked label and a label left as it is.
private struct SwiftUIMarkerFixture: View {
    /// The screen.
    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.blue)
                Text("Card holder")
            }
            .frame(width: 200, height: 80)
            .countlyBlock()
            LabelRepresentable(text: "Secret label").frame(width: 200, height: 30).countlyMask()
            LabelRepresentable(text: "Open label").frame(width: 200, height: 30)
        }
    }
}

/// A SwiftUI screen with the content the recorder has to read: texts, a picture, a shape, a gradient, a field and a
/// canvas.
private struct SwiftUIFixture: View {
    @State private var name = "typed"

    /// The screen.
    var body: some View {
        VStack(spacing: 8) {
            Text("Payment due").font(.title)
            Text("Second line")
            Image(uiImage: UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
                UIColor.purple.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }).resizable().frame(width: 40, height: 40)
            RoundedRectangle(cornerRadius: 12).fill(Color.blue).frame(width: 120, height: 30)
            LinearGradient(colors: [.red, .yellow], startPoint: .leading, endPoint: .trailing).frame(height: 20)
            TextField("placeholder", text: $name)
            Canvas { context, _ in context.fill(Path(CGRect(x: 0, y: 0, width: 10, height: 10)), with: .color(.green)) }
                .frame(width: 40, height: 20)
        }
        .padding()
    }
}
#endif
