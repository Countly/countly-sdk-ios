//
//  CountlyOtelConsentTests.swift
//  CountlyTests
//

import XCTest

@testable import Countly
@testable import CountlyOtel

/// Who telemetry is recorded for, and when it is not recorded or not sent.
final class CountlyOtelConsentTests: CountlyOtelTestCase {

    private let apm = [CLYConsent.performanceMonitoring]

    /// Records one of each signal.
    private func recordEverything(_ name: String) {
        otel.startSpan(name).end()
        otel.recordMetric(name, value: 1)
        otel.emitLog(name)
    }

    private var received: [String] {
        spans.compactMap(\.name) + metrics.compactMap(\.name)
            + logs.compactMap { ($0["body"] as? [String: String])?["stringValue"] }
    }

    // MARK: - Consent

    func test_withoutConsent_nothingIsRecorded() {
        startCountly(requiresConsent: true, consents: [.events, .crashReporting])
        startOtel()
        XCTAssertFalse(otel.isActive())
        let span = otel.startSpan("span")
        XCTAssertEqual(span.traceparent, "")
        recordEverything("before")
        Countly.sharedInstance().giveConsent(forFeatures: apm)
        span.end()
        waitForFlush()
        XCTAssertEqual(received, [], "what happened before the consent is never sent")

        XCTAssertTrue(otel.isActive())
        recordEverything("after")
        waitForFlush()
        XCTAssertEqual(received, ["after", "after", "after"])
    }

    func test_consentGivenAtTheStart_records() {
        startCountly(requiresConsent: true, consents: apm)
        startOtel()
        XCTAssertTrue(otel.isActive())
        recordEverything("a")
        waitForFlush()
        XCTAssertEqual(received, ["a", "a", "a"])
    }

    func test_withdrawal_stopsAtOnceAndDropsWhatWaits() {
        startCountly(requiresConsent: true, consents: apm)
        startOtel()
        recordEverything("waiting")
        let running = otel.startSpan("running")
        Countly.sharedInstance().cancelConsent(forFeature: .performanceMonitoring)
        XCTAssertFalse(otel.isActive())
        recordEverything("without consent")
        waitForFlush()
        XCTAssertEqual(received, [])

        // the next consent is not one for what was recorded under the first
        Countly.sharedInstance().giveConsent(forFeature: .performanceMonitoring)
        running.end()
        waitForFlush()
        XCTAssertEqual(received, [])
        recordEverything("again")
        waitForFlush()
        XCTAssertEqual(received, ["again", "again", "again"])
    }

    func test_withdrawalAndConsentInARow_dropOnlyWhatWasRecordedBefore() {
        startCountly(requiresConsent: true, consents: apm)
        startOtel()
        // the records are dropped on another thread, so one round can pass by luck
        for round in 1...20 {
            recordEverything("waiting")
            Countly.sharedInstance().cancelConsent(forFeature: .performanceMonitoring)
            Countly.sharedInstance().giveConsent(forFeature: .performanceMonitoring)
            recordEverything("new")
            waitForFlush()
            XCTAssertEqual(received, Array(repeating: "new", count: 3 * round))
        }
    }

