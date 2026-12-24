//
//  CountlySessionReplayRecorderControlTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// How the recorder reads the controls, bars and blurs of the system.
final class CountlySessionReplayRecorderControlTests: CountlySessionReplayTestCase {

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

    func test_recorder_theKnobOfASliderIsRoundAndWithoutItsShadow() throws {
        let slider = UISlider(frame: CGRect(x: 10, y: 10, width: 200, height: 31))
        slider.value = 0.5

        let read = try read([slider])

        let white = (read.frame[4] as? [[Any]])?.filter { ($0[7] as? [String])?[0] == "rgb(255, 255, 255)" } ?? []
        XCTAssertEqual(white.count, 1)
        let knob = try XCTUnwrap(box(white.first))
        // round, or a capsule from iOS 26 on
        XCTAssertEqual(Double(knob[2]), knob[2] == knob[3] ? 28 : 37, accuracy: 4)
        XCTAssertEqual(Double(knob[3]), 26, accuracy: 6)
        XCTAssertEqual(pixels((white.first?[7] as? [String])?[3]), Double(knob[3]) / 2, accuracy: 1)
        XCTAssertEqual(nodes(read.frame, kind: 4).count, 0)
    }

    func test_recorder_theKnobOfASliderHasAShadowAndItsTrackNone() throws {
        let slider = UISlider(frame: CGRect(x: 20, y: 100, width: 300, height: 30))
        slider.value = 0.5
        slider.layoutIfNeeded()

        let read = try read([slider])
        let all = try XCTUnwrap(read.frame[4] as? [[Any]])
        let shadowed = all.filter { ($0[7] as? [String])?[9].isEmpty == false }

        XCTAssertEqual(shadowed.count, 1, "\(all)")
        XCTAssertEqual(try XCTUnwrap(box(shadowed.first))[3], 26, accuracy: 6, "the knob, and not the track")
    }

    func test_recorder_aCapsuleIsAsRoundAsItsHeightAllows() throws {
        let slider = UISlider(frame: CGRect(x: 20, y: 100, width: 300, height: 30))
        let knob = UIView(frame: CGRect(x: 100, y: 3, width: 37, height: 24))
        let line = UIView(frame: CGRect(x: 0, y: 12, width: 300, height: 6))
        let layer = CALayer()
        layer.frame = CGRect(x: 200, y: 3, width: 37, height: 24)
        layer.backgroundColor = UIColor.red.cgColor
        layer.cornerRadius = .nan
        let holder = UIView(frame: slider.bounds)
        holder.layer.addSublayer(layer)
        slider.addSubview(holder)
        for view in [knob, line] {
            view.backgroundColor = .red
            view.layer.cornerRadius = .nan
            slider.addSubview(view)
        }

        let read = try read([slider])
        let looks = [knob, line].map { node(of: $0, read)?[7] as? [String] }

        XCTAssertEqual(looks.map { $0?[3] }, ["12px", "3px"])
        let shadow = "0px 1px 4px rgba(0, 0, 0, 0.25)"
        XCTAssertEqual(looks.map { $0?[9] }, [shadow, ""])
        let layerLook = node(read.frame, id: read.recorder.nodeID(forObject: layer).intValue)?[7] as? [String]
        XCTAssertEqual([layerLook?[3], layerLook?[9]], ["12px", shadow], "a knob that is only a layer")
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

    func test_recorder_aSwitchIsItsTrackAndItsKnob() throws {
        let switchedOn = UISwitch(frame: CGRect(x: 10, y: 10, width: 0, height: 0))
        switchedOn.isOn = true
        switchedOn.onTintColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        let switchedOff = UISwitch(frame: CGRect(x: 10, y: 60, width: 0, height: 0))

        let read = try read([switchedOn, switchedOff])

        let knobs = [switchedOn, switchedOff].map { view in
            (read.frame[4] as? [[Any]])?.first { $0[1] as? Int == read.recorder.nodeID(for: view) }
        }
        XCTAssertEqual((node(of: switchedOn, read)?[7] as? [String])?[0], "rgb(255, 0, 0)")
        XCTAssertEqual((knobs[0]?[7] as? [String])?[0], "rgb(255, 255, 255)")
        XCTAssertGreaterThan(box(knobs[0])?[0] ?? 0, 10)
        XCTAssertEqual(box(knobs[1])?[0], 2)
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
        XCTAssertEqual(Array(ring?[3...6] ?? []) as? [Int], [185, 390, 20, 20],
                       "in the middle, whatever the size of its view")
        XCTAssertEqual((ring?[7] as? [String])?[2], "3px dotted rgb(255, 0, 0)")
        XCTAssertEqual((ring?[7] as? [String])?[3], "10px")
        XCTAssertEqual(nodes(read.frame, kind: 4).count, 0)
    }

    func test_recorder_theImageOfABarIsAColorAndNoPicture() throws {
        final class TestBarBackground: UIView {}
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bar = TestBarBackground(frame: CGRect(x: 0, y: 0, width: 390, height: 44))
        let size = CGSize(width: 390, height: 44)
        let image = UIImageView(image: UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor(red: 1, green: 0, blue: 0, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 390, height: 44))
        })
        bar.addSubview(image)

