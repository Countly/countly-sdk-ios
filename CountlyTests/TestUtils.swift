import Countly
//
//  TestUtils.swift
//  Countly
//
//  Created by Arif Burak Demiray on 3.04.2025.
//  Copyright © 2025 Countly. All rights reserved.
//
import XCTest

/// Runs a call on another thread when the start of the SDK logs a line with the text for the first time, and holds the
/// start until the call is back, so the call lands at that moment in every run. Start the SDK on the main thread, with
/// the debug log on and this as the logger delegate.
final class CallWhileStarting: NSObject, CountlyLoggerDelegate {
    private let text: String
    private let call: () -> Void
    private var isDue = true
    /// Whether the call has come back.
    private(set) var isDone = false

    /// A logger that makes the call at the first line that contains the text.
    init(at text: String, call: @escaping () -> Void) {
        self.text = text
        self.call = call
    }

    /// Makes the call when the line is the awaited one.
    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard Thread.isMainThread, isDue, log.contains(text) else { return }
        isDue = false
        let back = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            self.call()
            back.signal()
        }
        isDone = back.wait(timeout: .now() + 10) == .success
    }
}

class TestUtils {

    static let commonDeviceId: String = "deviceId"
    static let commonAppKey: String = "appkey"
    static let host: String = "https://YOUR_SERVER"
    static let sdkVersion = "26.8.1"
    static let sdkName = "objc-native-ios"

    /// Half of an emoji between two letters, as an app that cuts a text by its UTF-16 units leaves it.
    static let halfCharacter = NSString(characters: [0x61, 0xD83D, 0x62] as [unichar], length: 3) as String

