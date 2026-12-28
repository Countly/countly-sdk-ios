//
//  CountlyAITestCase.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// Starts the SDK so that no request leaves the device and every event stays in the event queue, and reads the AI
/// events from the queue as the SDK sends them.
class CountlyAITestCase: CountlyBaseTestCase {
    static let interaction = "[CLY]_llm_interaction"
    static let toolUsed = "[CLY]_llm_tool_used"
    static let parameter = "[CLY]_llm_tool_usage_parameter"
    static let feedback = "[CLY]_llm_interaction_feedback"
    static let aiKeys: Set<String> = [interaction, toolUsed, parameter, feedback]
    static let envelope: Set<String> = [
        "event_id", "run_id", "schema_version", "sdk_version", "sdk_core_version", "sdk_adapter", "environment",
        "source", "thread_id", "tags"
    ]
    static let marker = "\u{2026}"
    static let sampleCosts: [String: Any] = [
        "cost_input": 0.0000264, "cost_cache_read": 0.0000768, "cost_output": 0.000186, "cost_total": 0.0002892,
        "cost_cache_saved": 0.0000768
    ]

    override func tearDownWithError() throws {
        Countly.sharedInstance().halt(true)
        try super.tearDownWithError()
    }

    /// The AI interface of the SDK.
    func ai() -> CountlyAI {
        return Countly.sharedInstance().ai()
    }

    /// Starts the SDK with manual sessions, no health check and no behavior settings request, so nothing moves the
    /// events out of the queue and no answer changes the counters.
    func startSDK(_ adjust: (CountlyConfig) -> Void = { _ in }) {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.disableHealthCheck = true
        config.disableSDKBehaviorSettingsUpdates = true
        config.eventSendThreshold = 1000
        config.updateSessionPeriod = 3600
        MockURLProtocol.replyEmptyToEveryRequest()
        let session = URLSessionConfiguration.default
        session.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = session
        adjust(config)
        Countly.sharedInstance().start(with: config)
    }

    /// Starts the SDK at the observability level, with an optional further change of the config.
    func startSDK(level: Int, _ more: (CountlyConfig) -> Void = { _ in }) {
        startSDK { config in
            config.ai().setObservabilityLevel(level)
            more(config)
        }
    }

    /// The model call most tests record: one tool call with one argument, cache reads, a thread.
    func sampleInteraction() -> CountlyAIInteraction {
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o-mini-2024-07-18"
        interaction.provider = "openai"
        interaction.apiBaseURL = "https://api.openai.com/v1"
        interaction.status = .success
        interaction.finishReason = "tool_calls"
        let usage = CountlyAIUsage(input: 1200, output: 310)
        usage.cacheRead = 1024
        interaction.usage = usage
        interaction.latencyMs = 1840
        interaction.timeToFirstTokenMs = 420
        interaction.threadID = "support-chat-91c2"
        let tool = CountlyAIToolCall(name: "search_orders")
        tool.callID = "call_7Qx2"
        tool.arguments = ["customer_id": "C-1042"]
        interaction.tools = [tool]
        return interaction
    }

