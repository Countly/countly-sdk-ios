//
//  CountlyTempConsentModeAutomaticTests.swift
//  CountlyTests
//
//  The temporary consent mode and the features that start by themselves.
//

import XCTest

@testable import Countly

/// Features that start by themselves: the content zone of the behavior settings, automatic views and traces.
class CountlyTempConsentModeAutomaticTests: TempConsentModeTestCase {

    #if os(iOS)
        /// Whether the SDK wants to be in the content zone.
        private var wantsContentZone: Bool {
            TestUtils.drainMainQueue()
            settle()
            return CountlyContentBuilderInternal.sharedInstance().value(forKey: "contentZoneWanted") as? Bool ?? false
        }

        /**
         * <pre>
         * The content zone that the settings ask for waits for the consent, and is entered once in a run.
         *
         * 1- Start undecided with settings that ask for the content zone, and verify it is not entered
         * 2- Give all consents, verify it is entered, and leave it as the app
         * 3- Change the device ID without merge, give all consents, and verify it is not entered again
         * </pre>
         */
        func test_contentZoneOfTheSettings_isEnteredOnceInARun() {
            let settings = ServerConfigBuilder().contentZone(true)
            server.answerSettings(settings)
            let config = undecidedConfig()
            config.sdkBehaviorSettings = settings.build()
            sdk.start(with: config)
            XCTAssertFalse(wantsContentZone, "not before the decision")

            sdk.giveAllConsents()
            XCTAssertTrue(wantsContentZone, "with the yes")
            sdk.content().exitContentZone()
            sdk.changeDeviceIDWithoutMerge("next_user")
            sdk.giveAllConsents()
            XCTAssertFalse(wantsContentZone, "not again with the yes of the next user")
        }
    #endif

    #if os(iOS) || os(tvOS)
        /**
         * <pre>
         * The screen on top at the start is recorded before the decision, with the segmentation of the configuration.
         *
         * 1- Start undecided with automatic view tracking and global segmentation while a screen is on top
         * 2- Give all consents and verify the view of the screen arrives with the segmentation
         * </pre>
         */
        func test_automaticView_isRecordedWithTheSegmentationOfTheConfiguration() throws {
            let restore = try putScreenOnTop()
            defer { restore() }
            let config = undecidedConfig()
            config.enableAutomaticViewTracking = true
            config.globalViewSegmentation = ["theme": "dark"]
            sdk.start(with: config)
            sdk.giveAllConsents()
            waitForRequest("consent")

            let views = server.received("events").flatMap { $0.events }.map { $0["segmentation"] as? [String: Any] }
            XCTAssertEqual(["Screen"], views.map { $0?["name"] as? String })
            XCTAssertEqual("dark", views.first??["theme"] as? String)
        }

        /**
         * <pre>
         * Automatic views stop with a no and start again for the next user, with the screen that is on top.
         *
         * 1- Start undecided with automatic view tracking while a screen is on top, and remove all consents
         * 2- Change the device ID without merge, give all consents, and verify the view of the next user arrives
         * </pre>
         */
        func test_automaticView_isRecordedForTheNextUser() throws {
            let restore = try putScreenOnTop()
            defer { restore() }
            let config = undecidedConfig()
            config.enableAutomaticViewTracking = true
            sdk.start(with: config)
            sdk.cancelConsentForAllFeatures()
            XCTAssertFalse(CountlyViewTrackingInternal.sharedInstance().isAutoViewTrackingActive)

            sdk.changeDeviceIDWithoutMerge("next_user")
            sdk.giveAllConsents()
            waitForRequest("events")
            settle()
            XCTAssertEqual(["next_user"], server.received("events").map { $0.parameters["device_id"] as? String })
            let view = server.received("events").first?.events.first?["segmentation"] as? [String: Any]
            XCTAssertEqual("Screen", view?["name"] as? String)
            XCTAssertEqual(1, view?["start"] as? Int, "the first view of the next user's session")
        }

        /**
         * <pre>
         * While no consent is required, the view of the screen on top starts again for the next user, and each time the
         * app comes back from the background.
         *
         * 1- Start with automatic view tracking while a screen is on top, and change the device ID without merge
         * 2- Move the app to the background, to the foreground, and to the background again
         * 3- Verify each of the three sessions has a start and an end of the view, under the device ID of its user
         * </pre>
         */
        func test_automaticView_startsAgainForTheNextUserAndInTheForeground() throws {
            let restore = try putScreenOnTop()
            defer { restore() }
            let config = plainConfig()
            config.enableAutomaticViewTracking = true
            sdk.start(with: config)
            sdk.changeDeviceIDWithoutMerge("next_user")
            ["suspend", "resume", "suspend"].forEach { systemCalls($0) }
            waitForRequest("end_session", count: 3)
            settle()

            let views = server.received("events").flatMap { request in
                request.events.map { event -> String in
                    let details = event["segmentation"] as? [String: Any] ?? [:]
                    let step = details["visit"] == nil ? "end" : "start, first: \(details["start"] != nil)"
                    return "\(request.parameters["device_id"] ?? "") \(details["name"] ?? "") \(step)"
                }
            }
            let users = [TestUtils.commonDeviceId, "next_user", "next_user"]
            XCTAssertEqual(users.flatMap { ["\($0) Screen start, first: true", "\($0) Screen end"] }, views)
        }

        /// Makes the SDK find a screen with the title "Screen" on top. Returns a block that ends this.
        private func putScreenOnTop() throws -> () -> Void {
            let screen = UIViewController()
            screen.title = "Screen"
            let method = try XCTUnwrap(
                class_getInstanceMethod(CountlyCommon.self, NSSelectorFromString("topViewController")))
            let onTop: @convention(block) (AnyObject) -> UIViewController? = { _ in screen }
            let original = method_setImplementation(method, imp_implementationWithBlock(onTop))
            return { method_setImplementation(method, original) }
        }
    #endif

    #if os(iOS) || os(macOS) || os(tvOS)
        /**
         * <pre>
         * The trace of the time in the foreground starts again for the next user.
         *
         * 1- Start undecided with foreground and background tracking and change the device ID without merge
         * 2- Move the app out of the foreground, give all consents, and verify one trace arrives, of the next user
         * </pre>
         */
        func test_foregroundTrace_startsAgainForTheNextUser() {
            let config = undecidedConfig()
            config.apm().enableForegroundBackgroundTracking = true
            defer { config.apm().enableForegroundBackgroundTracking = false }
            sdk.start(with: config)
            sdk.changeDeviceIDWithoutMerge("next_user")
            CountlyPerformanceMonitoring.sharedInstance().perform(NSSelectorFromString("startBackgroundTrace"))
            sdk.giveAllConsents()
            waitForRequest("consent")

            let traces = server.received("apm")
            XCTAssertEqual(["next_user"], traces.map { $0.parameters["device_id"] as? String })
            XCTAssertEqual("app_in_foreground", (traces.first?.parameters["apm"] as? [String: Any])?["name"] as? String)
        }
    #endif
}
