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
        XCTAssertEqual(Array(textNode[3...6]) as? [Int], [16, 16, 200, 20])
        XCTAssertEqual((textNode[7] as? [String])?[0], textSkeleton)
        XCTAssertTrue(textNode[8] is NSNull, "no text is read")
        let pictureNode = node(frame, id: recorder.nodeID(forObject: picture).intValue)
        XCTAssertEqual(pictureNode?[2] as? Int, 4, "a picture is a picture box")
        XCTAssertEqual(node(frame, id: recorder.nodeID(for: canvas))?[2] as? Int, 5, "a canvas is a media box")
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
        XCTAssertEqual((gradientNode?[7] as? [String])?[0], "rgb(255, 0, 0)", "a gradient is its first color")
        XCTAssertEqual(node(frame, id: recorder.nodeID(forObject: picture).intValue)?[2] as? Int, 4)

        let fieldNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: field)))
        XCTAssertEqual(fieldNode[8] as? String, "************", "a field among the layers is still never read")
        let order = (frame[4] as? [[Any]] ?? []).compactMap { $0[0] as? Int }
        let backgroundIndex = try XCTUnwrap(order.firstIndex(of: recorder.nodeID(forObject: background).intValue))
        let fieldIndex = try XCTUnwrap(order.firstIndex(of: recorder.nodeID(for: field)))
        XCTAssertLessThan(backgroundIndex, fieldIndex, "the layer drawn first comes first")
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
            return nodes(frame, kind: 4).count >= 1 && nodes(frame, kind: 5).count >= 1
        }

        let allNodes = frame.count > 4 ? frame[4] as? [[Any]] ?? [] : []
        let textBoxes = allNodes.filter { ($0[7] as? [String])?[0] == textSkeleton }
        XCTAssertGreaterThanOrEqual(textBoxes.count, 2, "each SwiftUI text is a light box")
        XCTAssertGreaterThanOrEqual(nodes(frame, kind: 4).count, 1, "the picture")
        XCTAssertGreaterThanOrEqual(nodes(frame, kind: 5).count, 1, "the canvas")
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

/// How a text marker records the text the app gives for content the recorder can not read, such as a SwiftUI text.
final class CountlySessionReplayTextMarkerTests: CountlySessionReplayTestCase {

