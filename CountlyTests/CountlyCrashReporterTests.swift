//
//  CountlyCrashReporterTests.swift
//  CountlyTests
//
//  Created by Arif Burak Demiray on 23.05.2024.
//  Copyright © 2024 Countly. All rights reserved.
//

import Foundation
import MachO
import XCTest

@testable import Countly

class CountlyCrashReporterTests: CountlyBaseTestCase {

    /// Local Countly instances created during tests.
    var localCountlyInstances: [Countly] = []

    override func tearDown() {
        // the crash reporter outlives a halt, and with it what a test turned on
        CountlyCrashReporter.sharedInstance()?.setValue(false, forKey: "appliesReportLimits")
        for instance in localCountlyInstances {
            instance.halt(true)
        }
        localCountlyInstances = []
        super.tearDown()
    }

    /// An exception with half of a character in each of its texts is recorded, the half replaced.
    func test_halfACharacter_inAnException_isRecorded() throws {
        let half = TestUtils.halfCharacter
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordCrashLog(half)
        Countly.sharedInstance().record(
            NSException(name: NSExceptionName(half), reason: half), isFatal: false, stackTrace: [half],
            segmentation: [half: half])

        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("&crash=") })
        let crash = try XCTUnwrap(TestUtils.parseQueryString(request)["crash"] as? [String: Any])
        XCTAssertEqual(
            ["a\u{FFFD}b", "a\u{FFFD}b", "a\u{FFFD}b", "a\u{FFFD}b"],
            ["_type", "_name", "_error", "_logs"].map { crash[$0] as? String })
        XCTAssertEqual(["a\u{FFFD}b": "a\u{FFFD}b"] as NSDictionary, crash["_custom"] as? NSDictionary)
    }

    /// A breadcrumb with half of a character is written to the breadcrumb file, both when it starts the file and after
    /// that.
    func test_halfACharacter_inABreadcrumb_isWrittenToTheFile() throws {
        Countly.sharedInstance().start(with: createBaseConfig())
        let persistency = try XCTUnwrap(CountlyPersistency.sharedInstance())
        persistency.deleteCustomCrashLogFile()

        for expected in ["a\u{FFFD}b\n", "a\u{FFFD}b\na\u{FFFD}b\n"] {
            persistency.writeCustomCrashLog(toFile: TestUtils.halfCharacter)
            TestUtils.waitUntil("the breadcrumb to be written", timeout: TestUtils.backgroundTimeout) {
                persistency.customCrashLogsFromFile()?.count == expected.count
            }
            XCTAssertEqual(expected, persistency.customCrashLogsFromFile())
        }
        persistency.deleteCustomCrashLogFile()
    }

    /// An exception is recorded without the values of its user info that JSON can not hold, such as the object an
    /// exception of the system names, and without a segmentation value that is not a number.
    func test_anExceptionWithAnObjectInItsUserInfo_isRecorded() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        let unknownKey = NSException(
            name: .undefinedKeyException, reason: "no such key",
            userInfo: ["NSTargetObjectUserInfoKey": NSObject(), "NSUnknownUserInfoKey": "color"])

        Countly.sharedInstance().record(unknownKey)
        Countly.sharedInstance().record(
            NSException(name: .genericException, reason: "second"), isFatal: false, stackTrace: ["frame"],
            segmentation: ["ratio": NSNumber(value: Double.nan), "kept": "value"])

        let crashes = (TestUtils.getCurrentRQ() ?? []).filter { $0.contains("&crash=") }.map {
            TestUtils.parseQueryString($0)["crash"] as? [String: Any]
        }
        XCTAssertEqual(["NSUnknownKeyException", "NSGenericException"], crashes.map { $0?["_type"] as? String })
        XCTAssertEqual(
            [["NSUnknownUserInfoKey": "color"], ["kept": "value"]] as [NSDictionary?],
            crashes.map { $0?["_custom"] as? NSDictionary })
    }

    func testRecordHandledException_globalCrashFilter() throws {
        let cConfig = createBaseConfig()
        cConfig.manualSessionHandling = true
        cConfig.crashSegmentation = [
            "secret": "Minato",
            "int": String(Int.max),
            "double": String(Double.greatestFiniteMagnitude),
            "bool": String(true),
            "long": String(Int64.max),
            "float": String(1.1)
        ]

        let crashFilterBlock: (CountlyCrashData?) -> Bool = { crash in
            if crash!.crashDescription.contains("Secret") {
                return true
            }

            crash?.crashSegmentation.removeObject(forKey: "secret")
            crash?.fatal = true
            crash!.crashMetrics["secret"] = "Minato"
            crash!.crashMetrics.removeObject(forKey: "_ram_total")

            let keys = crash!.crashSegmentation.allKeys as? [String]
            return keys!.contains("sphinx_no_1")
        }

        cConfig.crashes().crashFilterCallback = crashFilterBlock

        let countly = Countly()
        localCountlyInstances.append(countly)
        countly.start(with: cConfig)

        // First Exception
        let exception1 = NSException(name: NSExceptionName(rawValue: "secret"), reason: "Secret message")
        countly.record(exception1, isFatal: false, stackTrace: nil, segmentation: nil)
        XCTAssertEqual(0, CountlyPersistency.sharedInstance().remainingRequestCount())

        // Second Exception
        let exception2 = NSException(name: NSExceptionName(rawValue: "some"), reason: "Some message")
        countly.record(exception2, isFatal: false, stackTrace: nil, segmentation: ["sphinx_no_1": "secret"])
        XCTAssertEqual(0, CountlyPersistency.sharedInstance().remainingRequestCount())

        // Third Exception
        countly.recordCrashLog("Breadcrumb_1")
        countly.recordCrashLog("Breadcrumb_2")
        let exception3 = NSException(name: NSExceptionName(rawValue: "some_other"), reason: "Some other message")
        countly.record(exception3, isFatal: false, stackTrace: nil, segmentation: ["sphinx_no": "324"])
        XCTAssertEqual(1, CountlyPersistency.sharedInstance().remainingRequestCount())

        try validateCrash(CountlyCrashReporterTests.extractStackTrace(exception3),
                          breadcrumbs: "Breadcrumb_1\nBreadcrumb_2",
                          isFatal: true,
                          changedBits: 11,
                          customSegmentation: [
                              "int": String(Int.max),
                              "double": String(Double.greatestFiniteMagnitude),
                              "bool": String(true),
                              "float": String(1.1),
                              "long": String(Int64.max),
                              "sphinx_no": "324"
                          ],
                          idx: 0,
                          customMetrics: ["secret": "Minato"],
                          metricsToExclude: ["_ram_total"])
    }

    /// An emoji counts as two characters, so a length limit can fall inside one, here in a breadcrumb and in the
    /// segmentation. The emoji is left out then, because the report can not be sent with half of it.
    func testRecordHandledException_aLimitInsideAnEmojiKeepsTheReport() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.sdkInternalLimits().setMaxKeyLength(5)
        config.sdkInternalLimits().setMaxValueSize(5)
        let countly = Countly()
        localCountlyInstances.append(countly)
        countly.start(with: config)

        countly.recordCrashLog("open😀!")
        let exception = NSException(name: NSExceptionName(rawValue: "failure"), reason: "Some message")
        countly.record(exception, isFatal: false, stackTrace: nil, segmentation: ["mood😀s": "good😀!"])

        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("crash=") }, "the report is queued")
        let crash = try XCTUnwrap(TestUtils.parseQueryString(request)["crash"] as? [String: Any])
        XCTAssertEqual("open", crash["_logs"] as? String)
        XCTAssertEqual(["mood": "good"], crash["_custom"] as? [String: String])
    }

    /**
     * <pre>
     * A breadcrumb goes with one crash report only, also when the crash filter drops that report.
     *
     * 1- Record a breadcrumb and two handled exceptions: only the first report has the breadcrumb
     * 2- Record a breadcrumb and an exception that the filter drops, then another exception: its report has none
     * </pre>
     */
    func testBreadcrumbs_goWithOneReportOnly() {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.crashes().crashFilterCallback = { $0?.crashDescription.contains("dropped") ?? false }
        defer { config.crashes().crashFilterCallback = nil }
        let countly = Countly()
        localCountlyInstances.append(countly)
        countly.start(with: config)

        func recordError(_ reason: String) {
            let exception = NSException(name: NSExceptionName(rawValue: "error"), reason: reason)
            countly.record(exception, isFatal: false, stackTrace: nil, segmentation: nil)
        }
        countly.recordCrashLog("before the first error")
        recordError("first")
        recordError("second")
        countly.recordCrashLog("before the dropped error")
        recordError("dropped")
        recordError("third")

        let crashes = (TestUtils.getCurrentRQ() ?? []).compactMap {
            TestUtils.parseQueryString($0)["crash"] as? [String: Any]
        }
        XCTAssertEqual(["first", "second", "third"], crashes.map { $0["_name"] as? String })
        XCTAssertEqual(["before the first error", "", ""], crashes.map { $0["_logs"] as? String ?? "" })
    }

    /**
     * <pre>
     * A crash filter set at an earlier start does not filter the crashes of a later start that has none.
     *
     * 1- Start with a crash filter that drops every crash and record a handled exception: nothing is queued
     * 2- Halt, remove the crash filter from the configuration, start again and record a handled exception
     * 3- Verify that this crash is queued
     * </pre>
     */
    func testCrashFilterCallback_doesNotOutliveAStartWithoutOne() throws {
        let filteredConfig = createBaseConfig()
        filteredConfig.manualSessionHandling = true
        filteredConfig.crashes().crashFilterCallback = { _ in true }

        let first = Countly()
        localCountlyInstances.append(first)
        first.start(with: filteredConfig)
        let dropped = NSException(name: NSExceptionName(rawValue: "dropped"), reason: "Dropped by the filter")
        first.record(dropped, isFatal: false, stackTrace: nil, segmentation: nil)
        XCTAssertEqual(0, CountlyPersistency.sharedInstance().remainingRequestCount())
        first.halt(true)

        let plainConfig = createBaseConfig()
        plainConfig.manualSessionHandling = true
        // every configuration shares one crashes object, so the filter of the first start is removed from it
        plainConfig.crashes().crashFilterCallback = nil

        let second = Countly()
        localCountlyInstances.append(second)
        second.start(with: plainConfig)
        let kept = NSException(name: NSExceptionName(rawValue: "kept"), reason: "Not filtered")
        second.record(kept, isFatal: false, stackTrace: nil, segmentation: nil)
        XCTAssertEqual(1, CountlyPersistency.sharedInstance().remainingRequestCount())
    }

    /**
     * <pre>
     * The running time sent with a crash report is measured on the monotonic clock, which a change of the system clock
     * does not move.
     *
     * 1- Move the SDK's launch time 7 seconds back on the monotonic clock
     * 2- Record a handled exception
     * 3- Verify the crash report says the app ran for exactly 7 seconds
     * </pre>
     */
    func testCrashRunningTime_isMeasuredOnTheMonotonicClock() throws {
        MockURLProtocol.replyEmptyToEveryRequest()
        let config = createBaseConfig()
        config.manualSessionHandling = true
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig
        Countly.sharedInstance().start(with: config)
        let common = try XCTUnwrap(CountlyCommon.sharedInstance())
        common.setValue(common.monotonicTime() - 7, forKey: "startTime")

        let exception = NSException(name: NSExceptionName(rawValue: "running_time_probe"), reason: "running time probe")
        Countly.sharedInstance().record(exception, isFatal: false, stackTrace: nil, segmentation: nil)

        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("running_time_probe") },
                                    "the crash report is queued")
        let crash = try XCTUnwrap(TestUtils.parseQueryString(request)["crash"] as? [String: Any])
        XCTAssertEqual(7, (crash["_run"] as? NSNumber)?.intValue)
    }

    func validateCrash(
        _ stackTrace: String?, breadcrumbs: String, isFatal: Bool, changedBits: Int, customSegmentation: [String: Any],
        idx: Int, customMetrics: [String: Any], metricsToExclude: [String]
    ) throws {

        if let queuedRequests = CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String] {
            let request = TestUtils.parseQueryString(queuedRequests[idx])
            // TestUtils.validateRequiredParams(RQ[idx])

            let crash = request["crash"] as! [String: Any]

            // try validateCrashMetrics(crash: crash,
            //   customMetrics: customMetrics,
            //   metricsToExclude: metricsToExclude)
            var paramCount = 0

            paramCount += 2  // for nonFatal and ob
            XCTAssertEqual(!isFatal, crash["_nonfatal"] as? Bool)
            XCTAssertEqual(changedBits, crash["_ob"] as? Int)

            if !customSegmentation.isEmpty {
                paramCount += 1
                let custom = crash["_custom"] as? [String: Any]

                for (key, value) in customSegmentation {
                    XCTAssertEqual(value as? NSObject, custom![key] as? NSObject)
                }
                XCTAssertEqual(custom?.count, customSegmentation.count)
            }

            if !breadcrumbs.isEmpty {
                paramCount += 1
                XCTAssertEqual(breadcrumbs, crash["_logs"] as? String)
            }

            // XCTAssertEqual(paramCount, crash.count)
        }

    }

    func validateCrashMetrics(crash: [String: Any], customMetrics: [String: Any], metricsToExclude: [String]) throws
        -> Int {
        var metricCount = 20 - metricsToExclude.count

        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_device", expectedValue: "C",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_os", expectedValue: "A", crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_os_version", expectedValue: "B",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_resolution", expectedValue: "E",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_app_version",
                                      expectedValue: "Countly.DEFAULT_APP_VERSION",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_manufacturer", expectedValue: "D",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_cpu", expectedValue: "N", crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_opengl", expectedValue: "O",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_root", expectedValue: "T",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_has_hinge", expectedValue: "Z",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_ram_total", expectedValue: "48",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_disk_total", expectedValue: "45",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_ram_current", expectedValue: "12",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_disk_current", expectedValue: "23",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_run", expectedValue: "88",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_background", expectedValue: "true",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_muted", expectedValue: "V",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_orientation", expectedValue: "S",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_online", expectedValue: "U",
                                      crash: crash)
        try assertMetricIfNotExcluded(metricsToExclude: metricsToExclude, key: "_bat", expectedValue: "6", crash: crash)

        for (key, value) in customMetrics {
            guard let crashValue = crash[key], "\(crashValue)" == "\(value)" else {
                throw ValidationError.assertionFailed
            }
        }
        metricCount += customMetrics.count

        return metricCount
    }

    enum ValidationError: Error {
        case jsonError
        case assertionFailed
    }

    func assertMetricIfNotExcluded(metricsToExclude: [String], key: String, expectedValue: String, crash: [String: Any])
        throws {
        if !metricsToExclude.contains(key) {
            XCTAssertTrue(expectedValue == crash[key] as? String)
        } else {
            XCTAssertNil(crash[key])
        }
    }

    static func extractStackTrace(_ exception: NSException) -> String? {
        return exception.callStackSymbols.joined(separator: "\n")
    }

    #if !os(watchOS)
    // MARK: - stack trace limits

    /// Lines named after their position, each `length` characters long, such as "line_7xxx".
    private func stackTraceLines(_ count: Int, length: Int = 10) -> [String] {
        (0..<count).map { index in
            let name = "line_\(index)"
            return name + String(repeating: "x", count: max(0, length - name.count))
        }
    }

    /// Starts the SDK as startWithEveryRequestFailing does, after the given change to the configuration, with the
    /// health check marked as sent. Clears the log codes counted before the start, and unless told otherwise, those of
    /// the start too.
    @discardableResult
    private func startForCrashReports(
        clearingLogCodes: Bool = true, _ configure: (CountlyConfig) -> Void = { _ in }
    ) -> CountlyConfig {
        let tracker: CountlyHealthTracker = CountlyHealthTracker.sharedInstance()
        tracker.setValue(true, forKey: "healthCheckSent")
        tracker.clearAndSave()
        tracker.hcQueue.sync {}
        let config = startWithEveryRequestFailing(configure)
        if clearingLogCodes {
            tracker.clearAndSave()
            tracker.hcQueue.sync {}
        }
        return config
    }

    /// Starts the SDK as startForCrashReports does and lets the limits cut the crash reports, which they do not do on
    /// their own.
    @discardableResult
    private func startForStackTraceLimits(
        clearingLogCodes: Bool = true, _ configure: (CountlyConfig) -> Void = { _ in }
    ) -> CountlyConfig {
        let config = startForCrashReports(clearingLogCodes: clearingLogCodes, configure)
        CountlyCrashReporter.sharedInstance().setValue(true, forKey: "appliesReportLimits")
        return config
    }

    /// The crash report queued for the exception with the given name.
    private func queuedCrash(named name: String) throws -> [String: Any] {
        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains(name) }, "the crash report is queued")
        return try XCTUnwrap(TestUtils.parseQueryString(request)["crash"] as? [String: Any])
    }

    /// How many times the health tracker counted the given log code.
    private func loggedCount(_ code: String) -> Int {
        let tracker: CountlyHealthTracker = CountlyHealthTracker.sharedInstance()
        return tracker.hcQueue.sync { (tracker.logCodes[code] as? NSNumber)?.intValue ?? 0 }
    }

    /// Records a handled exception with the given stack trace.
    private func recordException(_ name: String, stackTrace: [String]) {
        let exception = NSException(name: NSExceptionName(rawValue: name), reason: "\(name) reason")
        Countly.sharedInstance().record(exception, isFatal: false, stackTrace: stackTrace, segmentation: nil)
    }

    /**
     * <pre>
     * A crash is sent whole, whatever the limits are, with everything a crash filter adds to it.
     *
     * 1- Start with limits of 2 lines, 3 characters and 1 breadcrumb, and a crash filter that adds three breadcrumbs of
     *    301 characters. Apply behavior settings with the same limits for the lines
     * 2- Record an exception with a reason of 250 characters and 120 lines of 250 characters, the last one empty
     * 3- Verify the filter got all of it, all of it and the breadcrumbs are sent, _ob marks only the breadcrumbs (4),
     *    and w205 is not counted
     * </pre>
     */
    func test_crashReport_isSentWhole_whateverTheLimitsAre() throws {
        let reason = String(repeating: "r", count: 250)
        let stackTrace = stackTraceLines(120, length: 250) + [""]
        let breadcrumbs = (0..<3).map { "\($0)" + String(repeating: "b", count: 300) }
        var seenByFilter: [String?] = []
        let config = startForCrashReports { config in
            config.sdkInternalLimits().setMaxStackTraceLinesPerThread(2)
            config.sdkInternalLimits().setMaxStackTraceLineLength(3)
            config.sdkInternalLimits().setMaxBreadcrumbCount(1)
            config.crashes().crashFilterCallback = { crash in
                seenByFilter = [crash?.stackTrace, crash?.crashDescription]
                crash?.breadcrumbs.addObjects(from: breadcrumbs)
                return false
            }
        }
        TestUtils.applyBehaviorSettings(ServerConfigBuilder().limitTraceLines(2).limitTraceLength(3), to: config)

        let exception = NSException(name: NSExceptionName("sent_whole"), reason: reason)
        Countly.sharedInstance().record(exception, isFatal: false, stackTrace: stackTrace, segmentation: nil)

        let crash = try queuedCrash(named: "sent_whole")
        XCTAssertEqual([stackTrace.joined(separator: "\n"), reason], seenByFilter)
        XCTAssertEqual(stackTrace.joined(separator: "\n"), crash["_error"] as? String)
        XCTAssertEqual(reason, crash["_name"] as? String)
        XCTAssertEqual(breadcrumbs.joined(separator: "\n"), crash["_logs"] as? String)
        XCTAssertEqual(4, (crash["_ob"] as? NSNumber)?.intValue)
        XCTAssertEqual(0, loggedCount("w205"))
    }

    /**
     * <pre>
     * A stack trace with more lines than the default limit of 30 keeps its first 30.
     *
     * 1- Start with the default limits and record an exception with 40 short lines
     * 2- Verify the sent stack trace is exactly the first 30 lines, and w205 is counted once
     * </pre>
     */
    func test_stackTraceLimits_tooManyLines_keepsTheFirstThirty() throws {
        startForStackTraceLimits()
        let lines = stackTraceLines(40)

        recordException("too_many_lines", stackTrace: lines)

        let crash = try queuedCrash(named: "too_many_lines")
        XCTAssertEqual(lines.prefix(30).joined(separator: "\n"), crash["_error"] as? String)
        XCTAssertEqual(1, loggedCount("w205"))
    }

    /**
     * <pre>
     * A line longer than the default limit of 200 characters is cut to 200.
     *
     * 1- Start with the default limits and record an exception whose second line is 250 characters long
     * 2- Verify that line is sent cut to its first 200 characters, the others as they were, and w205 is counted once
     * </pre>
     */
    func test_stackTraceLimits_tooLongLine_isCutToTwoHundred() throws {
        startForStackTraceLimits()
        let longLine = String(repeating: "a", count: 250)

        recordException("too_long_line", stackTrace: ["first", longLine, "third"])

        let crash = try queuedCrash(named: "too_long_line")
        XCTAssertEqual("first\n" + String(repeating: "a", count: 200) + "\nthird", crash["_error"] as? String)
        XCTAssertEqual(1, loggedCount("w205"))
    }

    /**
     * <pre>
     * A line is never cut inside a character made of two UTF-16 units, so the report stays valid JSON.
     *
     * 1- Start with a line length limit of 5 and record a line whose fifth and sixth units are one emoji
     * 2- Verify the line is sent as its first four characters
     * </pre>
     */
    func test_stackTraceLimits_lineCut_keepsWholeCharacters() throws {
        startForStackTraceLimits { $0.sdkInternalLimits().setMaxStackTraceLineLength(5) }

        recordException("whole_characters", stackTrace: ["abcd😀ef"])

        let crash = try queuedCrash(named: "whole_characters")
        XCTAssertEqual("abcd", crash["_error"] as? String)
    }

    /**
     * <pre>
     * A stack trace longer than 20,000 characters in total is cut to 20,000, also within raised line limits.
     *
     * 1- Start with limits of 1000 lines and 1000 characters, record 50 lines of 500 characters (25,049 in total)
     * 2- Verify the sent stack trace is the first 20,000 characters of the joined lines
     * </pre>
     */
    func test_stackTraceLimits_overTwentyThousandCharacters_isCutTo20000() throws {
        startForStackTraceLimits { config in
            config.sdkInternalLimits().setMaxStackTraceLinesPerThread(1000)
            config.sdkInternalLimits().setMaxStackTraceLineLength(1000)
        }
        let lines = stackTraceLines(50, length: 500)

        recordException("over_total", stackTrace: lines)

        let crash = try queuedCrash(named: "over_total")
        XCTAssertEqual(String(lines.joined(separator: "\n").prefix(20000)), crash["_error"] as? String)
        XCTAssertEqual(1, loggedCount("w205"))
    }

    /**
     * <pre>
     * recordError applies the limits given in the configuration to its own stack trace and to the name of the error.
     *
     * 1- Start with limits of 3 lines and 4 characters, record an error with 5 lines of 10 characters
     * 2- Verify the sent stack trace is the first 3 lines, each cut to 4 characters like the name, and w205 is
     *    counted once
     * </pre>
     */
    func test_stackTraceLimits_recordError_appliesTheConfiguredLimits() throws {
        startForStackTraceLimits { config in
            config.sdkInternalLimits().setMaxStackTraceLinesPerThread(3)
            config.sdkInternalLimits().setMaxStackTraceLineLength(4)
        }

        Countly.sharedInstance().recordError(
            "error_with_trace", isFatal: false, stackTrace: stackTraceLines(5), segmentation: nil)

        let crash = try queuedCrash(named: "Swift%20Error")
        XCTAssertEqual("line\nline\nline", crash["_error"] as? String)
        XCTAssertEqual("erro", crash["_name"] as? String)
        XCTAssertEqual(1, loggedCount("w205"))
    }

    /**
     * <pre>
     * A stack trace within the limits is sent as it is, and nothing is counted.
     *
     * 1- Start with the default limits and record an exception with 30 lines of 200 characters
     * 2- Verify the stack trace is sent unchanged, without _ob, and w205 is not counted
     * </pre>
     */
    func test_stackTraceLimits_withinTheLimits_staysAsItIs() throws {
        startForStackTraceLimits()
        let lines = stackTraceLines(30, length: 200)

        recordException("within_limits", stackTrace: lines)

        let crash = try queuedCrash(named: "within_limits")
        XCTAssertEqual(lines.joined(separator: "\n"), crash["_error"] as? String)
        XCTAssertNil(crash["_ob"])
        XCTAssertEqual(0, loggedCount("w205"))
    }

    /**
     * <pre>
     * The crash filter sees the stack trace already limited, and a stack trace cut by the limits alone does not count
     * as changed by the filter.
     *
     * 1- Start with a crash filter that keeps every crash and records the stack trace it was given
     * 2- Record an exception with 40 lines
     * 3- Verify the filter got the first 30 lines, the same 30 are sent, there is no _ob, and w205 is counted once
     * </pre>
     */
    func test_stackTraceLimits_filterSeesTheLimitedTrace_andObStaysUnset() throws {
        var seenByFilter: String?
        startForStackTraceLimits { config in
            config.crashes().crashFilterCallback = { crash in
                seenByFilter = crash?.stackTrace
                return false
            }
        }
        let lines = stackTraceLines(40)

        recordException("filter_sees_limited", stackTrace: lines)

        let expected = lines.prefix(30).joined(separator: "\n")
        XCTAssertEqual(expected, seenByFilter)
        let crash = try queuedCrash(named: "filter_sees_limited")
        XCTAssertEqual(expected, crash["_error"] as? String)
        XCTAssertNil(crash["_ob"])
        XCTAssertEqual(1, loggedCount("w205"))
    }

    /**
     * <pre>
     * The regular expression crash filter still matches the whole stack trace, also the lines the limits leave out.
     *
     * 1- Start with a crash filter regular expression that matches only the 36th line
     * 2- Record an exception with 40 lines, then one with 3 lines
     * 3- Verify only the second crash is queued
     * </pre>
     */
    func test_stackTraceLimits_regexFilter_matchesTheWholeTrace() throws {
        let filter = try NSRegularExpression(pattern: "line_35x")
        startForStackTraceLimits { $0.crashFilter = filter }

        recordException("regex_dropped", stackTrace: stackTraceLines(40))
        recordException("regex_kept", stackTrace: stackTraceLines(3))

        XCTAssertFalse(TestUtils.getCurrentRQ()?.contains { $0.contains("regex_dropped") } ?? true)
        XCTAssertNoThrow(try queuedCrash(named: "regex_kept"))
    }

    /**
     * <pre>
     * A longer stack trace that the crash filter sets is limited again before it is sent.
     *
     * 1- Start with a crash filter that replaces the stack trace with 40 lines of 250 characters
     * 2- Record an exception with a short stack trace
     * 3- Verify the sent stack trace is the first 30 of those lines, each cut to 200 characters, _ob marks only the
     *    stack trace as changed (16), and w205 is counted once
     * </pre>
     */
    func test_stackTraceLimits_longerTraceFromTheFilter_isLimitedAgain() throws {
        let longer = stackTraceLines(40, length: 250)
        startForStackTraceLimits { config in
            config.crashes().crashFilterCallback = { crash in
                crash?.stackTrace = longer.joined(separator: "\n")
                return false
            }
        }

        recordException("filter_sets_longer", stackTrace: ["short"])

        let crash = try queuedCrash(named: "filter_sets_longer")
        let expected = longer.prefix(30).map { String($0.prefix(200)) }.joined(separator: "\n")
        XCTAssertEqual(expected, crash["_error"] as? String)
        XCTAssertEqual(16, (crash["_ob"] as? NSNumber)?.intValue)
        XCTAssertEqual(1, loggedCount("w205"))
    }

    /**
     * <pre>
     * Limits from SDK behavior settings apply to the crashes recorded after them.
     *
     * 1- Start with the default limits, then receive behavior settings with 2 lines per thread and 6 characters per
     *    line
     * 2- Record an exception with 5 lines of 10 characters
     * 3- Verify the sent stack trace is the first 2 lines, each cut to 6 characters
     * </pre>
     */
    func test_stackTraceLimits_fromBehaviorSettings_apply() throws {
        let config = startForStackTraceLimits()
        TestUtils.applyBehaviorSettings(ServerConfigBuilder().limitTraceLines(2).limitTraceLength(6), to: config)

        recordException("behavior_settings_limits", stackTrace: stackTraceLines(5))

        let crash = try queuedCrash(named: "behavior_settings_limits")
        XCTAssertEqual("line_0\nline_1", crash["_error"] as? String)
    }

    /**
     * <pre>
     * Limits of 0 fall back to the defaults of 30 lines and 200 characters, as the other limits do.
     *
     * 1- Start with both stack trace limits set to 0
     * 2- Verify the configuration holds 30 and 200 again, and w121 is counted for each
     * 3- Record an exception with 40 lines of 250 characters and verify 30 lines of 200 characters are sent
     * </pre>
     */
    func test_stackTraceLimits_zero_fallsBackToTheDefaults() throws {
        let config = startForStackTraceLimits(clearingLogCodes: false) { config in
            config.sdkInternalLimits().setMaxStackTraceLinesPerThread(0)
            config.sdkInternalLimits().setMaxStackTraceLineLength(0)
        }

        XCTAssertEqual(2, loggedCount("w121"))
        XCTAssertEqual(30, config.sdkInternalLimits().getMaxStackTraceLinesPerThread())
        XCTAssertEqual(200, config.sdkInternalLimits().getMaxStackTraceLineLength())

        let lines = stackTraceLines(40, length: 250)
        recordException("zero_limits", stackTrace: lines)

        let crash = try queuedCrash(named: "zero_limits")
        XCTAssertEqual(
            lines.prefix(30).map { String($0.prefix(200)) }.joined(separator: "\n"), crash["_error"] as? String)
    }

    /// The keys of a crash report the server finds the symbols with.
    private let symbolKeys = ["_binary_images", "_build_uuid", "_executable_name", "_architecture"]

    /**
     * <pre>
     * What the server finds the symbols with comes from the whole stack trace, also when the app's own lines are cut.
     *
     * 1- Record an exception with this thread's call stack, whose last lines are of the running executable
     * 2- Apply behavior settings with a limit of 1 line and record an exception with the same call stack
     * 3- Verify 1 line is sent, with the same binary images, build UUID, executable name and architecture
     * </pre>
     */
    func test_stackTraceLimits_symbolInformation_comesFromTheWholeTrace() throws {
        let config = startForStackTraceLimits()
        let callStack = Thread.callStackSymbols

        recordException("whole_trace", stackTrace: callStack)
        TestUtils.applyBehaviorSettings(ServerConfigBuilder().limitTraceLines(1), to: config)
        recordException("cut_trace", stackTrace: callStack)

        let whole = try queuedCrash(named: "whole_trace")
        let cut = try queuedCrash(named: "cut_trace")
        XCTAssertEqual(1, (cut["_error"] as? String)?.components(separatedBy: "\n").count)
        let images = try XCTUnwrap(whole["_binary_images"] as? [String: Any])
        XCTAssertGreaterThan(images.count, 1, "the call stack spans more than one image")
        let buildUUID = try XCTUnwrap(whole["_build_uuid"] as? String)
        XCTAssertNotNil(UUID(uuidString: buildUUID), "the call stack holds the running executable")
        for key in symbolKeys {
            XCTAssertEqual(whole[key] as? NSObject, cut[key] as? NSObject, key)
        }
    }

    /**
     * <pre>
     * A crash filter that rewrites the stack trace does not take away what the server finds the symbols with.
     *
     * 1- Start with a crash filter that replaces the stack trace with a text that names no image
     * 2- Record an exception with this thread's call stack
     * 3- Verify the text is sent, with binary images and a build UUID
     * </pre>
     */
    func test_crashFilter_rewritesTheStackTrace_symbolInformationStays() throws {
        startForCrashReports { config in
            config.crashes().crashFilterCallback = { crash in
                crash?.stackTrace = "rewritten"
                return false
            }
        }

        recordException("filter_rewrites", stackTrace: Thread.callStackSymbols)

        let crash = try queuedCrash(named: "filter_rewrites")
        XCTAssertEqual("rewritten", crash["_error"] as? String)
        XCTAssertFalse((crash["_binary_images"] as? [String: Any])?.isEmpty ?? true)
        XCTAssertNotNil(UUID(uuidString: crash["_build_uuid"] as? String ?? ""))
    }

    /**
     * <pre>
     * The crash limits already apply while the SDK starts.
     *
     * 1- Start with a limit of 35 lines, and record a breadcrumb and an exception with 40 lines in the middle of start
     * 2- Verify the exception is queued with the first 35 lines and the breadcrumb
     * </pre>
     */
    func test_stackTraceLimits_exceptionRecordedDuringStart_isLimited() throws {
        let lines = stackTraceLines(40)
        let logger = CrashDuringStart(stackTrace: lines)
        startForStackTraceLimits { config in
            config.sdkInternalLimits().setMaxStackTraceLinesPerThread(35)
            config.enableDebug = true
            config.loggerDelegate = logger
        }

        let crash = try queuedCrash(named: "during_start")
        XCTAssertEqual(lines.prefix(35).joined(separator: "\n"), crash["_error"] as? String)
        XCTAssertEqual("breadcrumb_during_start", crash["_logs"] as? String)
    }

    /**
     * <pre>
     * A value that JSON can not represent is left out of a crash report instead of losing the report.
     *
     * 1- Start with a date in the global crash segmentation, and a crash filter that adds one to the segmentation and
     *    to the crash metrics, and a value with a number as its key to the segmentation
     * 2- Record an exception with a date in its user info, and one in a list and in an object there
     * 3- Verify the crash is queued with every other value, the number as text, and without the dates
     * </pre>
     */
    func test_crashReport_valuesOfUnsupportedTypes_areLeftOut() throws {
        startForCrashReports { config in
            // Objective-C takes any value here
            config.setValue(["global": "kept", "global_date": Date()], forKey: "crashSegmentation")
            config.crashes().crashFilterCallback = { crash in
                crash?.crashSegmentation["filter"] = "kept"
                crash?.crashSegmentation["filter_date"] = Date()
                crash?.crashSegmentation[NSNumber(value: 500)] = "kept"
                crash?.crashMetrics["filter_metric"] = "kept"
                crash?.crashMetrics["filter_metric_date"] = Date()
                return false
            }
        }

        let userInfo: [String: Any] = [
            "info": 5, "info_date": Date(), "list": [1, Date(), "kept"], "object": ["date": Date(), "kept": true]
        ]
        let exception = NSException(name: NSExceptionName("unsupported_values"), reason: "dates", userInfo: userInfo)
        Countly.sharedInstance().record(exception, isFatal: false, stackTrace: stackTraceLines(3), segmentation: nil)

        let crash = try queuedCrash(named: "unsupported_values")
        let expected: NSDictionary = [
            "global": "kept", "filter": "kept", "500": "kept", "info": 5, "list": [1, "kept"], "object": ["kept": true]
        ]
        XCTAssertEqual(expected, crash["_custom"] as? NSDictionary)
        XCTAssertEqual("kept", crash["filter_metric"] as? String)
        XCTAssertNil(crash["filter_metric_date"])
    }

    /**
     * <pre>
     * A key that is not text, which an exception can have in its user info, is sent as text instead of ending the app.
     *
     * 1- Start with a key limit of 5 and a crash filter that keeps the segmentation it gets
     * 2- Record an exception whose user info has a number, a number with 7 digits and a text as keys
     * 3- Verify the crash filter got each value under its key as text, cut to the limit
     * 4- Verify the crash is queued with the same segmentation
     * </pre>
     */
    func test_recordException_keysThatAreNotText_areSentAsText() throws {
        var filtered: NSDictionary?
        startForCrashReports { config in
            config.sdkInternalLimits().setMaxKeyLength(5)
            config.crashes().crashFilterCallback = { crash in
                filtered = crash?.crashSegmentation.copy() as? NSDictionary
                return false
            }
        }

        Countly.sharedInstance().record(
            NSException(
                name: NSExceptionName("number_keys"), reason: "numbers",
                userInfo: [404: "number", 1_234_567: "long number", "text": "kept"]))

        let expected: NSDictionary = ["404": "number", "12345": "long number", "text": "kept"]
        XCTAssertEqual(expected, filtered)
        XCTAssertEqual(expected, try queuedCrash(named: "number_keys")["_custom"] as? NSDictionary)
    }

    /**
     * <pre>
     * Nested values and null, which JSON can represent, are sent as they are, wherever they come from.
     *
     * 1- Start with an object in the global crash segmentation, and a crash filter that adds one to the segmentation
     *    and to the crash metrics
     * 2- Record an exception whose user info holds an object, null, a list of objects, and an object with a number as
     *    its key
     * 3- Verify all of them are sent, the number as text
     * </pre>
     */
    func test_crashReport_nestedValues_areSentAsTheyAre() throws {
        let object: [String: Any] = ["cart": ["items": [1, 2], "note": NSNull()] as [String: Any]]
        startForCrashReports { config in
            // Objective-C takes any value here
            config.setValue(["global": object], forKey: "crashSegmentation")
            config.crashes().crashFilterCallback = { crash in
                crash?.crashSegmentation["filter"] = object
                crash?.crashMetrics["filter_metric"] = object
                return false
            }
        }

        let userInfo: [String: Any] = [
            "object": object, "null": NSNull(), "list": [["id": 1], ["id": 2]], "number_key": [404: "not found"]
        ]
        let exception = NSException(name: NSExceptionName("nested_values"), reason: "nested", userInfo: userInfo)
        Countly.sharedInstance().record(exception, isFatal: false, stackTrace: stackTraceLines(3), segmentation: nil)

        let crash = try queuedCrash(named: "nested_values")
        let expected: NSDictionary = [
            "global": object, "filter": object, "object": object, "null": NSNull(), "list": [["id": 1], ["id": 2]],
            "number_key": ["404": "not found"]
        ]
        XCTAssertEqual(expected, crash["_custom"] as? NSDictionary)
        XCTAssertEqual(object as NSDictionary, crash["filter_metric"] as? NSDictionary)
    }

    /**
     * <pre>
     * A crash filter gets the values JSON can not represent too, so it can send them as text.
     *
     * 1- Start with a crash filter that replaces a date in the segmentation by its text
     * 2- Record an exception with a date in its user info
     * 3- Verify the text is sent
     * </pre>
     */
    func test_crashFilter_getsValuesOfUnsupportedTypes() throws {
        startForCrashReports { config in
            config.crashes().crashFilterCallback = { crash in
                if let date = crash?.crashSegmentation["date"] as? Date {
                    crash?.crashSegmentation["date"] = "\(Int(date.timeIntervalSince1970))"
                }
                return false
            }
        }

        let userInfo = ["date": Date(timeIntervalSince1970: 1000)]
        let exception = NSException(name: NSExceptionName("filter_gets_date"), reason: "date", userInfo: userInfo)
        Countly.sharedInstance().record(exception, isFatal: false, stackTrace: stackTraceLines(3), segmentation: nil)

        let crash = try queuedCrash(named: "filter_gets_date")
        XCTAssertEqual(["date": "1000"] as NSDictionary, crash["_custom"] as? NSDictionary)
    }

    /**
     * <pre>
     * A raised exception recorded with a segmentation and no stack trace is sent with the stack trace it was raised
     * with.
     *
     * 1- Record a raised exception with a segmentation only
     * 2- Verify its own stack trace and the segmentation are sent
     * </pre>
     */
    func test_recordException_raisedWithSegmentationOnly_sendsItsOwnStackTrace() throws {
        startForCrashReports()

        let exception = RaisedException(name: NSExceptionName("raised"), reason: "raised and caught", userInfo: nil)
        Countly.sharedInstance().record(exception, isFatal: false, stackTrace: nil, segmentation: ["key": "value"])

        let crash = try queuedCrash(named: "raised")
        XCTAssertEqual("raised_here\ncalled_by", crash["_error"] as? String)
        XCTAssertEqual(["key": "value"] as NSDictionary, crash["_custom"] as? NSDictionary)
    }

    /**
     * <pre>
     * An error or exception that was never raised and is recorded without a stack trace is sent with the one of the
     * recording call, because the server ignores a crash without a stack trace.
     *
     * 1- Record a Swift error and an exception without a stack trace, and an exception with an empty one
     * 2- Verify each is sent with a stack trace that leads to this test
     * </pre>
     */
    func test_recordException_neverRaised_sendsTheStackTraceOfTheCall() throws {
        startForCrashReports()

        Countly.sharedInstance().recordError("never_raised_error", stackTrace: nil)
        let exception = NSException(name: NSExceptionName("never_raised_exception"), reason: "never raised")
        Countly.sharedInstance().record(exception)
        recordException("never_raised_empty", stackTrace: [])

        for name in ["never_raised_error", "never_raised_exception", "never_raised_empty"] {
            let stackTrace = try XCTUnwrap(try queuedCrash(named: name)["_error"] as? String)
            XCTAssertTrue(stackTrace.contains("CountlyTests"), "\(name): \(stackTrace)")
        }
    }

    /**
     * <pre>
     * _ob tells a changed crash name from a changed description.
     *
     * 1- Start with a crash filter that changes the name of one crash and the description of another
     * 2- Record both and verify _ob is 32 for the name and 64 for the description
     * </pre>
     */
    func test_crashFilter_changedNameAndDescription_haveTheirOwnBits() throws {
        startForCrashReports { config in
            config.crashes().crashFilterCallback = { crash in
                if crash?.name == "changes_name" {
                    crash?.name = "new_name"
                } else {
                    crash?.crashDescription = "new description"
                }
                return false
            }
        }

        recordException("changes_name", stackTrace: ["line"])
        recordException("changes_description", stackTrace: ["line"])

        XCTAssertEqual(32, (try queuedCrash(named: "new_name")["_ob"] as? NSNumber)?.intValue)
        XCTAssertEqual(64, (try queuedCrash(named: "changes_description")["_ob"] as? NSNumber)?.intValue)
    }

    /**
     * <pre>
     * The crash message has the length limit of a stack trace line, before and after the crash filter.
     *
     * 1- Start with a crash filter that keeps the message it was given, and gives one of the crashes a longer one
     * 2- Record two exceptions with a reason of 250 characters
     * 3- Verify the filter got 200 characters, each message is sent with 200, _ob marks only the message the filter
     *    changed (64), and w205 is counted once for each crash
     * </pre>
     */
    func test_stackTraceLimits_crashMessage_isCutToTheLineLength() throws {
        let reason = String(repeating: "r", count: 250)
        let changed = String(repeating: "c", count: 300)
        var seenByFilter: [String] = []
        startForStackTraceLimits { config in
            config.crashes().crashFilterCallback = { crash in
                seenByFilter.append(crash?.crashDescription ?? "")
                if crash?.name == "changed_message" {
                    crash?.crashDescription = changed
                }
                return false
            }
        }

        for name in ["long_message", "changed_message"] {
            let exception = NSException(name: NSExceptionName(name), reason: reason)
            Countly.sharedInstance().record(exception, isFatal: false, stackTrace: ["line"], segmentation: nil)
        }

        XCTAssertEqual([String(reason.prefix(200)), String(reason.prefix(200))], seenByFilter)
        let long = try queuedCrash(named: "long_message")
        XCTAssertEqual(String(reason.prefix(200)), long["_name"] as? String)
        XCTAssertNil(long["_ob"])
        let changedCrash = try queuedCrash(named: "changed_message")
        XCTAssertEqual(String(changed.prefix(200)), changedCrash["_name"] as? String)
        XCTAssertEqual(64, (changedCrash["_ob"] as? NSNumber)?.intValue)
        XCTAssertEqual(2, loggedCount("w205"))
    }

    /**
     * <pre>
     * A picture URL limit of 0 falls back to the default of 4096 characters, as the other limits do.
     *
     * 1- Start with a picture URL limit of 0
     * 2- Verify the configuration and the running SDK hold 4096, and w121 is counted once
     * </pre>
     */
    func test_pictureLimit_zero_fallsBackToTheDefault() throws {
        let config = startForCrashReports(clearingLogCodes: false) { config in
            config.sdkInternalLimits().setMaxValueSizePicture(0)
        }

        XCTAssertEqual(4096, config.sdkInternalLimits().getMaxValueSizePicture())
        XCTAssertEqual(4096, CountlyCommon.sharedInstance().maxValueLengthPicture)
        XCTAssertEqual(1, loggedCount("w121"))
    }

    /**
     * <pre>
     * The breadcrumbs a crash filter leaves have the limits recorded ones have.
     *
     * 1- Start with 3 breadcrumbs of 5 characters at most, and a crash filter that adds four breadcrumbs, one of them
     *    long and one a number
     * 2- Record a breadcrumb and an exception
     * 3- Verify the newest 3 are sent, cut to 5 characters, and _ob marks only the breadcrumbs (4)
     * </pre>
     */
    func test_crashFilter_addsBreadcrumbs_theNewestAreSentWithinTheLimits() throws {
        startForStackTraceLimits { config in
            config.sdkInternalLimits().setMaxBreadcrumbCount(3)
            config.sdkInternalLimits().setMaxValueSize(5)
            config.crashes().crashFilterCallback = { crash in
                crash?.breadcrumbs.addObjects(from: ["one", "two", "three_long", 4])
                return false
            }
        }

        Countly.sharedInstance().recordCrashLog("zero")
        recordException("filter_breadcrumbs", stackTrace: stackTraceLines(3))

        let crash = try queuedCrash(named: "filter_breadcrumbs")
        XCTAssertEqual("two\nthree\n4", crash["_logs"] as? String)
        XCTAssertEqual(4, (crash["_ob"] as? NSNumber)?.intValue)
    }

    /**
     * <pre>
     * A crash is sent with the architecture of the running executable, whatever images its stack trace names.
     *
     * 1- Record an exception with lines that name no image, and one with this thread's call stack
     * 2- Verify both have the architecture the running executable was built for
     * </pre>
     */
    func test_crashReport_architecture_isTheOneOfTheExecutable() throws {
        startForCrashReports()

        recordException("no_images", stackTrace: stackTraceLines(3))
        recordException("call_stack", stackTrace: Thread.callStackSymbols)

        let header = try XCTUnwrap(_dyld_get_image_header(0)).pointee
        let expected = CountlyDeviceInfo.architectureName(forCPUType: header.cputype, subtype: header.cpusubtype)
        let withoutImages = try queuedCrash(named: "no_images")
        XCTAssertEqual([:] as NSDictionary, withoutImages["_binary_images"] as? NSDictionary)
        XCTAssertEqual(expected, withoutImages["_architecture"] as? String)
        XCTAssertEqual(expected, try queuedCrash(named: "call_stack")["_architecture"] as? String)
    }

    /**
     * <pre>
     * A crash the crash filter drops is not counted as a cut one, since nothing of it is sent.
     *
     * 1- Start with a crash filter that drops every crash and record an exception with 40 lines
     * 2- Verify nothing is queued and w205 is not counted
     * </pre>
     */
    func test_stackTraceLimits_droppedCrash_isNotCountedAsCut() throws {
        startForStackTraceLimits { $0.crashes().crashFilterCallback = { _ in true } }

        recordException("dropped_crash", stackTrace: stackTraceLines(40))

        XCTAssertFalse(TestUtils.getCurrentRQ()?.contains { $0.contains("dropped_crash") } ?? true)
        XCTAssertEqual(0, loggedCount("w205"))
    }

    /**
     * <pre>
     * Empty lines at the end of a stack trace are left out and do not count as cut lines.
     *
     * 1- Record an exception with 30 lines, followed by two empty ones
     * 2- Verify the 30 lines are sent and w205 is not counted
     * </pre>
     */
    func test_stackTraceLimits_emptyLinesAtTheEnd_areNotCounted() throws {
        startForStackTraceLimits()
        let lines = stackTraceLines(30)

        recordException("empty_last_lines", stackTrace: lines + ["", ""])

        XCTAssertEqual(lines.joined(separator: "\n"), try queuedCrash(named: "empty_last_lines")["_error"] as? String)
        XCTAssertEqual(0, loggedCount("w205"))
    }

    /**
     * <pre>
     * A stack trace that is cut before the user decides about the consent is not counted, like the calls of a feature.
     *
     * 1- Start in the temporary consent mode and record an exception with 40 lines
     * 2- Give all consents and verify the first 30 lines are queued, and w205 is not counted
     * 3- Record another exception with 40 lines and verify w205 is counted once
     * </pre>
     */
    func test_stackTraceLimits_beforeTheConsentDecision_isNotCounted() throws {
        startForStackTraceLimits { config in
            config.requiresConsent = true
            config.enableTempConsentMode = true
        }
        let lines = stackTraceLines(40)

        recordException("undecided_crash", stackTrace: lines)
        Countly.sharedInstance().giveAllConsents()

        let sent = try queuedCrash(named: "undecided_crash")["_error"] as? String
        XCTAssertEqual(lines.prefix(30).joined(separator: "\n"), sent)
        XCTAssertEqual(0, loggedCount("w205"))

        recordException("decided_crash", stackTrace: lines)
        XCTAssertEqual(1, loggedCount("w205"))
    }

    // MARK: - handing crashes on to the handlers the SDK replaced

    /// Address of the handler a signal currently runs, so a test can tell whose handler is live.
    private func liveSignalHandler(_ signalCode: Int32) -> UnsafeRawPointer? {
        var action = sigaction()
        sigaction(signalCode, nil, &action)
        return unsafeBitCast(action.__sigaction_u.__sa_handler, to: UnsafeRawPointer?.self)
    }

    /// Address of the live uncaught exception handler.
    private func liveExceptionHandler() -> UnsafeRawPointer? {
        unsafeBitCast(NSGetUncaughtExceptionHandler(), to: UnsafeRawPointer?.self)
    }

    /**
     * <pre>
     * The SDK installs over the handlers the app had, chains to them, leaves a signal the app ignores
     * alone, never takes the hook back from a crash tool installed after it, and puts its replaced
     * handlers back on halt.
     *
     * 1- Install an app exception handler and an app SIGFPE handler, and ignore SIGPIPE
     * 2- Start with crash consent and verify the SDK's handlers are live, SIGPIPE stays ignored
     * 3- Install a later crash tool's exception handler and apply the behavior settings again
     * 4- Verify the later tool keeps the hook
     * 5- Withdraw crash consent, verify the app's SIGFPE handler is back and the later tool still holds the exception
     * hook
     * 6- Call the SDK's handler the way the later tool chains to it, verify the app's handler runs and no crash is
     * recorded
     * 7- Give consent again, halt, and verify the app's SIGFPE handler is back once more
     * </pre>
     */
    func test_crashHandlers_chainToTheReplacedHandlers_andLeaveIgnoredSignalsAndLaterHandlers() throws {
        appExceptionHandlerCalls = 0
        let appExceptionHandler: @convention(c) (NSException) -> Void = { _ in appExceptionHandlerCalls += 1 }
        let laterExceptionHandler: @convention(c) (NSException) -> Void = { _ in }
        let appSignalHandler: @convention(c) (Int32) -> Void = { _ in }
        NSSetUncaughtExceptionHandler(appExceptionHandler)
        signal(SIGFPE, appSignalHandler)
        signal(SIGPIPE, SIG_IGN)
        defer {
            NSSetUncaughtExceptionHandler(nil)
            signal(SIGFPE, SIG_DFL)
            signal(SIGPIPE, SIG_DFL)
        }
        let appExceptionAddress = unsafeBitCast(appExceptionHandler, to: UnsafeRawPointer.self)
        let laterExceptionAddress = unsafeBitCast(laterExceptionHandler, to: UnsafeRawPointer.self)
        let appSignalAddress = unsafeBitCast(appSignalHandler, to: UnsafeRawPointer.self)

        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.requiresConsent = true
        config.consents = [CLYConsent.crashReporting]
        Countly.sharedInstance().start(with: config)

        let sdkExceptionHandler = try XCTUnwrap(NSGetUncaughtExceptionHandler())
        XCTAssertNotEqual(appExceptionAddress, liveExceptionHandler(),
                          "the SDK installs its exception handler over the app's")
        XCTAssertNotEqual(appSignalAddress, liveSignalHandler(SIGFPE),
                          "the SDK installs its signal handler over the app's")
        XCTAssertEqual(unsafeBitCast(SIG_IGN, to: UnsafeRawPointer?.self), liveSignalHandler(SIGPIPE),
                       "a signal the app ignores is not a crash")

        NSSetUncaughtExceptionHandler(laterExceptionHandler)
        CountlyServerConfig.sharedInstance()?.applyAutomaticTrackingState()
        XCTAssertEqual(laterExceptionAddress, liveExceptionHandler(),
                       "applying behavior settings never takes the hook back from a crash tool installed later")

        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.crashReporting)
        XCTAssertEqual(appSignalAddress, liveSignalHandler(SIGFPE),
                       "withdrawing consent puts the app's signal handler back")
        XCTAssertEqual(laterExceptionAddress, liveExceptionHandler(),
                       "a handler installed over the SDK's is not removed")

        sdkExceptionHandler(NSException(name: NSExceptionName("ChainedException"),
                                        reason: "chained by a later crash tool", userInfo: nil))
        XCTAssertEqual(1, appExceptionHandlerCalls, "the SDK's handler passes the crash on to the handler it replaced")
        XCTAssertFalse(TestUtils.getCurrentRQ()?.contains { $0.contains("crash=") } ?? true,
                       "without crash consent a chained crash is not recorded")

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.crashReporting)
        XCTAssertNotEqual(appSignalAddress, liveSignalHandler(SIGFPE),
                          "giving consent again reinstalls over the handler the SDK put back")
        Countly.sharedInstance().halt(true)
        XCTAssertEqual(appSignalAddress, liveSignalHandler(SIGFPE), "halt puts back the handler the SDK replaced")
        XCTAssertEqual(laterExceptionAddress, liveExceptionHandler(), "halt leaves a later crash tool's handler alone")
    }

    /**
     * <pre>
     * A broken pipe is often survived, and only the app's own SIGPIPE handler knows whether it is, so the
     * SDK leaves a SIGPIPE the app handles to it, as it leaves one the app ignores, while it still
     * installs over the app's other handlers.
     *
     * 1- Install app handlers for SIGPIPE and SIGFPE and start with crash reporting
     * 2- Verify the app's SIGPIPE handler is still live and the SDK's handler runs for SIGFPE
     * 3- Raise SIGPIPE and verify only the app's handler ran and nothing is recorded
     * </pre>
     */
    func test_crashHandlers_leaveASigpipeTheAppHandlesToTheApp() throws {
        appSignalHandlerCalls = 0
        let appSignalHandler: @convention(c) (Int32) -> Void = { _ in appSignalHandlerCalls += 1 }
        signal(SIGPIPE, appSignalHandler)
        signal(SIGFPE, appSignalHandler)
        defer {
            signal(SIGPIPE, SIG_DFL)
            signal(SIGFPE, SIG_DFL)
        }
        let appSignalAddress = unsafeBitCast(appSignalHandler, to: UnsafeRawPointer.self)

        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        XCTAssertEqual(appSignalAddress, liveSignalHandler(SIGPIPE), "the app's SIGPIPE handler stays live")
        XCTAssertNotEqual(appSignalAddress, liveSignalHandler(SIGFPE),
                          "the SDK still installs over the app's other handlers")

        raise(SIGPIPE)
        XCTAssertEqual(1, appSignalHandlerCalls, "the broken pipe goes to the app's handler alone")
        let queue = TestUtils.getCurrentRQ() ?? []
        XCTAssertFalse(queue.contains { $0.contains("crash=") }, "and is not reported as a crash")
        Countly.sharedInstance().halt(true)
    }

    /**
     * <pre>
     * A crash tool installed while the SDK's handlers were removed chains to the handler before them, not
     * to the SDK's, so the SDK installs over it once crash reporting is wanted again instead of staying
     * silently off.
     *
     * 1- Start requiring consent with crash consent given, then withdraw it, which removes the SDK's handler
     * 2- Install a crash tool's exception handler
     * 3- Give crash consent again and verify the SDK's handler is live over the tool's
     * </pre>
     */
    func test_crashHandlers_installOverAToolInstalledWhileTheyWereRemoved() throws {
        let toolExceptionHandler: @convention(c) (NSException) -> Void = { _ in }
        defer { NSSetUncaughtExceptionHandler(nil) }
        let toolExceptionAddress = unsafeBitCast(toolExceptionHandler, to: UnsafeRawPointer.self)

        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.requiresConsent = true
        config.consents = [CLYConsent.crashReporting]
        Countly.sharedInstance().start(with: config)
        let sdkExceptionAddress = liveExceptionHandler()

        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.crashReporting)
        XCTAssertNotEqual(sdkExceptionAddress, liveExceptionHandler(), "withdrawing consent removes the SDK's handler")

        NSSetUncaughtExceptionHandler(toolExceptionHandler)
        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.crashReporting)
        XCTAssertEqual(sdkExceptionAddress, liveExceptionHandler(),
                       "the SDK installs over the tool installed while it was removed")
        XCTAssertNotEqual(toolExceptionAddress, liveExceptionHandler())

        Countly.sharedInstance().halt(true)
        XCTAssertEqual(toolExceptionAddress, liveExceptionHandler(), "halt gives the tool its hook back")
    }

    /**
     * <pre>
     * A signal that reaches the SDK's handler after the server turned automatic crash reporting off goes
     * back to the handler the app had instead of returning into the code that raised it, which for a
     * hardware fault would run the faulting instruction again forever.
     *
     * 1- Install an app SIGFPE handler, start the SDK with the settings reply held back
     * 2- Release a reply that turns automatic crash reporting off, verify the SDK's handler stays live
     * 3- Raise the signal and verify the app's handler ran once, is live again, and no crash is recorded
     * 4- Install the SDK's handler again, raise again and verify the signal is handed back the same way
     * </pre>
     */
    func test_signalHandler_handsTheSignalBack_whenAutomaticCrashReportingTurnsOffAtRuntime() throws {
        appSignalHandlerCalls = 0
        let appSignalHandler: @convention(c) (Int32) -> Void = { _ in appSignalHandlerCalls += 1 }
        signal(SIGFPE, appSignalHandler)
        defer { signal(SIGFPE, SIG_DFL) }
        let appSignalAddress = unsafeBitCast(appSignalHandler, to: UnsafeRawPointer.self)

        let releaseSettings = DispatchSemaphore(value: 0)
        let settings = ServerConfigBuilder().automaticCrashReporting(false).build()
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if request.url?.absoluteString.contains("method=sc") == true {
                _ = releaseSettings.wait(timeout: .now() + 5)
                return (settings.data(using: .utf8), response, nil)
            }
            return ("{\"result\":\"fail\"}".data(using: .utf8),
                    HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil), nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }

        let config = createBaseConfig()
        config.manualSessionHandling = true
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig
        Countly.sharedInstance().start(with: config)
        XCTAssertNotEqual(appSignalAddress, liveSignalHandler(SIGFPE),
                          "the SDK installs its signal handler over the app's")

        releaseSettings.signal()
        TestUtils.waitUntil("the reply to turn automatic crash reporting off") {
            CountlyServerConfig.sharedInstance()?.automaticCrashReportingEnabled() == false
        }
        XCTAssertNotEqual(appSignalAddress, liveSignalHandler(SIGFPE),
                          "a runtime 'acr' = false leaves the SDK's handler installed")

        raise(SIGFPE)

        XCTAssertEqual(1, appSignalHandlerCalls, "the signal is handed back to the app's handler")
        XCTAssertEqual(appSignalAddress, liveSignalHandler(SIGFPE), "the app's handler is live again")
        XCTAssertFalse(TestUtils.getCurrentRQ()?.contains { $0.contains("crash=") } ?? true,
                       "automatic crash reporting is off, so nothing is recorded")

        let serverConfig = try XCTUnwrap(CountlyServerConfig.sharedInstance())
        serverConfig.setValue(true, forKey: "automaticCrashReportingEnabled")
        try XCTUnwrap(CountlyCrashReporter.sharedInstance()).startCrashReporting()
        serverConfig.setValue(false, forKey: "automaticCrashReportingEnabled")
        XCTAssertNotEqual(appSignalAddress, liveSignalHandler(SIGFPE),
                          "the SDK installs its handler over the app's again")

        raise(SIGFPE)

        XCTAssertEqual(2, appSignalHandlerCalls, "a signal the app survived does not make the next one end the app")
        XCTAssertEqual(appSignalAddress, liveSignalHandler(SIGFPE), "the app's handler is live again")
    }

    /// Starts the SDK with crash reporting while every request fails, so a crash it reports stays in the request queue,
    /// after the given change to the configuration.
    @discardableResult
    private func startWithEveryRequestFailing(_ configure: (CountlyConfig) -> Void = { _ in }) -> CountlyConfig {
        MockURLProtocol.failEveryRequest()

        let config = createBaseConfig()
        config.manualSessionHandling = true
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig
        configure(config)
        Countly.sharedInstance().start(with: config)
        return config
    }

    /// Halts the SDK after writing an empty request queue to disk. Halt writes the queue it clears in the background,
    /// so on a slow runner the next test's start would otherwise load the crash this test left queued.
    private func haltWithAnEmptyStoredQueue() {
        CountlyPersistency.sharedInstance().flushQueue()
        CountlyPersistency.sharedInstance().saveToFileSync()
        Countly.sharedInstance().halt(true)
    }

    /// The messages of the log lines the SDK holds for the running gather that start with the given text, read under
    /// its gathering lock, since the SDK captures into the same arrays from its own threads.
    private func heldLogLines(startingWith prefix: String) -> [String] {
        let common: CountlyCommon = CountlyCommon.sharedInstance()
        let lock = common.value(forKey: "sdkLogsLock") as AnyObject
        objc_sync_enter(lock)
        defer { objc_sync_exit(lock) }
        let held = ["sdkLogs", "sdkLogsAwaitingConsent"]
            .flatMap { (common.value(forKey: $0) as? [[String: Any]]) ?? [] }
        return held.compactMap { $0["m"] as? String }.filter { $0.hasPrefix(prefix) }
    }

    /**
     * <pre>
     * A crash the SDK reports is passed on to the exception handler the app had before the SDK started, as one it does
     * not report is.
     *
     * 1- Install an app exception handler, then start with crash reporting while every request fails
     * 2- Call the SDK's handler the way the runtime calls it for an uncaught exception
     * 3- Verify the crash is queued, and the app's handler ran once and is live again
     * </pre>
     */
    func test_uncaughtExceptionHandler_passesAReportedCrashOnToTheReplacedHandler() throws {
        appExceptionHandlerCalls = 0
        let appExceptionHandler: @convention(c) (NSException) -> Void = { _ in appExceptionHandlerCalls += 1 }
        NSSetUncaughtExceptionHandler(appExceptionHandler)
        defer {
            NSSetUncaughtExceptionHandler(nil)
            MockURLProtocol.replyEmptyToEveryRequest()
        }
        let appExceptionAddress = unsafeBitCast(appExceptionHandler, to: UnsafeRawPointer.self)

        startWithEveryRequestFailing()
        let sdkExceptionHandler = try XCTUnwrap(NSGetUncaughtExceptionHandler())
        XCTAssertNotEqual(appExceptionAddress, liveExceptionHandler(),
                          "the SDK installs its exception handler over the app's")

        sdkExceptionHandler(NSException(name: NSExceptionName("ReportedException"), reason: "reported and passed on",
                                        userInfo: nil))

        XCTAssertTrue(TestUtils.getCurrentRQ()?
            .contains { $0.contains("crash=") && $0.contains("ReportedException") } ?? false,
                      "the SDK reports the crash")
        XCTAssertEqual(1, appExceptionHandlerCalls, "and passes it on to the handler it replaced")
        XCTAssertEqual(appExceptionAddress, liveExceptionHandler(), "which is live again")
        haltWithAnEmptyStoredQueue()
    }

    /**
     * <pre>
     * The stack trace limits apply to an automatically detected crash too.
     *
     * 1- Start with crash reporting while every request fails, with 1 line per thread
     * 2- Call the SDK's handler with a raised exception, the way the runtime calls it for an uncaught one
     * 3- Verify the queued crash holds the first line only
     * </pre>
     */
    func test_stackTraceLimits_automaticallyDetectedCrash_isLimited() throws {
        NSSetUncaughtExceptionHandler(nil)
        defer {
            NSSetUncaughtExceptionHandler(nil)
            MockURLProtocol.replyEmptyToEveryRequest()
        }
        startForStackTraceLimits { $0.sdkInternalLimits().setMaxStackTraceLinesPerThread(1) }
        let sdkExceptionHandler = try XCTUnwrap(NSGetUncaughtExceptionHandler())

        sdkExceptionHandler(RaisedException(name: NSExceptionName("automatic_crash"), reason: "uncaught"))

        let crash = try queuedCrash(named: "automatic_crash")
        XCTAssertEqual("raised_here", crash["_error"] as? String)
        XCTAssertEqual(false, crash["_nonfatal"] as? Bool)
        haltWithAnEmptyStoredQueue()
    }

    /**
     * <pre>
     * An uncaught exception is reported when a key in its user info is not text.
     *
     * 1- Start with crash reporting while every request fails
     * 2- Call the SDK's handler with an exception that has a number as a key in its user info, the way the runtime
     *    calls it for an uncaught one
     * 3- Verify the crash is queued with the key as text
     * </pre>
     */
    func test_uncaughtExceptionHandler_aKeyThatIsNotText_keepsTheReport() throws {
        NSSetUncaughtExceptionHandler(nil)
        defer {
            NSSetUncaughtExceptionHandler(nil)
            MockURLProtocol.replyEmptyToEveryRequest()
        }
        startForCrashReports()
        let sdkExceptionHandler = try XCTUnwrap(NSGetUncaughtExceptionHandler())

        sdkExceptionHandler(
            RaisedException(name: NSExceptionName("number_key_crash"), reason: "uncaught", userInfo: [404: "number"]))

        let crash = try queuedCrash(named: "number_key_crash")
        XCTAssertEqual(["404": "number"] as NSDictionary, crash["_custom"] as? NSDictionary)
        XCTAssertEqual(false, crash["_nonfatal"] as? Bool)
        haltWithAnEmptyStoredQueue()
    }

    /**
     * <pre>
     * A signal the SDK reports as a crash goes on to the handler the app had before the SDK started, not to the default
     * action, which would end the app before that handler runs.
     *
     * 1- Install an app SIGFPE handler, then start with crash reporting while every request fails
     * 2- Raise the signal
     * 3- Verify the crash is queued, and the app's handler ran once and is live again
     * </pre>
     */
    func test_signalHandler_handsAReportedCrashOnToTheReplacedHandler() throws {
        appSignalHandlerCalls = 0
        let appSignalHandler: @convention(c) (Int32) -> Void = { _ in appSignalHandlerCalls += 1 }
        signal(SIGFPE, appSignalHandler)
        defer {
            signal(SIGFPE, SIG_DFL)
            MockURLProtocol.replyEmptyToEveryRequest()
        }
        let appSignalAddress = unsafeBitCast(appSignalHandler, to: UnsafeRawPointer.self)

        startWithEveryRequestFailing()
        XCTAssertNotEqual(appSignalAddress, liveSignalHandler(SIGFPE),
                          "the SDK installs its signal handler over the app's")

        raise(SIGFPE)

        XCTAssertTrue(TestUtils.getCurrentRQ()?.contains { $0.contains("crash=") && $0.contains("SIGFPE") } ?? false,
                      "the SDK reports the crash")
        XCTAssertEqual(1, appSignalHandlerCalls, "and hands the signal on to the handler it replaced")
        XCTAssertEqual(appSignalAddress, liveSignalHandler(SIGFPE), "which is live again")
        haltWithAnEmptyStoredQueue()
    }

    /**
     * <pre>
     * Log gathering stops capturing while the SDK reports a crash. An app that outlives a reported crash through a
     * handler of its own gets capture back when crash reporting starts again, as it gets the SDK's handler back.
     *
     * 1- Install an app SIGFPE handler, start with crash reporting while every request fails, and arm a gather of
     * errors
     * 2- Raise the signal and verify the crash is queued, the app's handler ran, and a line logged after it is not
     * gathered
     * 3- Start crash reporting again and verify the SDK's handler is live and a line logged now is gathered
     * </pre>
     */
    func test_signalHandler_logCaptureResumesWithCrashReporting_afterTheAppOutlivesAReportedCrash() throws {
        appSignalHandlerCalls = 0
        let appSignalHandler: @convention(c) (Int32) -> Void = { _ in appSignalHandlerCalls += 1 }
        signal(SIGFPE, appSignalHandler)
        defer {
            signal(SIGFPE, SIG_DFL)
            MockURLProtocol.replyEmptyToEveryRequest()
        }
        let appSignalAddress = unsafeBitCast(appSignalHandler, to: UnsafeRawPointer.self)
        let errorLevel = CChar(Character("e").asciiValue!)

        startWithEveryRequestFailing()
        let common: CountlyCommon = CountlyCommon.sharedInstance()
        // the delivery that init end scheduled runs first, so the lines of the gather armed below stay held where they
        // are read
        try XCTUnwrap(common.value(forKey: "sdkLogsDeliveryQueue") as? DispatchQueue).sync {}
        // errors only, so the SDK's own lines stay out of the gather
        common.updateLogGatheringState(true, levels: "e", batch: 100, lgid: "crash_gather")
        common.captureSdkLogLine("gathered before the crash", level: errorLevel)
        XCTAssertTrue(common.isCapturingSdkLogs(), "the gather captures")

        raise(SIGFPE)
        common.captureSdkLogLine("gathered while crash reporting is off", level: errorLevel)

        XCTAssertTrue(TestUtils.getCurrentRQ()?.contains { $0.contains("crash=") && $0.contains("SIGFPE") } ?? false,
                      "the SDK reports the crash")
        XCTAssertEqual(1, appSignalHandlerCalls, "and the app outlives it")
        XCTAssertFalse(common.isCapturingSdkLogs(), "capture stops for the report")

        try XCTUnwrap(CountlyCrashReporter.sharedInstance()).startCrashReporting()
        common.captureSdkLogLine("gathered once crash reporting is back", level: errorLevel)

        XCTAssertNotEqual(appSignalAddress, liveSignalHandler(SIGFPE), "crash reporting starts again")
        XCTAssertTrue(common.isCapturingSdkLogs(), "and so does capture")
        XCTAssertEqual(["gathered before the crash", "gathered once crash reporting is back"],
                       heldLogLines(startingWith: "gathered"),
                       "only the line logged while crash reporting was off is missing")
        haltWithAnEmptyStoredQueue()
    }
    #endif

}

