//
//  CountlyViewTrackingTests.swift
//  CountlyTests
//
//  Copyright © 2024 Countly. All rights reserved.
//

import XCTest
@testable import Countly

class CountlyViewTrackingTests: CountlyViewBaseTest {

    // Run this test first if you are facing cache not clear or instances are not reset properly
    // This is a dummy test to cover the edge case clear the cache when SDK is not initialized
    func testDummy() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        Countly.sharedInstance().halt(true)
    }

    func testStartAndStopView() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Start the first view with "View1" and set an expectation to stop after 3 seconds
        let viewID = Countly.sharedInstance().views().startView("View1")
        XCTAssertNotNil(viewID, "View should be started successfully.")

        let expectation = XCTestExpectation(description: "First view should be stopped after 3 seconds.")

        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            Countly.sharedInstance().views().stopView(withName: "View1")
            expectation.fulfill()
        }

        // Start the second view with "View1" and set an expectation to stop after 5 seconds
        let viewID1 = Countly.sharedInstance().views().startView("View1")
        XCTAssertNotNil(viewID1, "View should be started successfully.")

        let expectation1 = XCTestExpectation(description: "Second view should be stopped after 5 seconds.")

        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            Countly.sharedInstance().views().stopView(withName: "View1")
            expectation1.fulfill()
        }

        // Wait for both expectations to be fulfilled within 10 seconds
        wait(for: [expectation, expectation1], timeout: 10.0)

        // Verify recorded events
        let startedEventsCount = ["View1": 2] // Expecting 2 start events for "View1"
        let endedEventsDurations = ["View1": [3, 5]] // Expecting 2 stop events with durations 3 and 5 seconds

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    /**
     * <pre>
     * A view's duration is measured on the monotonic clock, which a change of the system clock does not move.
     *
     * 1- Start a view and move its start 3 seconds back on the monotonic clock
     * 2- Stop the view
     * 3- Verify the view reports exactly 3 seconds
     * </pre>
     */
    func testViewDuration_isMeasuredOnTheMonotonicClock() throws {
        Countly.sharedInstance().start(with: createBaseConfig())
        let viewID = try XCTUnwrap(Countly.sharedInstance().views().startView("View1"))
        let viewData =
            try XCTUnwrap((CountlyViewTrackingInternal.sharedInstance()
            .value(forKey: "viewDataDictionary") as? NSDictionary)?[viewID] as? CountlyViewData)
        viewData.viewStartTime = CountlyCommon.sharedInstance().monotonicTime() - 3

        Countly.sharedInstance().views().stopView(withID: viewID)

        validateRecordedViews(startedEventsCount: ["View1": 1], endedEventsDurations: ["View1": [3]])
    }

    func testStartAndStopViewWithSegmentation() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Start the view with segmentation
        let viewID = Countly.sharedInstance().views().startView("View1", segmentation: ["key": "value"])
        XCTAssertNotNil(viewID, "View should be started successfully with segmentation.")

        let expectation = XCTestExpectation(description: "View should be stopped after 4 seconds.")

        // Stop the view after 4 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            Countly.sharedInstance().views().stopView(withName: "View1")
            expectation.fulfill()  // Fulfill expectation once view is stopped
        }

        // Wait for the stop operation to complete within the timeout
        wait(for: [expectation], timeout: 5.0)

        // Verify recorded events
        let startedEventsCount = ["View1": 1] // Expecting 1 start events for "View1"
        let endedEventsDurations = ["View1": [4]] // Expecting 1 stop events with durations 4 seconds

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)

        validateRecordedEventSegmentations(forEventID: viewID ?? "",
                                           expectedSegmentations: [
                                               "name": "View1",
                                               "visit": 1,
                                               "key": "value",
                                               "segment": CountlyDeviceInfo.osName()!
                                           ])
    }

    func testStartViewAndStopViewWithID() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        guard let viewID = Countly.sharedInstance().views().startView("View1") else {
            XCTFail("View should be started successfully, but viewID is nil.")
            return
        }

        let expectation = XCTestExpectation(description: "View should be stopped after 3 seconds.")

        // Stop the view after 3 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            Countly.sharedInstance().views().stopView(withID: viewID)
            expectation.fulfill()  // Fulfill expectation once view is stopped
        }

        // Wait for the expectation to be fulfilled within 5 seconds
        wait(for: [expectation], timeout: 5.0)

        // Verify recorded events
        let startedEventsCount = ["View1": 1] // Expecting 1 start events for "View1"
        let endedEventsDurations = ["View1": [3]] // Expecting 1 stop events with durations 3 seconds

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    func testStartAndStopMultipleViewsIncludingAutoStoppedViews() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Ensure views are started successfully
        guard let viewID1 = Countly.sharedInstance().views().startView("View1") else {
            XCTFail("View1 should be started successfully.")
            return
        }

       Countly.sharedInstance().views().startAutoStoppedView("View2")

        let expectation = XCTestExpectation(description: "Views should be stopped after 5 seconds.")

        // Stop the views after 5 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            Countly.sharedInstance().views().startView("View3")

            Countly.sharedInstance().views().stopView(withID: viewID1)
            expectation.fulfill()
        }

        // Wait for the stop operation to complete
        wait(for: [expectation], timeout: 7.0)  // Increased timeout to ensure sufficient time

        // Check recorded events for both views
        // Verify recorded events
        let startedEventsCount = ["View1": 1,
                                  "View2": 1,
                                  "View3": 1]

        let endedEventsDurations = ["View1": [5],
                                    "View2": [5]]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    func testPauseAndResumeViewsForMultipleViews() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Start views
        guard let viewID1 = Countly.sharedInstance().views().startView("View1") else {
            XCTFail("View1 should be started successfully.")
            return
        }

        guard let viewID2 = Countly.sharedInstance().views().startAutoStoppedView("View2") else {
            XCTFail("View2 should be started successfully.")
            return
        }

        XCTAssertNotNil(viewID1, "View1 should be started successfully.")
        XCTAssertNotNil(viewID2, "View2 should be started successfully.")

        // Create expectations
        let pauseExpectation = XCTestExpectation(description: "Pause View1 after 4 seconds.")
        let resumeExpectation = XCTestExpectation(description: "Resume View1 after pausing for 3 seconds.")
        let stopExpectation = XCTestExpectation(description: "Stop both views after resuming View1 for 4 seconds.")

        // Pause View1 after 4 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            Countly.sharedInstance().views().pauseView(withID: viewID1)
            pauseExpectation.fulfill()
        }

        // Resume View1 after an additional 3 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
            Countly.sharedInstance().views().resumeView(withID: viewID1)
            resumeExpectation.fulfill()
        }

        // Stop both views after 5 more seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            Countly.sharedInstance().views().stopView(withName: "View1")
            Countly.sharedInstance().views().stopView(withID: viewID2)
            stopExpectation.fulfill()
        }

        // Wait for expectations to be fulfilled
        wait(for: [pauseExpectation, resumeExpectation, stopExpectation], timeout: 15.0)

        // Check recorded events for both views
        // Verify recorded events
        let startedEventsCount = ["View1": 1,
                                  "View2": 1]

        let endedEventsDurations = ["View1": [4, 5],
                                    "View2": [12]]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    func testMultiplePauseAndResumeCyclesOnSameView() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Start view and assert it's started successfully
        guard let viewID = Countly.sharedInstance().views().startView("View1") else {
            XCTFail("View1 should be started successfully.")
            return
        }
        XCTAssertNotNil(viewID, "View should be started successfully.")

        // Create expectations
        let pauseExpectation = XCTestExpectation(description: "Pause View1 after 4 seconds.")
        let resumeExpectation = XCTestExpectation(description: "Resume View1 after 3 seconds of pause.")

        let pauseExpectation1 = XCTestExpectation(description: "Pause View1 after 3 seconds.")
        let resumeExpectation1 = XCTestExpectation(description: "Resume View1 after 5 seconds of pause.")

        let stopExpectation = XCTestExpectation(description: "Stop View1 after another 5 seconds of resuming.")

        // Pause the view after 4 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            Countly.sharedInstance().views().pauseView(withID: viewID)
            pauseExpectation.fulfill()
        }

        // Resume the view after 3 more seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { // 4 + 3 seconds
            Countly.sharedInstance().views().resumeView(withID: viewID)
            resumeExpectation.fulfill()
        }

        // Pause the view after 4 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            Countly.sharedInstance().views().pauseView(withID: viewID)
            pauseExpectation1.fulfill()
        }

        // Resume the view after 3 more seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { // 4 + 3 seconds
            Countly.sharedInstance().views().resumeView(withID: viewID)
            resumeExpectation1.fulfill()
        }

        // Stop the view after another 4 seconds of resuming
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { // 4 + 3 + 4 seconds
            Countly.sharedInstance().views().stopView(withName: "View1")
            stopExpectation.fulfill()
        }

        // A second, immediately stopped view with the SAME name. It has to be stopped by ID:
        // `stopView(withName:)` resolves a name by enumerating an NSMutableDictionary and taking
        // the first match, so with two running views called "View1" which one it stops is
        // undefined. That is what made this test pass locally and fail on CI, where the name
        // lookup killed the view the scheduled pause/resume calls below reference.
        let secondViewID = Countly.sharedInstance().views().startView("View1")
        Countly.sharedInstance().views().stopView(withID: secondViewID)

        // Wait for all expectations to be fulfilled
        wait(for: [pauseExpectation, resumeExpectation, pauseExpectation1, resumeExpectation1, stopExpectation],
             timeout: 35.0)

        // Verify recorded events
        let startedEventsCount = ["View1": 2]

        let endedEventsDurations = ["View1": [4, 3, 5, 0]]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    // Automatic view tracking is only implemented for iOS and tvOS; on visionOS the public API
    // is a logged no-op, so manual view recording is not suppressed there.
    #if os(iOS) || os(tvOS)
    func testStartViewWhileAutoViewTrackingEnabled() throws {
        let config = createBaseConfig()
        config.enableAutomaticViewTracking = true // Enable auto view tracking
        Countly.sharedInstance().start(with: config)

        // Start a manual view tracking call
        let viewID = Countly.sharedInstance().views().startView("View1")
        Countly.sharedInstance().views().stopView(withName: "View1")
        Countly.sharedInstance().views().stopView(withID: viewID)
        // Assert that manual view tracking returns nil when auto tracking is enabled
        XCTAssertNil(viewID, "Manual view tracking should be ignored when auto view tracking is enabled.")
        // Verify recorded events
        let startedEventsCount: [String: Int] = [:]

        let endedEventsDurations: [String: [Int]] = [:]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    /// Each screen automatic view tracking records ends the one before it, as automatic views do on Android, so every
    /// screen reports its own duration instead of staying open.
    func testAutomaticViewsEndThePreviousScreen() throws {
        let config = createBaseConfig()
        config.enableAutomaticViewTracking = true
        Countly.sharedInstance().start(with: config)

        let first = UIViewController()
        first.title = "FirstScreen"
        let second = UIViewController()
        second.title = "SecondScreen"
        let appear = NSSelectorFromString("performAutoViewTrackingForViewController:")

        CountlyViewTrackingInternal.sharedInstance().perform(appear, with: first)
        TestUtils.sleep(2) {}
        CountlyViewTrackingInternal.sharedInstance().perform(appear, with: second)

        let openViews = CountlyViewTrackingInternal.sharedInstance()
            .value(forKey: "viewDataDictionary") as? [String: Any]
        XCTAssertEqual(1, openViews?.count, "only the screen on top stays open")
        validateRecordedViews(startedEventsCount: ["FirstScreen": 1, "SecondScreen": 1],
                              endedEventsDurations: ["FirstScreen": [2]])
    }

    /// The screen already on top when automatic view tracking starts is ended by the next screen too, instead of
    /// staying open next to every later one until the app goes to the background.
    func testAutomaticViewTrackingEndsTheScreenOnTopAtStart() throws {
        let top = UIViewController()
        top.title = "TopAtStart"
        let topViewController = try XCTUnwrap(class_getInstanceMethod(CountlyCommon.self,
                                                                      NSSelectorFromString("topViewController")))
        let topBlock: @convention(block) (AnyObject) -> UIViewController? = { _ in top }
        let originalTopViewController = method_setImplementation(topViewController,
                                                                 imp_implementationWithBlock(topBlock))
        defer { method_setImplementation(topViewController, originalTopViewController) }

        let config = createBaseConfig()
        config.enableAutomaticViewTracking = true
        Countly.sharedInstance().start(with: config)

        let next = UIViewController()
        next.title = "NextScreen"
        TestUtils.sleep(2) {}
        CountlyViewTrackingInternal.sharedInstance()
            .perform(NSSelectorFromString("performAutoViewTrackingForViewController:"),
                     with: next)

        let openViews = CountlyViewTrackingInternal.sharedInstance()
            .value(forKey: "viewDataDictionary") as? [String: Any]
        XCTAssertEqual(1, openViews?.count, "only the screen on top stays open")
        validateRecordedViews(startedEventsCount: ["TopAtStart": 1, "NextScreen": 1],
                              endedEventsDurations: ["TopAtStart": [2]])
    }

    /// The screen that is shown gets a new view when the app comes back from the background, also when the app turned
    /// the restart of its own views off. A screen that appeared in the background is the one that is shown.
    func testAutomaticViewStartsAgainInTheForeground() throws {
        let config = createBaseConfig()
        config.enableAutomaticViewTracking = true
        config.disableViewRestartForManualRecording = true
        Countly.sharedInstance().start(with: config)
        let tracking: CountlyViewTrackingInternal = CountlyViewTrackingInternal.sharedInstance()

        showScreen("First")
        tracking.applicationDidEnterBackground()
        tracking.applicationWillEnterForeground()
        var expected = ["First start", "First end", "First start"]
        XCTAssertEqual(expected, recordedSteps(of: ["First", "Second"]))

        tracking.applicationDidEnterBackground()
        showScreen("Second")
        tracking.applicationWillEnterForeground()
        expected += ["First end", "Second start"]
        XCTAssertEqual(expected, recordedSteps(of: ["First", "Second"]))
    }

    /// Has automatic view tracking see a screen with the given title appear.
    private func showScreen(_ title: String) {
        let screen = UIViewController()
        screen.title = title
        CountlyViewTrackingInternal.sharedInstance()
            .perform(NSSelectorFromString("performAutoViewTrackingForViewController:"), with: screen)
    }

    /// The starts and the ends of the given screens in the event queue, in their order.
    private func recordedSteps(of screens: [String]) -> [String] {
        getRecordedViews().compactMap { view in
            guard let name = view.segmentation?["name"] as? String, screens.contains(name) else { return nil }
            return name + (view.segmentation?["visit"] == nil ? " end" : " start")
        }
    }

    #endif

    #if os(iOS)
    /// Content and feedback widgets appear in the SDK's own web view controller, which is not a screen of the app, so
    /// it neither records a view nor ends the view of the screen under it.
    func testAutomaticViewTrackingIgnoresTheSDKsWebViewController() throws {
        let config = createBaseConfig()
        config.enableAutomaticViewTracking = true
        Countly.sharedInstance().start(with: config)

        let screen = UIViewController()
        screen.title = "AppScreen"
        let webViewControllerClass = try XCTUnwrap(NSClassFromString("CountlyWebViewController") as? UIViewController
            .Type)
        let appear = NSSelectorFromString("performAutoViewTrackingForViewController:")

        CountlyViewTrackingInternal.sharedInstance().perform(appear, with: screen)
        CountlyViewTrackingInternal.sharedInstance().perform(appear, with: webViewControllerClass.init())

        let openViews = CountlyViewTrackingInternal.sharedInstance()
            .value(forKey: "viewDataDictionary") as? [String: Any]
        XCTAssertEqual(1, openViews?.count, "the app's screen stays the open view")
        validateRecordedViews(startedEventsCount: ["AppScreen": 1, "CountlyWebViewController": 0],
                              endedEventsDurations: [:])
    }
    #endif

    func testStartAndStopAutoStoppedViewWithSegmentation() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Start the auto-stopped view with segmentation
        guard let viewID = Countly.sharedInstance().views()
            .startAutoStoppedView("View1", segmentation: ["key": "value"]) else {
            XCTFail("Auto-stopped view should be started successfully with segmentation.")
            return
        }

        XCTAssertNotNil(viewID, "Auto-stopped view should be started successfully with segmentation.")

        // Create an expectation for stopping the view after 4 seconds
        let stopExpectation =
            XCTestExpectation(description: "Wait for 4 seconds before stopping the auto-stopped view.")

        // Stop the view after 4 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            Countly.sharedInstance().views().stopView(withID: viewID)
            stopExpectation.fulfill()
        }

        // Wait for the stop expectation
        wait(for: [stopExpectation], timeout: 6.0) // Allow a small buffer beyond the 4-second delay

        let startedEventsCount = ["View1": 1]

        let endedEventsDurations = ["View1": [4]]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    func testStartAutoStoppedViewAndInitiateAnother() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        let viewID1 = Countly.sharedInstance().views().startAutoStoppedView("View1")
        XCTAssertNotNil(viewID1, "View1 should be started successfully.")

        var viewID2 = ""
        let startExpectation = XCTestExpectation(description: "Start second view after 4 seconds")
        let stopExpectation = XCTestExpectation(description: "Stop both views after 3 seconds")

        // Start second view after 4 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            viewID2 = Countly.sharedInstance().views().startAutoStoppedView("View2")
            XCTAssertNotNil(viewID2, "View2 should be started successfully.")

            // Fulfill startExpectation after starting View2
            startExpectation.fulfill()

            // Stop both views after 3 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                Countly.sharedInstance().views().stopView(withID: viewID2)

                // Fulfill stopExpectation after stopping both views
                stopExpectation.fulfill()
            }
        }

        // Wait for both expectations
        wait(for: [startExpectation, stopExpectation], timeout: 10.0)

        let startedEventsCount = ["View1": 1,
                                  "View2": 1]

        let endedEventsDurations = ["View1": [4],
                                    "View2": [3]]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    func testStartRegularViewPauseAndResumeMultipleTimesThenStop() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Start the view
        let viewID = Countly.sharedInstance().views().startView("View1")
        XCTAssertNotNil(viewID, "View should be started successfully.")
        var viewID2 = ""
        // Create expectations
        let pauseExpectation = XCTestExpectation(description: "Pause the view after 3 seconds")
        let resumeExpectation = XCTestExpectation(description: "Resume the view after another 4 seconds")
        let stopExpectation = XCTestExpectation(description: "Stop the view after 5 seconds")

        // Pause the view after 3 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            Countly.sharedInstance().views().pauseView(withID: viewID)
            viewID2 = Countly.sharedInstance().views().startView("View2")
            pauseExpectation.fulfill()
        }

        // Resume the view after another 3 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
            Countly.sharedInstance().views().resumeView(withID: viewID)
            Countly.sharedInstance().views().pauseView(withID: viewID2)
            resumeExpectation.fulfill()
        }

        // Stop the view after 4 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            Countly.sharedInstance().views().stopView(withName: "View1")
            Countly.sharedInstance().views().resumeView(withID: viewID2)
            stopExpectation.fulfill()
        }

        // Wait for all expectations to be fulfilled
        wait(for: [pauseExpectation, resumeExpectation, stopExpectation], timeout: 20)

        let startedEventsCount = ["View1": 1,
                                  "View2": 1]

        let endedEventsDurations = ["View1": [3, 5],
                                    "View2": [4]]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    func testStopAllViewsWithSpecificSegmentation() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Start multiple views
        let viewID1 = Countly.sharedInstance().views().startView("View1")
        let viewID2 = Countly.sharedInstance().views().startView("View2")

        XCTAssertNotNil(viewID1, "View1 should be started successfully.")
        XCTAssertNotNil(viewID2, "View2 should be started successfully.")

        // Create expectation for stopping all views
        let stopAllViewsExpectation = XCTestExpectation(description: "Wait for 4 seconds before stopping all views.")

        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            Countly.sharedInstance().views().stopAllViews(["key": "value"])
            stopAllViewsExpectation.fulfill()
        }

        // Wait for the expectation to be fulfilled
        wait(for: [stopAllViewsExpectation], timeout: 6.0)

        let startedEventsCount = ["View1": 1,
                                  "View2": 1]

        let endedEventsDurations = ["View1": [4],
                                    "View2": [4]]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
        // TODO: check segmentations also
    }

    func testUpdateSegmentationMultipleTimesOnTheSameView() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        let viewID = Countly.sharedInstance().views().startView("View1", segmentation: ["startKey": "startValue"])
        XCTAssertNotNil(viewID, "View should be started successfully.")

        // Create expectations
        let waitForStart = XCTestExpectation(description: "Wait for 4 seconds before adding segmentation.")
        let waitForSecondSegmentation =
            XCTestExpectation(description: "Wait for 4 seconds before adding second segmentation.")
        let waitForStop = XCTestExpectation(description: "Wait for 3 seconds before stopping the view.")

        // Add first segmentation
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            Countly.sharedInstance().views().addSegmentationToView(withName: "View1", segmentation: ["key1": "value1"])
            waitForStart.fulfill()

            // Add second segmentation
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                Countly.sharedInstance().views().addSegmentationToView(withName: "View1",
                                                                       segmentation: ["key2": "value2"])
                waitForSecondSegmentation.fulfill()

                // Stop the view
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    Countly.sharedInstance().views().stopView(withName: "View1")
                    waitForStop.fulfill()
                }
            }
        }

        // Wait for all expectations to be fulfilled
        wait(for: [waitForStart, waitForSecondSegmentation, waitForStop], timeout: 12.0)

        validateRecordedEventSegmentations(forEventID: viewID ?? "",
                                           expectedSegmentations: [
                                               "name": "View1",
                                               "visit": 1,
                                               "startKey": "startValue",
                                               "segment": CountlyDeviceInfo.osName()!
                                           ])
        validateRecordedEventSegmentations(forEventID: viewID ?? "",
                                           expectedSegmentations: [
                                               "name": "View1",
                                               "key1": "value1",
                                               "key2": "value2",
                                               "segment": CountlyDeviceInfo.osName()!
                                           ])
    }

    func testStartViewWithConsentNotGiven() throws {
        let config = createBaseConfig()
        config.requiresConsent = true
        Countly.sharedInstance().start(with: config)

        let beforeEventCount = getRecordedViews().count

        let viewID = Countly.sharedInstance().views().startView("View1")
        XCTAssertNil(viewID, "Event should not be recorded when consent is not given.")

        Countly.sharedInstance().views().stopView(withName: "View1") // This should also not affect recorded events

        let viewID2 = Countly.sharedInstance().views().startView("View2")
        Countly.sharedInstance().views().stopView(withID: viewID2)
        // TODO: Add all the public methods

        let afterEventCount = getRecordedViews().count

        XCTAssertEqual(beforeEventCount, afterEventCount,
                       "Stopping a non-started view should not record any new event.")

    }

    func testSetAndUpdateGlobalViewSegmentationWithViewInteractions() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Start the first view
        Countly.sharedInstance().views().startView("View1")
        // TODO: validate that view or remove it

        // Create expectations for various events
        let stopView1Expectation = XCTestExpectation(description: "Expect View1 to be stopped after 4 seconds.")
        let startView2Expectation = XCTestExpectation(description: "Expect View2 to start after 3 seconds.")
        let stopView2Expectation = XCTestExpectation(description: "Expect View2 to be stopped after 4 seconds.")
        var viewID2 = ""
        // Stop View1 after 4 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            Countly.sharedInstance().views().stopView(withName: "View1")
            stopView1Expectation.fulfill() // Fulfill View1 stop expectation

            // Set global view segmentation
            Countly.sharedInstance().views().setGlobalViewSegmentation(["key": "value"])

            // Start View2 after 3 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                viewID2 = Countly.sharedInstance().views().startView("View2")
                // TODO: also start with segmentation to check the precedence of user provided and global segmentation
                startView2Expectation.fulfill() // Fulfill View2 start expectation

                // Update global view segmentation
                Countly.sharedInstance().views().updateGlobalViewSegmentation(["key": "newValue"])

                // Stop View2 after 4 seconds
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                    Countly.sharedInstance().views().stopView(withName: "View2")
                    stopView2Expectation.fulfill() // Fulfill View2 stop expectation
                }
            }
        }

        // Wait for all expectations to be fulfilled
        wait(for: [stopView1Expectation, startView2Expectation, stopView2Expectation], timeout: 12.0)

        validateRecordedEventSegmentations(forEventID: viewID2,
                                           expectedSegmentations: [
                                               "visit": 1,
                                               "key": "value",
                                               "name": "View2",
                                               "segment": CountlyDeviceInfo.osName()!
                                           ])
        validateRecordedEventSegmentations(forEventID: viewID2,
                                           expectedSegmentations: [
                                               "key": "newValue",
                                               "name": "View2",
                                               "segment": CountlyDeviceInfo.osName()!
                                           ])
    }

}

