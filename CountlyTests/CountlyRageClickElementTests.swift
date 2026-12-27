//
//  CountlyRageClickElementTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

#if os(iOS)

import UIKit
import XCTest
@testable import Countly

private final class PrivateView: UIView {}

private final class GenericView<Content>: UIView {}

enum RageClickTestViews {
    final class NestedView: UIView {}
}

/// What a rage click says about the tapped element, and the elements that are left out.
final class CountlyRageClickElementTests: CountlyRageClickTestCase {

    /**
     * <pre>
     * An element is named by its class and ID, or after up to two views it is in. A control or a cell stands for what
     * is in it.
     *
     * 1- Tap views with and without IDs, in containers, in a cell and in a button, 4 times each
     * 2- Verify their names: an ID that looks generated or like a text is left out, and a name ends at 128 characters
     * </pre>
     */
    func test_elementNames() {
        start()

        let label = UILabel()
        button.addSubview(label)
        XCTAssertEqual("UIButton#pay", nameOfRageClick(on: label))

        let cell = UITableViewCell()
        let cellImage = UIImageView()
        cell.contentView.addSubview(cellImage)
        window.addSubview(cell)
        cell.accessibilityIdentifier = "cart.row"
        XCTAssertEqual("UITableViewCell#cart.row", nameOfRageClick(on: cellImage))

        let image = UIImageView()
        let scrollView = UIScrollView()
        let stack = UIStackView()
        scrollView.addSubview(image)
        stack.addSubview(scrollView)
        window.addSubview(stack)
        XCTAssertEqual("UIStackView > UIScrollView > UIImageView", nameOfRageClick(on: image))

        image.accessibilityIdentifier = "item-4711"
        scrollView.accessibilityIdentifier = "Jane Doe"
        XCTAssertEqual("UIStackView > UIScrollView > UIImageView", nameOfRageClick(on: image))

        scrollView.accessibilityIdentifier = "photos"
        XCTAssertEqual("UIScrollView#photos > UIImageView", nameOfRageClick(on: image))

        image.accessibilityIdentifier = String(repeating: "a", count: 200)
        XCTAssertEqual("UIImageView#" + String(repeating: "a", count: 116), nameOfRageClick(on: image))

        XCTAssertEqual("UIWindow", nameOfRageClick(on: window))
    }

    /**
     * <pre>
     * A Swift class is named without its module and without the parts the runtime adds for a private, generic or nested
     * class.
     *
     * 1- Tap a view of a private, a generic and a nested class 4 times each
     * 2- Verify the names are the ones in the code
     * </pre>
     */
    func test_elementNames_ofSwiftClasses() {
        start()

        for (view, name) in [
            (PrivateView(), "PrivateView"), (GenericView<[String: Int]>(), "GenericView"),
            (RageClickTestViews.NestedView(), "NestedView")
        ] {
            window.addSubview(view)
            XCTAssertEqual("UIWindow > " + name, nameOfRageClick(on: view))
        }
    }

    /**
     * <pre>
     * A view marked as tapped fast on purpose is left out with the views inside it, and so is a stepper.
     *
     * 1- Mark a container and tap a button in it 4 times, and tap a stepper and a view inside it 4 times
     * 2- Verify nothing is recorded
     * </pre>
     */
    func test_ignoredViews() {
        start()

        let container = UIView()
        container.accessibilityIdentifier = "quantity cly_frustration_ignore"
        container.addSubview(button)
        window.addSubview(container)
        taps(4, on: button)

        let stepper = UIStepper()
        let stepperPart = UIView()
        stepper.addSubview(stepperPart)
        window.addSubview(stepper)
        time += 2
        taps(4, on: stepper)
        time += 2
        taps(4, on: stepperPart)

        XCTAssertEqual(0, rageClicks().count)
    }

    /**
     * <pre>
     * A tap counts for the element the finger went down on, also when the app replaces its view before the finger goes
     * up.
     *
     * 1- Tap a button 4 times that leaves the window during each tap, and verify its name
     * 2- Mark the container of the button, tap 4 times in the same way, and verify nothing more is recorded
     * </pre>
     */
    func test_aTap_countsForTheElementItStartedOn() {
        start()
        let container = UIView()
        container.addSubview(button)
        window.addSubview(container)
        let tapWhileTheButtonLeaves = { [self] in
            time += 0.1875
            send(.began, button)
            button.removeFromSuperview()
            time += 0.0625
            send(.ended, button)
            container.addSubview(button)
        }

        (0..<4).forEach { _ in tapWhileTheButtonLeaves() }
        XCTAssertEqual(["UIButton#pay"], rageClicks().map { $0.segmentation["sel"] as? String })

        container.accessibilityIdentifier = "cly_frustration_ignore"
        time += 2
        (0..<4).forEach { _ in tapWhileTheButtonLeaves() }
        XCTAssertEqual(1, rageClicks().count)
    }

    /**
     * <pre>
     * Taps in a window above the normal level, such as the keyboard, are left out.
     *
     * 1- Raise the window and tap 4 times
     * 2- Verify nothing is recorded
     * </pre>
     */
    func test_windowsAboveTheNormalLevel_areNotFollowed() {
        start()

        window.windowLevel = .statusBar
        taps(4, on: button)
        XCTAssertEqual(0, rageClicks().count)
    }

    /**
     * <pre>
     * The pages this SDK shows in the window of the app, such as the star rating dialog, are left out.
     *
     * 1- Tap a button on such a page 4 times
     * 2- Verify nothing is recorded
     * </pre>
     */
    func test_pagesOfTheSDK_areLeftOut() {
        start()

        let page = CLYInternalViewController()
        let star = UIButton()
        page.view.addSubview(star)
        window.addSubview(page.view)
        taps(4, on: star)

        XCTAssertEqual(0, rageClicks().count)
    }
}

#endif