    static func cleanup() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        drainMainQueue()
        Countly.sharedInstance().halt(true)
        drainMainQueue()
    }

    /// Runs the main run loop until every block queued on the main queue before this call has run, so work the SDK
    /// handed to the main queue lands here and not in the test that runs next.
    static func drainMainQueue() {
        var drained = false
        DispatchQueue.main.async { drained = true }
        waitUntil("the main queue to run the blocks queued before this call") { drained }
    }

    /// Answers a behavior settings fetch of the running SDK with the given settings and returns once they are applied.
    /// Every other request fails, so requests stay queued. The SDK has to be started with `config`, which uses
    /// `MockURLProtocol`. `onRequest` gets each request from then on, on the thread that loads it.
    static func applyBehaviorSettings(_ settings: ServerConfigBuilder, to config: CountlyConfig,
                                      onRequest: @escaping (URLRequest) -> Void = { _ in }) {
        let answer = settings.build()
        MockURLProtocol.requestHandler = { request in
            onRequest(request)
            let isSettingsFetch = request.url?.absoluteString.contains("method=sc") == true
            let body = isSettingsFetch ? answer : #"{"result":"fail"}"#
            let status = isSettingsFetch ? 200 : 400
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)
            return (body.data(using: .utf8), response, nil)
        }
        CountlyServerConfig.sharedInstance().fetch(config)

        let expected = settings.buildJson()["c"] as? NSDictionary
        waitUntil("the behavior settings to be stored", timeout: backgroundTimeout) {
            CountlyPersistency.sharedInstance().retrieveServerConfig()?["c"] as? NSDictionary == expected
        }
        drainMainQueue()
    }

    static func getCurrentRQ() -> [String]? {
        return CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
    }

    static func getCurrentEQ() -> [CountlyEvent]? {
        return CountlyPersistency.sharedInstance().value(forKey: "recordedEvents") as? [CountlyEvent]
    }

    /// Generous ceiling for waits on asynchronous work. XCTestExpectation waits return as soon
    /// as they are fulfilled, so a large timeout costs nothing when things work and stops the
    /// CI runners, which are slower and resolve DNS differently, from tripping over a value
    /// tuned on a developer machine.
    static let asyncTimeout: TimeInterval = 20.0

    /// Ceiling for waits on work the SDK does on a background queue or in the user defaults. On a busy CI runner that
    /// work stands still for up to half a minute.
    static let backgroundTimeout: TimeInterval = 60.0

    /// Polls `condition` until it holds or `timeout` elapses, pumping the run loop meanwhile,
    /// and reports whether it held. Returns as soon as it holds, so a satisfied wait costs no
    /// wall clock and a slower or loaded machine gets the time it actually needs. Prefer this
    /// over `sleep` whenever the thing being waited for is observable: a fixed sleep either
    /// wastes time or, on CI, expires before the work has landed.
    @discardableResult
    static func waitUntil(_ description: String, timeout: TimeInterval = 10.0, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        // Deliberately does not assert: this is a best-effort wait, and callers that need the
        // condition to hold assert on it themselves. Failing here instead would abort flows
        // mid-way and leave SDK state behind for the next test.
        return condition()
    }

    static func sleep(_ seconds: TimeInterval, _ job: () -> Void) {
        let exp = XCTestExpectation(description: "Run after \(seconds) seconds")
        let result = XCTWaiter.wait(for: [exp], timeout: seconds)
        if result == XCTWaiter.Result.timedOut {
            job()
        } else {
            XCTFail("Delay interrupted")
        }
    }

    static func validateRequest(_ params: [String: Any], _ idx: Int, from source: [String]? = nil) {
        validateRequest(params, idx, { _ in }, from: source)
    }

    /// Returns the request at `idx` in `source`, or in the persisted request queue when no
    /// source is given. Records a failure and returns nil when the queue is missing or holds
    /// fewer requests than that, so a test whose SDK queued fewer requests than expected fails
    /// on its assertions instead of trapping on the subscript and killing the whole test runner.
    static func requestAt(_ idx: Int, from source: [String]? = nil) -> String? {
        guard let requestQueue = source ?? getCurrentRQ() else {
            XCTFail("Request queue is nil.")
            return nil
        }
        guard requestQueue.indices.contains(idx) else {
            XCTFail("Request index \(idx) out of bounds. RQ count: \(requestQueue.count).")
            return nil
        }
        return requestQueue[idx]
    }

    static func validateRequest(_ params: [String: Any], _ idx: Int, _ customValidator: ([String: Any]) -> Void,
                                from source: [String]? = nil) {
        guard let requestStr = requestAt(idx, from: source) else {
            return
        }

        let request = parseQueryString(requestStr)
        validateRequiredParams(request)

        for (key, value) in params {
            let reqValue = request[key]
            guard let reqValue else {
                XCTFail("Missing key '\(key)' in request. Expected value: \(value), Request:\(requestStr)")
                continue
            }

            if let nestedMap = value as? [String: Any] {
                guard let nestedReqValue = reqValue as? [String: Any] else {
                    XCTFail("Key '\(key)' expected to be nested dictionary but got: \(reqValue)")
                    continue
                }

                for (nestedKey, nestedValue) in nestedMap {
                    XCTAssertEqual("\(String(describing: nestedReqValue[nestedKey]))", "\(nestedValue)")
                }
                XCTAssertEqual(nestedMap.count, nestedReqValue.count)
            } else {
                XCTAssertEqual("\(String(describing: reqValue))", "\(value)")
            }
        }

        customValidator(request)
    }

    static func validateEventInRQ(
        _ eventName: String, _ segmentation: [String: Any], _ idx: Int, _ rqCount: Int, _ eventIdx: Int,
        _ eventCount: Int, from source: [String]? = nil
    ) throws {
        guard let requestStr = requestAt(idx, from: source) else {
            return
        }

        let request = parseQueryString(requestStr)
        validateRequiredParams(request)

        if let eventsStr = request["events"] as? String,
            let data = eventsStr.data(using: .utf8) {
            do {
                let json = try JSONSerialization.jsonObject(with: data, options: [])
                // Optionally cast it
                if let eventArray = json as? [[String: Any]] {
                    XCTAssertEqual(eventCount, eventArray.count)
                    guard eventArray.indices.contains(eventIdx) else {
                        XCTFail("Event index \(eventIdx) out of bounds. Event count: \(eventArray.count).")
                        return
                    }
                    let event = eventArray[eventIdx]
                    XCTAssertEqual(event["key"] as? String, eventName)
                    XCTAssertEqual(event["count"] as? Int, 1)

                    let sum = (event["sum"] as? Double) ?? 0.0
                    XCTAssertEqual(sum, 0, accuracy: 0.0001)

                    let duration = (event["dur"] as? Double) ?? 0.0
                    XCTAssertEqual(duration, 0, accuracy: 0.0001)

                    if !segmentation.isEmpty {
                        if let eventSegmentation = event["segmentation"] as? [String: Any] {
                            XCTAssertEqual(eventSegmentation.count, segmentation.count,
                                           "Expected segmentation: \(segmentation), got: \(eventSegmentation)")
                            for (key, value) in segmentation {
                                guard let segValue = eventSegmentation[key] else {
                                    let msg =
                                        "Missing segmentation key '\(key)' in event."
                                        + " Expected: \(segmentation),"
                                        + " got: \(eventSegmentation)"
                                    XCTFail(msg)
                                    continue
                                }
                                XCTAssertEqual("\(String(describing: segValue))", "\(value)")
                            }
                        } else {
                            XCTFail("Missing or invalid 'segmentation' in event")
                        }
                    }

                    if let dow = event["dow"] as? Int {
                        XCTAssertTrue((0..<7).contains(dow))
                    } else {
                        XCTFail("Missing or invalid 'dow'")
                    }

                    if let hour = event["hour"] as? Int {
                        XCTAssertTrue((0..<24).contains(hour))
                    } else {
                        XCTFail("Missing or invalid 'hour'")
                    }

                    if let timestamp = event["timestamp"] as? Int {
                        XCTAssertTrue(timestamp >= 0)
                    } else {
                        XCTFail("Missing or invalid 'timestamp'")
                    }

                    // Custom validation function
                    validateId("_CLY_", event["id"] as? String, "Event ID")
                    validateId("_CLY_", event["pvid"] as? String, "Previous View ID")
                    validateId("_CLY_", event["cvid"] as? String, "Current View ID")
                    validateId("_CLY_", event["peid"] as? String, "Previous Event ID")

                }
            } catch {
                XCTFail("Failed to parse JSON: \(error)")
            }
        }
        // XCTFail((request["events"] as? String)!)
        // ModuleEventsTests.validateEventInRQ(
        //  TestUtils.commonDeviceId,
        // eventName,
        // segmentation,
        // 1,
        // 0.0,
        // 0.0,
        // "_CLY_",
        // "_CLY_",
        // "_CLY_",
        // "_CLY_",
        // idx,
        // rqCount,
        // eventIdx,
        // eventCount
        // )
    }

    static func validateId(_ id: String?, _ toValidate: String?, _ name: String) {
        if let id = id, id == "_CLY_" {
            if let val = toValidate, !val.isEmpty {
                validateSafeRandomVal(val)
            }
        } else {
            XCTAssertEqual(toValidate, id, "\(name) is not validated")
        }
    }

    static func validateSafeRandomVal(_ val: String) {
        XCTAssertEqual(val.count, 21, "Expected val to be 21 characters")

        let base64Regex = #"^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{4})$"#
        let base64Pattern = try! NSRegularExpression(pattern: base64Regex)

        let timestampStr = String(val.suffix(13))
        let base64Str = String(val.prefix(val.count - 13))

        let matches = base64Pattern.numberOfMatches(in: base64Str,
                                                    range: NSRange(location: 0, length: base64Str.utf16.count))
        if matches > 0, let timestamp = Int64(timestampStr) {
            let date = Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000)
            let calendar = Calendar(identifier: .gregorian)

            let dow = calendar.component(.weekday, from: date) - 1  // Sunday=1 → normalize to 0-6
            let hour = calendar.component(.hour, from: date)

            XCTAssertTrue((0..<7).contains(dow), "Day of week is not valid")
            XCTAssertTrue((0..<24).contains(hour), "Hour is not valid")
            XCTAssertTrue(timestamp > 0, "Timestamp is not positive")
        } else {
            XCTFail("No match for \(val)")
        }
    }

    static func validateSdkIdentityParams(_ params: [String: Any]) {
        XCTAssertEqual(sdkVersion, params["sdk_version"] as? String)
        XCTAssertEqual(sdkName, params["sdk_name"] as? String)
    }

    static func validateRequiredParams(_ params: [String: Any]) {
        guard let hour = (params["hour"] as? String).flatMap({ Int($0) }),
            let dow = (params["dow"] as? String).flatMap({ Int($0) }),
            let timeZone = (params["tz"] as? String).flatMap({ Int($0) }),
            let timestamp = (params["timestamp"] as? String).flatMap({ Int($0) })
        else {
            XCTFail("Missing or non-integer hour, dow, tz or timestamp in request: \(params)")
            return
        }

        validateSdkIdentityParams(params)
        XCTAssertEqual(commonDeviceId, params["device_id"] as? String)
        XCTAssertEqual(commonAppKey, params["app_key"] as? String)
        XCTAssertEqual(CountlyDeviceInfo.appVersion(), params["av"] as? String)
        XCTAssertEqual("0", params["t"] as? String)
        XCTAssertTrue(timestamp > 0)
        XCTAssertTrue(hour >= 0 && hour < 24)
        XCTAssertTrue(dow >= 0 && dow < 7)
        XCTAssertTrue(timeZone >= -720 && timeZone <= 840)
    }

    static func parseQueryString(_ queryString: String) -> [String: Any] {
        var result: [String: Any] = [:]

        // Split query string into pairs
        let pairs = queryString.split(separator: "&")

        for pair in pairs {
            // Always split into 2 parts; missing value becomes empty string
            let components = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)

            guard components.count == 2 else {
                continue
            }

            let key = String(components[0])
            let value = String(components[1])  // <-- empty string stays empty string

            let decodedKey = key.removingPercentEncoding ?? key
            let decodedValue = value.removingPercentEncoding ?? value

            // JSON detection (only if non-empty)
            if !decodedValue.isEmpty,
                decodedValue.hasPrefix("{"),
                decodedValue.hasSuffix("}"),
                let jsonData = decodedValue.data(using: .utf8) {
                do {
                    let jsonObject = try JSONSerialization.jsonObject(with: jsonData, options: [])
                    result[decodedKey] = jsonObject
                    continue
                } catch {
                }
            }

            // Assign empty string value properly
            result[decodedKey] = decodedValue
        }

        return result
    }

    /// Best-effort array coercion that handles both Swift `[T]` and bridged NSArray.
    static func asArray(_ value: Any) -> [Any]? {
        if let arr = value as? [Any] { return arr }
        if let nsArr = value as? NSArray { return nsArr as? [Any] }
        return nil
    }

    static func compareDictionaries(_ dict1: [String: Any], _ dict2: [String: Any]) -> Bool {
        guard dict1.count == dict2.count else {
            return false
        }

        for (key, value) in dict1 {
            guard let otherValue = dict2[key] else {
                return false
            }

            if let nestedDict1 = value as? [String: Any], let nestedDict2 = otherValue as? [String: Any] {
                if !compareDictionaries(nestedDict1, nestedDict2) {
                    return false
                }
            } else if let arr1 = TestUtils.asArray(value), let arr2 = TestUtils.asArray(otherValue) {
                // Element-by-element string comparison so Swift `[String]` matches
                // NSArray bridged from JSON-parsed request payloads.
                if arr1.count != arr2.count { return false }
                for (first, second) in zip(arr1, arr2) where "\(first)" != "\(second)" {
                    return false
                }
            } else if "\(value)" != "\(otherValue)" {
                return false
            }
        }

        return true
    }

    static func createBaseConfig() -> CountlyConfig {
        let config: CountlyConfig = CountlyConfig()
        config.appKey = commonAppKey
        config.deviceID = commonDeviceId
        config.host = host
        config.enableDebug = true
        config.features = [CLYFeature.crashReporting]
        // Hostless simulator runs can never report an orientation; off keeps hosted runs (device farm) identical.
        config.enableOrientationTracking = false
        return config
    }

}
