//
//  CountlySessionReplayRecorderTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// How the recorder reads a UIKit screen as a scene of nodes placed relative to their parents, and packs it.
final class CountlySessionReplayRecorderTests: CountlySessionReplayTestCase {

    /// A screen to read: a window with a card that holds a title and a field, and a list that holds a row.
    private struct Screen {
        let window: UIWindow
        let card: UIView
        let title: UILabel
        let field: UITextField
        let list: UIScrollView
        let row: UILabel
    }

    private func makeScreen() -> Screen {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.backgroundColor = .white

        let card = UIView(frame: CGRect(x: 20, y: 100, width: 350, height: 200))
        card.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        card.layer.cornerRadius = 12
        window.addSubview(card)

        let title = UILabel(frame: CGRect(x: 16, y: 24, width: 200, height: 22))
        title.text = "Payment"
        title.font = .systemFont(ofSize: 17, weight: .bold)
        card.addSubview(title)

        let field = UITextField(frame: CGRect(x: 16, y: 60, width: 300, height: 40))
        field.text = "4111 1111"
        card.addSubview(field)

        let list = UIScrollView(frame: CGRect(x: 0, y: 400, width: 390, height: 300))
        list.contentSize = CGSize(width: 390, height: 2000)
        list.contentOffset = CGPoint(x: 0, y: 120)
        window.addSubview(list)

        // a plain container, which is not drawn and so is not a node
        let container = UIView(frame: CGRect(x: 10, y: 100, width: 370, height: 60))
        list.addSubview(container)

        let row = UILabel(frame: CGRect(x: 6, y: 30, width: 200, height: 20))
        row.text = "Wireless headphones"
        container.addSubview(row)

        window.isHidden = false
        return Screen(window: window, card: card, title: title, field: field, list: list, row: row)
    }

    func test_recorder_readsTheScreenAsNodesRelativeToTheirParents() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        XCTAssertEqual(frame[0] as? Int, 1000)
        XCTAssertEqual(frame[1] as? Int, 1, "a keyframe")
        XCTAssertEqual((frame[5] as? [Any])?.count, 0)

        let windowID = recorder.nodeID(for: screen.window)
        let cardID = recorder.nodeID(for: screen.card)
        let windowNode = try XCTUnwrap(node(frame, id: windowID))
        XCTAssertEqual(windowNode[1] as? Int, 0, "a window is a root")

        let cardNode = try XCTUnwrap(node(frame, id: cardID))
        XCTAssertEqual(cardNode[1] as? Int, windowID)
        XCTAssertEqual(Array(cardNode[3...6]) as? [Int], [20, 100, 350, 200])
        let cardStyle = try XCTUnwrap(cardNode[7] as? [String])
        XCTAssertEqual(cardStyle.count, 11)
        XCTAssertEqual(cardStyle[0], "rgb(255, 0, 0)")
        XCTAssertEqual(cardStyle[3], "12px")