// The automatic background/foreground view lifecycle is driven by UIApplication
// notifications, which the SDK only observes on iOS, tvOS and visionOS. macOS and
// watchOS lifecycle behaviour is covered by CountlyPlatformLifecycleTests instead.
#if os(iOS) || os(tvOS) || os(visionOS)
class CountlyViewForegroundBackgroundTests: CountlyViewBaseTest {
    func testStartMultipleViewsMoveAppToBackgroundAndReturnToForeground() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // When each step really ran, on the clock the SDK measures views on: a stalled runner runs a step late. The
        // lifecycle steps are read once the notification is handled, as the SDK stops and restarts views inside it.
        var started = 0.0, backgrounded = 0.0, startedInBackground = 0.0, foregrounded = 0.0, startedInForeground = 0.0,
            stopped = 0.0

        // Start the views
        started = viewClock()
        Countly.sharedInstance().views().startView("V1")
        Countly.sharedInstance().views().startAutoStoppedView("A1")

        // Create expectations for various events
        let waitForStart = XCTestExpectation(description: "Wait for 3 seconds before backgrounding app.")
        let waitForBackground = XCTestExpectation(description: "Wait for 4 seconds in background.")
        let waitForForeground = XCTestExpectation(description: "Wait for 3 seconds after foregrounding.")
        let waitBGStartView = XCTestExpectation(description: "Wait for 1 seconds after background.")
        let waitFGStartView = XCTestExpectation(description: "Wait for 1 seconds after background.")

