//
//  CountlyOtelDeliveryTests.swift
//  CountlyTests
//

import XCTest

#if canImport(UIKit)
    import UIKit
#endif

@testable import Countly
@testable import CountlyOtel

/// When telemetry is sent, and what happens when it cannot be.
final class CountlyOtelDeliveryTests: CountlyOtelTestCase {

    private var pipeline: CountlyOtelPipeline? { CLYOtelRunningEngine()?.traces }

    private func recordSpans(_ names: [String]) {
        names.forEach { otel.startSpan($0).end() }
    }

    /// The names of the spans of each trace request.
    private var batches: [[String]] {
        traceRequests.map { request in
            let resources = request.json["resourceSpans"] as? [[String: Any]] ?? []
            let scopes = resources.flatMap { $0["scopeSpans"] as? [[String: Any]] ?? [] }
            return scopes.flatMap { $0["spans"] as? [[String: Any]] ?? [] }.compactMap { $0["name"] as? String }
        }
    }

    // MARK: - Batches

    func test_fullBatch_isSentAtOnce() {
        startCountly()
        startOtel { $0.maxBatchSize = 3 }
        recordSpans(["1", "2", "3"])
        assertEventually("the full batch") { self.batches == [["1", "2", "3"]] }
        recordSpans(["4"])
        waitForFlush()
        XCTAssertEqual(batches, [["1", "2", "3"], ["4"]])
    }

    func test_delay_sendsABatchThatIsNotFull() {
        startCountly()
        startOtel { $0.scheduledDelayMillis = 100 }
        recordSpans(["1"])
        assertEventually("the first batch") { self.batches == [["1"]] }
        recordSpans(["2"])
        assertEventually("the second batch") { self.batches == [["1"], ["2"]] }
    }

    func test_flush_sendsEveryBatchInOrder() {
        startCountly()
        startOtel()
        pipeline.map { _ in recordSpans((0..<1100).map(String.init)) }
        waitForFlush()
        XCTAssertEqual(batches.map(\.count), [512, 512, 76])
        XCTAssertEqual(batches.flatMap { $0 }, (0..<1100).map(String.init))
    }

    func test_flush_endsWhileTheAppKeepsRecordingAndSendsNoMoreThanItWasAskedFor() {
        server.handler = { _ in .init(delay: 0.05) }
        startCountly()
        startOtel()
        otel.emitLog("before the flush")
        let isRecording = NSLock()
        isRecording.lock()
        Thread.detachNewThread {
            while !isRecording.try() {
                CountlyOtel.sharedInstance().emitLog("later")
                usleep(5_000)
            }
        }
        waitForFlush()
        isRecording.unlock()
        XCTAssertEqual(logs.first?["body"] as? [String: String], ["stringValue": "before the flush"])
        XCTAssertLessThan(logRequests.count, 4)
    }

    /// Hands the logs of the SDK to telemetry, as an app that collects them does.
    private final class Forwarder: NSObject, CountlyLoggerDelegate {
        func internalLog(_ log: String, with level: CLYInternalLogLevel) {
            CountlyOtel.sharedInstance().emitLog(log)
        }
    }

    func test_flushWithTheLogsOfTheSDKForwarded_doesNotFeedItself() {
        startCountly()
        startOtel()
        let forwarder = Forwarder()
        CountlyCommon.sharedInstance().loggerDelegate = forwarder
        otel.emitLog("one")
        waitForFlush()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        CountlyCommon.sharedInstance().loggerDelegate = nil
        XCTAssertLessThan(telemetryRequests.count, 5)
    }

    func test_limitsOfTheRecords_leaveTheResourceWhole() {
        let deviceID = "6F9619FF-8B86-D011-B42D-00CF4FC964FF"
        startCountly(deviceID: deviceID)
        startOtel {
            $0.attributeValueLengthLimit = 8
            $0.attributeCountLimit = 1
            $0.resourceAttributes = ["deployment.environment.name": "production"]
        }
        otel.startSpan("one").end()
        waitForFlush()
        XCTAssertEqual(spans.first?.resource["device.id"] as? String, deviceID)
        XCTAssertEqual(spans.first?.resource["deployment.environment.name"] as? String, "production")
        XCTAssertEqual(spans.first?.resource["telemetry.sdk.name"] as? String, "countly-otel-ios")
    }