        let titleNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.title)))
        XCTAssertEqual(titleNode[1] as? Int, cardID, "placed in its parent, not on the screen")
        XCTAssertEqual(titleNode[2] as? Int, 1)
        XCTAssertEqual(Array(titleNode[3...6]) as? [Int], [16, 24, 200, 22])
        XCTAssertEqual(titleNode[8] as? String, "Payment")
        let titleStyle = try XCTUnwrap(titleNode[7] as? [String])
        XCTAssertEqual(titleStyle[4], "17px")
        XCTAssertEqual(titleStyle[5], "700")
        XCTAssertEqual(titleStyle[6], "system-ui")
    }

    func test_recorder_neverReadsWhatWasTyped() throws {
        let screen = makeScreen()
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

    func test_recorder_aScrollViewKeepsItsOffsetAndItsChildrenTheirPlaceInTheContent() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let listID = recorder.nodeID(for: screen.list)
        let listNode = try XCTUnwrap(node(frame, id: listID))
        XCTAssertEqual(listNode[2] as? Int, 8)
        XCTAssertEqual((listNode[9] as? Int ?? 0) & 16, 16, "a scroll view clips")
        XCTAssertEqual(listNode[10] as? [Int], [0, 120])

        // the container between them is not a node, so its place is added to the row's
        let rowNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.row)))
        XCTAssertEqual(rowNode[1] as? Int, listID)
        XCTAssertEqual(Array(rowNode[3...6]) as? [Int], [16, 130, 200, 20])

        screen.list.contentOffset = CGPoint(x: 0, y: 100)
        let scrolled = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1250))
        let upserts = try XCTUnwrap(scrolled[4] as? [[Any]])
        XCTAssertEqual(scrolled[1] as? Int, 0)
        XCTAssertEqual(upserts.count, 1, "a scroll changes one node, not the ones inside it")
        XCTAssertEqual(upserts[0][0] as? Int, listID)
        XCTAssertEqual(upserts[0][10] as? [Int], [0, 100])
    }

    func test_recorder_sendsOnlyWhatChanged() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]
        _ = recorder.captureFrame(true, timestamp: 1000)

        XCTAssertNil(recorder.captureFrame(false, timestamp: 1250), "nothing changed")

        screen.title.text = "Payment failed"
        let changed = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1500))
        let upserts = try XCTUnwrap(changed[4] as? [[Any]])
        XCTAssertEqual(upserts.count, 1)
        XCTAssertEqual(upserts[0][0] as? Int, recorder.nodeID(for: screen.title))
        XCTAssertEqual(upserts[0][8] as? String, "Payment failed")

        // removing a view lists it once, and not the views inside it
        let cardID = recorder.nodeID(for: screen.card)
        screen.card.removeFromSuperview()
        let removed = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1750))
        XCTAssertEqual((removed[4] as? [[Any]])?.count, 0)
        XCTAssertEqual(removed[5] as? [Int], [cardID])
    }

    func test_recorder_aViewMovedOutOfARemovedParentIsSentAgainWithWhatIsInsideIt() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let panel = UIView(frame: CGRect(x: 0, y: 320, width: 390, height: 60))
        panel.backgroundColor = .blue
        screen.window.addSubview(panel)
        let badge = UIView(frame: CGRect(x: 10, y: 10, width: 100, height: 40))
        badge.backgroundColor = .green
        panel.addSubview(badge)
        let badgeText = UILabel(frame: CGRect(x: 4, y: 4, width: 80, height: 20))
        badgeText.text = "New"
        badge.addSubview(badgeText)
        _ = recorder.captureFrame(true, timestamp: 1000)

        let panelID = recorder.nodeID(for: panel)
        screen.window.addSubview(badge)
        panel.removeFromSuperview()

        let frame = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1250))
        XCTAssertEqual(frame[5] as? [Int], [panelID])
        let sentAgain = Set((frame[4] as? [[Any]] ?? []).compactMap { $0[0] as? Int })
        XCTAssertEqual(sentAgain, [recorder.nodeID(for: badge), recorder.nodeID(for: badgeText)])
    }

    func test_recorder_maskedAndBlockedViews() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        CountlySessionReplayRecorder.setView(screen.card, masked: true)
        CountlySessionReplayRecorder.setView(screen.list, blocked: true)
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let titleNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.title)))
        XCTAssertEqual(titleNode[8] as? String, "*******", "the text of a masked view keeps its length only")
        XCTAssertEqual((titleNode[9] as? Int ?? 0) & 2, 2)

        let listNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.list)))
        XCTAssertEqual(listNode[2] as? Int, 6, "a blocked view is an empty box")
        XCTAssertEqual(recorder.nodeID(for: screen.row), recorder.nodeID(for: screen.list), "nothing inside it is read")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("Payment"))
        XCTAssertFalse(json.contains("Wireless"))
    }

    func test_recorder_maskAllTextHidesEveryText() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]
        recorder.maskAllText = true

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let texts = nodes(frame, kind: 1).compactMap { $0[8] as? String }
        XCTAssertEqual(Set(texts), ["*******", "******** **********"])
    }

    func test_recorder_hiddenViewsAndViewsOffScreenAreNotRead() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        screen.card.isHidden = true
        let far = UILabel(frame: CGRect(x: 0, y: 1500, width: 100, height: 20))
        far.text = "Far below"
        screen.list.addSubview(far)

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let texts = nodes(frame, kind: 1).compactMap { $0[8] as? String }
        XCTAssertEqual(texts, ["Wireless headphones"])
    }

    func test_recorder_aSegmentedControlKeepsItsLabelsAndItsChosenSegment() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let control = UISegmentedControl(items: ["Standard", "Express"])
        control.frame = CGRect(x: 20, y: 100, width: 300, height: 32)
        control.selectedSegmentIndex = 1
        window.addSubview(control)
        window.isHidden = false
        control.layoutIfNeeded()

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let controlID = recorder.nodeID(for: control)
        XCTAssertEqual(nodes(frame, kind: 4).count, 0, "the pictures it is drawn from are not boxes")
        XCTAssertEqual(Set(nodes(frame, kind: 1).compactMap { $0[8] as? String }), ["Standard", "Express"])
        let selection = try XCTUnwrap((frame[4] as? [[Any]])?.first {
            $0[1] as? Int == controlID && $0[2] as? Int == 0 && ($0[7] as? [String])?[3] == "7px"
        })
        XCTAssertEqual(Array(selection[3...6]) as? [Int], [152, 2, 146, 28], "the second of two segments")

        control.selectedSegmentIndex = 0
        let changed = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1250))
        let moved = try XCTUnwrap((changed[4] as? [[Any]])?.first { $0[0] as? Int == selection[0] as? Int })
        XCTAssertEqual(moved[3] as? Int, 2)
    }

    func test_recorder_anIconIsABoxInItsTintColor() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let icon = UIImageView(image: UIImage(systemName: "heart.fill"))
        icon.frame = CGRect(x: 10, y: 10, width: 24, height: 24)
        icon.tintColor = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
        window.addSubview(icon)
        let empty = UIImageView(frame: CGRect(x: 50, y: 10, width: 24, height: 24))
        window.addSubview(empty)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let images = nodes(frame, kind: 4)
        XCTAssertEqual(images.count, 1, "an image view without a picture is not a box")
        XCTAssertEqual(images[0][0] as? Int, recorder.nodeID(for: icon))
        XCTAssertEqual((images[0][7] as? [String])?[0], "rgba(0, 0, 255, 0.35)")
    }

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
        let screen = makeScreen()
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