    func test_textMarker_recordsTheAppsTextInPlaceOfTheTextPlaceholder() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)
        let named = CGDrawingLayer()
        named.frame = CGRect(x: 20, y: 100, width: 160, height: 22)
        hosting.layer.addSublayer(named)
        let unnamed = CGDrawingLayer()
        unnamed.frame = CGRect(x: 20, y: 140, width: 160, height: 22)
        hosting.layer.addSublayer(unnamed)
        let marker = addTextMarker("Headphones", frame: CGRect(x: 20, y: 100, width: 160, height: 22), to: hosting)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let textNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: marker).intValue))
        XCTAssertEqual(textNode[2] as? Int, 1, "a text node")
        XCTAssertEqual(textNode[8] as? String, "Headphones")
        XCTAssertEqual(Array(textNode[3...6]) as? [Int], [20, 100, 160, 22])
        let fontSize = try XCTUnwrap((textNode[7] as? [String])?[4])
        XCTAssertTrue(["16px", "17px", "18px"].contains(fontSize), "one line of the box, not \(fontSize)")
        XCTAssertNil(node(frame, id: recorder.nodeID(forObject: named).intValue), "no placeholder under the text")
        let unnamedNode = node(frame, id: recorder.nodeID(forObject: unnamed).intValue)
        XCTAssertEqual((unnamedNode?[7] as? [String])?[0], textSkeleton, "a text without a marker stays a placeholder")
    }

    func test_textMarker_isMaskedWhereTextsAreMaskedAndGoneWhereBlocked() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)
        let masked = addTextMarker("Headphones", frame: CGRect(x: 20, y: 100, width: 160, height: 22), to: hosting)
        let blocked = addTextMarker("Card holder", frame: CGRect(x: 20, y: 300, width: 160, height: 22), to: hosting)
        let open = addTextMarker("Running Shoes", frame: CGRect(x: 20, y: 500, width: 160, height: 22), to: hosting)
        _ = addMarker(.mask, frame: CGRect(x: 0, y: 90, width: 100, height: 40), to: window)
        _ = addMarker(.block, frame: CGRect(x: 10, y: 290, width: 300, height: 60), to: window)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertEqual(node(frame, id: recorder.nodeID(forObject: masked).intValue)?[8] as? String, "**********")
        XCTAssertNil(node(frame, id: recorder.nodeID(forObject: blocked).intValue), "a block hides the text")
        XCTAssertEqual(node(frame, id: recorder.nodeID(forObject: open).intValue)?[8] as? String, "Running Shoes")

        recorder.maskAllText = true
        let strict = try XCTUnwrap(recorder.captureFrame(true, timestamp: 2000))
        XCTAssertEqual(node(strict, id: recorder.nodeID(forObject: open).intValue)?[8] as? String, "******* *****")
    }

    func test_textMarker_withoutATextOrALayoutChangesNothing() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)
        let drawn = CGDrawingLayer()
        drawn.frame = CGRect(x: 20, y: 100, width: 160, height: 22)
        hosting.layer.addSublayer(drawn)
        _ = addTextMarker(nil, frame: CGRect(x: 20, y: 100, width: 160, height: 22), to: hosting)
        let inactive = addTextMarker("Headphones", frame: CGRect(x: 20, y: 100, width: 160, height: 22), to: hosting)
        inactive.isActive = false
        _ = addTextMarker("Not laid out", frame: .zero, to: hosting)
        _ = addLabel("Open label", frame: CGRect(x: 20, y: 500, width: 200, height: 20), to: window)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let drawnNode = node(frame, id: recorder.nodeID(forObject: drawn).intValue)
        XCTAssertEqual((drawnNode?[7] as? [String])?[0], textSkeleton, "the placeholder stays")
        let texts = nodes(frame, kind: 1).compactMap { $0[8] as? String }
        XCTAssertEqual(texts, ["Open label"], "a text marker not laid out yet masks nothing")
    }

    func test_marker_swiftUITextModifierRecordsTheTextItIsGiven() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: SwiftUITextFixture())
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        var frame: [Any] = []
        TestUtils.waitUntil("SwiftUI has laid out the text marker", timeout: 5) {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            CATransaction.flush()
            frame = recorder.captureFrame(true, timestamp: 1000) ?? []
            return nodes(frame, kind: 1).contains { $0[8] as? String == "Headphones" }
        }

        let allNodes = frame.count > 4 ? frame[4] as? [[Any]] ?? [] : []
        let placeholders = allNodes.filter { ($0[7] as? [String])?[0] == textSkeleton }
        XCTAssertEqual(placeholders.count, 1, "only the text without a marker is a placeholder")
        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("Headphones"))
        XCTAssertFalse(json.contains("Payment due"))
    }
}

/// A label with a text, placed in a window.
private func addLabel(_ text: String, frame: CGRect, to window: UIWindow) -> UILabel {
    let label = UILabel(frame: frame)
    label.text = text
    window.addSubview(label)
    return label
}

/// A marker laid over a part of a window.
private func addMarker(
    _ mode: CountlySessionReplayMarkerMode, frame: CGRect, to window: UIWindow
) -> CountlySessionReplayMarkerView {
    let marker = CountlySessionReplayMarkerView(frame: frame)
    marker.mode = mode
    window.addSubview(marker)
    return marker
}

/// A text marker with a text, laid over a part of a view.
private func addTextMarker(_ text: String?, frame: CGRect, to view: UIView) -> CountlySessionReplayMarkerView {
    let marker = CountlySessionReplayMarkerView(frame: frame)
    marker.mode = .text
    marker.text = text
    view.addSubview(marker)
    return marker
}

/// Stand-ins for the classes SwiftUI uses, which the recorder knows by the end of their names.
private final class FakeUIHostingView: UIView {}
private final class CGDrawingLayer: CALayer {}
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

/// A SwiftUI screen with a text the app names for recordings and one it leaves to the placeholders.
private struct SwiftUITextFixture: View {
    /// The screen.
    var body: some View {
        VStack(spacing: 20) {
            Text("Headphones").font(.headline).countlyText("Headphones")
            Text("Payment due").countlyText(nil)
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