/// An exception with the call stack a raised one has.
private final class RaisedException: NSException, @unchecked Sendable {
    override var callStackSymbols: [String] { ["raised_here", "called_by"] }
}

/// Records a breadcrumb and an exception once, when start logs that it updates the location, with the limits applied.
private final class CrashDuringStart: NSObject, CountlyLoggerDelegate {
    private let stackTrace: [String]
    private var hasRecorded = false

    /// Keeps the stack trace to record.
    init(stackTrace: [String]) {
        self.stackTrace = stackTrace
    }

    /// Records on the thread that runs start, so start is held here until the exception is queued.
    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard Thread.isMainThread, !hasRecorded, log.contains("stored location fields updated") else { return }
        hasRecorded = true
        CountlyCrashReporter.sharedInstance().setValue(true, forKey: "appliesReportLimits")
        Countly.sharedInstance().recordCrashLog("breadcrumb_during_start")
        let exception = NSException(name: NSExceptionName("during_start"), reason: "recorded during start")
        Countly.sharedInstance().record(exception, isFatal: false, stackTrace: stackTrace, segmentation: nil)
    }
}

#if !os(watchOS)
/// Times the app's stand-in exception handler ran.
private var appExceptionHandlerCalls = 0
/// Times the app's stand-in signal handler ran.
private var appSignalHandlerCalls = 0
#endif
