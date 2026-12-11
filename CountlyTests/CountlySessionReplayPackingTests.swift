//
//  CountlySessionReplayPackingTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// How the recorder cuts long texts and packs the frames it read into a chunk the server takes.
final class CountlySessionReplayPackingTests: CountlySessionReplayTestCase {

    func test_textCut_neverSplitsACharacterMadeOfSeveralUnits() {
        XCTAssertEqual(CountlySessionReplayRecorder.text("ab\u{1F600}c", cutTo: 3), "ab")
        XCTAssertEqual(CountlySessionReplayRecorder.text("ab\u{1F600}c", cutTo: 4), "ab\u{1F600}")
        XCTAssertEqual(CountlySessionReplayRecorder.text("abc", cutTo: 3), "abc")
    }

    func test_recorder_aLongTextCutAtAnEmojiStillMakesAChunk() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 390, height: 400))
        label.text = String(repeating: "a", count: 299) + "\u{1F600}" + "tail"
        window.addSubview(label)
        window.isHidden = false
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let labelNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: label)))
        XCTAssertEqual(labelNode[8] as? String, String(repeating: "a", count: 299))
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: recorder.packChunk([frame])))
    }

    func test_recorder_packsAChunkWithItsStylesOnce() throws {
        let screen = CountlySessionReplayTestScreen.make()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let keyframe = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        screen.title.text = "Paid"
        let diff = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1250))
        let data = recorder.packChunk([keyframe, diff])

        let styles = try XCTUnwrap(data["styles"] as? [[String]])
        XCTAssertEqual(Set(styles.map { $0.joined(separator: "|") }).count, styles.count, "every style is listed once")
        let frames = try XCTUnwrap(data["frames"] as? [[Any]])
        XCTAssertEqual(frames.count, 2)
        for frame in frames {
            for packedNode in frame[4] as? [[Any]] ?? [] {
                let styleIndex = try XCTUnwrap(packedNode[7] as? Int)
                XCTAssertTrue(styles.indices.contains(styleIndex))
            }
        }
        XCTAssertNotNil(data["captureMs"] as? Int)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: data))
    }
}
#endif