    /// Every event of the event queue, as the SDK writes it into a request.
    func queuedEvents() throws -> [[String: Any]] {
        let events = (TestUtils.getCurrentEQ() ?? []).map { $0.dictionaryRepresentation() }
        let data = try JSONSerialization.data(withJSONObject: events)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    /// The AI events of the request the SDK puts into its request queue when it sends the event queue.
    func sentEvents() throws -> [[String: Any]] {
        CountlyConnectionManager.sharedInstance()?.sendEvents()
        let queries = (TestUtils.getCurrentRQ() ?? []).map { TestUtils.parseQueryString($0) }
        return try queries.compactMap { $0["events"] as? String }.flatMap { text in
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]])
        }.filter { Self.aiKeys.contains($0["key"] as? String ?? "") }
    }

    /// The AI events of the event queue, as the SDK writes them into a request.
    func aiEvents() throws -> [[String: Any]] {
        return try queuedEvents().filter { Self.aiKeys.contains($0["key"] as? String ?? "") }
    }

    /// The element at the index, failing the test instead of stopping the test process when there is none.
    func at(
        _ rows: [[String: Any]], _ index: Int, file: StaticString = #filePath, line: UInt = #line
    ) throws -> [String: Any] {
        return try XCTUnwrap(
            rows.indices.contains(index) ? rows[index] : nil, "no element \(index) in \(rows.count)", file: file,
            line: line)
    }

    /// The keys of the events, in their order.
    func keys(_ events: [[String: Any]]) -> [String] {
        return events.map { $0["key"] as? String ?? "" }
    }

    /// The segmentation of each event with the key.
    func byKey(_ events: [[String: Any]], _ key: String) -> [[String: Any]] {
        return events.filter { ($0["key"] as? String) == key }.map { $0["segmentation"] as? [String: Any] ?? [:] }
    }

    /// The segmentation without the fields every AI event carries.
    func withoutEnvelope(_ segmentation: [String: Any]) -> [String: Any] {
        return segmentation.filter { !Self.envelope.contains($0.key) }
    }

    /// The fields of the segmentation whose name starts with the prefix.
    func only(_ segmentation: [String: Any], _ prefix: String) -> [String: Any] {
        return segmentation.filter { $0.key.hasPrefix(prefix) }
    }

    /// The cost parts of an interaction, without the cost marker.
    func costs(_ segmentation: [String: Any]) -> [String: Any] {
        return only(segmentation, "cost_").filter { $0.key != "cost_priced" }
    }

    /// How often the health check counted the log code so far.
    func code(_ code: String) -> Int {
        let logCodes = CountlyHealthTracker.sharedInstance().healthCheckSnapshot()["lc"] as? [String: Any]
        return (logCodes?[code] as? NSNumber)?.intValue ?? 0
    }

    /// Whether a text is a random ID in the lower case form the other SDKs send.
    func isLowercaseUUID(_ value: String?) -> Bool {
        guard let value = value else { return false }
        return UUID(uuidString: value) != nil && value == value.lowercased()
    }

    /// Asserts that the segmentation holds exactly the expected keys and values: numbers within a relative billionth,
    /// booleans as JSON booleans, dictionaries field by field.
    func assertSegmentation(
        _ expected: [String: Any], _ actual: [String: Any], file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(expected.keys.sorted(), actual.keys.sorted(), "keys of \(actual)", file: file, line: line)
        for (key, want) in expected {
            assertValue(key, want, actual[key], file: file, line: line)
        }
    }

    /// Asserts one value of a segmentation.
    func assertValue(_ key: String, _ want: Any, _ got: Any?, file: StaticString, line: UInt) {
        switch want {
        case let flag as Bool:
            guard let number = got as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                XCTFail("\(key) is not a boolean: \(String(describing: got))", file: file, line: line)
                return
            }
            XCTAssertEqual(flag, number.boolValue, key, file: file, line: line)
        case let text as String:
            XCTAssertEqual(text, got as? String, key, file: file, line: line)
        case let map as [String: Any]:
            guard let object = got as? [String: Any] else {
                XCTFail("\(key) is not an object: \(String(describing: got))", file: file, line: line)
                return
            }
            assertSegmentation(map, object, file: file, line: line)
        default:
            let number = (want as? NSNumber)?.doubleValue ?? Double.nan
            guard let actual = got as? NSNumber, CFGetTypeID(actual) != CFBooleanGetTypeID() else {
                XCTFail("\(key) is not a number: \(String(describing: got))", file: file, line: line)
                return
            }
            XCTAssertEqual(number, actual.doubleValue, accuracy: abs(number) * 1e-9, key, file: file, line: line)
        }
    }
}

extension XCTestCase {
    /// Asserts the cost fields, each within a relative billionth.
    func assertCosts(
        _ expected: [String: Double], _ actual: [String: NSNumber], file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(expected.keys.sorted(), actual.keys.sorted(), file: file, line: line)
        for (key, value) in expected {
            XCTAssertEqual(value, actual[key]?.doubleValue ?? -1, accuracy: value * 1e-9, key, file: file, line: line)
        }
    }
}
