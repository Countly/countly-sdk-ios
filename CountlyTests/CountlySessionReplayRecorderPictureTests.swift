//
//  CountlySessionReplayRecorderPictureTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// How the recorder reads pictures, icons, videos and what a view draws itself.
final class CountlySessionReplayRecorderPictureTests: CountlySessionReplayTestCase {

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
        let bubbleRadius = pixels((node(of: bubble, read)?[7] as? [String])?[3])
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

        XCTAssertEqual(nodes(drawn, kind: 4).map { $0[0] as? Int },
                       [read.recorder.nodeID(for: chart), read.recorder.nodeID(for: pay)])
        XCTAssertEqual(nodes(drawn, kind: 2).map { $0[0] as? Int }, [read.recorder.nodeID(for: plain)])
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
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: media[0] as? Int ?? 0)),
                                  try XCTUnwrap(order.firstIndex(of: read.recorder.nodeID(for: title))))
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
            let size = CGSize(width: 100, height: 100)
            let view = UIImageView(image: UIGraphicsImageRenderer(size: size, format: format).image { _ in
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

    func test_recorder_aDrawingAroundAnotherViewDoesNotCoverIt() throws {
        final class Drawing: UIView {
            override func draw(_ rect: CGRect) {
                UIColor.red.setFill()
                UIRectFill(CGRect(x: 0, y: 0, width: 4, height: 4))
            }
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
        let shadow = UIImageView(image: ring
            .resizableImage(withCapInsets: UIEdgeInsets(top: 19, left: 19, bottom: 19, right: 19)))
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
}
#endif
