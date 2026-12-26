//
//  CountlySessionReplayRecorderShapeTests.swift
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

/// How the recorder reads borders, gradients, shadows, masks and the shapes of layers.
final class CountlySessionReplayRecorderShapeTests: CountlySessionReplayTestCase {

    func test_recorder_readsCardsAtTheEdgeOfAPageAndNotThePageBesideIt() throws {
        let pager = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        pager.isPagingEnabled = true
        pager.contentSize = CGSize(width: 780, height: 600)
        for index in 0...1 {
            let card = UIView(frame: CGRect(x: 390 * index + 8, y: 8, width: 80, height: 40))
            card.backgroundColor = .white
            card.clipsToBounds = true
            let label = UILabel(frame: card.bounds)
            label.text = index == 0 ? "Search" : "Unseen"
            card.addSubview(label)
            pager.addSubview(card)
        }

        let nodes = try XCTUnwrap(read([pager]).frame[4] as? [[Any]])
        let texts = nodes.compactMap { $0[8] as? String }

        XCTAssertEqual(texts, ["Search"])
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

    func test_recorder_aGradientKeepsItsColorsAndItsDirection() throws {
        final class Card: UIView {
            override class var layerClass: AnyClass { CAGradientLayer.self }
        }
        let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor
        let blue = UIColor(red: 0, green: 0, blue: 1, alpha: 1).cgColor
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

        XCTAssertEqual((node(of: down, read)?[7] as? [String])?[0],
                       "linear-gradient(180deg, rgb(255, 0, 0) 0%, rgb(0, 0, 255) 100%)")
        XCTAssertEqual((node(of: across, read)?[7] as? [String])?[0],
                       "linear-gradient(90deg, rgb(255, 0, 0) 20%, rgb(0, 0, 255) 100%)")
        XCTAssertEqual((node(of: round, read)?[7] as? [String])?[0], "rgb(255, 0, 0)")
    }

    func test_recorder_aDiagonalGradientRunsAsTheLayerStretchesIt() throws {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let diagonal = CAGradientLayer()
        diagonal.frame = view.bounds
        diagonal.colors = [
            UIColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor, UIColor(red: 0, green: 0, blue: 1, alpha: 1).cgColor
        ]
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
        func fill(_ layer: CALayer) -> String? {
            (node(read.frame, id: read.recorder.nodeID(forObject: layer).intValue)?[7] as? [String])?[0]
        }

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
        XCTAssertEqual((read_(edge)?[7] as? [String])?[0], "rgba(0, 0, 0, 0.50)",
                       "a line thinner than a pixel is fainter, not thicker")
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
        let radius = pixels((node(of: avatar, read)?[7] as? [String])?[3])
        XCTAssertEqual(radius, 20, accuracy: 1)
        XCTAssertEqual(box(node(of: card, read)), [10, 140, 300, 100])
        XCTAssertEqual((node(of: card, read)?[7] as? [String])?[3], "")
        XCTAssertEqual(box(node(of: label, read)), [20, 20, 100, 20], "what is inside keeps its place on the screen")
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
        let radius = pixels((node(of: bubble, read)?[7] as? [String])?[3])
        XCTAssertEqual(radius, 8, accuracy: 1.5)
    }
}
#endif
