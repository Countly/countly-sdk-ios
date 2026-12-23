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
/// A mask that holds every box to clip to, as SwiftUI makes them.
@objc(CountlyTestMaskLayer) final class TestMaskLayer: CALayer {}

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
        recorder.maskAllText = true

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

    /// A window with the views in it, read once.
    private func read(_ views: [UIView]) throws -> (recorder: CountlySessionReplayRecorder, frame: [Any]) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        views.forEach(window.addSubview)
        window.isHidden = false
        window.layoutIfNeeded()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        return (recorder, try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000)))
    }

    private func image(_ color: UIColor, _ size: CGSize, cornerRadius: CGFloat = 0) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { _ in
            color.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: cornerRadius).fill()
        }
    }

    private func box(_ node: [Any]?) -> [Int]? {
        node?[3...6].compactMap { $0 as? Int }
    }

    private func node(of view: UIView, _ read: (recorder: CountlySessionReplayRecorder, frame: [Any])) -> [Any]? {
        (read.frame[4] as? [[Any]])?.first { $0[0] as? Int == read.recorder.nodeID(for: view) }
    }

    func test_recorder_anImageThatIsOneColorIsTheColorOfItsPlace() throws {
        let green = UIColor(red: 0, green: 1, blue: 0, alpha: 1)
        let tiny = UIImageView(image: image(green, CGSize(width: 1, height: 1)))
        tiny.frame = CGRect(x: 10, y: 10, width: 200, height: 40)
        let bubble = UIImageView(image: image(green, CGSize(width: 40, height: 40), cornerRadius: 8)
            .resizableImage(withCapInsets: UIEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)))
        bubble.frame = CGRect(x: 10, y: 60, width: 200, height: 60)
        let picture = UIImageView(image: image(green, CGSize(width: 40, height: 40)))
        picture.frame = CGRect(x: 10, y: 130, width: 40, height: 40)

        let read = try read([tiny, bubble, picture])

        XCTAssertEqual(node(of: tiny, read)?[2] as? Int, 0)
        XCTAssertEqual((node(of: tiny, read)?[7] as? [String])?[0], "rgb(0, 255, 0)")
        XCTAssertEqual((node(of: bubble, read)?[7] as? [String])?[0], "rgb(0, 255, 0)")
        let bubbleRadius = Double(((node(of: bubble, read)?[7] as? [String])?[3] ?? "").replacingOccurrences(of: "px", with: "")) ?? 0
        XCTAssertEqual(bubbleRadius, 8, accuracy: 1.5)
        XCTAssertEqual(node(of: picture, read)?[2] as? Int, 4, "a picture is a placeholder whatever is in it")
        XCTAssertEqual((node(of: picture, read)?[7] as? [String])?[0], "")
    }

    func test_recorder_aPictureIsWhereItIsDrawnAndNotTheColorBehindIt() throws {
        let logo = UIImageView(image: image(.red, CGSize(width: 100, height: 20)))
        logo.contentMode = .scaleAspectFit
        logo.frame = CGRect(x: 10, y: 10, width: 300, height: 20)
        let photo = UIImageView(image: image(.red, CGSize(width: 100, height: 20)))
        photo.backgroundColor = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
        photo.frame = CGRect(x: 10, y: 50, width: 300, height: 100)

        let read = try read([logo, photo])

        XCTAssertEqual(box(node(of: logo, read)), [110, 10, 100, 20])
        XCTAssertEqual(node(of: photo, read)?[2] as? Int, 0)
        XCTAssertEqual((node(of: photo, read)?[7] as? [String])?[0], "rgb(0, 0, 0)")
        let inside = nodes(read.frame, kind: 4).first { $0[1] as? Int == read.recorder.nodeID(for: photo) }
        XCTAssertEqual(box(inside), [0, 0, 300, 100])
        XCTAssertEqual((inside?[7] as? [String])?[0], "")
    }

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
        spaced.attributedText = NSAttributedString(string: "One\nTwo\nThree", attributes: [.font: font, .paragraphStyle: paragraph])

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

    func test_recorder_aHairlineIsDrawnAndAClearBorderIsNot() throws {
        let line = UIView(frame: CGRect(x: 0, y: 10, width: 390, height: 1.0 / 3))
        line.backgroundColor = .gray
        let badge = UIView(frame: CGRect(x: 10, y: 50, width: 40, height: 30))
        badge.backgroundColor = .white
        badge.layer.borderWidth = 1
        badge.layer.borderColor = UIColor.clear.cgColor

        let read = try read([line, badge])

        XCTAssertEqual(box(node(of: line, read)), [0, 10, 390, 1])
        XCTAssertEqual((node(of: badge, read)?[7] as? [String])?[2], "")
    }

    func test_recorder_aProgressBarIsItsTwoColorsAndHowFarItIs() throws {
        let bar = UIProgressView(progressViewStyle: .default)
        bar.frame = CGRect(x: 10, y: 10, width: 200, height: 4)
        bar.progress = 0.25
        bar.trackTintColor = UIColor(red: 1, green: 1, blue: 1, alpha: 1)
        bar.progressTintColor = UIColor(red: 0, green: 0, blue: 1, alpha: 1)

        let read = try read([bar])

        XCTAssertEqual((node(of: bar, read)?[7] as? [String])?[0], "rgb(255, 255, 255)")
        let done = (read.frame[4] as? [[Any]])?.first { $0[1] as? Int == read.recorder.nodeID(for: bar) }
        XCTAssertEqual(box(done), [0, 0, 50, 4])
        XCTAssertEqual((done?[7] as? [String])?[0], "rgb(0, 0, 255)")
        XCTAssertEqual(nodes(read.frame, kind: 4).count, 0)
    }

    func test_recorder_onlyABlurIsPaintedAndNotVibrancy() throws {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .regular))
        blur.frame = CGRect(x: 0, y: 0, width: 390, height: 80)
        let vibrancy = UIVisualEffectView(effect: UIVibrancyEffect(blurEffect: UIBlurEffect(style: .regular)))
        vibrancy.frame = CGRect(x: 0, y: 0, width: 100, height: 80)
        blur.contentView.addSubview(vibrancy)
        let none = UIVisualEffectView(effect: nil)
        none.frame = CGRect(x: 0, y: 100, width: 390, height: 80)

        let read = try read([blur, none])

        XCTAssertEqual((node(of: blur, read)?[7] as? [String])?[0], "rgba(247, 247, 247, 0.94)")
        XCTAssertEqual((node(of: blur, read)?[7] as? [String])?.count, 17)
        XCTAssertEqual((node(of: blur, read)?[7] as? [String])?.last, "blur(20px)")
        let painted = (read.frame[4] as? [[Any]])?.filter { (($0[7] as? [String])?[0] ?? "").hasPrefix("rgba(247") }
        XCTAssertEqual(painted?.count, 1)
    }

    func test_recorder_aViewThatDrawsItselfIsAPlaceholder() throws {
        final class Chart: UIView {
            override func draw(_ rect: CGRect) {
                UIColor.red.setFill()
                UIRectFill(rect)
            }
        }
        let chart = Chart(frame: CGRect(x: 10, y: 10, width: 200, height: 100))
        chart.backgroundColor = .clear
        let empty = UILabel(frame: CGRect(x: 10, y: 200, width: 200, height: 20))
        final class PayButton: UIButton {}
        let pay = PayButton(frame: CGRect(x: 10, y: 240, width: 200, height: 44))
        pay.layer.contents = image(.black, CGSize(width: 200, height: 44)).cgImage
        let hidden = UIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        hidden.isHidden = true
        pay.addSubview(hidden)
        let plain = PayButton(frame: CGRect(x: 10, y: 300, width: 200, height: 44))
        chart.layer.displayIfNeeded()
        let read = try read([chart, empty, pay, plain])

        chart.layer.displayIfNeeded()
        let drawn = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))

        XCTAssertEqual(nodes(drawn, kind: 4).map { $0[0] as? Int }, [read.recorder.nodeID(for: chart), read.recorder.nodeID(for: pay)])
        XCTAssertEqual(nodes(drawn, kind: 2).map { $0[0] as? Int }, [read.recorder.nodeID(for: plain)])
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
        XCTAssertFalse(CountlySessionReplayRecorder.isLayoutPending(in: [window]), "a hidden view keeps nothing waiting")
    }

    func test_recorder_aMaskedViewIsTheBoxItsMaskLeaves() throws {
        let avatar = UIImageView(image: image(.red, CGSize(width: 40, height: 40)))
        avatar.frame = CGRect(x: 10, y: 10, width: 40, height: 40)
        let circle = CAShapeLayer()
        circle.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 40, height: 40)).cgPath
        avatar.layer.mask = circle

        let card = UIView(frame: CGRect(x: 10, y: 100, width: 300, height: 200))
        card.backgroundColor = .white
        let label = UILabel(frame: CGRect(x: 20, y: 60, width: 100, height: 20))
        label.text = "Inside"
        card.addSubview(label)
        let mask = TestMaskLayer()
        let whole = CAShapeLayer()
        whole.frame = CGRect(x: 0, y: 40, width: 300, height: 200)
        whole.cornerRadius = 8
        whole.backgroundColor = UIColor.black.cgColor
        let upper = CAShapeLayer()
        upper.frame = CGRect(x: 0, y: 40, width: 300, height: 100)
        upper.backgroundColor = UIColor.black.cgColor
        mask.addSublayer(whole)
        mask.addSublayer(upper)
        card.layer.mask = mask

        let read = try read([avatar, card])

        XCTAssertEqual(box(node(of: avatar, read)), [10, 10, 40, 40])
        let radius = Double(((node(of: avatar, read)?[7] as? [String])?[3] ?? "").replacingOccurrences(of: "px", with: "")) ?? 0
        XCTAssertEqual(radius, 20, accuracy: 1)
        XCTAssertEqual(box(node(of: card, read)), [10, 140, 300, 100])
        XCTAssertEqual((node(of: card, read)?[7] as? [String])?[3], "")
        XCTAssertEqual(box(node(of: label, read)), [20, 20, 100, 20], "what is inside keeps its place on the screen")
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

    func test_recorder_aFieldSaysWhenItHasNoBorder() throws {
        let plain = UITextField(frame: CGRect(x: 10, y: 10, width: 200, height: 40))
        let framed = UITextField(frame: CGRect(x: 10, y: 60, width: 200, height: 40))
        framed.borderStyle = .roundedRect

        let read = try read([plain, framed])

        XCTAssertEqual((node(of: plain, read)?[7] as? [String])?[2], "none")
        XCTAssertEqual((node(of: framed, read)?[7] as? [String])?[2], "")
    }

    func test_recorder_theKnobOfASliderIsRoundAndWithoutItsShadow() throws {
        let slider = UISlider(frame: CGRect(x: 10, y: 10, width: 200, height: 31))
        slider.value = 0.5

        let read = try read([slider])

        let white = (read.frame[4] as? [[Any]])?.filter { ($0[7] as? [String])?[0] == "rgb(255, 255, 255)" } ?? []
        XCTAssertEqual(white.count, 1)
        let knob = try XCTUnwrap(box(white.first))
        XCTAssertEqual(Double(knob[2]), 28, accuracy: 4)
        XCTAssertEqual(Double(knob[3]), 28, accuracy: 4)
        let radius = Double(((white.first?[7] as? [String])?[3] ?? "").replacingOccurrences(of: "px", with: "")) ?? 0
        XCTAssertGreaterThan(radius, 10)
        XCTAssertEqual(nodes(read.frame, kind: 4).count, 0)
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

        bubble.attributedText = NSAttributedString(string: "Small and red", attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor(red: 1, green: 0, blue: 0, alpha: 1)])
        let styled = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        let style = node(of: bubble, (read.recorder, styled))?[7] as? [String]
        XCTAssertEqual(style?[4], "12px")
        XCTAssertEqual(style?[1], "rgb(255, 0, 0)")
    }

    func test_recorder_aViewMaskedByAStretchedImageIsAsRoundAsTheImage() throws {
        let bubble = UIView(frame: CGRect(x: 10, y: 10, width: 200, height: 60))
        bubble.backgroundColor = UIColor(red: 0, green: 1, blue: 0, alpha: 1)
        let mask = UIImageView(image: image(.black, CGSize(width: 40, height: 40), cornerRadius: 8)
            .resizableImage(withCapInsets: UIEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)))
        mask.frame = bubble.bounds
        bubble.mask = mask

        let read = try read([bubble])

        XCTAssertEqual(box(node(of: bubble, read)), [10, 10, 200, 60])
        let radius = Double(((node(of: bubble, read)?[7] as? [String])?[3] ?? "").replacingOccurrences(of: "px", with: "")) ?? 0
        XCTAssertEqual(radius, 8, accuracy: 1.5)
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

    func test_recorder_aViewThatHandsItsColorOnIsNotPaintedInIt() throws {
        final class Holder: UIView {
            let inner = UIView(frame: CGRect(x: 0, y: 0, width: 50, height: 30))
            override var backgroundColor: UIColor? {
                get { inner.backgroundColor }
                set { inner.backgroundColor = newValue }
            }
        }
        let holder = Holder(frame: CGRect(x: 10, y: 10, width: 300, height: 30))
        holder.addSubview(holder.inner)
        holder.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

        let read = try read([holder])

        let painted = (read.frame[4] as? [[Any]])?.filter { ($0[7] as? [String])?[0] == "rgb(255, 0, 0)" } ?? []
        XCTAssertEqual(painted.map { $0[0] as? Int }, [read.recorder.nodeID(for: holder.inner)])
    }

    func test_recorder_aGradientKeepsItsColorsAndItsDirection() throws {
        final class Card: UIView {
            override class var layerClass: AnyClass { CAGradientLayer.self }
        }
        let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor, blue = UIColor(red: 0, green: 0, blue: 1, alpha: 1).cgColor
        let down = Card(frame: CGRect(x: 10, y: 10, width: 200, height: 100))
        (down.layer as? CAGradientLayer)?.colors = [red, blue]
        let across = Card(frame: CGRect(x: 10, y: 120, width: 200, height: 100))
        let layer = across.layer as? CAGradientLayer
        layer?.colors = [red, blue]
        layer?.locations = [0.2, 1]
        layer?.startPoint = CGPoint(x: 0, y: 0.5)
        layer?.endPoint = CGPoint(x: 1, y: 0.5)
        let round = Card(frame: CGRect(x: 10, y: 230, width: 200, height: 100))
        (round.layer as? CAGradientLayer)?.colors = [red, blue]
        (round.layer as? CAGradientLayer)?.type = .radial

        let read = try read([down, across, round])

        XCTAssertEqual((node(of: down, read)?[7] as? [String])?[0], "linear-gradient(180deg, rgb(255, 0, 0) 0%, rgb(0, 0, 255) 100%)")
        XCTAssertEqual((node(of: across, read)?[7] as? [String])?[0], "linear-gradient(90deg, rgb(255, 0, 0) 20%, rgb(0, 0, 255) 100%)")
        XCTAssertEqual((node(of: round, read)?[7] as? [String])?[0], "rgb(255, 0, 0)")
    }

    func test_recorder_aSearchFieldLooksLikeTheSystemsAndAnIconLeavesItsColorVisible() throws {
        let search = UISearchBar(frame: CGRect(x: 0, y: 0, width: 390, height: 56))
        let icon = UIImageView(image: UIImage(systemName: "heart.fill"))
        icon.contentMode = .scaleToFill
        icon.frame = CGRect(x: 10, y: 100, width: 40, height: 40)
        icon.tintColor = .white
        icon.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

        let read = try read([search, icon])

        let field = try XCTUnwrap(node(of: search.searchTextField, read)?[7] as? [String])
        XCTAssertNotEqual(field[0], "")
        XCTAssertEqual(field[2], "none")
        XCTAssertEqual(field[3], "10px")
        XCTAssertEqual((node(of: icon, read)?[7] as? [String])?[0], "rgb(255, 0, 0)")
        let inside = nodes(read.frame, kind: 4).first { $0[1] as? Int == read.recorder.nodeID(for: icon) }
        XCTAssertEqual(box(inside), [10, 10, 20, 20])
    }

    func test_recorder_viewsBesideEachOtherKeepTheSpaceBetweenThem() throws {
        let width = (240.0 - 2) / 3
        let buttons = (0..<3).map { index -> UIView in
            let view = UIView(frame: CGRect(x: CGFloat(index) * (width + 1), y: 0, width: width, height: 40))
            view.backgroundColor = .white
            return view
        }

        let read = try read(buttons)

        let places = buttons.compactMap { box(node(of: $0, read)) }
        XCTAssertEqual(places.count, 3)
        XCTAssertEqual(places[1][0] - (places[0][0] + places[0][2]), 1)
        XCTAssertEqual(places[2][0] - (places[1][0] + places[1][2]), 1)
        XCTAssertEqual(places[2][0] + places[2][2], 240)
    }

    func test_recorder_aLineAtTheEndOfARowIsInTheRowAndAShadowImageCoversNothing() throws {
        let row = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 43.67))
        row.clipsToBounds = true
        let line = UIView(frame: CGRect(x: 20, y: 43.67 - 1.0 / 3, width: 280, height: 1.0 / 3))
        line.backgroundColor = .gray
        row.addSubview(line)
        let ring = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { _ in
            UIColor.black.setStroke()
            UIBezierPath(rect: CGRect(x: 1, y: 1, width: 38, height: 38)).stroke()
        }
        let shadow = UIImageView(image: ring.resizableImage(withCapInsets: UIEdgeInsets(top: 19, left: 19, bottom: 19, right: 19)))
        shadow.frame = CGRect(x: 0, y: 100, width: 300, height: 300)

        let read = try read([row, shadow])

        XCTAssertEqual(box(node(of: line, read)), [20, 43, 280, 1])
        XCTAssertEqual(box(node(of: row, read))?[3], 44)
        XCTAssertEqual(nodes(read.frame, kind: 4).count, 0)

        // the row now starts so that it is a pixel lower than it is high, and its line moves up with its end
        row.frame.origin.y = 0.67
        row.frame.size.height = 43.33
        line.frame.origin.y = 43
        let moved = (read.recorder, try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000)))
        XCTAssertEqual(box(node(of: row, moved)), [0, 1, 300, 43])
        XCTAssertEqual(box(node(of: line, moved)), [20, 42, 280, 1])
    }

    func test_recorder_theTextOfATextViewIsInsideItsMarginsAndCutWhereItIsScrolled() throws {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let font = UIFont.systemFont(ofSize: 15)
        let still = UITextView(frame: CGRect(x: 10, y: 10, width: 300, height: 100))
        still.isEditable = false
        still.isScrollEnabled = false
        still.backgroundColor = .clear
        still.attributedText = NSAttributedString(string: "A comment", attributes: [.font: font, .paragraphStyle: paragraph])
        let long = UITextView(frame: CGRect(x: 10, y: 200, width: 300, height: 100))
        long.isEditable = false
        long.text = Array(repeating: "A line", count: 40).joined(separator: "\n")
        long.layoutIfNeeded()
        long.contentOffset = CGPoint(x: 0, y: 50)

        let read = try read([still, long])

        XCTAssertEqual(box(node(of: still, read)), [15, 18, 290, 84])
        let height = Double(((node(of: still, read)?[7] as? [String])?[10] ?? "").replacingOccurrences(of: "px", with: "")) ?? 0
        XCTAssertEqual(height, Double(font.lineHeight) + 4, accuracy: 0.1)

        let style = UIFont.preferredFont(forTextStyle: .subheadline)
        still.attributedText = NSAttributedString(string: "A comment", attributes: [.font: style])
        let restyled = (read.recorder, try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000)))
        let styled = Double(((node(of: still, restyled)?[7] as? [String])?[10] ?? "").replacingOccurrences(of: "px", with: "")) ?? 0
        XCTAssertEqual(styled, Double(style.lineHeight + style.leading), accuracy: 0.1)
        XCTAssertEqual(box(node(of: long, read)), [10, 200, 300, 100])
        let inside = nodes(read.frame, kind: 1).first { $0[1] as? Int == read.recorder.nodeID(for: long) }
        XCTAssertEqual(inside?[4] as? Int, -42)
        XCTAssertGreaterThan(inside?[6] as? Int ?? 0, 300)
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
        let inside = { (view: UIView) in (read.frame[4] as? [[Any]])?.first { $0[1] as? Int == read.recorder.nodeID(for: view) } }
        XCTAssertEqual(box(inside(segments))?[0], 202)
        XCTAssertEqual(box(inside(bar))?[0], 150)
    }

    func test_recorder_aVideoInALayerOfAViewIsUnderTheViewsInsideIt() throws {
        let holder = UIView(frame: CGRect(x: 10, y: 10, width: 300, height: 200))
        let video = CAMetalLayer()
        video.frame = CGRect(x: 0, y: 20, width: 300, height: 160)
        holder.layer.addSublayer(video)
        let title = UILabel(frame: CGRect(x: 20, y: 40, width: 100, height: 20))
        title.text = "Title"
        holder.addSubview(title)

        let read = try read([holder])

        let media = try XCTUnwrap(nodes(read.frame, kind: 5).first)
        XCTAssertEqual(box(media), [10, 30, 300, 160])
        let order = (read.frame[4] as? [[Any]])?.compactMap { $0[0] as? Int } ?? []
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: media[0] as? Int ?? 0)), try XCTUnwrap(order.firstIndex(of: read.recorder.nodeID(for: title))))
    }

    func test_recorder_aTextInNoColorIsNotRead() throws {
        let hidden = UILabel(frame: CGRect(x: 10, y: 10, width: 100, height: 20))
        hidden.text = "Back"
        hidden.textColor = .clear

        let read = try read([hidden])

        XCTAssertFalse("\(read.frame)".contains("Back"))
    }

    func test_recorder_aSwitchIsItsTrackAndItsKnob() throws {
        let on = UISwitch(frame: CGRect(x: 10, y: 10, width: 0, height: 0))
        on.isOn = true
        on.onTintColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        let off = UISwitch(frame: CGRect(x: 10, y: 60, width: 0, height: 0))

        let read = try read([on, off])

        let knobs = [on, off].map { view in
            (read.frame[4] as? [[Any]])?.first { $0[1] as? Int == read.recorder.nodeID(for: view) }
        }
        XCTAssertEqual((node(of: on, read)?[7] as? [String])?[0], "rgb(255, 0, 0)")
        XCTAssertEqual((knobs[0]?[7] as? [String])?[0], "rgb(255, 255, 255)")
        XCTAssertGreaterThan(box(knobs[0])?[0] ?? 0, 10)
        XCTAssertEqual(box(knobs[1])?[0], 2)
    }

    func test_recorder_aBlurHasTheToneOfItsStyle() throws {
        let views = [UIBlurEffect.Style.systemUltraThinMaterial, .systemThinMaterialDark, .dark, .systemMaterial].map { style -> UIVisualEffectView in
            let view = UIVisualEffectView(effect: UIBlurEffect(style: style))
            view.frame = CGRect(x: 0, y: 0, width: 300, height: 80)
            return view
        }

        let read = try read(views)

        XCTAssertEqual(views.map { (node(of: $0, read)?[7] as? [String])?[0] },
                       ["rgba(247, 247, 247, 0.40)", "rgba(28, 28, 28, 0.60)", "rgba(28, 28, 28, 0.94)", "rgba(247, 247, 247, 0.94)"])
    }

    func test_recorder_theFaintLineOfABarIsRead() throws {
        final class TestBackgroundShadowImageView: UIImageView {}
        func dot(_ color: UIColor) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in color.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        }
        func line(_ color: UIColor, y: CGFloat) -> UIImageView {
            let view = TestBackgroundShadowImageView(image: dot(color))
            view.frame = CGRect(x: 0, y: y, width: 390, height: 1)
            return view
        }
        let system = line(UIColor(white: 1, alpha: 0.04), y: 10)
        let own = line(UIColor(red: 1, green: 0, blue: 0, alpha: 1), y: 20)
        let hidden = line(.clear, y: 30)

        let read = try read([system, own, hidden])

        XCTAssertEqual((node(of: system, read)?[7] as? [String])?[0], "rgba(0, 0, 0, 0.04)")
        XCTAssertEqual((node(of: own, read)?[7] as? [String])?[0], "rgb(255, 0, 0)")
        XCTAssertEqual(read.recorder.nodeID(for: hidden), read.recorder.nodeID(for: try XCTUnwrap(hidden.superview)), "not a node of its own")
    }

    func test_recorder_aDiagonalGradientRunsAsTheLayerStretchesIt() throws {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let diagonal = CAGradientLayer()
        diagonal.frame = view.bounds
        diagonal.colors = [UIColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor, UIColor(red: 0, green: 0, blue: 1, alpha: 1).cgColor]
        diagonal.startPoint = .zero
        diagonal.endPoint = CGPoint(x: 1, y: 1)
        let radial = CAGradientLayer()
        radial.type = .radial
        radial.frame = view.bounds
        radial.colors = diagonal.colors
        radial.startPoint = CGPoint(x: 0.5, y: 0.5)
        radial.endPoint = CGPoint(x: 1, y: 1)
        view.layer.addSublayer(diagonal)
        view.layer.addSublayer(radial)

        let read = try read([view])
        func fill(_ layer: CALayer) -> String? { (node(read.frame, id: read.recorder.nodeID(forObject: layer).intValue)?[7] as? [String])?[0] }

        XCTAssertEqual(fill(diagonal), "linear-gradient(153deg, rgb(255, 0, 0) 0%, rgb(0, 0, 255) 100%)")
        XCTAssertEqual(fill(radial), "radial-gradient(50% 50% at 50% 50%, rgb(255, 0, 0) 0%, rgb(0, 0, 255) 100%)")
    }

    func test_recorder_linesAndOutlinesTheAppAddsAsLayersAreRead() throws {
        let view = UIView(frame: CGRect(x: 10, y: 10, width: 200, height: 100))
        let line = CAShapeLayer()
        let straight = UIBezierPath()
        straight.move(to: CGPoint(x: 20, y: 0))
        straight.addLine(to: CGPoint(x: 20, y: 100))
        line.path = straight.cgPath
        line.strokeColor = UIColor(red: 0, green: 0, blue: 1, alpha: 1).cgColor
        line.lineWidth = 2
        let ring = CAShapeLayer()
        ring.path = UIBezierPath(ovalIn: CGRect(x: 50, y: 10, width: 40, height: 40)).cgPath
        ring.fillColor = nil
        ring.strokeColor = line.strokeColor
        ring.lineWidth = 2
        let edge = CALayer()
        edge.frame = CGRect(x: 0, y: 99.5, width: 200, height: 0.5)
        edge.backgroundColor = UIColor(red: 0, green: 0, blue: 0, alpha: 1).cgColor
        [line, ring, edge].forEach(view.layer.addSublayer)
        for shape in [line, ring] { shape.frame = view.bounds }

        let read = try read([view])
        func read_(_ layer: CALayer) -> [Any]? { node(read.frame, id: read.recorder.nodeID(forObject: layer).intValue) }

        XCTAssertEqual(Array(read_(line)?[3...6] ?? []) as? [Int], [29, 10, 2, 100])
        XCTAssertEqual((read_(line)?[7] as? [String])?[0], "rgb(0, 0, 255)")
        XCTAssertEqual(Array(read_(ring)?[3...6] ?? []) as? [Int], [59, 19, 42, 42])
        XCTAssertEqual((read_(ring)?[7] as? [String])?[2], "2px solid rgb(0, 0, 255)")
        XCTAssertEqual((read_(ring)?[7] as? [String])?[3], "21px")
        XCTAssertEqual((read_(edge)?[7] as? [String])?[0], "rgba(0, 0, 0, 0.50)", "a line thinner than a pixel is fainter, not thicker")
    }

    func test_recorder_aLineInVibrancyIsASeparator() throws {
        let vibrancy = UIVisualEffectView(effect: UIVibrancyEffect(blurEffect: UIBlurEffect(style: .regular)))
        vibrancy.frame = CGRect(x: 0, y: 0, width: 300, height: 1)
        let line = UIView(frame: vibrancy.bounds)
        line.backgroundColor = .white
        vibrancy.contentView.addSubview(line)

        let read = try read([vibrancy])

        XCTAssertEqual((node(of: line, read)?[7] as? [String])?[0], "rgba(60, 60, 67, 0.29)")
    }

    func test_recorder_aSpinnerIsARingOfDotsInItsColor() throws {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.color = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        spinner.startAnimating()

        spinner.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        spinner.backgroundColor = UIColor(red: 1, green: 1, blue: 1, alpha: 0.5)

        let read = try read([spinner])
        let id = read.recorder.nodeID(for: spinner)
        let ring = (read.frame[4] as? [[Any]])?.first { $0[1] as? Int == id }

        XCTAssertEqual((node(of: spinner, read)?[7] as? [String])?[0], "rgba(255, 255, 255, 0.50)")
        XCTAssertEqual((node(of: spinner, read)?[7] as? [String])?[2], "")
        XCTAssertEqual(Array(ring?[3...6] ?? []) as? [Int], [185, 390, 20, 20], "in the middle, whatever the size of its view")
        XCTAssertEqual((ring?[7] as? [String])?[2], "3px dotted rgb(255, 0, 0)")
        XCTAssertEqual((ring?[7] as? [String])?[3], "10px")
        XCTAssertEqual(nodes(read.frame, kind: 4).count, 0)
    }

    func test_recorder_anImageWithNoSizeIsNoPicture() throws {
        let empty = UIImageView(image: UIImage())
        empty.frame = CGRect(x: 0, y: 0, width: 300, height: 50)

        XCTAssertEqual(nodes(try read([empty]).frame, kind: 4).count, 0)
    }

    func test_recorder_aPictureThatIsOnlyAFrameDoesNotCoverWhatIsUnderIt() throws {
        func picture(_ draw: @escaping (UIBezierPath) -> Void) -> UIImageView {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let view = UIImageView(image: UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: format).image { _ in
                UIColor.red.set()
                draw(UIBezierPath(ovalIn: CGRect(x: 16, y: 16, width: 68, height: 68)))
            })
            view.frame = CGRect(x: 10, y: 10, width: 100, height: 100)
            return view
        }
        let ring = picture { $0.lineWidth = 4; $0.stroke() }
        let disc = picture { $0.fill() }

        let read = try read([ring, disc])

        XCTAssertEqual(node(of: ring, read)?[2] as? Int, 0)
        XCTAssertEqual((node(of: ring, read)?[7] as? [String])?[2], "1px solid rgba(128, 128, 128, 0.40)")
        XCTAssertEqual(node(of: disc, read)?[2] as? Int, 4)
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

    func test_recorder_aDrawingAroundAnotherViewDoesNotCoverIt() throws {
        final class Drawing: UIView {
            override func draw(_ rect: CGRect) { UIColor.red.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        }
        func drawing(_ frame: CGRect) -> UIView {
            let view = Drawing(frame: frame)
            view.backgroundColor = .clear
            return view
        }
        let photo = UIView(frame: CGRect(x: 20, y: 20, width: 70, height: 70))
        photo.backgroundColor = .green
        let around = drawing(CGRect(x: 10, y: 10, width: 90, height: 90))
        let alone = drawing(CGRect(x: 10, y: 200, width: 90, height: 90))
        [around, alone].forEach { $0.layer.displayIfNeeded() }

        let holder = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 120))
        holder.addSubview(photo)

        let read = try read([holder, around, alone])

        XCTAssertNotNil(node(of: photo, read))
        XCTAssertEqual(nodes(read.frame, kind: 4).count, 1)
        XCTAssertEqual(node(of: alone, read)?[2] as? Int, 4)
    }

    func test_recorder_theKnobOfASliderHasAShadowAndItsTrackNone() throws {
        let slider = UISlider(frame: CGRect(x: 20, y: 100, width: 300, height: 30))
        slider.value = 0.5
        slider.layoutIfNeeded()

        let read = try read([slider])
        let shadowed = (read.frame[4] as? [[Any]])?.filter { ($0[7] as? [String])?[9] == "0px 1px 4px rgba(0, 0, 0, 0.25)" } ?? []

        XCTAssertEqual(shadowed.count, 1)
        XCTAssertEqual(shadowed.first?[5] as? Int, shadowed.first?[6] as? Int, "the round knob")
    }

    func test_recorder_aLabelLowerThanItsLineKeepsItsLettersInTheMiddle() throws {
        let low = UILabel(frame: CGRect(x: 10, y: 10, width: 300, height: 21))
        low.font = .systemFont(ofSize: 27)
        low.text = "3 hours ago"

        XCTAssertEqual((node(of: low, try read([low]))?[7] as? [String])?[10], "21px")
    }

    func test_recorder_aShapeInALayerWithNoSizeIsRead() throws {
        let view = UIView(frame: CGRect(x: 10, y: 10, width: 200, height: 100))
        let dot = CAShapeLayer()
        dot.path = UIBezierPath(ovalIn: CGRect(x: 20, y: 30, width: 14, height: 14)).cgPath
        dot.fillColor = UIColor(red: 0, green: 0, blue: 1, alpha: 1).cgColor
        view.layer.addSublayer(dot)

        let read = try read([view])
        let dotNode = node(read.frame, id: read.recorder.nodeID(forObject: dot).intValue)

        XCTAssertEqual(Array(dotNode?[3...6] ?? []) as? [Int], [30, 40, 14, 14])
        XCTAssertEqual((dotNode?[7] as? [String])?[0], "rgb(0, 0, 255)")
        XCTAssertEqual((dotNode?[7] as? [String])?[3], "7px")
    }

    func test_recorder_theImageOfABarIsAColorAndNoPicture() throws {
        final class TestBarBackground: UIView {}
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bar = TestBarBackground(frame: CGRect(x: 0, y: 0, width: 390, height: 44))
        let image = UIImageView(image: UIGraphicsImageRenderer(size: CGSize(width: 390, height: 44), format: format).image { _ in
            UIColor(red: 1, green: 0, blue: 0, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 390, height: 44))
        })
        bar.addSubview(image)

        let read = try read([bar])

        XCTAssertEqual(nodes(read.frame, kind: 4).count, 0)
        XCTAssertEqual((node(of: image, read)?[7] as? [String])?[0], "rgb(255, 0, 0)")
    }

    func test_recorder_aPlaceholderHasTheLookTheAppGaveIt() throws {
        let field = UITextField(frame: CGRect(x: 10, y: 10, width: 200, height: 40))
        field.attributedPlaceholder = NSAttributedString(string: "Email", attributes: [.foregroundColor: UIColor(red: 1, green: 0, blue: 0, alpha: 1), .font: UIFont.systemFont(ofSize: 12)])

        let read = try read([field])

        XCTAssertEqual((node(of: field, read)?[7] as? [String])?[1], "rgb(255, 0, 0)")
        XCTAssertEqual((node(of: field, read)?[7] as? [String])?[4], "12px")
    }

    func test_recorder_theShadowBesideASlidingScreenIsNoPicture() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 9, height: 20), format: format).image { _ in UIColor.gray.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 5, height: 20)) }
        let shadow = UIImageView(image: image)
        shadow.frame = CGRect(x: 100, y: 0, width: 9, height: 800)
        let picture = UIImageView(image: image)
        picture.frame = CGRect(x: 200, y: 0, width: 9, height: 20)

        let read = try read([shadow, picture])

        XCTAssertEqual(nodes(read.frame, kind: 4).count, 1)
        XCTAssertEqual(node(of: picture, read)?[2] as? Int, 4)
    }

    func test_recorder_aSmallFreeShapeIsAnIconAndOnlyTheRoundCornersAreRound() throws {
        final class Shape: UIView {
            override class var layerClass: AnyClass { CAShapeLayer.self }
        }
        let triangle = UIBezierPath()
        triangle.move(to: .zero)
        triangle.addLine(to: CGPoint(x: 24, y: 0))
        triangle.addLine(to: CGPoint(x: 0, y: 24))
        triangle.close()
        let icon = Shape(frame: CGRect(x: 10, y: 10, width: 24, height: 24))
        (icon.layer as? CAShapeLayer)?.path = triangle.cgPath
        (icon.layer as? CAShapeLayer)?.fillColor = UIColor(red: 0, green: 0, blue: 1, alpha: 1).cgColor
        let cross = UIBezierPath(rect: CGRect(x: 0, y: 9, width: 20, height: 2))
        cross.append(UIBezierPath(rect: CGRect(x: 9, y: 0, width: 2, height: 20)))
        let plus = Shape(frame: CGRect(x: 60, y: 10, width: 20, height: 20))
        (plus.layer as? CAShapeLayer)?.path = cross.cgPath
        let row = UIView(frame: CGRect(x: 10, y: 60, width: 300, height: 44))
        row.backgroundColor = .white
        row.layer.cornerRadius = 10
        row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]

        let read = try read([icon, plus, row])

        XCTAssertEqual(node(of: icon, read)?[2] as? Int, 4)
        XCTAssertEqual(node(of: plus, read)?[2] as? Int, 4, "a cross is an icon and not a box")
        XCTAssertEqual((node(of: icon, read)?[7] as? [String])?[0], "rgba(0, 0, 255, 0.35)")
        XCTAssertEqual((node(of: row, read)?[7] as? [String])?[3], "10px 10px 0px 0px")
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

    func test_recorder_aLayerThatClipsHasNoShadow() throws {
        let card = UIView(frame: CGRect(x: 10, y: 10, width: 100, height: 100))
        card.backgroundColor = .white
        card.layer.shadowOpacity = 0.5
        card.layer.shadowRadius = 4

        let read = try read([card])
        XCTAssertNotEqual((node(of: card, read)?[7] as? [String])?[9], "")

        card.clipsToBounds = true
        let clipped = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        XCTAssertEqual((node(of: card, (read.recorder, clipped))?[7] as? [String])?[9], "")
    }
}
#endif