        // Start the timer for moving the app to the background
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            // Simulate app going to background
            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            backgrounded = self.viewClock()
            waitForStart.fulfill() // Fulfill the start expectation

            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                startedInBackground = self.viewClock()
                Countly.sharedInstance().views().startView("BGV1")
                Countly.sharedInstance().views().startAutoStoppedView("BGA1")
                waitBGStartView.fulfill() // Fulfill the foreground expectation
            }

            // Wait in background for 4 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                // Simulate app returning to foreground
                NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
                foregrounded = self.viewClock()
                waitForBackground.fulfill() // Fulfill the background expectation

                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    startedInForeground = self.viewClock()
                    Countly.sharedInstance().views().startView("FGV1")
                    Countly.sharedInstance().views().startAutoStoppedView("FGA1")
                    waitFGStartView.fulfill() // Fulfill the foreground expectation
                }
                // Wait after foreground for 3 seconds
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    // Stop the views after returning to foreground
                    stopped = self.viewClock()
                    Countly.sharedInstance().views().stopAllViews(nil)
                    waitForForeground.fulfill() // Fulfill the foreground expectation
                }
            }
        }

        try waitForSteps([waitForStart, waitForBackground, waitForForeground, waitBGStartView, waitFGStartView])

        let startedQueuedEventsCount = ["V1": 1,
                                        "A1": 1]

        // about 3 seconds each, as scheduled
        let endedQueuedEventsDurations = ["V1": [backgrounded - started],
                                          "A1": [backgrounded - started]]

        // Call validateRecordedEvents to check if the events match expectations
        validateQueuedViews(startedEventsCount: startedQueuedEventsCount, endedEventSpans: endedQueuedEventsDurations)

        let startedEventsCount = ["BGV1": 1,
                                  "BGA1": 1,
                                  "V1": 1,
                                  "A1": 1,
                                  "FGV1": 1,
                                  "FGA1": 1]

        // about 3, 1, 5, 8, 4 and 4 seconds, as scheduled
        let endedEventsDurations = ["BGA1": [foregrounded - startedInBackground],
                                    "A1": [startedInForeground - foregrounded],
                                    "V1": [stopped - foregrounded],
                                    "BGV1": [stopped - startedInBackground],
                                    "FGV1": [stopped - startedInForeground],
                                    "FGA1": [stopped - startedInForeground]]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventSpans: endedEventsDurations)
    }

    func testStartViewBackgroundAppResumeViewWhenReturningToForeground() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // When each step really ran, on the clock the SDK measures views on: a stalled runner runs a step late. The
        // lifecycle steps are read once the notification is handled, as the SDK stops and restarts views inside it.
        var backgrounded = 0.0, foregrounded = 0.0, stopped = 0.0

        // Start the view
        let started = viewClock()
        Countly.sharedInstance().views().startView("View1")

        // Create expectations for various events
        let waitForStart = XCTestExpectation(description: "Wait for 3 seconds before backgrounding app.")
        let waitForBackground = XCTestExpectation(description: "Wait for 4 seconds in background.")
        let waitForForeground = XCTestExpectation(description: "Wait for 3 seconds after foregrounding.")

        // Start the timer for moving the app to the background
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            // Simulate app going to background
            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            backgrounded = self.viewClock()
            waitForStart.fulfill() // Fulfill the start expectation

            // Wait in background for 4 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                // Simulate app returning to foreground
                NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
                foregrounded = self.viewClock()
                waitForBackground.fulfill() // Fulfill the background expectation

                // Wait after foreground for 3 seconds
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    // Stop the view after returning to foreground
                    stopped = self.viewClock()
                    Countly.sharedInstance().views().stopView(withName: "View1")
                    waitForForeground.fulfill() // Fulfill the foreground expectation
                }
            }
        }

        try waitForSteps([waitForStart, waitForBackground, waitForForeground])

        let startedQueuedEventsCount = ["View1": 1]

        // about 5 seconds, as scheduled
        let endedQueuedEventsDurations = ["View1": [backgrounded - started]]

        // Call validateRecordedEvents to check if the events match expectations
        validateQueuedViews(startedEventsCount: startedQueuedEventsCount, endedEventSpans: endedQueuedEventsDurations)

        let startedEventsCount = ["View1": 1]

        // about 3 seconds, as scheduled
        let endedEventsDurations = ["View1": [stopped - foregrounded]]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventSpans: endedEventsDurations)
    }

    func testAttemptToStopANonStartedView() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        // Attempt to stop a non-started view
        let beforeEventCount = getRecordedViews().count
        Countly.sharedInstance().views().stopView(withName: "ViewNotStarted")
        let afterEventCount = getRecordedViews().count

        XCTAssertEqual(beforeEventCount, afterEventCount,
                       "Stopping a non-started view should not record any new event.")
    }

    func testBackgroundAndForegroundTriggers() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        let started = viewClock()
        Countly.sharedInstance().views().startView("View1")

        let backgrounded = try goBackgroundForeground()

        let startedQueuedEventsCount = ["View1": 1]

        // about 3 seconds, as scheduled
        let endedQueuedEventsDurations = ["View1": [backgrounded - started]]

        // Call validateRecordedEvents to check if the events match expectations
        validateQueuedViews(startedEventsCount: startedQueuedEventsCount, endedEventSpans: endedQueuedEventsDurations)

        let startedEventsCount = ["View1": 1]

        let endedEventsDurations: [String: [Int]]  = [:]

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventsDurations)
    }

    func testBackgroundAndForegroundTriggers_manualViewRestartDisabled() throws {
        let config = createBaseConfig()
        config.disableViewRestartForManualRecording = true
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().views().startView("View1")

        try goBackgroundForeground()

        // Call validateRecordedEvents to check if the events match expectations
        validateQueuedViews(startedEventsCount: ["View1": 1], endedEventsDurations: [:]) // no end view now

        // Call validateRecordedEvents to check if the events match expectations
        validateRecordedViews(startedEventsCount: [:], endedEventsDurations: [:])
    }

    /// A view ID handed out before a background and foreground cycle still stops its view afterwards.
    /// Without it the stop call is ignored, the reopened view stays open and reports another visit
    /// and another duration on every later cycle.
    func testStopViewWithIDHandedOutBeforeBackgroundForegroundCycle() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        let viewID = Countly.sharedInstance().views().startView("View1")

        try goBackgroundForeground()

        Countly.sharedInstance().views().stopView(withID: viewID)

        validateQueuedViews(startedEventsCount: ["View1": 1], endedEventsDurations: ["View1": [3]])

        validateRecordedViews(startedEventsCount: ["View1": 1], endedEventsDurations: ["View1": [3]])

        let eventCountAfterStop = getRecordedViews().count
        Countly.sharedInstance().views().stopView(withID: viewID)
        XCTAssertEqual(getRecordedViews().count, eventCountAfterStop,
                       "Stopping an already stopped view ID should not record another event.")
    }

    /// Stopping all views while the app is in the background, as the app or as the SDK does when the app is terminated,
    /// records no second end for a view that ended when the app went there, and the view does not start again.
    func testStopAllViewsInTheBackgroundEndsAViewOnce() throws {
        let stops: [String: () -> Void] = [
            "the app stops all views": { Countly.sharedInstance().views().stopAllViews(nil) },
            "the app is terminated": { CountlyViewTrackingInternal.sharedInstance().applicationWillTerminate() }
        ]
        for (reason, stop) in stops {
            Countly.sharedInstance().start(with: createBaseConfig())
            Countly.sharedInstance().views().startView("View1")

            CountlyViewTrackingInternal.sharedInstance().applicationDidEnterBackground()
            stop()
            CountlyViewTrackingInternal.sharedInstance().applicationWillEnterForeground()

            let visits = getRecordedViews().map { $0.segmentation?["visit"] as? Int }
            XCTAssertEqual([1, nil], visits, "one start and one end when \(reason)")
            XCTAssertEqual([], openViewIDs(), "no view is left when \(reason)")
            Countly.sharedInstance().halt(true)
        }
    }

    /// An auto stopped view running when the app went to the background keeps running after the views restart in the
    /// foreground.
    func testAutoStoppedViewKeepsRunningWhenViewsRestartAfterForeground() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        let regularViews = ["R1", "R2", "R3", "R4", "R5"]
        regularViews.forEach { Countly.sharedInstance().views().startView($0) }
        Countly.sharedInstance().views().startAutoStoppedView("A1")

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        let restoredViews = getRecordedViews()
        let restartedNames = restoredViews.filter { ($0.segmentation?["visit"] as? Int) == 1 }
            .compactMap { $0.segmentation?["name"] as? String }
        XCTAssertEqual((regularViews + ["A1"]).sorted(), restartedNames.sorted(),
                       "every view running before the background must start again")
        let stoppedNames = restoredViews.filter { ($0.segmentation?["visit"] as? Int) != 1 }
            .compactMap { $0.segmentation?["name"] as? String }
        XCTAssertEqual([], stoppedNames, "restoring the views must not stop any of them")

        Countly.sharedInstance().views().stopAllViews(nil)
        let autoStoppedEnds = getRecordedViews()
            .filter { ($0.segmentation?["name"] as? String) == "A1" && ($0.segmentation?["visit"] as? Int) != 1 }
        XCTAssertEqual(1, autoStoppedEnds.count, "the auto stopped view must run until it is stopped")
    }

    /// A view ID handed out before two background and foreground cycles still segments, pauses, resumes and
    /// stops its view. It keeps a single entry pointing at the view's current ID, dropped once the view stops.
    func testHeldViewIDResolvesAfterTwoBackgroundForegroundCycles() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        let viewID = try XCTUnwrap(Countly.sharedInstance().views().startView("View1"))

        try goBackgroundForeground()
        try goBackgroundForeground()

        let currentViewID = try XCTUnwrap(CountlyViewTrackingInternal.sharedInstance().currentViewID)
        XCTAssertEqual(restartedViewIDs(), [viewID: currentViewID])

        Countly.sharedInstance().views().addSegmentationToView(withID: viewID, segmentation: ["key": "value"])
        Countly.sharedInstance().views().pauseView(withID: viewID)
        Countly.sharedInstance().views().resumeView(withID: viewID)
        Countly.sharedInstance().views().stopView(withID: viewID)

        let endedViews = getRecordedViews().filter { ($0.segmentation?["visit"] as? Int) != 1 }
        XCTAssertEqual(endedViews.compactMap { $0.segmentation?["key"] as? String }, ["value", "value"])
        XCTAssertEqual(openViewIDs(), [])
        XCTAssertEqual(restartedViewIDs(), [:])
    }

    /// Each view ID handed out before a background and foreground cycle stops its own view afterwards,
    /// including the ID of an auto stopped view, which is started again after the regular ones.
    func testEachHeldViewIDStopsItsOwnViewAfterBackgroundForegroundCycle() throws {
        let config = createBaseConfig()
        Countly.sharedInstance().start(with: config)

        let regularViewID = try XCTUnwrap(Countly.sharedInstance().views().startView("R1"))
        let autoStoppedViewID = try XCTUnwrap(Countly.sharedInstance().views().startAutoStoppedView("A1"))

        try goBackgroundForeground()

        XCTAssertEqual(Set(restartedViewIDs().keys), [regularViewID, autoStoppedViewID])

        Countly.sharedInstance().views().stopView(withID: autoStoppedViewID)
        Countly.sharedInstance().views().stopView(withID: regularViewID)

        let endedViews = getRecordedViews().filter { ($0.segmentation?["visit"] as? Int) != 1 }
        XCTAssertEqual(endedViews.compactMap { $0.segmentation?["name"] as? String }, ["A1", "R1"])
        XCTAssertEqual(openViewIDs(), [])
        XCTAssertEqual(restartedViewIDs(), [:])
    }

    /// The view IDs handed out to the host whose views were started again,
    /// mapped to the IDs those views are open under now.
    private func restartedViewIDs() -> [String: String] {
        CountlyViewTrackingInternal.sharedInstance().value(forKey: "restartedViewIDs") as? [String: String] ?? [:]
    }

    /// The IDs of the views that are open now, sorted.
    private func openViewIDs() -> [String] {
        let openViews = CountlyViewTrackingInternal.sharedInstance()
            .value(forKey: "viewDataDictionary") as? [String: Any]
        return (openViews ?? [:]).keys.sorted()
    }

    /// Moves the app to the background 3 seconds from now and back 4 seconds later, then waits 3 more seconds, and
    /// answers when it went to the background, on the clock the SDK measures views on.
    @discardableResult
    private func goBackgroundForeground() throws -> TimeInterval {
        var backgrounded = 0.0
        // Create expectations for various events
        let waitForStart = XCTestExpectation(description: "Wait for 3 seconds before backgrounding app.")
        let waitForBackground = XCTestExpectation(description: "Wait for 4 seconds in background.")
        let waitForForeground = XCTestExpectation(description: "Wait for 3 seconds after foregrounding.")

        // Start the timer for moving the app to the background
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            // Simulate app going to background
            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            backgrounded = self.viewClock()
            waitForStart.fulfill() // Fulfill the start expectation

            // Wait in background for 4 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                // Simulate app returning to foreground
                NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
                waitForBackground.fulfill() // Fulfill the background expectation

                // Wait after foreground for 3 seconds
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    waitForForeground.fulfill() // Fulfill the foreground expectation
                }
            }
        }

        try waitForSteps([waitForStart, waitForBackground, waitForForeground])
        return backgrounded
    }
}

