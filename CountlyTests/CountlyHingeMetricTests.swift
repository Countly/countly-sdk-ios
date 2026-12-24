//
//  CountlyHingeMetricTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// The `_has_hinge` metric tells whether the device folds, by its model identifier. iOS reports "true" or "false", the
/// other platforms leave it out.
final class CountlyHingeMetricTests: CountlyBaseTestCase {

    /**
     * <pre>
     * A foldable model has a hinge.
     *
     * 1- Ask for the hinge metric of the iPhone Duo's model identifier
     * 2- Verify it is "true"
     * </pre>
     */
    func test_foldableModel_reportsTrue() {
        XCTAssertEqual("true", CountlyDeviceInfo.hasHinge(forModel: "iPhone19,4"))
    }

    /**
     * <pre>
     * Every other model has no hinge, also a model identifier that only resembles a foldable one, an empty one and
     * none.
     *
     * 1- Ask for the hinge metric of other iPhones, an iPad, the processor names a simulator or a Mac reports, and
     *    identifiers that differ from the foldable one by a character, by case or by white space
     * 2- Verify each is "false"
     * </pre>
     */
    func test_otherModels_reportFalse() {
        let models = [
            "iPhone18,1", "iPhone19,1", "iPad16,3", "arm64", "x86_64", "",
            "iPhone19,40", "iPhone19,", "iphone19,4", " iPhone19,4", "iPhone19,4 "
        ]
        for model in models {
            XCTAssertEqual("false", CountlyDeviceInfo.hasHinge(forModel: model), "model identifier '\(model)'")
        }
        XCTAssertEqual("false", CountlyDeviceInfo.hasHinge(forModel: nil))
    }

    /**
     * <pre>
     * The metrics carry the hinge of the device the tests run on: "true" on the iPhone Duo and "false" on any other
     * iPhone or iPad, and nothing on watchOS, tvOS, macOS and visionOS.
     *
     * 1- Collect the metrics
     * 2- Verify the hinge metric is the one this device should report
     * </pre>
     */
    func test_metrics_reportTheHingeOfThisDevice() throws {
        let metrics = try XCTUnwrap(CountlyDeviceInfo.metricsDictionary() as? [String: Any])
        XCTAssertEqual(expectedHinge(), metrics[CLYMetricKey.hasHinge.rawValue] as? String)
    }

    /**
     * <pre>
     * The metrics report a foldable as one, also when the tests run on another model: a simulator reads its model from
     * the environment, so it can stand in for the iPhone Duo.
     *
     * 1- Name the iPhone Duo as the simulated model
     * 2- Collect the metrics
     * 3- Verify the hinge metric is "true" on iOS and still missing on the other platforms
     * </pre>
     */
    func test_metrics_reportTheHingeOfASimulatedFoldable() throws {
        #if targetEnvironment(simulator)
            let modelKey = "SIMULATOR_MODEL_IDENTIFIER"
            let simulatedModel = ProcessInfo.processInfo.environment[modelKey]
            defer {
                if let simulatedModel = simulatedModel {
                    setenv(modelKey, simulatedModel, 1)
                } else {
                    unsetenv(modelKey)
                }
            }
            setenv(modelKey, "iPhone19,4", 1)

            let metrics = try XCTUnwrap(CountlyDeviceInfo.metricsDictionary() as? [String: Any])
            XCTAssertEqual(TestPlatform.reportsHinge ? "true" : nil, metrics[CLYMetricKey.hasHinge.rawValue] as? String)
        #else
            throw XCTSkip("Only a simulator reads its model from the environment")
        #endif
    }

    /**
     * <pre>
     * A hinge metric the app gives in the custom metrics wins over the device's own, also in the begin_session request.
     *
     * 1- Start with a custom hinge metric
     * 2- Begin a session
     * 3- Verify the metrics and the begin_session request the server receives carry the app's value
     * </pre>
     */
    func test_customMetric_winsOverTheDevicesHinge() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let sentRequests = captureSentRequests()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        let config = mockedConfig()
        config.customMetrics = [CLYMetricKey.hasHinge.rawValue: "custom hinge"]
        Countly.sharedInstance().start(with: config)
        Countly.sharedInstance().beginSession()

