//
//  CountlyOtelExceptionTests.swift
//  CountlyTests
//

import XCTest

@testable import Countly
@testable import CountlyOtel

/// An uncaught exception, stored when it ends the app and sent by the next launch. The handler is called directly,
/// since a real one would end the tests.
final class CountlyOtelExceptionTests: CountlyOtelTestCase {

    /// An exception that was raised, as far as its stack trace tells.
    private final class RaisedException: NSException {
        override var callStackSymbols: [String] { ["0   Shop   checkout + 12", "1   Shop   main + 4"] }
    }

    /// What the handler that was there before got. A C function cannot carry it along.
    private static var passedOn: [String] = []
    private static let earlierHandler: @convention(c) (NSException) -> Void = {
        CountlyOtelExceptionTests.passedOn.append($0.name.rawValue)
    }

    private var handlerBefore: (@convention(c) (NSException) -> Void)?
    private var file: URL { CountlyOtelExceptionCapture.fileURL() }
    private var isStored: Bool { FileManager.default.fileExists(atPath: file.path) }

    override func setUpWithError() throws {
        try super.setUpWithError()
        handlerBefore = NSGetUncaughtExceptionHandler()
        // the handler macOS installs ends the process when an exception was not raised, as here
        NSSetUncaughtExceptionHandler(nil)
        Self.passedOn = []
        CountlyOtelExceptionCapture.removeStoredException()
    }

    override func tearDownWithError() throws {
        try super.tearDownWithError()
        NSSetUncaughtExceptionHandler(handlerBefore)
        CountlyOtelExceptionCapture.removeStoredException()
    }

    /// Starts telemetry with only the error capture on.
    private func startCapturingOtel(customize: (CountlyOtelConfig) -> Void = { _ in }) {
        startOtel {
            $0.autoInstrument = true
            $0.instrumentNetwork = false
            $0.instrumentScreens = false
            $0.instrumentAppStart = false
            $0.deviceMetrics = false
            customize($0)
        }
    }

    /// Hands an exception to the live handler, as the system does right before it ends the app.
    private func endWithException(_ name: String = "ShopException") {
        NSGetUncaughtExceptionHandler()?(
            RaisedException(name: NSExceptionName(name), reason: "cart is empty", userInfo: nil))
    }

    /// Ends the running SDK and telemetry the way the next launch finds them: gone, with only the storage left.
    private func relaunch() {
        stopOtelAndWait()
        Countly.sharedInstance().halt(false)
    }

    // MARK: - Next launch

    func test_exception_isSentByTheNextLaunchWithItsStackTrace() throws {
        startCountly(deviceID: "user-1")
        startCapturingOtel()
        let before = Date().timeIntervalSince1970
        endWithException()
        XCTAssertTrue(isStored)
        waitForFlush()
        XCTAssertEqual(logRequests.count, 0, "nothing is sent while the app ends")

        relaunch()
        startCountly(deviceID: "user-1")
        startCapturingOtel()
        assertEventually("the stored exception") { self.logs.count == 1 }
        let log = try XCTUnwrap(logs.first)
        XCTAssertEqual(log["severityNumber"] as? Int, 21)
        XCTAssertEqual(log["severityText"] as? String, "FATAL")
        XCTAssertEqual((log["body"] as? [String: String])?["stringValue"], "cart is empty")
        XCTAssertEqual(
            log.attributes as? [String: String],
            [
                "exception.type": "ShopException", "exception.message": "cart is empty",
                "exception.stacktrace": "0   Shop   checkout + 12\n1   Shop   main + 4"
            ])
        XCTAssertEqual(log.resource["device.id"] as? String, "user-1")
        let time = try XCTUnwrap((log["timeUnixNano"] as? String).flatMap(Double.init)) / 1e9
        XCTAssertEqual(time, before, accuracy: 5, "the time of the exception, not of the launch that sends it")

        assertEventually("the stored exception is removed") { !self.isStored }
        relaunch()
        startCountly(deviceID: "user-1")
        startCapturingOtel()
        waitForFlush()
        XCTAssertEqual(logs.count, 1, "it is sent once")
    }

    func test_exceptionOfAnotherUser_keepsItsDeviceID() {
        startCountly(deviceID: "first")
        startCapturingOtel()
        endWithException()
        Countly.sharedInstance().changeDeviceIDWithoutMerge("second")
        relaunch()
        startCountly(deviceID: "second")
        startCapturingOtel()
        assertEventually("the stored exception") { self.logs.count == 1 }
        otel.emitLog("of the new user")
        waitForFlush()
        XCTAssertEqual(logs.map { $0.resource["device.id"] as? String }, ["first", "second"])
    }

    func test_telemetryStartedBeforeTheSDK_sendsItOnceTheSDKStarts() {
        startCountly()
        startCapturingOtel()
        endWithException()
        relaunch()
        startCapturingOtel()
        startCountly()
        _ = otel.isActive()
        assertEventually("the stored exception") { self.logs.count == 1 }
    }

    /// Asks telemetry on the first log of a start, when the SDK does not yet know that consent is required.
    private final class EarlyAsker: NSObject, CountlyLoggerDelegate {
        private(set) var wasActive: Bool?
        func internalLog(_ log: String, with level: CLYInternalLogLevel) {
            wasActive = wasActive ?? CountlyOtel.sharedInstance().isActive()
        }
    }