#endif

class CountlyViewBaseTest: CountlyBaseTestCase {

    /// These tests run for up to 20 seconds and then read the *event queue* to inspect the
    /// views they recorded. `updateSessionPeriod` defaults to 20 s on watchOS (60 s elsewhere),
    /// so the session timer fired mid-test and flushed the event queue into the request queue,
    /// leaving nothing to assert on. Push it well past the longest test.
    override func createBaseConfig() -> CountlyConfig {
        let config = super.createBaseConfig()
        config.updateSessionPeriod = 300
        return config
    }

    /// How far a recorded view duration may sit from the expected whole-second value.
    ///
    /// These durations come from wall-clock timers driven by `DispatchQueue.asyncAfter`, so on a
    /// loaded or slower machine (every CI runner) they drift by a fraction of a second. Matching
    /// exact integers made these tests fail on CI while passing locally, and truncating with
    /// `Int(event.duration)` made it worse: 3.98 s became 3, a whole second off an expected 4.
    /// Half a second catches a segment a whole second off, while leaving room for the drift the test can not control.
    static let durationTolerance = 0.5

    /// How far a recorded view duration may sit from a span the test measured on the SDK's own clock: the SDK rounds to
    /// whole seconds, and its clock read and the test's are a moment apart.
    static let measuredSpanTolerance = 0.55