    func test_batchSize_cannotBeMoreThanTheQueueHolds() {
        startCountly()
        startOtel {
            $0.maxQueueSize = 2
            $0.maxBatchSize = 10
        }
        recordSpans(["1", "2"])
        assertEventually("a batch as large as the queue") { self.batches == [["1", "2"]] }
    }

    func test_fullQueue_dropsTheOldestAndCountsThem() {
        server.handler = { _ in .init(status: 503, headers: ["Retry-After": "600"]) }
        startCountly()
        startOtel {
            $0.maxQueueSize = 5
            $0.maxBatchSize = 5
        }
        recordSpans(["sent"])
        waitForFlush()
        recordSpans((0..<8).map(String.init))
        XCTAssertEqual(pipeline?.droppedCount, 3)
        XCTAssertEqual(pipeline?.waitingCount, 6, "the batch that is tried again, and a full queue")
    }

    func test_largeRecords_areBoundedByTheirBytes() {
        startCountly()
        startOtel {
            $0.attributeValueLengthLimit = 100_000
            $0.maxQueueBytes = 350_000
            $0.maxBatchBytes = 250_000
        }
        for name in ["1", "2", "3", "4", "5"] {
            let span = otel.startSpan(name)
            span.setAttribute("text", value: String(repeating: name, count: 100_000))
            span.end()
        }
        XCTAssertEqual(pipeline?.droppedCount, 2)
        waitForFlush()
        XCTAssertEqual(batches, [["3", "4"], ["5"]])
    }

    func test_largeBody_isCompressedAndASmallOneIsNot() throws {
        startCountly()
        startOtel()
        otel.emitLog("small")
        let span = otel.startSpan("large")
        span.setAttribute("text", value: String(repeating: "a", count: 1000))
        span.end()
        waitForFlush()
        let large = try XCTUnwrap(traceRequests.first)
        XCTAssertEqual(large.headers["content-encoding"], "gzip")
        XCTAssertEqual(spans.first?.attributes["text"] as? String, String(repeating: "a", count: 1000))
        XCTAssertNil(logRequests.first?.headers["content-encoding"])
        XCTAssertEqual(logs.count, 1)
    }

    // MARK: - Answers

    func test_refusedRequests_areNotSentAgain() {
        startCountly()
        startOtel {
            $0.retryBaseDelay = 0.05
            $0.retryMaxDelay = 0.05
        }
        let codes = [400, 401, 403, 404, 413, 415, 500, 501]
        for code in codes {
            server.handler = { _ in .init(status: code) }
            recordSpans(["\(code)"])
            waitForFlush()
            XCTAssertEqual(pipeline?.waitingCount, 0)
        }
        server.handler = { _ in .init() }
        recordSpans(["next"])
        waitForFlush()
        XCTAssertEqual(batches, codes.map { ["\($0)"] } + [["next"]])
    }

    func test_unavailableServer_getsTheSameBatchAgain() {
        startCountly()
        startOtel {
            $0.retryBaseDelay = 0.05
            $0.retryMaxDelay = 0.1
        }
        for code in [429, 502, 503, 504] {
            let countBefore = traceRequests.count
            server.handler = { [server] _ in
                .init(status: server.requests(to: "/v2/v1/traces").count < countBefore + 3 ? code : 200)
            }
            recordSpans(["\(code)"])
            waitForFlush()
            assertEventually("the third try after \(code)") {
                self.traceRequests.count == countBefore + 3 && self.pipeline?.waitingCount == 0
            }
            XCTAssertEqual(batches.suffix(3), [["\(code)"], ["\(code)"], ["\(code)"]])
        }
        XCTAssertEqual(traceRequests.count, 12)
    }

