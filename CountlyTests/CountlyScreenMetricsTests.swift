//
//  CountlyScreenMetricsTests.swift
//  CountlyTests
//
//  Covers screen-metric helpers refactored on the `mainscreen_dpc` branch:
//  - CountlyCommon.getWindowSize() — used for content/feedback view sizing.
//  - CountlyDeviceInfo.resolution() — used for the `_resolution` metric.
//
//  These tests are written to work both in a hosted XCTest bundle (where
//  UIApplication has connected window scenes) and in a logic-test bundle
//  (where no scene is attached). They assert *property* invariants rather
//  than concrete sizes so they hold across hosts and devices.
//

import XCTest
@testable import Countly

#if os(iOS)
class CountlyScreenMetricsTests: CountlyBaseTestCase {

    override func setUp() {
        super.setUp()
        Countly.sharedInstance().halt(true)
    }

    override func tearDown() {
        Countly.sharedInstance().halt(true)
        super.tearDown()
    }

    // MARK: - getWindowSize

    /**
     * Regression guard: getWindowSize must not crash and must return a
     * finite, non-negative CGSize. The `mainscreen_dpc` refactor previously
     * broke the build by referencing `size` after removing its declaration;
     * this test exists primarily so the build/runtime path stays exercised.
     */
    func test_getWindowSize_returnsFiniteNonNegativeSize() {
        let size = CountlyCommon.sharedInstance().getWindowSize()

        XCTAssertFalse(size.width.isNaN, "width should not be NaN")
        XCTAssertFalse(size.height.isNaN, "height should not be NaN")
        XCTAssertGreaterThanOrEqual(size.width, 0, "width should be >= 0")
        XCTAssertGreaterThanOrEqual(size.height, 0, "height should be >= 0")
    }

    /**
     * getWindowSize must be deterministic — repeated calls without any
     * window-scene churn should return the same value.
     */
    func test_getWindowSize_isStableAcrossCalls() {
        let first = CountlyCommon.sharedInstance().getWindowSize()
        let second = CountlyCommon.sharedInstance().getWindowSize()
        let third = CountlyCommon.sharedInstance().getWindowSize()

        XCTAssertEqual(first.width, second.width, accuracy: 0.0001)
        XCTAssertEqual(first.height, second.height, accuracy: 0.0001)
        XCTAssertEqual(second.width, third.width, accuracy: 0.0001)
        XCTAssertEqual(second.height, third.height, accuracy: 0.0001)
    }

    /**
     * If a UIWindowScene is present (hosted test), getWindowSize should not
     * exceed the underlying window's bounds — safe-area adjustments may
     * shrink the size but never grow it. If no scene is present, the
     * function returns CGSizeZero, which satisfies the same invariant.
     */
    func test_getWindowSize_doesNotExceedWindowBounds() {
        let size = CountlyCommon.sharedInstance().getWindowSize()

        if let window = firstWindow() {
            XCTAssertLessThanOrEqual(size.width, window.bounds.width,
                                     "Reported width should not exceed window width")
            XCTAssertLessThanOrEqual(size.height, window.bounds.height,
                                     "Reported height should not exceed window height")
        } else {
            XCTAssertEqual(size.width, 0, accuracy: 0.0001,
                           "Expected CGSizeZero when no window scene is attached")
            XCTAssertEqual(size.height, 0, accuracy: 0.0001,
                           "Expected CGSizeZero when no window scene is attached")
        }
    }

    // MARK: - Content area within the safe area

