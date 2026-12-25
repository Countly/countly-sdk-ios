//
//  CountlySessionReplayTextMarkerTests.swift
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

        recorder.hidesEverywhere = .text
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

/// A text marker with a text, laid over a part of a view.
private func addTextMarker(_ text: String?, frame: CGRect, to view: UIView) -> CountlySessionReplayMarkerView {
    let marker = CountlySessionReplayMarkerView(frame: frame)
    marker.mode = .text
    marker.text = text
    view.addSubview(marker)
    return marker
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
#endif