    func test_questionDuringAStartThatRequiresConsent_doesNotRemoveTheStoredException() {
        startCountly(requiresConsent: true, consents: [.performanceMonitoring])
        startCapturingOtel()
        endWithException()
        relaunch()
        startCapturingOtel()
        let asker = EarlyAsker()
        startCountly(requiresConsent: true, consents: [.performanceMonitoring]) { $0.loggerDelegate = asker }
        XCTAssertEqual(asker.wasActive, false)
        XCTAssertTrue(otel.isActive())
        assertEventually("the stored exception") { self.logs.count == 1 }
        CountlyCommon.sharedInstance().loggerDelegate = nil
    }

    func test_serverThatCannotBeReached_getsItFromALaterLaunch() {
        startCountly()
        startCapturingOtel()
        endWithException()
        relaunch()
        server.handler = { _ in .init(status: 503) }
        startCountly()
        startCapturingOtel()
        assertEventually("the first try") { self.logRequests.count == 1 }
        relaunch()
        XCTAssertTrue(isStored)

        server.handler = { _ in .init() }
        startCountly()
        startCapturingOtel()
        assertEventually("the stored exception is removed") { !self.isStored }
        XCTAssertEqual(logs.last?.attributes["exception.type"] as? String, "ShopException")
    }

    // MARK: - Consent

    func test_withoutConsent_nothingIsStored() {
        startCountly(requiresConsent: true)
        startCapturingOtel()
        endWithException()
        XCTAssertFalse(isStored)
    }

    func test_nextLaunch_waitsForTheConsent() {
        startCountly(requiresConsent: true, consents: [.performanceMonitoring])
        startCapturingOtel()
        endWithException()
        relaunch()
        startCountly(requiresConsent: true)
        startCapturingOtel()
        waitForFlush()
        XCTAssertEqual(logRequests.count, 0)
        XCTAssertTrue(isStored)
        Countly.sharedInstance().giveConsent(forFeature: .performanceMonitoring)
        assertEventually("the stored exception") { self.logs.count == 1 }
    }

    func test_withdrawal_removesTheStoredException() {
        server.handler = { _ in .init(status: 503) }
        startCountly(requiresConsent: true, consents: [.performanceMonitoring])
        startCapturingOtel()
        endWithException()
        Countly.sharedInstance().cancelConsent(forFeature: .performanceMonitoring)
        assertEventually("the stored exception is removed") { !self.isStored }
        XCTAssertEqual(logRequests.count, 0)
    }

    // MARK: - What is not sent

    func test_exceptionOfAnotherApp_orTooOld_orDamaged_isRemoved() throws {
        startCountly()
        startCapturingOtel()
        endWithException()
        let stored = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertFalse("\(stored)".contains(appKey), "the app key is not stored")

        var otherApp = stored
        otherApp["appKeyHash"] = ("other" as NSString).cly_SHA256()
        var old = stored
        old["time"] = Date().timeIntervalSince1970 - 25 * 60 * 60
        var damaged = stored
        damaged["log"] = "text"
        let contents =
            try [otherApp, old, damaged].map { try JSONSerialization.data(withJSONObject: $0) } + [
                Data("{".utf8), Data("[]".utf8), Data()
            ]
        for content in contents {
            relaunch()
            try content.write(to: file)
            startCountly()
            startCapturingOtel()
            assertEventually("the stored exception is removed") { !self.isStored }
        }
        waitForFlush()
        XCTAssertEqual(logRequests.count, 0)
    }

    // MARK: - The chain of handlers

    func test_handlerBefore_getsTheExceptionOnce() {
        NSSetUncaughtExceptionHandler(Self.earlierHandler)
        startCountly()
        startCapturingOtel()
        endWithException("First")
        XCTAssertEqual(Self.passedOn, ["First"])
        XCTAssertTrue(isStored)
        otel.stop()
        endWithException("Second")
        XCTAssertEqual(Self.passedOn, ["First", "Second"], "the handler before is back after the stop")
    }

    func test_crashReporting_reportsTheExceptionInEitherOrder() {
        for isTelemetryFirst in [true, false] {
            Self.passedOn = []
            NSSetUncaughtExceptionHandler(Self.earlierHandler)
            CountlyOtelExceptionCapture.removeStoredException()
            let crashesBefore = crashRequestCount
            if isTelemetryFirst { startCapturingOtel() }
            startCountly { $0.features = [.crashReporting] }
            if !isTelemetryFirst { startCapturingOtel() }
            XCTAssertTrue(otel.isActive())
            endWithException("Both")

            XCTAssertEqual(Self.passedOn, ["Both"])
            XCTAssertTrue(isStored)
            assertEventually("the crash report of the SDK") { self.crashRequestCount == crashesBefore + 1 }
            relaunch()
            CountlyOtelExceptionCapture.uninstall()
            NSSetUncaughtExceptionHandler(nil)
        }
    }

    /// The crash reports the server got.
    private var crashRequestCount: Int {
        server.requests(to: "/i").filter {
            $0.path.contains("crash=") || String(decoding: $0.body, as: UTF8.self).contains("crash=")
        }.count
    }

    func test_captureErrorsOff_leavesTheHandlerAlone() {
        NSSetUncaughtExceptionHandler(Self.earlierHandler)
        startCountly()
        startCapturingOtel { $0.captureErrors = false }
        endWithException()
        XCTAssertEqual(Self.passedOn, ["ShopException"])
        XCTAssertFalse(isStored)
        otel.stop()
        startOtel()
        endWithException()
        XCTAssertFalse(isStored, "without autoInstrument nothing is captured either")
    }
}