    private let landscapeBounds = CGSize(width: 874, height: 402)
    private let landscapeInsets = UIEdgeInsets(top: 0, left: 62, bottom: 20, right: 62)
    private let portraitBounds = CGSize(width: 402, height: 874)
    private let portraitInsets = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)

    /// The content size for the bounds and insets under a display option.
    private func contentSize(_ bounds: CGSize, _ insets: UIEdgeInsets, _ option: WebViewDisplayOption) -> CGSize {
        CountlyContentBuilderInternal.sharedInstance().webViewDisplayOption = option
        defer { CountlyContentBuilderInternal.sharedInstance().webViewDisplayOption = IMMERSIVE }
        return CountlyCommon.sharedInstance().contentSize(inBounds: bounds, safeAreaInsets: insets)
    }

    /// The content offset for the insets under a display option.
    private func contentOffset(_ insets: UIEdgeInsets, _ option: WebViewDisplayOption) -> CGPoint {
        CountlyContentBuilderInternal.sharedInstance().webViewDisplayOption = option
        defer { CountlyContentBuilderInternal.sharedInstance().webViewDisplayOption = IMMERSIVE }
        return CountlyCommon.sharedInstance().contentOffset(forSafeAreaInsets: insets)
    }

    /// Held sideways, content leaves both side insets clear, so neither side reaches a rounded corner of the screen.
    func test_contentSize_landscapeLeavesBothSideInsetsClear() {
        XCTAssertEqual(contentSize(landscapeBounds, landscapeInsets, IMMERSIVE), CGSize(width: 750, height: 402))
        XCTAssertEqual(contentSize(landscapeBounds, landscapeInsets, SAFE_AREA), CGSize(width: 750, height: 382))
    }

    /// Held sideways, content starts past the left inset whichever way the device is turned.
    func test_contentOffset_landscapeStartsPastTheLeftInset() {
        XCTAssertEqual(contentOffset(landscapeInsets, IMMERSIVE), CGPoint(x: 62, y: 0))
        XCTAssertEqual(contentOffset(landscapeInsets, SAFE_AREA), CGPoint(x: 62, y: 0))
    }

    /// An inset on one side only narrows content by that inset, and only one on the left moves it.
    func test_contentArea_oneSideInset() {
        let rightOnly = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 62)
        let leftOnly = UIEdgeInsets(top: 0, left: 62, bottom: 20, right: 0)

        XCTAssertEqual(contentSize(landscapeBounds, rightOnly, IMMERSIVE), CGSize(width: 812, height: 402))
        XCTAssertEqual(contentOffset(rightOnly, IMMERSIVE), CGPoint.zero)
        XCTAssertEqual(contentSize(landscapeBounds, leftOnly, IMMERSIVE), CGSize(width: 812, height: 402))
        XCTAssertEqual(contentOffset(leftOnly, IMMERSIVE), CGPoint(x: 62, y: 0))
    }

    /// Upright, a top cutout is always left clear, the home indicator only in the safe area display option.
    func test_contentArea_portraitWithCutout() {
        XCTAssertEqual(contentSize(portraitBounds, portraitInsets, IMMERSIVE), CGSize(width: 402, height: 812))
        XCTAssertEqual(contentOffset(portraitInsets, IMMERSIVE), CGPoint(x: 0, y: 62))
        XCTAssertEqual(contentSize(portraitBounds, portraitInsets, SAFE_AREA), CGSize(width: 402, height: 778))
        XCTAssertEqual(contentOffset(portraitInsets, SAFE_AREA), CGPoint(x: 0, y: 62))
    }

    /// A plain status bar is covered in immersive display and left clear in the safe area display option.
    func test_contentArea_portraitWithStatusBar() {
        let bounds = CGSize(width: 375, height: 667)
        let insets = UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)

        XCTAssertEqual(contentSize(bounds, insets, IMMERSIVE), bounds)
        XCTAssertEqual(contentOffset(insets, IMMERSIVE), CGPoint.zero)
        XCTAssertEqual(contentSize(bounds, insets, SAFE_AREA), CGSize(width: 375, height: 647))
        XCTAssertEqual(contentOffset(insets, SAFE_AREA), CGPoint(x: 0, y: 20))
    }

    // MARK: - Safe area a content page is told of

    /// The safe area a page is told of for its web view's insets and its window's under a display option.
    private func pageInsets(view: UIEdgeInsets, window: UIEdgeInsets, _ option: WebViewDisplayOption) -> UIEdgeInsets {
        CountlyContentBuilderInternal.sharedInstance().webViewDisplayOption = option
        defer { CountlyContentBuilderInternal.sharedInstance().webViewDisplayOption = IMMERSIVE }
        let common = CountlyCommon.sharedInstance()
        return common.contentPageSafeAreaInsets(forViewInsets: view, windowSafeAreaInsets: window)
    }

    /// Without a cutout, an immersive page stays under a status bar the app keeps visible,
    /// so the page is told of it and keeps its content clear.
    func test_pageSafeArea_keepsAVisibleStatusBarOnAPhoneWithoutCutout() {
        let statusBar = UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)
        XCTAssertEqual(pageInsets(view: statusBar, window: statusBar, IMMERSIVE), statusBar)
    }

    /// On an iPad with its status bar visible, the page is told of the status bar and not of the home indicator.
    func test_pageSafeArea_keepsTheStatusBarAndDropsTheHomeIndicatorOnAnIPad() {
        let insets = UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)
        let statusBarOnly = UIEdgeInsets(top: 24, left: 0, bottom: 0, right: 0)
        XCTAssertEqual(pageInsets(view: insets, window: insets, IMMERSIVE), statusBarOnly)
    }

    /// With a cutout the SDK moves the page below it, so the page is told of no inset at all,
    /// wherever its web view sits.
    func test_pageSafeArea_isZeroBelowACutout() {
        let underCutout = UIEdgeInsets(top: 62, left: 0, bottom: 0, right: 0)
        let overHomeIndicator = UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 0)
        XCTAssertEqual(pageInsets(view: underCutout, window: portraitInsets, IMMERSIVE), .zero)
        XCTAssertEqual(pageInsets(view: overHomeIndicator, window: portraitInsets, IMMERSIVE), .zero)
    }

    /// In the safe area display option the SDK moves the page below the status bar, so the page is told of no inset.
    func test_pageSafeArea_isZeroWhenTheSafeAreaOptionMovesThePageDown() {
        let statusBar = UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)
        XCTAssertEqual(pageInsets(view: statusBar, window: statusBar, SAFE_AREA), .zero)
    }

    /// Held sideways, side insets are left out by the SDK, so the page is told of none of them.
    func test_pageSafeArea_dropsSideInsets() {
        XCTAssertEqual(pageInsets(view: landscapeInsets, window: landscapeInsets, IMMERSIVE), .zero)
    }

    // MARK: - The other orientation's content size

    /// The content size reported for the orientation the device is not in.
    private func otherSize(_ size: CGSize, _ insets: UIEdgeInsets, landscape: Bool) -> CGSize {
        CountlyCommon.sharedInstance().otherOrientationContentSize(size, safeAreaInsets: insets, isLandscape: landscape)
    }

    /// Upright with a cutout, the sideways size leaves the cutout out on both sides, not once.
    func test_otherOrientation_uprightWithCutoutGivesTheExactSidewaysSize() {
        let upright = CGSize(width: 402, height: 812)
        XCTAssertEqual(otherSize(upright, portraitInsets, landscape: false), CGSize(width: 750, height: 402))
    }

    /// Held sideways with a cutout, the upright size leaves the cutout out once, at the top.
    func test_otherOrientation_sidewaysWithCutoutGivesTheExactUprightSize() {
        let sideways = CGSize(width: 750, height: 402)
        XCTAssertEqual(otherSize(sideways, landscapeInsets, landscape: true), CGSize(width: 402, height: 812))
    }

    /// In the safe area display option the cutout follows the same rule,
    /// and the system bars carry over turned on their side.
    func test_otherOrientation_safeAreaAppliesTheCutoutRule() {
        let upright = CGSize(width: 402, height: 778)
        let sideways = CGSize(width: 750, height: 382)
        XCTAssertEqual(otherSize(upright, portraitInsets, landscape: false), CGSize(width: 716, height: 402))
        XCTAssertEqual(otherSize(sideways, landscapeInsets, landscape: true), CGSize(width: 382, height: 812))
    }

    /// Without a cutout the size is turned on its side, upright or sideways, phone or iPad.
    func test_otherOrientation_withoutCutoutIsTheSizeOnItsSide() {
        let statusBar = UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)
        let iPad = UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)

        let phone = CGSize(width: 375, height: 667)
        let iPadSize = CGSize(width: 834, height: 1210)
        XCTAssertEqual(otherSize(phone, statusBar, landscape: false), CGSize(width: 667, height: 375))
        XCTAssertEqual(otherSize(CGSize(width: 667, height: 375), .zero, landscape: true), phone)
        XCTAssertEqual(otherSize(iPadSize, iPad, landscape: false), CGSize(width: 1210, height: 834))
    }

    // MARK: - resolution

    /**
     * resolution() must return a "WIDTHxHEIGHT" formatted string with two
     * non-negative numeric components. This is the contract consumed by the
     * `_resolution` metric and by the content-builder query parameters.
     */
    func test_resolution_isWellFormedString() {
        guard let resolution = CountlyDeviceInfo.resolution() else {
            XCTFail("resolution() returned nil on iOS")
            return
        }

        let parts = resolution.components(separatedBy: "x")
        XCTAssertEqual(parts.count, 2,
                       "Expected WIDTHxHEIGHT format, got: \(resolution)")
        guard parts.count == 2 else { return }

        guard let width = Double(parts[0]), let height = Double(parts[1]) else {
            XCTFail("resolution() components should be numeric, got: \(resolution)")
            return
        }
        XCTAssertGreaterThanOrEqual(width, 0, "resolution width should be >= 0 (got: \(resolution))")
        XCTAssertGreaterThanOrEqual(height, 0, "resolution height should be >= 0 (got: \(resolution))")
    }

    /**
     * On iOS 13+ the refactor reads bounds/scale from the first
     * UIWindowScene's window. When a scene is connected, the returned
     * string must match `bounds.size * displayScale` for that window.
     * When no scene is connected, the implementation falls through with
     * zero values and emits "0x0" — locks in the iOS 13+ no-fallback
     * behavior so regressions are visible.
     */
    func test_resolution_matchesFirstSceneOrIsZero() {
        guard let resolution = CountlyDeviceInfo.resolution() else {
            XCTFail("resolution() returned nil on iOS")
            return
        }

        if let window = firstWindow() {
            let scale = window.traitCollection.displayScale
            let expected = "\(percentG(window.bounds.width * scale))x\(percentG(window.bounds.height * scale))"
            XCTAssertEqual(resolution, expected,
                           "resolution should reflect first window scene's pixel size")
        } else {
            XCTAssertEqual(resolution, "0x0",
                           "iOS 13+ without a window scene should report 0x0 (no UIScreen fallback)")
        }
    }

    /**
     * The metrics dictionary returned by CountlyDeviceInfo.metrics()
     * must include the `_resolution` key — this is the SDK-facing
     * contract that ends up in `/i` requests.
     */
    func test_resolution_appearsInMetricsString() {
        guard let metricsString = CountlyDeviceInfo.metrics() else {
            XCTFail("metrics() returned nil")
            return
        }
        XCTAssertTrue(metricsString.contains("_resolution"),
                      "metrics() should include the _resolution key, got: \(metricsString)")
    }

    // MARK: - Helpers

    private func firstWindow() -> UIWindow? {
        if #available(iOS 13.0, *) {
            for scene in UIApplication.shared.connectedScenes {
                if let windowScene = scene as? UIWindowScene,
                   let window = windowScene.windows.first {
                    return window
                }
            }
            return nil
        } else {
            return UIApplication.shared.delegate?.window ?? nil
        }
    }

    /// Mirrors Objective-C `%g` formatting used by `CountlyDeviceInfo.resolution`.
    /// `%g` uses the shorter of `%e` or `%f`, trims trailing zeros, and drops
    /// the decimal point when not needed. `String(format:)` with `%g` matches
    /// this behavior on Apple platforms.
    private func percentG(_ value: CGFloat) -> String {
        return String(format: "%g", Double(value))
    }
}
#endif