    /// The clock the SDK measures view durations on.
    func viewClock() -> TimeInterval {
        CountlyCommon.sharedInstance().monotonicTime()
    }

    /// A test's scheduled steps did not all run, so the spans it measured would be meaningless.
    struct ScheduledStepsDidNotRun: Error {}

    /// Waits for the scheduled steps of a test, which a stalled runner can hold up far past their schedule, and fails
    /// the test by throwing when one never ran.
    func waitForSteps(_ steps: [XCTestExpectation]) throws {
        guard XCTWaiter.wait(for: steps, timeout: 60) == .completed else { throw ScheduledStepsDidNotRun() }
    }

    /// Matches each expected duration against the nearest unmatched recorded one, so the
    /// comparison is order-insensitive and tolerant of scheduler jitter.
    func validateDurations(_ actual: [String: [Double]], _ expected: [String: [Int]],
                           file: StaticString = #filePath, line: UInt = #line) {
        validateDurations(actual, expected.mapValues { $0.map(Double.init) }, tolerance: Self.durationTolerance,
                          file: file, line: line)
    }

    /// Matches each expected duration, in seconds, against the nearest unmatched recorded one within the tolerance.
    func validateDurations(_ actual: [String: [Double]], _ expected: [String: [Double]], tolerance: Double,
                           file: StaticString = #filePath, line: UInt = #line) {
        for (key, expectedDurations) in expected {
            var remaining = actual[key] ?? []
            XCTAssertEqual(remaining.count, expectedDurations.count,
                           "Ended events count for key \(key) does not match expected count \(expectedDurations.count)",
                           file: file, line: line)

            for expectedDuration in expectedDurations {
                let target = expectedDuration
                guard
                    let closest = remaining.indices.min(by: {
                        abs(remaining[$0] - target) < abs(remaining[$1] - target)
                    }),
                    abs(remaining[closest] - target) <= tolerance
                else {
                    XCTFail("No recorded duration within \(tolerance)s of \(expectedDuration) for key \(key). " +
                            "Unmatched: \(remaining)",
                            file: file, line: line)
                    continue
                }
                remaining.remove(at: closest)
            }

            XCTAssertTrue(remaining.isEmpty,
                          "Not all actual durations were matched for key \(key). Unmatched: \(remaining)",
                          file: file, line: line)
        }
    }