    func test_withdrawal_dropsARequestThatWaitsForItsRetry() {
        server.handler = { _ in .init(status: 503) }
        startCountly(requiresConsent: true, consents: apm)
        startOtel()
        otel.startSpan("span").end()
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 1)
        Countly.sharedInstance().cancelConsent(forFeature: .performanceMonitoring)
        waitForFlush()
        XCTAssertEqual(CLYOtelRunningEngine()?.traces.waitingCount, 0)
        Countly.sharedInstance().giveConsent(forFeature: .performanceMonitoring)
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 1)
    }

    func test_consentThatIsNotRequired_isGiven() {
        startCountly(requiresConsent: false)
        startOtel()
        XCTAssertTrue(otel.isActive())
        Countly.sharedInstance().cancelConsentForAllFeatures()
        XCTAssertTrue(otel.isActive())
    }

    func test_consentThatBecomesRequired_stopsTelemetry() {
        startCountly(requiresConsent: false)
        startOtel()
        recordEverything("waiting")
        CountlyConsentManager.sharedInstance().requiresConsent = true
        XCTAssertFalse(otel.isActive())
        waitForFlush()
        XCTAssertEqual(received, [])
    }

    // MARK: - SDK behavior settings

    func test_trackingTurnedOff_recordsNothing() {
        startCountly { $0.sdkBehaviorSettings = "{\"v\":1,\"t\":1,\"c\":{\"tracking\":false}}" }
        startOtel()
        XCTAssertFalse(CountlyServerConfig.sharedInstance().trackingEnabled())
        XCTAssertFalse(otel.isActive())
        recordEverything("a")
        waitForFlush()
        XCTAssertEqual(received, [])
    }

    func test_networkingTurnedOff_sendsNothingAndKeepsWhatWaits() {
        startCountly { $0.sdkBehaviorSettings = "{\"v\":1,\"t\":1,\"c\":{\"networking\":false}}" }
        startOtel()
        XCTAssertFalse(CountlyServerConfig.sharedInstance().networkingEnabled())
        recordEverything("a")
        waitForFlush()
        XCTAssertEqual(telemetryRequests.count, 0)
        XCTAssertEqual(CLYOtelRunningEngine()?.traces.waitingCount, 1)
    }

    // MARK: - Device ID

    private var deviceIDs: [String: String] {
        Dictionary(uniqueKeysWithValues: spans.map { ($0.name ?? "", $0.resource["device.id"] as? String ?? "none") })
    }

    func test_deviceIDChange_countsFromTheMomentItIsMade() {
        startCountly(deviceID: "first")
        startOtel()
        otel.startSpan("one").end()
        otel.recordMetric("taps", value: 1)
        Countly.sharedInstance().changeDeviceID(withMerge: "second")
        otel.startSpan("two").end()
        otel.recordMetric("taps", value: 2)
        Countly.sharedInstance().changeDeviceIDWithoutMerge("third")
        otel.startSpan("three").end()
        otel.recordMetric("taps", value: 3)
        waitForFlush()

        XCTAssertEqual(traceRequests.count, 1)
        XCTAssertEqual(deviceIDs, ["one": "first", "two": "second", "three": "third"])
        let values = metrics.map { "\($0.resource["device.id"] ?? "none") \(Self.points($0).first?["asDouble"] ?? "")" }
        XCTAssertEqual(Set(values), ["first 1", "second 2", "third 3"])
    }

    func test_spanAcrossADeviceIDChange_belongsToTheUserItStartedWith() {
        startCountly(deviceID: "first")
        startOtel()
        let span = otel.startSpan("span")
        Countly.sharedInstance().changeDeviceIDWithoutMerge("second")
        span.end()
        waitForFlush()
        XCTAssertEqual(deviceIDs, ["span": "first"])
    }

    func test_changeWithoutMergeWithConsent_asksAgainAndStillSendsWhatTheEarlierUserAllowed() {
        startCountly(deviceID: "first", requiresConsent: true, consents: apm)
        startOtel()
        otel.startSpan("one").end()
        let running = otel.startSpan("running")
        Countly.sharedInstance().changeDeviceIDWithoutMerge("second")
        XCTAssertFalse(otel.isActive())
        running.end()
        otel.startSpan("two").end()
        Countly.sharedInstance().giveConsent(forFeatures: apm)
        otel.startSpan("three").end()
        Countly.sharedInstance().cancelConsent(forFeatures: apm)
        waitForFlush()
        XCTAssertEqual(deviceIDs, ["one": "first"], "the withdrawal is of the second user")
    }

    func test_withdrawalBeforeAChangeWithoutMerge_stillDropsWhatWaits() {
        startCountly(deviceID: "first", requiresConsent: true, consents: apm)
        startOtel()
        otel.startSpan("one").end()
        Countly.sharedInstance().cancelConsent(forFeatures: apm)
        Countly.sharedInstance().changeDeviceIDWithoutMerge("second")
        Countly.sharedInstance().giveConsent(forFeatures: apm)
        otel.startSpan("two").end()
        waitForFlush()
        XCTAssertEqual(deviceIDs, ["two": "second"])
    }

    func test_temporaryDeviceID_holdsEverythingAndGivesItTheIDThatFollows() {
        startCountly(deviceID: CLYTemporaryDeviceID)
        startOtel()
        otel.startSpan("temporary").end()
        otel.emitLog("temporary")
        otel.recordMetric("temporary", value: 1)
        waitForFlush()
        XCTAssertEqual(telemetryRequests.count, 0, "nothing leaves the device in this mode")
        Countly.sharedInstance().setID("real")
        otel.startSpan("real").end()
        waitForFlush()
        Countly.sharedInstance().enableTemporaryDeviceIDMode()
        otel.startSpan("temporary again").end()
        waitForFlush()
        XCTAssertEqual(deviceIDs, ["temporary": "real", "real": "real"])
        XCTAssertEqual((logs + metrics).map { $0.resource["device.id"] as? String }, ["real", "real"])
        Countly.sharedInstance().setID("next")
        waitForFlush()
        XCTAssertEqual(deviceIDs, ["temporary": "real", "real": "real", "temporary again": "next"])
        XCTAssertFalse(traceRequests.contains { "\($0.json)".contains(CLYTemporaryDeviceID) })
    }

    /// Hands the logs of the SDK to telemetry, as an app that collects them does.
    private final class Forwarder: NSObject, CountlyLoggerDelegate {
        func internalLog(_ log: String, with level: CLYInternalLogLevel) {
            CountlyOtel.sharedInstance().emitLog(log)
        }
    }

    func test_loggerThatCallsTelemetryDuringTheStart_doesNotHangIt() {
        startOtel()
        let forwarder = Forwarder()
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.disableHealthCheck = true
        config.loggerDelegate = forwarder
        let started = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            Countly.sharedInstance().start(with: config)
            started.signal()
        }
        // a start that hangs holds a lock every later test needs, so it ends the run here
        precondition(started.wait(timeout: .now() + 30) == .success, "Countly.start did not return")
        XCTAssertTrue(otel.isActive())
        CountlyCommon.sharedInstance().loggerDelegate = nil
    }

    // MARK: - App key and halt

    func test_startWithAnotherServerAfterAHalt_getsNothingFromBefore() throws {
        let otherServer = CountlyOtelTestServer()
        try otherServer.start()
        defer { otherServer.stop() }
        startCountly()
        startOtel()
        recordEverything("before")
        // nothing asks telemetry between the two, so it has to notice by itself that this is another start
        Countly.sharedInstance().halt(true)
        startCountly { $0.host = otherServer.url }
        recordEverything("after")
        waitForFlush()
        XCTAssertEqual(telemetryRequests.count, 0)
        let bodies = otherServer.requests(to: "/v2/v1/").map { "\($0.json)" }
        XCTAssertEqual(bodies.count, 3)
        XCTAssertFalse(bodies.contains { $0.contains("before") })
        stopOtelAndWait()
        Countly.sharedInstance().halt(true)
    }

    func test_newAppKey_isUsedForWhatIsRecordedAfterIt() {
        startCountly()
        startOtel()
        otel.startSpan("old").end()
        Countly.sharedInstance().setNewAppKey("newkey")
        otel.startSpan("new").end()
        waitForFlush()
        XCTAssertEqual(traceRequests.map { $0.headers["x-countly-app-key"] }, [appKey, "newkey"])
        XCTAssertEqual(spans.map(\.name), ["old", "new"])
    }

    func test_halt_dropsWhatWaitsAndTheNextStartGoesOn() {
        startCountly()
        startOtel()
        recordEverything("before")
        Countly.sharedInstance().halt(true)
        XCTAssertFalse(otel.isActive())
        recordEverything("halted")
        startCountly(deviceID: "device-2")
        XCTAssertTrue(otel.isActive())
        otel.startSpan("after").end()
        waitForFlush()
        XCTAssertEqual(received, ["after"])
        XCTAssertEqual(deviceIDs, ["after": "device-2"])
    }
}
