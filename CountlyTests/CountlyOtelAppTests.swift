//
//  CountlyOtelAppTests.swift
//  CountlyTests
//

import XCTest

#if canImport(UIKit)
    import SwiftUI
    import UIKit
#endif

@testable import Countly
@testable import CountlyOtel

#if os(iOS) || os(tvOS) || os(visionOS)
    final class CountlyOtelTopLevelViewController: UIViewController {}
#endif

/// What the automatic instrumentation sees of the app itself: its start, its screens, its use of the device, and what
/// it changes in the process.
final class CountlyOtelAppTests: CountlyOtelTestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        startCountly()
    }

    private func startInstrumentedOtel(customize: (CountlyOtelConfig) -> Void = { _ in }) {
        startOtel {
            $0.autoInstrument = true
            customize($0)
        }
    }

    // MARK: - App start

    func test_appStart_isASpanFromTheStartOfTheProcess() throws {
        startOtel()
        let engine = try XCTUnwrap(CLYOtelRunningEngine())
        let lifecycle = CountlyOtelLifecycle(engine: engine)
        let threeSecondsAgo = CLYOtelNow() - 3 * NSEC_PER_SEC
        lifecycle.recordAppStart(from: threeSecondsAgo)
        waitForFlush()

        XCTAssertEqual(spans.map(\.name), ["app_start"])
        let start = try XCTUnwrap((spans.first?["startTimeUnixNano"] as? String).flatMap(UInt64.init))
        let end = try XCTUnwrap((spans.first?["endTimeUnixNano"] as? String).flatMap(UInt64.init))
        XCTAssertEqual(start, threeSecondsAgo / NSEC_PER_MSEC * NSEC_PER_MSEC)
        XCTAssertGreaterThanOrEqual(end - start, 3 * NSEC_PER_SEC)
    }

    func test_implausibleAppStart_isNotRecorded() throws {
        startOtel()
        let lifecycle = CountlyOtelLifecycle(engine: try XCTUnwrap(CLYOtelRunningEngine()))
        lifecycle.recordAppStart(from: 0)
        lifecycle.recordAppStart(from: CLYOtelNow() + 10 * NSEC_PER_SEC)
        lifecycle.recordAppStart(from: CLYOtelNow() - 600 * NSEC_PER_SEC)
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 0)
    }

    // MARK: - Device

    func test_deviceMetrics_areRecordedWithoutAskingForThem() throws {
        startInstrumentedOtel {
            $0.metricExportIntervalMillis = 200
            $0.instrumentNetwork = false
            $0.instrumentScreens = false
        }
        assertEventually("the CPU use, which needs two samples") {
            self.metrics.contains { $0.name == "device.cpu.usage" }
        }

        func value(_ name: String) throws -> Double {
            let metric = try XCTUnwrap(metrics.first { $0.name == name }, "no metric \(name)")
            XCTAssertNotNil(metric["gauge"])
            return try XCTUnwrap(Self.points(metric).first?["asDouble"] as? Double)
        }
        XCTAssertEqual(try value("device.memory.total"), Double(ProcessInfo.processInfo.physicalMemory))
        XCTAssertEqual(try value("device.cpu.logical_count"), Double(ProcessInfo.processInfo.processorCount))
        XCTAssertGreaterThan(try value("device.memory.heap.used"), 1_000_000)
        XCTAssertLessThan(try value("device.memory.heap.used"), Double(ProcessInfo.processInfo.physicalMemory))
        XCTAssertGreaterThan(try value("device.memory.available"), 0)
        XCTAssertLessThan(try value("device.memory.available"), Double(ProcessInfo.processInfo.physicalMemory))
        XCTAssertGreaterThan(try value("device.cpu.process_time"), 0)
        XCTAssertTrue((0...100).contains(try value("device.cpu.usage")))
        XCTAssertEqual(metrics.first { $0.name == "device.memory.total" }?["unit"] as? String, "By")
        XCTAssertFalse(metrics.contains { $0.name?.contains("storage") == true })
    }

    func test_withoutAutoInstrument_noDeviceMetrics() {
        startOtel { $0.metricExportIntervalMillis = 50 }
        otel.recordMetric("own", value: 1)
        assertEventually("the own metric") { !self.metrics.isEmpty }
        XCTAssertEqual(Set(metrics.compactMap(\.name)), ["own"])
    }

    // MARK: - Crash handlers

    func test_signalHandlers_areLeftAloneAndTheExceptionHandlerIsPutBack() {
        func signalHandlers() -> [Int] {
            [SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP, SIGPIPE].map { signal in
                var action = sigaction()
                sigaction(signal, nil, &action)
                return unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self)
            }
        }
        func exceptionHandler() -> Int { NSGetUncaughtExceptionHandler().map { unsafeBitCast($0, to: Int.self) } ?? 0 }
        let signalsBefore = signalHandlers()
        let exceptionBefore = exceptionHandler()
        startInstrumentedOtel()
        let span = otel.startSpan("span")
        span.recordException(NSException(name: .genericException, reason: "handled", userInfo: nil))
        span.end()
        waitForFlush()
        XCTAssertEqual(signalHandlers(), signalsBefore)
        XCTAssertNotEqual(exceptionHandler(), exceptionBefore)
        otel.stop()
        XCTAssertEqual(signalHandlers(), signalsBefore)
        XCTAssertEqual(exceptionHandler(), exceptionBefore)
    }

    // MARK: - Screens

    func test_recordScreen_isASpanWithTheName() throws {
        startOtel()
        otel.recordScreen("Checkout")
        otel.recordScreen("")
        waitForFlush()
        XCTAssertEqual(spans.map(\.name), ["screen_change"])
        XCTAssertEqual(spans.first?.attributes as? [String: String], ["screen.name": "Checkout"])
        XCTAssertEqual(spans.first?["kind"] as? Int, 1)
    }

    #if os(iOS) || os(tvOS) || os(visionOS)
        final class CountlyOtelHomeViewController: UIViewController {}
        private final class PrivateViewController: UIViewController {}
        final class GenericViewController<Content>: UIViewController {}

        /// Shows a view controller the way a container does.
        private func show(_ viewController: UIViewController) {
            viewController.loadViewIfNeeded()
            viewController.beginAppearanceTransition(true, animated: false)
            viewController.endAppearanceTransition()
        }

        private func screenNames() -> [String] {
            spans.filter { $0.name == "screen_change" }.compactMap { $0.attributes["screen.name"] as? String }
        }

        func test_screensOfTheSDK_areNotScreensOfTheApp() throws {
            for name in ["CLYInternalViewController", "CountlyWebViewController"] {
                guard let shown = NSClassFromString(name) else { continue }
                XCTAssertNil(CountlyOtelScreenInstrumentation.screenName(of: shown), name)
            }
        }

        func test_screens_areRecordedByTheirClass() throws {
            startInstrumentedOtel { $0.deviceMetrics = false }
            show(CountlyOtelHomeViewController())
            show(UINavigationController())
            show(UIViewController())
            waitForFlush()
            XCTAssertEqual(screenNames(), ["CountlyOtelHomeViewController"])
            let start = try XCTUnwrap((spans.first?["startTimeUnixNano"] as? String).flatMap(UInt64.init))
            let end = try XCTUnwrap((spans.first?["endTimeUnixNano"] as? String).flatMap(UInt64.init))
            XCTAssertLessThanOrEqual(start, end)
        }

        func test_screenNames_areReadableOrNotUsed() {
            XCTAssertEqual(
                CountlyOtelScreenInstrumentation.screenName(of: CountlyOtelHomeViewController.self),
                "CountlyOtelHomeViewController")
            XCTAssertEqual(
                CountlyOtelScreenInstrumentation.screenName(of: PrivateViewController.self), "PrivateViewController")
            XCTAssertEqual(
                CountlyOtelScreenInstrumentation.screenName(of: CountlyOtelTopLevelViewController.self),
                "CountlyOtelTopLevelViewController")
            XCTAssertNil(CountlyOtelScreenInstrumentation.screenName(of: GenericViewController<Int>.self))
            XCTAssertNil(CountlyOtelScreenInstrumentation.screenName(of: UITableViewController.self))
            XCTAssertNil(CountlyOtelScreenInstrumentation.screenName(of: UIHostingController<Text>.self))
        }

        func test_screens_areNotRecordedWhenTurnedOff() {
            startInstrumentedOtel {
                $0.deviceMetrics = false
                $0.instrumentScreens = false
            }
            show(CountlyOtelHomeViewController())
            waitForFlush()
            XCTAssertEqual(screenNames(), [])
        }

        func test_screens_andTheViewsOfTheSDK_areEachRecordedOnce() throws {
            Countly.sharedInstance().halt(true)
            startCountly { $0.enableAutomaticViewTracking = true }
            startInstrumentedOtel { $0.deviceMetrics = false }
            #if os(visionOS)
                throw XCTSkip("automatic view tracking is not implemented on visionOS")
            #else
                show(CountlyOtelHomeViewController())
                waitForFlush()
                XCTAssertEqual(screenNames(), ["CountlyOtelHomeViewController"])
                let views = (TestUtils.getCurrentEQ() ?? []).filter { event in
                    event.key == "[CLY]_view"
                        && ("\(event.segmentation?["name"] ?? "")").contains("CountlyOtelHomeViewController")
                        && event.segmentation?["visit"] != nil
                }
                XCTAssertEqual(views.count, 1)
            #endif
        }
    #endif
}