    func test_retryAfter_isWaitedForAlsoByAFlush() throws {
        server.handler = { [server] _ in
            server.requests(to: "/v2/v1/traces").count == 1
                ? .init(status: 503, headers: ["Retry-After": "2"]) : .init()
        }
        startCountly()
        startOtel {
            $0.retryBaseDelay = 0.01
            $0.retryMaxDelay = 0.01
        }
        recordSpans(["1"])
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 1)
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 1)
        recordSpans(["2"])
        assertEventually("the retry") { self.traceRequests.count == 2 }
        let times = traceRequests.map(\.time.timeIntervalSince1970)
        XCTAssertGreaterThanOrEqual((times.last ?? 0) - (times.first ?? 0), 1.99)
        XCTAssertEqual(batches.last, ["1"])
        waitForFlush()
        XCTAssertEqual(batches, [["1"], ["1"], ["2"]])
    }

    func test_retryAfter_canBeADate() throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let inAnHour = formatter.string(from: Date().addingTimeInterval(1800))
        server.handler = { _ in .init(status: 503, headers: ["Retry-After": inAnHour]) }
        startCountly()
        startOtel { $0.retryBaseDelay = 0.01 }
        recordSpans(["1"])
        waitForFlush()
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 1)
        XCTAssertEqual(pipeline?.waitingCount, 1)
    }

    func test_partialSuccess_isNotSentAgain() {
        server.handler = { _ in
            .init(body: Data("{\"partialSuccess\":{\"rejectedSpans\":\"1\",\"errorMessage\":\"invalid spanId\"}}".utf8))
        }
        startCountly()
        startOtel { $0.retryBaseDelay = 0.01 }
        recordSpans(["1", "2"])
        waitForFlush()
        XCTAssertEqual(pipeline?.waitingCount, 0)
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 1)
    }

    func test_strangeAnswers_countAsTaken() {
        startCountly()
        startOtel()
        for body in [
            "", "[]", "not json", "{\"partialSuccess\":[]}", "{\"partialSuccess\":{\"rejectedSpans\":{}}}", "null"
        ] {
            server.handler = { _ in .init(body: Data(body.utf8)) }
            recordSpans(["answer \(body)"])
            waitForFlush()
            XCTAssertEqual(pipeline?.waitingCount, 0)
        }
        XCTAssertEqual(traceRequests.count, 6)
    }

    // MARK: - Network

    func test_offlineThenOnline_sendsWhatWaited() throws {
        startCountly()
        startOtel {
            $0.retryBaseDelay = 0.05
            $0.retryMaxDelay = 0.1
        }
        server.stop()
        recordSpans(["offline 1"])
        otel.recordMetric("offline", value: 1)
        otel.emitLog("offline")
        waitForFlush()
        recordSpans(["offline 2"])
        waitForFlush()
        XCTAssertEqual(pipeline?.waitingCount, 2)

        try server.start()
        assertEventually("everything that waited") {
            self.batches == [["offline 1"]] && self.metrics.count == 1 && self.logs.count == 1
        }
        waitForFlush()
        XCTAssertEqual(batches, [["offline 1"], ["offline 2"]])
    }

    func test_comingToTheForeground_triesAgainAtOnce() throws {
        startCountly()
        startOtel()
        server.stop()
        recordSpans(["offline"])
        waitForFlush()
        XCTAssertEqual(pipeline?.waitingCount, 1)
        try server.start()
        CLYOtelRunningEngine()?.retryNow()
        assertEventually("the retry") { self.batches == [["offline"]] }
    }

    func test_timeoutAndLostConnection_areTriedAgain() {
        server.handler = { [server] _ in
            switch server.requests(to: "/v2/v1/traces").count {
            case 1: return .init(delay: 5)
            case 2: return .init(isConnectionLost: true)
            default: return .init()
            }
        }
        startCountly()
        startOtel {
            $0.requestTimeout = 0.5
            $0.retryBaseDelay = 0.05
            $0.retryMaxDelay = 0.05
        }
        recordSpans(["1"])
        waitForFlush()
        assertEventually("the try that is answered") {
            self.pipeline?.waitingCount == 0 && self.traceRequests.count >= 3
        }
        XCTAssertEqual(Set(batches), [["1"]])
    }

    func test_oneSignalThatFails_doesNotHoldTheOthers() {
        server.handler = { .init(status: $0.path.hasSuffix("/traces") ? 503 : 200) }
        startCountly()
        startOtel()
        recordSpans(["span"])
        otel.recordMetric("metric", value: 1)
        otel.emitLog("log")
        waitForFlush()
        otel.recordMetric("metric", value: 2)
        waitForFlush()
        XCTAssertEqual(metrics.count, 2)
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(pipeline?.waitingCount, 1)
    }

    func test_redirectToAnotherServer_isNotFollowed() throws {
        let other = CountlyOtelTestServer()
        try other.start()
        defer { other.stop() }
        server.handler = { _ in
            .init(
                status: 307,
                headers: ["Location": other.url.replacingOccurrences(of: "127.0.0.1", with: "localhost") + "/stolen"])
        }
        startCountly()
        startOtel()
        recordSpans(["1"])
        waitForFlush()
        XCTAssertEqual(other.requests(to: "/").count, 0)
        XCTAssertEqual(pipeline?.waitingCount, 0)
    }

    func test_redirectToAnotherPortOfTheHost_isNotFollowed() throws {
        let other = CountlyOtelTestServer()
        try other.start()
        defer { other.stop() }
        server.handler = { _ in .init(status: 307, headers: ["Location": other.url + "/v2/v1/traces"]) }
        startCountly()
        startOtel()
        otel.startSpan("one").end()
        waitForFlush()
        XCTAssertEqual(traceRequests.count, 1)
        XCTAssertEqual(other.requests(to: "/").count, 0, "it would get the app key")
    }

    func test_redirectOnTheSameServer_isFollowedWithTheBody() {
        server.handler = { [server] request in
            request.path == "/v2/v1/traces" ? .init(status: 307, headers: ["Location": server.url + "/moved"]) : .init()
        }
        startCountly()
        startOtel()
        recordSpans(["1"])
        waitForFlush()
        let moved = server.requests(to: "/moved")
        XCTAssertEqual(moved.count, 1)
        XCTAssertNotNil(moved.first?.json["resourceSpans"])
        XCTAssertEqual(moved.first?.headers["x-countly-app-key"], appKey)
    }

    func test_customHeadersOfTheSDK_areSentToItsServerOnly() throws {
        let collector = CountlyOtelTestServer()
        try collector.start()
        defer { collector.stop() }
        startCountly()
        startOtel()
        recordSpans(["before"])
        waitForFlush()
        Countly.sharedInstance().addCustomNetworkRequestHeaders(["X-Gateway": "pass"])
        recordSpans(["after"])
        waitForFlush()
        XCTAssertEqual(traceRequests.map { $0.headers["x-gateway"] }, [nil, "pass"])

        otel.stop()
        startOtel { $0.endpoint = collector.url }
        recordSpans(["collector"])
        waitForFlush()
        XCTAssertEqual(collector.requests(to: "/v1/traces").count, 1)
        XCTAssertNil(collector.requests(to: "/v1/traces").first?.headers["x-gateway"])
    }

    func test_certificatePinningOfTheSDK_appliesToItsServerOnly() throws {
        final class Sender: NSObject, URLAuthenticationChallengeSender {
            func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
            func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
            func cancel(_ challenge: URLAuthenticationChallenge) {}
        }
        // the question of a server whose certificate the app has to trust
        let space = URLProtectionSpace(
            host: "127.0.0.1", port: 443, protocol: "https", realm: nil,
            authenticationMethod: NSURLAuthenticationMethodServerTrust)
        let challenge = URLAuthenticationChallenge(
            protectionSpace: space, proposedCredential: nil, previousFailureCount: 0, failureResponse: nil, error: nil,
            sender: Sender())
        func answer(_ engine: CountlyOtelEngine?) throws -> URLSession.AuthChallengeDisposition? {
            let delegate = try XCTUnwrap(engine?.transport as? URLSessionDelegate)
            var disposition: URLSession.AuthChallengeDisposition?
            delegate.urlSession?(.shared, didReceive: challenge) { given, _ in disposition = given }
            return disposition
        }

        startCountly()
        startOtel()
        XCTAssertEqual(try answer(CLYOtelRunningEngine()), .performDefaultHandling)
        // the app has no such certificate, so the check cannot pass, and it must not crash the app either
        CountlyConnectionManager.sharedInstance().pinnedCertificates = ["missing.cer"]
        XCTAssertEqual(try answer(CLYOtelRunningEngine()), .cancelAuthenticationChallenge)
        otel.stop()
        startOtel { $0.endpoint = "https://collector.example.com" }
        XCTAssertEqual(try answer(CLYOtelRunningEngine()), .performDefaultHandling)
        CountlyConnectionManager.sharedInstance().pinnedCertificates = nil
    }

    func test_stopWhileSending_isSafe() {
        startCountly()
        var engines: [CountlyOtelEngine?] = []
        for round in 0..<20 {
            startOtel { $0.maxBatchSize = 1 }
            let engine = CLYOtelRunningEngine()
            engines.append(engine)
            DispatchQueue.concurrentPerform(iterations: 4) { thread in
                if thread == 0 {
                    otel.stop()
                } else {
                    recordSpans(["\(round)"])
                    engine?.flush(completion: nil)
                }
            }
        }
        XCTAssertFalse(otel.isActive())
        let finished = expectation(description: "every stopped telemetry is done")
        finished.expectedFulfillmentCount = engines.count
        engines.forEach { $0?.flush { finished.fulfill() } }
        wait(for: [finished], timeout: 60)
    }

    func test_newHost_getsWhatWaits() throws {
        let newServer = CountlyOtelTestServer()
        try newServer.start()
        defer { newServer.stop() }
        startCountly()
        startOtel()
        recordSpans(["1"])
        Countly.sharedInstance().setNewHost(newServer.url + "/")
        waitForFlush()
        XCTAssertEqual(newServer.requests(to: "/v2/v1/traces").count, 1)
        XCTAssertEqual(traceRequests.count, 0)
    }

    // MARK: - The end of the app

    #if os(iOS) || os(tvOS) || os(visionOS)
        func test_background_sendsWhatWaits() {
            startCountly()
            startOtel()
            recordSpans(["span"])
            otel.recordMetric("metric", value: 1)
            otel.emitLog("log")
            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            assertEventually("the last telemetry") {
                self.batches == [["span"]] && self.metrics.count == 1 && self.logs.count == 1
            }
        }
    #endif

    #if os(iOS) || os(visionOS)
        func test_backgroundOfAnAppExtension_sendsWhatWaits() {
            startCountly()
            startOtel()
            recordSpans(["span"])
            NotificationCenter.default.post(name: .NSExtensionHostDidEnterBackground, object: nil)
            assertEventually("the last telemetry") { self.batches == [["span"]] }
        }
    #endif

    func test_termination_sendsBeforeItReturns() {
        startCountly()
        startOtel()
        recordSpans(["span"])
        otel.recordMetric("metric", value: 1)
        #if os(iOS) || os(tvOS) || os(visionOS)
            NotificationCenter.default.post(name: UIApplication.willTerminateNotification, object: nil)
        #elseif os(macOS)
            NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        #endif
        XCTAssertEqual(batches, [["span"]])
        XCTAssertEqual(metrics.count, 1)
    }

    func test_termination_doesNotHangOnASilentServer() {
        server.handler = { _ in .init(delay: 20) }
        startCountly()
        startOtel { $0.requestTimeout = 3 }
        recordSpans(["span"])
        let start = Date()
        #if os(iOS) || os(tvOS) || os(visionOS)
            NotificationCenter.default.post(name: UIApplication.willTerminateNotification, object: nil)
        #elseif os(macOS)
            NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        #endif
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    func test_flushCompletion_runsOnTheMainQueue() {
        startCountly()
        startOtel()
        recordSpans(["span"])
        let flushed = expectation(description: "flushed")
        otel.flush {
            XCTAssertTrue(Thread.isMainThread)
            flushed.fulfill()
        }
        wait(for: [flushed], timeout: TestUtils.asyncTimeout)
        XCTAssertEqual(batches, [["span"]])
    }
}