        let read = try read([bar])

        XCTAssertEqual(nodes(read.frame, kind: 4).count, 0)
        XCTAssertEqual((node(of: image, read)?[7] as? [String])?[0], "rgb(255, 0, 0)")
    }

    func test_recorder_theFaintLineOfABarIsRead() throws {
        final class TestBackgroundShadowImageView: UIImageView {}
        func dot(_ color: UIColor) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
                color.setFill()
                UIRectFill(CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }
        func line(_ color: UIColor, top: CGFloat) -> UIImageView {
            let view = TestBackgroundShadowImageView(image: dot(color))
            view.frame = CGRect(x: 0, y: top, width: 390, height: 1)
            return view
        }
        let system = line(UIColor(white: 1, alpha: 0.04), top: 10)
        let own = line(UIColor(red: 1, green: 0, blue: 0, alpha: 1), top: 20)
        let hidden = line(.clear, top: 30)

        let read = try read([system, own, hidden])

        XCTAssertEqual((node(of: system, read)?[7] as? [String])?[0], "rgba(0, 0, 0, 0.04)")
        XCTAssertEqual((node(of: own, read)?[7] as? [String])?[0], "rgb(255, 0, 0)")
        XCTAssertEqual(read.recorder.nodeID(for: hidden),
                       read.recorder.nodeID(for: try XCTUnwrap(hidden.superview)), "not a node of its own")
    }

    func test_recorder_aLineInVibrancyIsASeparator() throws {
        let vibrancy = UIVisualEffectView(effect: UIVibrancyEffect(blurEffect: UIBlurEffect(style: .regular)))
        vibrancy.frame = CGRect(x: 0, y: 0, width: 300, height: 1)
        let line = UIView(frame: vibrancy.bounds)
        line.backgroundColor = .white
        vibrancy.contentView.addSubview(line)

        let read = try read([vibrancy])

        var alpha: CGFloat = 0
        UIColor.separator.resolvedColor(with: line.traitCollection).getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual((node(of: line, read)?[7] as? [String])?[0], String(format: "rgba(60, 60, 67, %.2f)", alpha))
    }

    func test_recorder_aBlurHasTheToneOfItsStyle() throws {
        let styles = [UIBlurEffect.Style.systemUltraThinMaterial, .systemThinMaterialDark, .dark, .systemMaterial]
        let views = styles.map { style -> UIVisualEffectView in
            let view = UIVisualEffectView(effect: UIBlurEffect(style: style))
            view.frame = CGRect(x: 0, y: 0, width: 300, height: 80)
            return view
        }

        let read = try read(views)

        XCTAssertEqual(views.map { (node(of: $0, read)?[7] as? [String])?[0] },
                       ["rgba(247, 247, 247, 0.40)", "rgba(28, 28, 28, 0.60)",
                        "rgba(28, 28, 28, 0.94)", "rgba(247, 247, 247, 0.94)"])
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

    func test_recorder_theShadowBesideASlidingScreenIsNoPicture() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 9, height: 20), format: format).image { _ in
            UIColor.gray.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 5, height: 20))
        }
        let shadow = UIImageView(image: image)
        shadow.frame = CGRect(x: 100, y: 0, width: 9, height: 800)
        let picture = UIImageView(image: image)
        picture.frame = CGRect(x: 200, y: 0, width: 9, height: 20)

        let read = try read([shadow, picture])

        XCTAssertEqual(nodes(read.frame, kind: 4).count, 1)
        XCTAssertEqual(node(of: picture, read)?[2] as? Int, 4)
    }

    /// A key as a keypad of an app has it.
    private func key(_ title: String, at x: CGFloat) -> UIButton {
        let key = UIButton(type: .system)
        key.frame = CGRect(x: x, y: 0, width: 80, height: 60)
        key.backgroundColor = .white
        key.setTitle(title, for: .normal)
        return key
    }

    /// Shows a key as pressed: dimmed, smaller, in another color and with a box laid over it.
    private func press(_ key: UIButton) {
        key.isHighlighted = true
        key.backgroundColor = .blue
        key.titleLabel?.alpha = 0.2
        key.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        let glow = UIView(frame: CGRect(x: 10, y: 10, width: 20, height: 20))
        glow.backgroundColor = .red
        key.addSubview(glow)
    }

    private func isUnchanged(_ hide: (UIView) -> Void) throws -> Bool {
        let pad = UIView(frame: CGRect(x: 0, y: 100, width: 300, height: 60))
        let pressed = key("5", at: 0)
        pad.addSubview(pressed)
        pad.addSubview(key("6", at: 100))
        hide(pad)
        let read = try read([pad])
        press(pressed)
        let after = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        return NSArray(array: read.frame[4] as? [[Any]] ?? []).isEqual(to: after[4] as? [[Any]] ?? [])
    }

    func test_recorder_aHiddenKeyDoesNotTellThatItIsPressed() throws {
        XCTAssertFalse(try isUnchanged { _ in }, "a key that is not hidden")
        XCTAssertTrue(try isUnchanged { CountlySessionReplayRecorder.setView($0, masked: true) })
        XCTAssertTrue(try isUnchanged { CountlySessionReplayRecorder.setView($0, blocked: true) })
        XCTAssertTrue(try isUnchanged { pad in pad.subviews.forEach { CountlySessionReplayRecorder.setView($0, masked: true) } })
        XCTAssertTrue(try isUnchanged { pad in
            let marker = CountlySessionReplayMarkerView(frame: pad.bounds)
            marker.isActive = true
            pad.addSubview(marker)
        })
    }

    func test_recorder_whatIsMaskedStillFollowsItsTextItsPlaceAndAFadeIn() throws {
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        label.text = "12"
        label.alpha = 0.3
        CountlySessionReplayRecorder.setView(label, masked: true)
        let read = try read([label])
        label.text = "12345"
        label.alpha = 1
        label.frame.origin.y = 200

        let after = try XCTUnwrap(read.recorder.captureFrame(true, timestamp: 2000))
        let shown = try XCTUnwrap(node(after, id: read.recorder.nodeID(for: label)))
        XCTAssertEqual(shown[8] as? String, "*****")
        XCTAssertEqual(shown[4] as? Int, (node(of: label, read)?[4] as? Int).map { $0 + 200 })
        XCTAssertEqual((shown[7] as? [String])?[8], "1")
    }
}
#endif