    // Helper methods to validate results

    func validateRecordedViews(startedEventsCount: [String: Int], endedEventsDurations: [String: [Int]]) {
        validateRecordedViews(startedEventsCount: startedEventsCount,
                              endedEventsDurations: endedEventsDurations.mapValues { $0.map(Double.init) },
                              tolerance: Self.durationTolerance)
    }

    /// Checks the view events in the event queue against spans the test measured on the SDK's clock.
    func validateRecordedViews(startedEventsCount: [String: Int], endedEventSpans: [String: [Double]]) {
        validateRecordedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventSpans,
                              tolerance: Self.measuredSpanTolerance)
    }

    /// Checks the started view count and the ended view durations, in seconds, of the views in the event queue.
    func validateRecordedViews(startedEventsCount: [String: Int], endedEventsDurations: [String: [Double]],
                               tolerance: Double) {
// Access recorded events
        guard let recordedEvents = CountlyPersistency.sharedInstance()
            .value(forKey: "recordedEvents") as? [CountlyEvent] else {
            fatalError("Failed to get recordedEvents from CountlyPersistency")
        }

        //        XCTAssertNotEqual(recordedEvents.count, 0, "No recorded events found")

        // Track occurrences for started and ended events
        var actualStartedEventsCount: [String: Int] = [:]
        var actualEndedEventsDurations: [String: [Double]] = [:]

        // Iterate through recorded events to populate actual counts and durations
        for event in recordedEvents where event.key == kCountlyReservedEventView {
            // Check for start events with "visit": "1"
            if let eventKey = event.segmentation?["name"] as? String {
                if event.segmentation?["visit"] as? Int == 1 {
                    actualStartedEventsCount[eventKey, default: 0] += 1
                }
                else {
                    actualEndedEventsDurations[eventKey, default: []].append(event.duration)
                }
            }
        }

        // Validate started events count
        for (key, expectedCount) in startedEventsCount {
            let actualCount = actualStartedEventsCount[key] ?? 0
            XCTAssertEqual(actualCount, expectedCount,
                           "Started events count for key \(key) does not match expected count \(expectedCount)")
        }

        validateDurations(actualEndedEventsDurations, endedEventsDurations, tolerance: tolerance)

    }

    func validateQueuedViews(startedEventsCount: [String: Int], endedEventsDurations: [String: [Int]]) {
        validateQueuedViews(startedEventsCount: startedEventsCount,
                            endedEventsDurations: endedEventsDurations.mapValues { $0.map(Double.init) },
                            tolerance: Self.durationTolerance)
    }

    /// Checks the view events in the request queue against spans the test measured on the SDK's clock.
    func validateQueuedViews(startedEventsCount: [String: Int], endedEventSpans: [String: [Double]]) {
        validateQueuedViews(startedEventsCount: startedEventsCount, endedEventsDurations: endedEventSpans,
                            tolerance: Self.measuredSpanTolerance)
    }

    /// Checks the started view count and the ended view durations, in seconds and in order, of the queued view events.
    func validateQueuedViews(startedEventsCount: [String: Int], endedEventsDurations: [String: [Double]],
                             tolerance: Double) {
        guard let queuedRequests = CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }

        // Filter out requests containing "events="
        let eventRequests = queuedRequests.filter { $0.contains("events=") }

        // Initialize dictionaries to track actual counts and durations for verification
        var actualStartedEventsCount: [String: Int] = [:]
        var actualEndedEventsDurations: [String: [Double]] = [:]

        // Loop through each event request to process events
        for request in eventRequests {
            // Parse the query parameters
            let parsedRequest = TestUtils.parseQueryString(request)

            // Check if "events" parameter exists and parse it
            if let eventsJSON = parsedRequest["events"] as? String,
               let jsonData = eventsJSON.data(using: .utf8) {
                do {
                    // Decode JSON data into an array of events
                    let events = try JSONDecoder().decode([CountlyEventStruct].self, from: jsonData)

                    // Process each event to check if it’s a start or stop event
                    for event in events where event.key == kCountlyReservedEventView {
                        let eventKey = event.segmentation?["name"] as? String ?? ""

                        // Check for start events with "visit": "1"
                        if let visit = event.segmentation?["visit"] as? Int, visit == 1 {
                            actualStartedEventsCount[eventKey, default: 0] += 1
                        }
                        // Check for stop events with "dur" for duration
                        else {
                            actualEndedEventsDurations[eventKey, default: []].append(event.duration)
                        }
                    }
                } catch {
                    print("Failed to decode events JSON: \(error.localizedDescription)")
                }
            }
        }

        // Validate started events count
        for (key, expectedCount) in startedEventsCount {
            let actualCount = actualStartedEventsCount[key] ?? 0
            XCTAssertEqual(actualCount, expectedCount,
                           "Started events count for key \(key) does not match expected count \(expectedCount)")
        }

        // Validate ended events durations, in order.
        for (key, expectedDurations) in endedEventsDurations {
            let actualDurations = actualEndedEventsDurations[key] ?? []
            XCTAssertEqual(actualDurations.count, expectedDurations.count,
                           "Ended events count for key \(key) does not match expected count \(expectedDurations.count)")

            for (index, expectedDuration) in expectedDurations.enumerated() where index < actualDurations.count {
                XCTAssertEqual(actualDurations[index], expectedDuration,
                               accuracy: tolerance,
                               "Duration at index \(index) for key \(key) does not match expected duration " +
                               "\(expectedDuration)")
            }
        }
    }

    func getRecordedViews() -> [CountlyEvent] {
        // Access recorded events
        guard let recordedEvents = CountlyPersistency.sharedInstance()
            .value(forKey: "recordedEvents") as? [CountlyEvent] else {
            fatalError("Failed to get recordedEvents from CountlyPersistency")
        }

        // Filter and return events with the key `kCountlyReservedEventView`
        return recordedEvents.filter { $0.key == kCountlyReservedEventView }
    }

    func getQueuedViews() -> [CountlyEventStruct] {
        guard let queuedRequests = CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }

        // Filter out requests containing "events="
        let eventRequests = queuedRequests.filter { $0.contains("events=") }
        var queuedViews: [CountlyEventStruct] = []

        // Process each event request to extract and filter events
        for request in eventRequests {
            // Parse the query parameters
            let parsedRequest = TestUtils.parseQueryString(request)

            // Check if "events" parameter exists and parse it
            if let eventsJSON = parsedRequest["events"] as? String,
               let jsonData = eventsJSON.data(using: .utf8) {
                do {
                    // Decode JSON data into an array of events
                    let events = try JSONDecoder().decode([CountlyEventStruct].self, from: jsonData)

                    // Filter and add events with the key `kCountlyReservedEventView`
                    queuedViews.append(contentsOf: events.filter { $0.key == kCountlyReservedEventView })
                } catch {
                    print("Failed to decode events JSON: \(error.localizedDescription)")
                }
            }
        }

        return queuedViews
    }

    func validateRecordedEventSegmentations(forEventID eventID: String, expectedSegmentations: [String: Any]) {
        // Get recorded views filtered by key
        let recordedViews = getRecordedViews()

        // Determine if "visit" is specified in expectedSegmentations
        let requiresVisit = expectedSegmentations["visit"] as? Int == 1

        // Filter events based on the presence and value of "visit"
        let filteredEvents = recordedViews.filter { event in
            event.id == eventID &&
            (requiresVisit ? (event.segmentation?["visit"] as? Int == 1) : (event.segmentation?["visit"] == nil))
        }

        // Ensure there are events with the specified ID and segmentation criteria
        XCTAssertFalse(filteredEvents.isEmpty,
                       "No recorded events found with ID \(eventID) matching expected segmentation criteria")

        // Validate segmentations for each filtered event
        for event in filteredEvents {
            guard let eventSegmentations = event.segmentation as? [String: Any] else {
                XCTFail("Event segmentation is missing or invalid for event with ID \(eventID)")
                continue
            }

            // Validate each expected segmentation
            for (key, expectedValue) in expectedSegmentations {
                if let actualValue = eventSegmentations[key] {
                    XCTAssertEqual("\(actualValue)", "\(expectedValue)",
                                   "Segmentation mismatch for key \(key) in recorded event with ID \(eventID): " +
                                   "expected \(expectedValue), found \(actualValue)")
                } else {
                    XCTFail("Segmentation key \(key) missing in recorded event with ID \(eventID)")
                }
            }
        }
    }

    func validateQueuedEventSegmentations(forEventID eventID: String, expectedSegmentations: [String: Any]) {
        // Get queued views filtered by key
        let queuedViews = getQueuedViews()

        // Determine if "visit" is specified in expectedSegmentations
        let requiresVisit = expectedSegmentations["visit"] as? Int == 1

        // Filter events based on the presence and value of "visit"
        let filteredEvents = queuedViews.filter { event in
            event.ID == eventID &&
            (requiresVisit ? (event.segmentation?["visit"] as? Int == 1) : (event.segmentation?["visit"] == nil))
        }

        // Ensure there are events with the specified ID and segmentation criteria
        XCTAssertFalse(filteredEvents.isEmpty,
                       "No queued events found with ID \(eventID) matching expected segmentation criteria")

        // Validate segmentations for each filtered event
        for event in filteredEvents {
            guard let eventSegmentations = event.segmentation as? [String: Any] else {
                XCTFail("Event segmentation is missing or invalid for event with ID \(eventID)")
                continue
            }

            // Validate each expected segmentation
            for (key, expectedValue) in expectedSegmentations {
                if let actualValue = eventSegmentations[key] {
                    XCTAssertEqual("\(actualValue)", "\(expectedValue)",
                                   "Segmentation mismatch for key \(key) in queued event with ID \(eventID): " +
                                   "expected \(expectedValue), found \(actualValue)")
                } else {
                    XCTFail("Segmentation key \(key) missing in queued event with ID \(eventID)")
                }
            }
        }
    }

}
