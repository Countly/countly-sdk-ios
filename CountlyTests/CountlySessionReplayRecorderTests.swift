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
/// How the recorder reads a UIKit screen as a scene of nodes placed relative to their parents.
final class CountlySessionReplayRecorderTests: CountlySessionReplayTestCase {

    func test_recorder_readsTheScreenAsNodesRelativeToTheirParents() throws {
        let screen = CountlySessionReplayTestScreen.make()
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

    func test_recorder_aScrollViewKeepsItsOffsetAndItsChildrenTheirPlaceInTheContent() throws {
        let screen = CountlySessionReplayTestScreen.make()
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
        let screen = CountlySessionReplayTestScreen.make()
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

    func test_recorder_aNewViewUnderOthersHasThemSentAgainToBeDrawnOverIt() throws {
        let screen = CountlySessionReplayTestScreen.make()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]
        _ = recorder.captureFrame(true, timestamp: 1000)
        let cardID = recorder.nodeID(for: screen.card)

        // a view added over the others is drawn last, which a change says by itself
        let banner = UIView(frame: CGRect(x: 0, y: 700, width: 390, height: 40))
        banner.backgroundColor = .blue
        screen.window.addSubview(banner)
        let over = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1250))
        XCTAssertEqual((over[4] as? [[Any]])?.count, 1)
        XCTAssertEqual((over[5] as? [Any])?.count, 0)

        // a view added under one it overlaps is not: the one over it is taken away and sent again after it
        let backdrop = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        backdrop.backgroundColor = .green
        screen.window.insertSubview(backdrop, at: 0)
        let under = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1500))
        XCTAssertEqual(under[1] as? Int, 0)
        XCTAssertTrue((under[5] as? [Int] ?? []).contains(cardID))
        let ids = (under[4] as? [[Any]] ?? []).compactMap { $0[0] as? Int }
        let backdropAt = try XCTUnwrap(ids.firstIndex(of: recorder.nodeID(for: backdrop)))
        let cardAt = try XCTUnwrap(ids.firstIndex(of: cardID))
        XCTAssertLessThan(backdropAt, cardAt)
        XCTAssertTrue(ids.contains(recorder.nodeID(for: screen.title)), "with what is inside it")

        XCTAssertNil(recorder.captureFrame(false, timestamp: 1750), "nothing changed")

        // a view added under others it does not overlap changes nothing that can be seen
        let footer = UIView(frame: CGRect(x: 0, y: 760, width: 390, height: 20))
        footer.backgroundColor = .red
        screen.window.insertSubview(footer, at: 0)
        let apart = try XCTUnwrap(recorder.captureFrame(false, timestamp: 2000))
        XCTAssertEqual((apart[4] as? [[Any]])?.count, 1)
        XCTAssertEqual((apart[5] as? [Any])?.count, 0)
    }

    func test_recorder_aViewMovedOutOfARemovedParentIsSentAgainWithWhatIsInsideIt() throws {
        let screen = CountlySessionReplayTestScreen.make()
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
        let screen = CountlySessionReplayTestScreen.make()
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
        let screen = CountlySessionReplayTestScreen.make()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]
        recorder.hidesEverywhere = .text

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let texts = nodes(frame, kind: 1).compactMap { $0[8] as? String }
        XCTAssertEqual(Set(texts), ["*******", "******** **********"])
    }

    func test_recorder_hiddenViewsAndViewsOffScreenAreNotRead() throws {
        let screen = CountlySessionReplayTestScreen.make()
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

    func test_recorder_aTextMovedInsideItsLabelIsStillMasked() throws {
        let label = UILabel(frame: CGRect(x: 10, y: 10, width: 300, height: 58))
        label.text = "Secret"
        label.backgroundColor = .white
        CountlySessionReplayRecorder.setView(label, masked: true)

        let read = try read([label])

        let texts = nodes(read.frame, kind: 1)
        XCTAssertEqual(texts.count, 1)
        XCTAssertEqual(texts[0][8] as? String, "******")
        XCTAssertEqual((texts[0][9] as? Int ?? 0) & 2, 2)
        XCTAssertFalse("\(read.frame)".contains("Secret"))
    }

    func test_recorder_whatIsInsideAScaledViewIsScaledWithIt() throws {
        let scaled = UIView(frame: CGRect(x: 100, y: 100, width: 100, height: 100))
        scaled.backgroundColor = .white
        let holder = UIView(frame: CGRect(x: 10, y: 10, width: 80, height: 80))
        let label = UILabel(frame: CGRect(x: 10, y: 10, width: 50, height: 20))
        label.font = .systemFont(ofSize: 10)
        label.text = "Text"
        label.numberOfLines = 1
        holder.addSubview(label)
        scaled.addSubview(holder)
        scaled.transform = CGAffineTransform(scaleX: 2, y: 2)

        let read = try read([scaled])

        XCTAssertEqual(box(node(of: scaled, read)), [50, 50, 200, 200])
        let text = try XCTUnwrap(node(of: label, read))
        XCTAssertEqual(text[3] as? Int, 40)
        XCTAssertEqual(text[5] as? Int, 100)
        XCTAssertEqual((text[7] as? [String])?[4], "20px")
    }

    func test_recorder_aScreenWaitsForItsLayoutUntilEveryViewInItHasOne() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let bar = UIView(frame: CGRect(x: 0, y: 770, width: 390, height: 74))
        let item = UIView(frame: CGRect(x: 0, y: 0, width: 90, height: 48))
        bar.addSubview(item)
        window.addSubview(bar)
        window.isHidden = false
        window.layoutIfNeeded()
        XCTAssertFalse(CountlySessionReplayRecorder.isLayoutPending(in: [window]))

        item.setNeedsLayout()
        XCTAssertTrue(CountlySessionReplayRecorder.isLayoutPending(in: [window]))

        bar.isHidden = true
        XCTAssertFalse(CountlySessionReplayRecorder.isLayoutPending(in: [window]),
                       "a hidden view keeps nothing waiting")
    }

    func test_recorder_theLowestWindowIsBlackWhereNothingIsPainted() throws {
        let lowest = UIWindow(frame: CGRect(origin: .zero, size: CountlySessionReplayRecorder.screenSize()))
        let overlay = UIWindow(frame: lowest.frame)
        overlay.windowLevel = .alert
        lowest.isHidden = false
        overlay.isHidden = false
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [lowest, overlay]

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertEqual((node(of: lowest, (recorder, frame))?[7] as? [String])?[0], "rgb(0, 0, 0)")
        XCTAssertEqual((node(of: overlay, (recorder, frame))?[7] as? [String])?[0], "")
    }

    func test_recorder_aWindowThatTurnsIsKnownWhileItTurns() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        window.isHidden = false
        CATransaction.flush()
        XCTAssertFalse(CountlySessionReplayRecorder.isTurningAny(of: [window]))

        UIView.animate(withDuration: 5) { window.bounds.size = CGSize(width: 600, height: 300) }
        TestUtils.waitUntil("the turn has started", timeout: 3) {
            CATransaction.flush()
            return CountlySessionReplayRecorder.isTurningAny(of: [window])
        }
        XCTAssertTrue(CountlySessionReplayRecorder.isTurningAny(of: [window]))

        window.layer.removeAllAnimations()
        XCTAssertFalse(CountlySessionReplayRecorder.isTurningAny(of: [window]))
    }
}
#endif
