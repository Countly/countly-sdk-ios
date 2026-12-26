//
//  CountlyTempConsentModeCrashTests.swift
//  CountlyTests
//
//  The temporary consent mode when the app crashes or records an error.
//

import XCTest

@testable import Countly

/// A crash that ends the app while another thread records, and an error during whose report the user changes.
class CountlyTempConsentModeCrashTests: TempConsentModeTestCase {

    /**
     * <pre>
     * The report of a crash that ends the app does not wait for a call of another thread, which may never go on.
     *
     * 1- Give all consents, and let a call on another thread stop in the middle until the crash is reported
     * 2- Report a crash and verify that this released the call, and that the crash arrived
     * </pre>
     */
    func test_aCrash_isReportedWhileAnotherThreadRecords() throws {
        let hasStopped = DispatchSemaphore(value: 0)
        let isReported = DispatchSemaphore(value: 0)
        let logger = StoppingLogger(at: "it is not a reserved event", hasStopped: hasStopped, until: isReported)
        let config = undecidedConfig()
        config.internalLogLevel = CLYInternalLogLevelVerbose
        config.loggerDelegate = logger
        sdk.start(with: config)
        sdk.giveAllConsents()
        waitForRequest("consent")
        let handler = try XCTUnwrap(NSGetUncaughtExceptionHandler())

        let recorded = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            self.sdk.recordEvent("on another thread")
            recorded.signal()
        }
        XCTAssertEqual(.success, hasStopped.wait(timeout: .now() + patience))
        handler(NSException(name: NSExceptionName("fatal"), reason: "ends the app"))
        isReported.signal()
        XCTAssertEqual(.success, recorded.wait(timeout: .now() + patience))
        XCTAssertEqual(.success, logger.result, "the crash was reported while the call still stood")
        waitForRequest("crash")
    }

    /**
     * <pre>
     * A breadcrumb that waits in memory for the file of a crash tool goes with one report only.
     *
     * 1- Start undecided with the breadcrumb file in use, and record a breadcrumb, an error and another breadcrumb
     * 2- Give all consents and verify the report has the first breadcrumb, and the file only the second one
     * </pre>
     */
    func test_aBreadcrumbOfARecordedError_isNotWrittenToTheFile() {
        let config = undecidedConfig()
        config.features = []
        config.shouldUsePLCrashReporter = true
        sdk.start(with: config)
        sdk.recordCrashLog("before the error")
        recordError("handled")
        sdk.recordCrashLog("after the error")

        sdk.giveAllConsents()
        waitForRequest("crash")
        TestUtils.waitUntil("the breadcrumb file to be written", timeout: patience) { self.storedBreadcrumbs() != nil }
        let crash = server.received("crash").first?.parameters["crash"] as? [String: Any]
        XCTAssertEqual("before the error", crash?["_logs"] as? String)
        XCTAssertEqual("after the error\n", storedBreadcrumbs())
        CountlyPersistency.sharedInstance().deleteCustomCrashLogFile()
    }

    /**
     * <pre>
     * An error of the previous user is dropped when the user changes during its crash filter, and the breadcrumbs of
     * the next user stay.
     *
     * 1- Record an error undecided, and in its crash filter change the device ID without merge and record a breadcrumb
     * 2- Record another error, give all consents, and verify only this error arrives, with the breadcrumb
     * </pre>
     */
    func test_aDroppedError_leavesTheBreadcrumbsOfTheNextUser() {
        changeTheUserDuringAnError()
        recordError("of the next user")
        sdk.giveAllConsents()
        waitForRequest("crash")
        settle()
        let crashes = server.received("crash").map { $0.parameters["crash"] as? [String: Any] }
        XCTAssertEqual(["of the next user"], crashes.map { $0?["_logs"] as? String })
    }

    #if os(iOS)
        /**
         * <pre>
         * A dropped error asks for no content for the next user, and an error of that user does.
         *
         * 1- Record an error undecided, change the device ID without merge in its crash filter, give all consents, and
         *    enter the content zone
         * 2- Once the settings arrive in which an error asks for content, verify no content was asked for
         * 3- Record another error and verify content is asked for
         * </pre>
         */
        func test_aDroppedError_isNoContentTriggerForTheNextUser() {
            let settings = ServerConfigBuilder().tracking(true)
            server.answerSettings(settings, with: ["jt": ["e": ["[CLY]_crash"]]])
            changeTheUserDuringAnError()
            sdk.giveAllConsents()
            sdk.content().enterContentZone()
            waitForSettings(settings)
            XCTAssertEqual(0, contentTriggerCount, "the error of the previous user")

            recordError("of the next user")
            let isAsked = TestUtils.waitUntil("the error to ask for content", timeout: patience) {
                self.contentTriggerCount == 1
            }
            XCTAssertTrue(isAsked, "the error of the next user")
        }

        /// How many triggers made the SDK ask for content. It stores a time for each.
        private var contentTriggerCount: Int { CountlyPersistency.sharedInstance().retrieveContentTriggerGaps().count }
    #endif

    /// Starts undecided and records an error, during whose crash filter the user changes and a breadcrumb of the next
    /// user is recorded.
    private func changeTheUserDuringAnError() {
        let config = undecidedConfig()
        config.crashes().crashFilterCallback = { [sdk] crash in
            guard crash?.name == "of the previous user" else { return false }
            sdk.changeDeviceIDWithoutMerge("next_user")
            sdk.recordCrashLog("of the next user")
            return false
        }
        sdk.start(with: config)
        // every configuration shares its part for crashes, and the running SDK has its own copy of the filter
        config.crashes().crashFilterCallback = nil
        recordError("of the previous user")
    }
}

/// Stops the thread that logs the given text until it is released, at most two seconds.
private final class StoppingLogger: NSObject, CountlyLoggerDelegate {
    private(set) var result: DispatchTimeoutResult?
    private let text: String
    private let hasStopped: DispatchSemaphore
    private let release: DispatchSemaphore

    init(at text: String, hasStopped: DispatchSemaphore, until release: DispatchSemaphore) {
        self.text = text
        self.hasStopped = hasStopped
        self.release = release
    }

    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard result == nil, log.contains(text) else { return }
        hasStopped.signal()
        result = release.wait(timeout: .now() + 2)
    }
}