        XCTAssertEqual("custom hinge", CountlyDeviceInfo.metricsDictionary()[CLYMetricKey.hasHinge.rawValue] as? String)
        let metrics = try XCTUnwrap(sentBeginSession(sentRequests)?["metrics"] as? [String: Any])
        XCTAssertEqual("custom hinge", metrics[CLYMetricKey.hasHinge.rawValue] as? String)
    }

    /**
     * <pre>
     * The begin_session request the server receives carries the hinge metric of this device, beside the other metrics.
     *
     * 1- Start on a mocked server that records each request
     * 2- Begin a session
     * 3- Verify its metrics carry this device's hinge, and that exactly one begin_session request arrived
     * </pre>
     */
    func test_beginSession_sendsTheHinge() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let sentRequests = captureSentRequests()
        defer { MockURLProtocol.replyEmptyToEveryRequest() }
        Countly.sharedInstance().start(with: mockedConfig())
        Countly.sharedInstance().beginSession()

        let metrics = try XCTUnwrap(sentBeginSession(sentRequests)?["metrics"] as? [String: Any])
        XCTAssertEqual(expectedHinge(), metrics[CLYMetricKey.hasHinge.rawValue] as? String)
        // a request leaves the queue only after the server answered it, so an empty queue means every one arrived
        let sentAll = TestUtils.waitUntil("the request queue is sent", timeout: TestUtils.asyncTimeout) {
            TestUtils.getCurrentRQ()?.isEmpty ?? false
        }
        XCTAssertTrue(sentAll, "the request queue is sent")
        XCTAssertEqual(1, sentRequests().filter { $0["begin_session"] as? String == "1" }.count)
    }

    // MARK: - Helpers

    /// The hinge metric this device should report: on iOS the one of its model identifier, the simulated model's on a
    /// simulator, and nothing on the other platforms. The first two tests pin down which models have a hinge.
    private func expectedHinge() -> String? {
        guard TestPlatform.reportsHinge else {
            return nil
        }
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? CountlyDeviceInfo.device()
        return CountlyDeviceInfo.hasHinge(forModel: model)
    }

    /// A configuration whose requests go to `MockURLProtocol`, with manual sessions and no behavior settings fetch.
    private func mockedConfig() -> CountlyConfig {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.disableSDKBehaviorSettingsUpdates = true
        config.urlSessionConfiguration = sessionConfig
        return config
    }

    /// Answers every request from now on with success and records its parameters.
    /// - Returns: a function that gives the parameters of the requests received so far, in the order they arrived
    private func captureSentRequests() -> () -> [[String: Any]] {
        let lock = NSLock()
        var queries: [String] = []
        MockURLProtocol.requestHandler = { request in
            let query = CountlyServerConfigTests.capturedQueryString(request)
            lock.lock()
            queries.append(query)
            lock.unlock()
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
            return (#"{"result":"Success"}"#.data(using: .utf8), response, nil)
        }
        return {
            lock.lock()
            defer { lock.unlock() }
            return queries.map { TestUtils.parseQueryString($0) }
        }
    }

    /// Waits until the begin_session request reached the mocked server.
    /// - Parameter sentRequests: the function `captureSentRequests` returned
    /// - Returns: the parameters of the first begin_session request, or nil when none arrived in time
    private func sentBeginSession(_ sentRequests: () -> [[String: Any]]) -> [String: Any]? {
        let isBeginSession: ([String: Any]) -> Bool = { $0["begin_session"] as? String == "1" }
        TestUtils.waitUntil("the begin_session request reaches the server", timeout: TestUtils.asyncTimeout) {
            sentRequests().contains(where: isBeginSession)
        }
        return sentRequests().first(where: isBeginSession)
    }
}
