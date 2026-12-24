//
//  CountlyTempConsentModeCrashTests.swift
//  CountlyTests
//
//  The temporary consent mode when the app crashes.
//

import XCTest

@testable import Countly

/// A crash that ends the app while another thread records.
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
