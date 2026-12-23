//
//  CountlyAITests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// Starts the SDK so that no request leaves the device and every event stays in the event queue, and reads the AI events
/// from the queue as the SDK sends them.
class CountlyAITestCase: CountlyBaseTestCase {
    static let interaction = "[CLY]_llm_interaction"
    static let toolUsed = "[CLY]_llm_tool_used"
    static let parameter = "[CLY]_llm_tool_usage_parameter"
    static let feedback = "[CLY]_llm_interaction_feedback"
    static let aiKeys: Set<String> = [interaction, toolUsed, parameter, feedback]
    static let envelope: Set<String> = ["event_id", "run_id", "schema_version", "sdk_version", "sdk_core_version", "sdk_adapter", "environment", "source", "thread_id", "tags"]
    static let marker = "\u{2026}"
    static let sampleCosts: [String: Any] = ["cost_input": 0.0000264, "cost_cache_read": 0.0000768, "cost_output": 0.000186, "cost_total": 0.0002892, "cost_cache_saved": 0.0000768]

    override func tearDownWithError() throws {
        Countly.sharedInstance().halt(true)
        try super.tearDownWithError()
    }

    /// The AI interface of the SDK.
    var ai: CountlyAI {
        return Countly.sharedInstance().ai()
    }

    /// Starts the SDK with manual sessions, no health check and no behavior settings request, so nothing moves the events
    /// out of the queue and no answer changes the counters.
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
    func at(_ rows: [[String: Any]], _ index: Int, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        return try XCTUnwrap(rows.indices.contains(index) ? rows[index] : nil, "no element \(index) in \(rows.count)", file: file, line: line)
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
    func assertSegmentation(_ expected: [String: Any], _ actual: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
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

/// An object that can not be copied, as an app can pass by mistake.
private final class UncopyableArguments {}

/// AI observability: the AI events a model call, a timer or a run records, field for field, and what makes the SDK leave a
/// call or a value out. Ports of the AI tests of the other Countly SDKs.
class CountlyAITests: CountlyAITestCase {

    /// A model call becomes one interaction event that carries the contract fields: the envelope, the normalized names, the
    /// split usage and the disjoint cost parts, and nothing that was not measured.
    func test_modelCall_becomesOneInteractionEventWithTheContractFields() throws {
        startSDK { $0.ai().setSource("chat") }

        let info = try XCTUnwrap(ai.recordInteraction(sampleInteraction()))

        let events = try aiEvents()
        XCTAssertEqual([Self.interaction], keys(events))
        let event = try at(events, 0)
        let segmentation = try XCTUnwrap(event["segmentation"] as? [String: Any])
        XCTAssertEqual(info.runID, segmentation["run_id"] as? String)
        XCTAssertEqual(info.eventID, segmentation["event_id"] as? String)
        XCTAssertTrue(isLowercaseUUID(info.runID))
        XCTAssertTrue(isLowercaseUUID(info.eventID))
        XCTAssertNotEqual(info.runID, info.eventID)
        XCTAssertEqual(0, info.generationIndex)
        XCTAssertEqual("openai", info.provider)
        XCTAssertEqual("gpt-4o-mini-2024-07-18", info.model)
        XCTAssertEqual(CLYAIStatus.success, info.status)
        XCTAssertEqual("support-chat-91c2", info.threadID)

        var expected: [String: Any] = [
            "event_id": info.eventID,
            "run_id": info.runID,
            "schema_version": 2,
            "sdk_version": TestUtils.SDK_VERSION,
            "sdk_core_version": TestUtils.SDK_VERSION,
            "sdk_adapter": "manual",
            "environment": "production",
            "source": "chat",
            "thread_id": "support-chat-91c2",
            "prompt_id": info.eventID,
            "parent_event_key": Self.interaction,
            "generation_index": 0,
            "model": "gpt-4o-mini-2024-07-18",
            "provider": "openai",
            "api_host_type": "vendor_direct",
            "api_host": "api.openai.com",
            "status": "success",
            "finish_reason": "tool_calls",
            "usage_state": "reported",
            "cost_priced": "priced",
            "latency_total": 1840,
            "run_latency_total": 1840,
            "latency_ttft": 420,
            "usage_input": 1200,
            "usage_input_fresh": 176,
            "usage_cache_read": 1024,
            "usage_output": 310,
            "usage_total": 1510,
            "tools_requested": "search_orders",
            "tool_request_count": 1,
        ]
        expected.merge(Self.sampleCosts) { $1 }
        assertSegmentation(expected, segmentation)
        XCTAssertEqual(1, event["count"] as? Int)
        XCTAssertNil(event["peid"])
    }

    /// Observability level 1 adds one tool event for each tool call, under the interaction.
    func test_level1_addsOneEventForEachToolCall() throws {
        startSDK(level: 1)
        let first = CountlyAIToolCall(name: "search_orders")
        first.callID = "call_7Qx2"
        first.arguments = ["q": 1]
        first.status = .success
        first.latencyMs = 95
        let second = CountlyAIToolCall(name: "refund")
        second.type = .mcpToolCall
        let third = CountlyAIToolCall(name: "search_orders")
        third.callID = "call_8"
        let interaction = sampleInteraction()
        interaction.tools = [first, second, third]

        let info = try XCTUnwrap(ai.recordInteraction(interaction))

        let events = try aiEvents()
        XCTAssertEqual([Self.interaction, Self.toolUsed, Self.toolUsed, Self.toolUsed], keys(events))
        let parent = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual("search_orders,refund", parent["tools_requested"] as? String)
        XCTAssertEqual(3, parent["tool_request_count"] as? Int)
        let rows = byKey(events, Self.toolUsed)
        for row in rows {
            XCTAssertEqual(info.runID, row["run_id"] as? String)
            XCTAssertEqual("support-chat-91c2", row["thread_id"] as? String)
            XCTAssertNotEqual(info.eventID, row["event_id"] as? String)
            XCTAssertTrue(isLowercaseUUID(row["event_id"] as? String))
        }
        assertSegmentation(["prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "search_orders", "call_id": "call_7Qx2", "type": "function_call", "status": "success", "latency": 95], withoutEnvelope(try at(rows, 0)))
        assertSegmentation(["prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "refund", "type": "mcp_tool_call", "status": "unknown"], withoutEnvelope(try at(rows, 1)))
        assertSegmentation(["prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "search_orders", "call_id": "call_8", "type": "function_call", "status": "unknown"], withoutEnvelope(try at(rows, 2)))
    }

    /// Calls of one tool that ran side by side keep their own ID, outcome, error and arguments, in one tool event each.
    func test_parallelCallsOfOneTool_keepTheirOwnIDAndOutcome() throws {
        startSDK(level: 2)
        let first = CountlyAIToolCall(name: "lookup")
        first.callID = "call_A"
        first.arguments = ["id": "A"]
        first.status = .success
        let second = CountlyAIToolCall(name: "lookup")
        second.callID = "call_B"
        second.arguments = ["id": "B"]
        second.status = .error
        second.error = "not found"
        let interaction = CountlyAIInteraction()
        interaction.tools = [first, second]

        XCTAssertNotNil(ai.recordInteraction(interaction))

        let events = try aiEvents()
        let rows = byKey(events, Self.toolUsed)
        XCTAssertEqual(["call_A", "call_B"], rows.map { $0["call_id"] as? String })
        XCTAssertEqual(["success", "error"], rows.map { $0["status"] as? String })
        XCTAssertEqual([nil, "not found"], rows.map { $0["error"] as? String })
        let params = byKey(events, Self.parameter)
        XCTAssertEqual(["call_A", "call_B"], params.map { $0["call_id"] as? String })
        XCTAssertEqual(["A", "B"], params.map { $0["param_value"] as? String })
    }

    /// Each attempt is a call of its own, so recording the same values again adds a second event. An attempt the app stopped
    /// is incomplete, without an error.
    func test_eachAttempt_isACallOfItsOwn() throws {
        startSDK()
        let attempt = CountlyAIInteraction()
        attempt.model = "gpt-4o"
        attempt.runID = "run-1"
        attempt.status = .incomplete

        let infos = try (0..<2).map { _ in try XCTUnwrap(ai.recordInteraction(attempt)) }

        let rows = byKey(try aiEvents(), Self.interaction)
        XCTAssertEqual(infos.map { $0.eventID }, rows.map { $0["event_id"] as? String })
        XCTAssertNotEqual(infos[0].eventID, infos[1].eventID)
        XCTAssertEqual(["incomplete", "incomplete"], rows.map { $0["status"] as? String })
        XCTAssertFalse(rows.contains { $0.keys.contains("error") })
    }

    /// Observability level 2 adds one event for each argument value, and the text previews, each cut to its cap with the
    /// marker inside it.
    func test_level2_addsArgumentValuesAndTextPreviews() throws {
        startSDK(level: 2) { config in
            config.ai().setTextPreviewLength(12)
            config.ai().setParamValueLength(8)
        }
        let search = CountlyAIToolCall(name: "search_orders")
        search.callID = "c1"
        search.arguments = ["customer_id": "C-1042", "filters": ["open": true]]
        let lookup = CountlyAIToolCall(name: "lookup")
        lookup.arguments = "plain-input"
        let interaction = sampleInteraction()
        interaction.tools = [search, lookup]
        interaction.textInput = "Where is my order?"
        interaction.textOutput = "It ships today."
        interaction.textReasoning = "Look it up"

        let info = try XCTUnwrap(ai.recordInteraction(interaction))

        let events = try aiEvents()
        XCTAssertEqual([Self.interaction, Self.toolUsed, Self.toolUsed, Self.parameter, Self.parameter, Self.parameter], keys(events))
        assertSegmentation([
            "text_input_preview": "Where is my" + Self.marker,
            "text_input_preview_state": "truncated",
            "text_output_preview": "It ships to" + Self.marker,
            "text_output_preview_state": "truncated",
            "text_reasoning_preview": "Look it up",
            "text_reasoning_preview_state": "complete",
        ], only(try at(byKey(events, Self.interaction), 0), "text_"))
        let params = byKey(events, Self.parameter)
        assertSegmentation(["prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "search_orders", "call_id": "c1", "param_name": "customer_id", "param_value": "C-1042", "param_value_state": "complete"], withoutEnvelope(try at(params, 0)))
        assertSegmentation([
            "prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "search_orders", "call_id": "c1",
            "param_name": "filters", "param_value": "{\"open\"" + Self.marker, "param_value_state": "truncated", "param_value_length": 13,
        ], withoutEnvelope(try at(params, 1)))
        assertSegmentation(["prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "lookup", "param_name": "input", "param_value": "plain-i" + Self.marker, "param_value_state": "truncated", "param_value_length": 11], withoutEnvelope(try at(params, 2)))
    }

    /// Levels 0 and 1 send no prompt or answer text and no argument values.
    func test_levels0And1_sendNoText() throws {
        for level in 0...1 {
            startSDK(level: level)
            let interaction = sampleInteraction()
            interaction.textInput = "secret prompt"
            interaction.textOutput = "secret answer"
            XCTAssertNotNil(ai.recordInteraction(interaction))

            let events = try aiEvents()
            XCTAssertFalse(keys(events).contains(Self.parameter))
            XCTAssertEqual(level == 0 ? 1 : 2, events.count)
            XCTAssertTrue(only(try at(byKey(events, Self.interaction), 0), "text_").isEmpty)
            Countly.sharedInstance().halt(true)
        }
    }

    /// A value nobody measured is left out, and the markers say why: no usage, no cost, no finish reason.
    func test_valuesNobodyMeasured_areLeftOutAndTheMarkersSayWhy() throws {
        startSDK()
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o"

        let info = try XCTUnwrap(ai.recordInteraction(interaction))

        assertSegmentation([
            "prompt_id": info.eventID,
            "parent_event_key": Self.interaction,
            "generation_index": 0,
            "model": "gpt-4o",
            "provider": "openai",
            "api_host_type": "unknown",
            "status": "unknown",
            "finish_reason": "not_reported",
            "usage_state": "not_reported",
            "cost_priced": "no_usage",
        ], withoutEnvelope(try at(byKey(try aiEvents(), Self.interaction), 0)))
        XCTAssertEqual(CLYAIStatus.unknown, info.status)
        XCTAssertNil(info.threadID)
    }

    /// A model without a price sends no cost; a price of the developer fills it in, for its own model and over the table.
    func test_modelWithoutPrice_sendsNoCost_andADeveloperPriceFillsIt() throws {
        startSDK { config in
            let acme = CountlyAIModelPrice()
            acme.inputPerMillion = 1.0
            acme.outputPerMillion = 2.0
            config.ai().setModelPrice(acme, forModel: "acme-large")
            let contract = CountlyAIModelPrice()
            contract.inputPerMillion = 2.0
            config.ai().setModelPrice(contract, forModel: "gpt-4o")
        }

        for model in ["acme-small", "acme-large-2", "gpt-4o-2024-11-20"] {
            let interaction = CountlyAIInteraction()
            interaction.model = model
            interaction.usage = CountlyAIUsage(input: 1000, output: 500)
            XCTAssertNotNil(ai.recordInteraction(interaction))
        }

        let rows = byKey(try aiEvents(), Self.interaction)
        XCTAssertEqual(["unknown", "unknown", "openai"], rows.map { $0["provider"] as? String ?? "" })
        XCTAssertEqual(["unpriced_model", "priced", "priced"], rows.map { $0["cost_priced"] as? String ?? "" })
        XCTAssertTrue(costs(try at(rows, 0)).isEmpty)
        XCTAssertEqual(1500, try at(rows, 0)["usage_total"] as? Int)
        assertSegmentation(["cost_input": 0.001, "cost_output": 0.001, "cost_total": 0.002], costs(try at(rows, 1)))
        assertSegmentation(["cost_input": 0.002, "cost_output": 0.005, "cost_total": 0.007], costs(try at(rows, 2)))
    }

    /// Provider IDs, finish reasons, endpoint kinds and request settings are normalized; a provider name that was reduced is
    /// kept in the provider metadata, and a metadata value that is not JSON is left out with a log code.
    func test_providerIDsReasonsHostsAndRequestSettings_areNormalized() throws {
        startSDK()
        let w206 = code("w206")
        let interaction = CountlyAIInteraction()
        interaction.model = "llama-3.1-8b"
        interaction.modelRequested = "llama3"
        interaction.provider = "Meta.Local"
        interaction.apiHostType = "local_infra"
        interaction.status = .incomplete
        interaction.finishReason = "pause_turn"
        interaction.error = "stream stopped"
        interaction.latencyMs = 1200
        interaction.runLatencyMs = 5000
        interaction.generationIndex = 2
        interaction.parentRunID = "run-0"
        interaction.agentName = "support-agent"
        interaction.workflowName = "refunds"
        interaction.stepCount = 3
        interaction.traceID = "t-1"
        interaction.spanID = "s-1"
        interaction.parentSpanID = "p-1"
        interaction.responseID = "resp-1"
        interaction.responseModel = "llama-3.1-8b-q4"
        let request = CountlyAIRequestConfig()
        request.temperature = 0.2
        request.topP = 0.9
        request.maxTokens = 256
        request.frequencyPenalty = -0.5
        request.presencePenalty = 0
        request.stream = true
        interaction.requestConfig = request
        interaction.providerMetadata = ["system_fingerprint": "fp_1", "bad": NSObject()]

        let info = try XCTUnwrap(ai.recordInteraction(interaction))

        assertSegmentation([
            "prompt_id": info.eventID,
            "parent_event_key": Self.interaction,
            "generation_index": 2,
            "parent_prompt_id": "run-0",
            "model": "llama-3.1-8b",
            "provider": "meta",
            "api_host_type": "local_infra",
            "status": "incomplete",
            "finish_reason": "other",
            "finish_reason_raw": "pause_turn",
            "usage_state": "not_reported",
            "cost_priced": "no_usage",
            "provider_metadata": ["system_fingerprint": "fp_1", "provider_id": "Meta.Local"],
            "latency_total": 1200,
            "run_latency_total": 5000,
            "agent_name": "support-agent",
            "workflow_name": "refunds",
            "step_count": 3,
            "trace_id": "t-1",
            "span_id": "s-1",
            "parent_span_id": "p-1",
            "response_id": "resp-1",
            "response_model": "llama-3.1-8b-q4",
            "model_requested": "llama3",
            "config_temperature": 0.2,
            "config_top_p": 0.9,
            "config_max_tokens": 256,
            "config_frequency_penalty": -0.5,
            "config_presence_penalty": 0,
            "config_stream": true,
            "error": "stream stopped",
        ], withoutEnvelope(try at(byKey(try aiEvents(), Self.interaction), 0)))
        XCTAssertEqual(w206 + 1, code("w206"))
        XCTAssertEqual(CLYAIStatus.incomplete, info.status)
        XCTAssertEqual(2, info.generationIndex)
    }

    /// Token parts that add up to more than their total are cut to what is left, with a log code.
    func test_tokenPartsLargerThanTheirTotal_areCutWithAWarning() throws {
        startSDK()
        let w700 = code("w700")
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o"
        let usage = CountlyAIUsage(input: 100, output: 10)
        usage.cacheRead = 150
        interaction.usage = usage

        XCTAssertNotNil(ai.recordInteraction(interaction))

        let segmentation = try at(byKey(try aiEvents(), Self.interaction), 0)
        XCTAssertEqual(100, segmentation["usage_cache_read"] as? Int)
        XCTAssertEqual(0, segmentation["usage_input_fresh"] as? Int)
        XCTAssertEqual(w700 + 1, code("w700"))
    }

    /// AI events need the events consent: without it nothing is recorded, with it the call is recorded.
    func test_aiEvents_needTheEventsConsent() throws {
        startSDK(level: 1) { config in
            config.requiresConsent = true
            config.consents = [.viewTracking, .crashReporting]
        }

        XCTAssertNil(ai.recordInteraction(sampleInteraction()))
        ai.recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: "fetch")]))
        XCTAssertEqual(0, try aiEvents().count)

        Countly.sharedInstance().giveConsent(forFeatures: [.events])
        XCTAssertNotNil(ai.recordInteraction(sampleInteraction()))
        XCTAssertEqual([Self.interaction, Self.toolUsed], keys(try aiEvents()))
    }

    /// The server can require consent while the app runs. What was recorded before is sent, a call that is still open then
    /// is not recorded, and calls are recorded again once the requirement is lifted.
    func test_consentRequirementThatChangesWhileRunning_decidesWhichCallsAreRecorded() throws {
        startSDK()
        XCTAssertNotNil(ai.recordInteraction(sampleInteraction()))
        let open = ai.startInteraction(model: "gpt-4o", provider: nil)

        CountlyConsentManager.sharedInstance().applyConsentRequirement(true)
        XCTAssertNil(open.end(usage: nil, status: .success))
        XCTAssertNil(ai.recordInteraction(sampleInteraction()))
        XCTAssertEqual(["success"], byKey(try sentEvents(), Self.interaction).map { $0["status"] as? String })

        CountlyConsentManager.sharedInstance().applyConsentRequirement(false)
        XCTAssertNotNil(ai.recordInteraction(sampleInteraction()))
        XCTAssertEqual(2, byKey(try sentEvents(), Self.interaction).count)
    }

    /// AI events recorded through the AI interface are internal: the server's custom event switch and event filter do not drop
    /// them. A raw event with the same key stays a custom event and is dropped.
    func test_aiEvents_areInternal_serverSwitchesAndFiltersDoNotDropThem() throws {
        startSDK { config in
            config.sdkBehaviorSettings = ServerConfigBuilder().customEventTracking(false).eventBlacklist([Self.interaction]).build()
        }

        Countly.sharedInstance().recordEvent("custom")
        Countly.sharedInstance().recordEvent(Self.interaction)
        XCTAssertNotNil(ai.recordInteraction(sampleInteraction()))

        let events = try queuedEvents()
        XCTAssertEqual([Self.interaction], keys(events))
        XCTAssertEqual("manual", try at(byKey(events, Self.interaction), 0)["sdk_adapter"] as? String)
    }

    /// A raw event with an AI key keeps the custom event path: the value limit cuts it and it joins the chain of custom
    /// events.
    func test_rawEventWithAnAIKey_keepsTheCustomEventPath() throws {
        startSDK()

        Countly.sharedInstance().recordEvent(Self.interaction, segmentation: ["model": String(repeating: "a", count: 300)])

        let raw = try at(try queuedEvents(), 0)
        XCTAssertEqual(Self.interaction, raw["key"] as? String)
        XCTAssertEqual(256, (raw["segmentation"] as? [String: Any])?["model"].map { ($0 as? String ?? "").count })
        XCTAssertEqual("", raw["peid"] as? String)
    }

    /// AI events do not move the chain of custom events: they carry no previous event ID and the next custom event points at
    /// the custom event before them.
    func test_aiEvents_doNotMoveTheChainOfCustomEvents() throws {
        startSDK()

        Countly.sharedInstance().recordEvent("first")
        XCTAssertNotNil(ai.recordInteraction(sampleInteraction()))
        Countly.sharedInstance().recordEvent("second")

        let events = try queuedEvents()
        XCTAssertEqual(["first", Self.interaction, "second"], keys(events))
        XCTAssertNil(try at(events, 1)["peid"])
        XCTAssertEqual(try at(events, 0)["id"] as? String, try at(events, 2)["peid"] as? String)
    }

    /// With visibility tracking on, AI events carry the visibility key like every other event, and never the previous event
    /// and current view names that only custom events carry.
    func test_aiEvents_carryTheVisibilityKeyButNoViewNames() throws {
        startSDK { config in
            config.experimental().enableVisibiltyTracking = true
            config.experimental().enablePreviousNameRecording = true
        }
        defer {
            CountlyConfig().experimental().enableVisibiltyTracking = false
            CountlyConfig().experimental().enablePreviousNameRecording = false
        }

        Countly.sharedInstance().recordEvent("custom")
        XCTAssertNotNil(ai.recordInteraction(sampleInteraction()))

        let events = try queuedEvents()
        XCTAssertEqual(["custom", Self.interaction], keys(events))
        let custom = try XCTUnwrap(try at(events, 0)["segmentation"] as? [String: Any])
        XCTAssertNotNil(custom["cly_pen"])
        let segmentation = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual(1, segmentation["cly_v"] as? Int)
        XCTAssertNil(segmentation["cly_pen"])
        XCTAssertNil(segmentation["cly_cvn"])
    }

    /// The internal limits cut the strings the app gives, but not the SDK's own keys and values, not the previews (they have
    /// caps of their own) and not the number of fields.
    func test_limits_cutGivenTextButKeepOwnValuesPreviewsAndEveryField() throws {
        startSDK(level: 2) { config in
            config.sdkInternalLimits().setMaxValueSize(10)
            config.sdkInternalLimits().setMaxSegmentationValues(2)
            config.sdkInternalLimits().setMaxKeyLength(5)
        }
        let w202 = code("w202")
        let interaction = sampleInteraction()
        interaction.textInput = String(repeating: "a", count: 250)
        interaction.error = String(repeating: "x", count: 50)
        let tool = CountlyAIToolCall(name: "search_orders_by_customer")
        tool.arguments = ["query": String(repeating: "y", count: 40)]
        interaction.tools = [tool]

        XCTAssertNotNil(ai.recordInteraction(interaction))

        let events = try aiEvents()
        let parent = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual("gpt-4o-min", parent["model"] as? String)
        XCTAssertEqual(String(repeating: "x", count: 10), parent["error"] as? String)
        XCTAssertEqual("support-ch", parent["thread_id"] as? String)
        XCTAssertEqual("api.openai", parent["api_host"] as? String)
        assertSegmentation(Self.sampleCosts, costs(parent))
        XCTAssertEqual(Self.interaction, parent["parent_event_key"] as? String)
        XCTAssertEqual(176, parent["usage_input_fresh"] as? Int)
        XCTAssertEqual("search_ord", parent["tools_requested"] as? String)
        XCTAssertEqual(String(repeating: "a", count: 199) + Self.marker, parent["text_input_preview"] as? String)
        XCTAssertTrue(isLowercaseUUID(parent["run_id"] as? String))
        XCTAssertGreaterThan(parent.count, 30)
        let param = try at(byKey(events, Self.parameter), 0)
        XCTAssertEqual("query", param["param_name"] as? String)
        XCTAssertEqual(String(repeating: "y", count: 40), param["param_value"] as? String)
        XCTAssertGreaterThanOrEqual(code("w202") - w202, 6)
    }

    /// The IDs that join the events of a run are sent whole, however small the value size limit is; other IDs are cut to it.
    func test_theIDsThatJoinEvents_areNeverCut() throws {
        let runID = UUID().uuidString.lowercased()
        let parentID = UUID().uuidString.lowercased()
        let providedID = UUID().uuidString.lowercased()
        startSDK(level: 2) { config in
            config.sdkInternalLimits().setMaxValueSize(20)
            config.ai().setRunIDProvider { providedID }
        }
        let tool = CountlyAIToolCall(name: "search")
        tool.arguments = ["q": "x"]
        let interaction = CountlyAIInteraction()
        interaction.runID = runID
        interaction.parentRunID = parentID
        interaction.threadID = String(repeating: "t", count: 30)
        interaction.tools = [tool]

        let info = try XCTUnwrap(ai.recordInteraction(interaction))
        ai.recordToolCalls(CountlyAIToolRun(runID: runID, tools: [tool]))
        ai.recordFeedback(CountlyAIFeedback(promptID: runID, rating: .thumbsUp))
        ai.recordFeedback(promptID: info.eventID, runID: runID, rating: .thumbsDown)
        ai.recordFeedback(info, rating: .thumbsUp)
        let provided = try XCTUnwrap(ai.recordInteraction(CountlyAIInteraction()))

        XCTAssertEqual(runID, info.runID)
        XCTAssertEqual(providedID, provided.runID)
        let events = try aiEvents()
        let rows = events.map { $0["segmentation"] as? [String: Any] ?? [:] }
        XCTAssertEqual([Self.interaction, Self.toolUsed, Self.parameter, Self.toolUsed, Self.parameter, Self.feedback, Self.feedback, Self.feedback, Self.interaction], keys(events))
        XCTAssertEqual(Array(repeating: runID, count: 8) + [providedID], rows.map { $0["run_id"] as? String })
        XCTAssertEqual([info.eventID, info.eventID, info.eventID, runID, runID, runID, info.eventID, runID, provided.eventID], rows.map { $0["prompt_id"] as? String })
        XCTAssertEqual(parentID, try at(rows, 0)["parent_prompt_id"] as? String)
        XCTAssertEqual(String(repeating: "t", count: 20), try at(rows, 0)["thread_id"] as? String)
    }

    /// Every event of one call gets the same time, and a valid end time of the app wins over the time of recording.
    func test_everyEventOfOneCall_getsTheSameTime_andEndedAtWins() throws {
        startSDK(level: 2)
        let endedMs = Int64(Date().timeIntervalSince1970 * 1000) - 3_600_000
        let ended = Date(timeIntervalSince1970: Double(endedMs) / 1000)
        let before = Int64(Date().timeIntervalSince1970 * 1000)
        let first = sampleInteraction()
        first.endedAt = ended

        XCTAssertNotNil(ai.recordInteraction(first))
        XCTAssertNotNil(ai.recordInteraction(sampleInteraction()))

        let events = try aiEvents()
        XCTAssertEqual(6, events.count)
        let calendar = Calendar(identifier: .gregorian)
        for event in events.prefix(3) {
            XCTAssertEqual(endedMs, (event["timestamp"] as? NSNumber)?.int64Value)
            XCTAssertEqual(calendar.component(.hour, from: ended), event["hour"] as? Int)
            XCTAssertEqual(calendar.component(.weekday, from: ended) - 1, event["dow"] as? Int)
        }
        let second = try XCTUnwrap((try at(events, 3)["timestamp"] as? NSNumber)?.int64Value)
        XCTAssertGreaterThanOrEqual(second, before)
        for event in events.dropFirst(3) {
            XCTAssertEqual(second, (event["timestamp"] as? NSNumber)?.int64Value)
        }
    }

    /// An end time that is no date, such as milliseconds given as seconds, is replaced by the time of recording.
    func test_anEndTimeThatIsNoDate_isReplacedByTheCurrentTime() throws {
        startSDK(level: 1)
        let w750 = code("w750")
        let start = Int64(Date().timeIntervalSince1970 * 1000)
        for seconds in [1_767_225_600_000, 253_402_300_800, 1e30, Double.infinity, Double.nan] {
            let interaction = CountlyAIInteraction()
            interaction.endedAt = Date(timeIntervalSince1970: seconds)
            XCTAssertNotNil(ai.recordInteraction(interaction))
        }
        let run = CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: "fetch")])
        run.endedAt = Date(timeIntervalSince1970: 1e30)
        ai.recordToolCalls(run)
        let last = CountlyAIInteraction()
        last.endedAt = Date(timeIntervalSince1970: 253_402_300_799)
        XCTAssertNotNil(ai.recordInteraction(last))

        let times = try sentEvents().compactMap { ($0["timestamp"] as? NSNumber)?.int64Value }
        XCTAssertEqual(7, times.count)
        for time in times.prefix(6) {
            XCTAssertTrue((start...start + 60_000).contains(time), "\(time) is not now")
        }
        XCTAssertEqual(253_402_300_799_000, times.last)
        XCTAssertEqual(w750 + 6, code("w750"))
    }

    /// The run ID provider names the run of a call without one, an empty answer gives a generated ID, and the prompt callback
    /// gets the IDs of each recorded call.
    func test_runIDProviderAndPromptCallback() throws {
        var answers: [String?] = ["turn-7", nil, "  "]
        var seen: [CountlyAIPromptInfo] = []
        startSDK { config in
            config.ai().setRunIDProvider { answers.removeFirst() }
            config.ai().setPromptCallback { seen.append($0) }
        }

        var infos: [CountlyAIPromptInfo] = []
        for _ in 0..<3 {
            infos.append(try XCTUnwrap(ai.recordInteraction(sampleInteraction())))
        }
        let given = sampleInteraction()
        given.runID = "given-run"
        infos.append(try XCTUnwrap(ai.recordInteraction(given)))

        XCTAssertEqual("turn-7", infos[0].runID)
        XCTAssertTrue(isLowercaseUUID(infos[1].runID))
        XCTAssertTrue(isLowercaseUUID(infos[2].runID))
        XCTAssertNotEqual(infos[1].runID, infos[2].runID)
        XCTAssertEqual("given-run", infos[3].runID)
        XCTAssertTrue(answers.isEmpty)
        XCTAssertEqual(infos, seen)
        XCTAssertEqual(infos.map { $0.runID }, byKey(try aiEvents(), Self.interaction).map { $0["run_id"] as? String ?? "" })
    }

    /// The tool calls of a run without a model call point at the run; observability level 0 records none.
    func test_toolCallsOfARunWithoutAModelCall_pointAtTheRun() throws {
        startSDK()
        ai.recordToolCalls(CountlyAIToolRun(runID: "run-9", tools: [CountlyAIToolCall(name: "fetch")]))
        XCTAssertEqual(0, try aiEvents().count)
        Countly.sharedInstance().halt(true)

        startSDK(level: 1)
        let tool = CountlyAIToolCall(name: "fetch")
        tool.status = .error
        tool.error = "timeout"
        tool.latencyMs = 30
        let run = CountlyAIToolRun(runID: "run-9", tools: [tool])
        run.agentName = "router"
        run.workflowName = "wf"
        run.traceID = "tr"
        ai.recordToolCalls(run)

        let events = try aiEvents()
        XCTAssertEqual([Self.toolUsed], keys(events))
        let row = try at(byKey(events, Self.toolUsed), 0)
        XCTAssertEqual("run-9", row["run_id"] as? String)
        assertSegmentation([
            "prompt_id": "run-9",
            "parent_event_key": "run",
            "tool_name": "fetch",
            "type": "function_call",
            "status": "error",
            "latency": 30,
            "agent_name": "router",
            "workflow_name": "wf",
            "trace_id": "tr",
        ], withoutEnvelope(row))
    }

    /// The error text of a tool can quote its arguments, so it is sent only at level 2, like them; the error of a model call is
    /// sent at every level.
    func test_theErrorTextOfATool_isSentOnlyAtLevel2() throws {
        let failed = CountlyAIToolCall(name: "search_orders")
        failed.status = .error
        failed.error = "no order for customer C-1042"
        failed.latencyMs = 5
        for level in 0...2 {
            startSDK(level: level)
            let interaction = sampleInteraction()
            interaction.tools = [failed]
            interaction.status = .error
            interaction.error = "model overloaded"

            XCTAssertNotNil(ai.recordInteraction(interaction))
            ai.recordToolCalls(CountlyAIToolRun(runID: "run-9", tools: [failed]))

            let events = try aiEvents()
            XCTAssertEqual("model overloaded", try at(byKey(events, Self.interaction), 0)["error"] as? String)
            let rows = byKey(events, Self.toolUsed)
            XCTAssertEqual(level == 0 ? 0 : 2, rows.count)
            for row in rows {
                XCTAssertEqual("error", row["status"] as? String)
                XCTAssertEqual(5, row["latency"] as? Int)
                XCTAssertEqual(level == 2 ? "no order for customer C-1042" : nil, row["error"] as? String)
                XCTAssertEqual(level == 2, row.keys.contains("error"))
            }
            Countly.sharedInstance().halt(true)
        }
    }

    /// The timer measures the latency and the time to first token, and fills in the model and provider it was started with.
    func test_timer_measuresLatencyAndTimeToFirstToken() throws {
        startSDK()

        let timer = ai.startInteraction(model: "gemini-2.5-flash", provider: "google")
        timer.firstToken()
        let info = try XCTUnwrap(timer.end(usage: CountlyAIUsage(input: 1000, output: 200), status: .success))

        let row = try at(byKey(try aiEvents(), Self.interaction), 0)
        XCTAssertEqual(info.eventID, row["event_id"] as? String)
        XCTAssertEqual("gemini-2.5-flash", row["model"] as? String)
        XCTAssertEqual("google", row["provider"] as? String)
        XCTAssertEqual("success", row["status"] as? String)
        XCTAssertEqual("priced", row["cost_priced"] as? String)
        let latency = try XCTUnwrap((row["latency_total"] as? NSNumber)?.int64Value)
        let ttft = try XCTUnwrap((row["latency_ttft"] as? NSNumber)?.int64Value)
        XCTAssertTrue(ttft >= 0 && ttft <= latency)
        XCTAssertEqual(latency, (row["run_latency_total"] as? NSNumber)?.int64Value)
    }

    /// The run of a timed call is settled when the call starts, because the next run can have begun when it ends: the run ID
    /// provider is asked then, once. A run ID the app gives at the end wins.
    func test_timer_belongsToTheRunThatWasOpenWhenItStarted() throws {
        var answers: [String?] = ["turn-1", "turn-1", "turn-2", nil]
        startSDK { $0.ai().setRunIDProvider { answers.removeFirst() } }

        let first = ai.startInteraction(model: "gpt-4o", provider: nil)
        let given = ai.startInteraction(model: "gpt-4o", provider: nil)
        let second = ai.startInteraction(model: "gpt-4o", provider: nil)
        let unnamed = ai.startInteraction(model: "gpt-4o", provider: nil)
        XCTAssertTrue(answers.isEmpty)
        let values = CountlyAIInteraction()
        values.runID = "own-run"

        XCTAssertEqual("turn-2", second.fail(error: nil)?.runID)
        XCTAssertEqual("turn-1", first.end(usage: nil, status: .success)?.runID)
        XCTAssertEqual("own-run", given.end(values)?.runID)
        XCTAssertTrue(isLowercaseUUID(unnamed.end(usage: nil, status: .success)?.runID))
        XCTAssertEqual(["turn-2", "turn-1", "own-run"], byKey(try aiEvents(), Self.interaction).prefix(3).map { $0["run_id"] as? String ?? "" })
    }

    /// Values the app gives at the end win over the timer's, the rest comes from the timer; a timer ends once.
    func test_timer_endsOnce_andTheAppsValuesWin() throws {
        startSDK()
        let w700 = code("w700")
        let timer = ai.startInteraction(model: "m-1", provider: "Acme.Cloud")
        let values = CountlyAIInteraction()
        values.model = "gpt-4o"
        values.finishReason = "stop"
        values.threadID = "t-1"
        values.latencyMs = 77

        XCTAssertNotNil(timer.end(values))
        XCTAssertNil(timer.end(usage: CountlyAIUsage(input: 1, output: 1), status: .success))
        XCTAssertNil(timer.fail(error: "late"))

        XCTAssertEqual(w700 + 2, code("w700"))
        let rows = byKey(try aiEvents(), Self.interaction)
        XCTAssertEqual(1, rows.count)
        XCTAssertEqual("gpt-4o", try at(rows, 0)["model"] as? String)
        XCTAssertEqual("acme", try at(rows, 0)["provider"] as? String)
        XCTAssertEqual("stop", try at(rows, 0)["finish_reason"] as? String)
        XCTAssertEqual("t-1", try at(rows, 0)["thread_id"] as? String)
        XCTAssertEqual(77, try at(rows, 0)["latency_total"] as? Int)
        XCTAssertNil(try at(rows, 0)["latency_ttft"])
        XCTAssertEqual(["provider_id": "Acme.Cloud"], try at(rows, 0)["provider_metadata"] as? [String: String])
    }

    /// A failed call records the error status and text, with the measured latency.
    func test_timer_fail_recordsTheErrorStatusAndText() throws {
        startSDK()

        let info = try XCTUnwrap(ai.startInteraction(model: "gpt-4o", provider: nil).fail(error: "timeout"))

        XCTAssertEqual(CLYAIStatus.error, info.status)
        let row = try at(byKey(try aiEvents(), Self.interaction), 0)
        XCTAssertEqual("error", row["status"] as? String)
        XCTAssertEqual("timeout", row["error"] as? String)
        XCTAssertEqual("openai", row["provider"] as? String)
        XCTAssertGreaterThanOrEqual((row["latency_total"] as? NSNumber)?.int64Value ?? -1, 0)
    }

    /// A value the SDK ignores, such as a blank model or a negative latency, counts as missing: the timer's own value is used.
    func test_timer_fillsInForValuesThatAreIgnored() throws {
        startSDK()
        let timer = ai.startInteraction(model: "gemini-2.5-flash", provider: "google")
        timer.firstToken()
        let values = CountlyAIInteraction()
        values.model = " "
        values.provider = ""
        values.latencyMs = -5
        values.timeToFirstTokenMs = NSNumber(value: Double.nan)

        XCTAssertNotNil(timer.end(values))

        let row = try at(byKey(try aiEvents(), Self.interaction), 0)
        XCTAssertEqual("gemini-2.5-flash", row["model"] as? String)
        XCTAssertEqual("google", row["provider"] as? String)
        XCTAssertNotNil(row["latency_total"])
        XCTAssertNotNil(row["latency_ttft"])
    }

    /// Provider metadata is taken as it is when the call is recorded: a later change of a nested value by the app does not
    /// reach the event, and does not make the queue drop it.
    func test_providerMetadata_isNotSharedWithTheApp() throws {
        startSDK()
        let parts = NSMutableArray(array: ["a"])
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o"
        interaction.providerMetadata = ["usage": ["parts": parts] as NSDictionary]

        XCTAssertNotNil(ai.recordInteraction(interaction))
        parts.add("later")
        parts.add(NSObject())

        let row = try at(byKey(try aiEvents(), Self.interaction), 0)
        XCTAssertEqual(["usage": ["parts": ["a"]]] as NSDictionary, row["provider_metadata"] as? NSDictionary)
    }

    /// Arguments that can not be copied do not stop the app: the tool call is recorded without an argument event.
    func test_toolArguments_thatCanNotBeCopied_areLeftOut() throws {
        startSDK(level: 2)
        let object = CountlyAIToolCall(name: "object")
        object.arguments = NSObject()
        let swift = CountlyAIToolCall(name: "swift")
        swift.arguments = UncopyableArguments()

        ai.recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [object, swift]))

        XCTAssertEqual([Self.toolUsed, Self.toolUsed], keys(try aiEvents()))
    }

    /// The null of parsed JSON in place of the arguments says that there are none, as an empty text does. As the value of an
    /// argument it is sent.
    func test_nullInPlaceOfTheArguments_isNoArgument() throws {
        startSDK(level: 2)
        let given: [Any] = [NSNull(), "", ["q": NSNull()]]
        let interaction = CountlyAIInteraction()
        interaction.tools = given.map { arguments -> CountlyAIToolCall in
            let tool = CountlyAIToolCall(name: "search")
            tool.arguments = arguments
            return tool
        }

        ai.recordInteraction(interaction)

        let events = try sentEvents()
        XCTAssertEqual([Self.interaction, Self.toolUsed, Self.toolUsed, Self.toolUsed, Self.parameter], keys(events))
        XCTAssertEqual(["q"], byKey(events, Self.parameter).map { $0["param_name"] as? String })
        XCTAssertEqual(["null"], byKey(events, Self.parameter).map { $0["param_value"] as? String })
    }

    /// A tool call sends at most as many arguments as a segmentation has values, the first ones by name, with one log code for
    /// each tool call that had more: the model picks the arguments, so it would pick the number of events otherwise.
    func test_aToolCall_sendsNoMoreArgumentsThanASegmentationHolds() throws {
        startSDK(level: 2)
        let w203 = code("w203")
        let names = (0..<150).map { String(format: "a%03d", $0) }
        let wide = CountlyAIToolCall(name: "wide")
        wide.arguments = Dictionary(uniqueKeysWithValues: names.map { ($0, 1) })
        let next = CountlyAIToolCall(name: "next")
        next.arguments = ["q": "x"]

        ai.recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [wide, wide, next]))

        XCTAssertEqual(names.prefix(100) + names.prefix(100) + ["q"], byKey(try aiEvents(), Self.parameter).map { $0["param_name"] as? String ?? "" })
        XCTAssertEqual(w203 + 2, code("w203"))
    }

    /// The calls that are still open when the SDK stops are recorded as incomplete, without an error, with what their timers
    /// know until then, because nothing can be recorded after it. A call that ended or that the app dropped adds none.
    func test_halt_recordsTheCallsThatAreStillOpen() throws {
        startSDK(level: 2) { $0.ai().setRunIDProvider { "turn-1" } }
        let answering = ai.startInteraction(model: "gpt-4o", provider: "Acme.Cloud")
        answering.firstToken()
        let waiting = ai.startInteraction(model: "gemini-2.5-flash", provider: nil)
        XCTAssertNotNil(ai.startInteraction(model: "ended", provider: nil).end(usage: nil, status: .success))
        autoreleasepool { _ = ai.startInteraction(model: "dropped", provider: nil) }

        Countly.sharedInstance().halt(false)
        startSDK()

        let events = try sentEvents()
        let open = byKey(events, Self.interaction).filter { $0["status"] as? String == "incomplete" }.sorted { ($0["model"] as? String ?? "") < ($1["model"] as? String ?? "") }
        XCTAssertEqual(3, events.count)
        XCTAssertEqual(["gemini-2.5-flash", "gpt-4o"], open.map { $0["model"] as? String })
        XCTAssertEqual(["google", "acme"], open.map { $0["provider"] as? String })
        XCTAssertEqual(["turn-1", "turn-1"], open.map { $0["run_id"] as? String })
        XCTAssertEqual([false, true], open.map { $0.keys.contains("latency_ttft") })
        for row in open {
            XCTAssertNotNil(row["latency_total"])
            XCTAssertNil(row["error"])
            XCTAssertEqual("not_reported", row["usage_state"] as? String)
        }
        XCTAssertNil(answering.end(usage: nil, status: .success))
        XCTAssertNil(waiting.fail(error: "late"))
        XCTAssertEqual(3, try sentEvents().count)
    }

    /// Closing the app ends the open calls too, and stores them for the next start.
    func test_termination_recordsTheCallsThatAreStillOpen() throws {
        startSDK()
        let open = ai.startInteraction(model: "gpt-4o", provider: nil)

        Countly.sharedInstance().perform(NSSelectorFromString("applicationWillTerminate:"), with: Notification(name: Notification.Name("test")))

        let rows = byKey(try sentEvents(), Self.interaction)
        XCTAssertEqual(["incomplete"], rows.map { $0["status"] as? String })
        XCTAssertNil(open.end(usage: nil, status: .success))
    }

    /// A call that is open when the app changes to another user belongs to the user who started it: it is recorded as incomplete
    /// before the change, so no text of one user reaches the next. The same user with a new ID keeps the call open.
    func test_changeOfTheUser_recordsTheOpenCallsForTheUserWhoStartedThem() throws {
        startSDK { $0.deviceID = "user-1" }
        let open = ai.startInteraction(model: "gpt-4o", provider: nil)

        Countly.sharedInstance().changeDeviceID(withMerge: "user-1b")
        XCTAssertEqual(0, try aiEvents().count + sentEvents().count)
        Countly.sharedInstance().changeDeviceIDWithoutMerge("user-2")
        XCTAssertNil(open.end(usage: nil, status: .success))

        XCTAssertEqual(["user-1b"], usersOfTheRequestsWithACall())
        XCTAssertEqual(["incomplete"], byKey(try sentEvents(), Self.interaction).map { $0["status"] as? String })
    }

    /// In the background the SDK is suspended and sends nothing on its own, and the open call still goes out for the user
    /// who started it.
    func test_changeOfTheUserInTheBackground_recordsTheOpenCallsForTheUserWhoStartedThem() throws {
        startSDK { $0.deviceID = "user-1" }
        let open = ai.startInteraction(model: "gpt-4o", provider: nil)
        Countly.sharedInstance().perform(NSSelectorFromString("suspend"))

        Countly.sharedInstance().changeDeviceIDWithoutMerge("user-2")
        XCTAssertNil(open.end(usage: nil, status: .success))

        XCTAssertEqual(0, try aiEvents().count, "nothing waits for the next user")
        XCTAssertEqual(["user-1"], usersOfTheRequestsWithACall())
        XCTAssertEqual(["incomplete"], byKey(try sentEvents(), Self.interaction).map { $0["status"] as? String })
    }

    /// The device ID of each queued request that carries a model call, in the order of the queue.
    private func usersOfTheRequestsWithACall() -> [String] {
        let requests = (TestUtils.getCurrentRQ() ?? []).map { TestUtils.parseQueryString($0) }
        return requests.filter { ($0["events"] as? String)?.contains(Self.interaction) == true }.map {
            $0["device_id"] as? String ?? ""
        }
    }

    /// The SDK keeps no timer alive, and forgets one that ended.
    func test_timers_areForgottenWhenTheyEndOrTheAppDropsThem() throws {
        startSDK()
        let module = try XCTUnwrap(CountlyAIInternal.sharedInstance())
        weak var dropped: CountlyAIInteractionTimer?
        autoreleasepool {
            let timer = ai.startInteraction(model: "gpt-4o", provider: nil)
            dropped = timer
        }
        let open = ai.startInteraction(model: "gpt-4o", provider: nil)
        let ended = ai.startInteraction(model: "gpt-4o", provider: nil)
        XCTAssertNotNil(ended.end(usage: nil, status: .success))

        XCTAssertNil(dropped)
        XCTAssertEqual([open], module.openTimers())
    }

    /// A timer of an SDK that was stopped since it started records nothing, also after the SDK was started again.
    func test_timer_afterHalt_recordsNothing() throws {
        startSDK()
        let timer = ai.startInteraction(model: "gpt-4o", provider: "openai")
        Countly.sharedInstance().halt(true)
        startSDK()

        XCTAssertNil(timer.end(usage: CountlyAIUsage(input: 1, output: 1), status: .success))

        XCTAssertEqual(0, try aiEvents().count)
        XCTAssertEqual(1, code("w101"))
    }

    /// A call that another thread records while the SDK starts is recorded with the options of the config, not with the defaults.
    func test_aCallWhileTheSDKStarts_isRecordedWithTheOptionsOfTheConfig() throws {
        let logger = CallWhileStarting(at: "apm module starting") {
            self.ai.recordInteraction(self.sampleInteraction())
        }
        startSDK(level: 1) { config in
            config.loggerDelegate = logger
            config.ai().setEnvironment("staging")
            let price = CountlyAIModelPrice()
            price.inputPerMillion = 1000
            price.outputPerMillion = 0
            price.cacheReadPerMillion = 0
            config.ai().setModelPrice(price, forModel: "gpt-4o-mini")
        }

        XCTAssertTrue(logger.isDone)
        let events = try aiEvents()
        XCTAssertEqual([Self.interaction, Self.toolUsed], keys(events))
        let row = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual("staging", row["environment"] as? String)
        XCTAssertEqual(0.176, (row["cost_total"] as? NSNumber)?.doubleValue)
    }

    /// Before the SDK starts the AI interface is there, and its calls record nothing.
    func test_beforeStart_callsRecordNothing() throws {
        let w101 = code("w101")
        let timer = ai.startInteraction(model: "gpt-4o", provider: nil)

        XCTAssertNil(ai.recordInteraction(sampleInteraction()))
        ai.recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: "fetch")]))
        XCTAssertNil(timer.fail(error: "timeout"))

        XCTAssertEqual(w101 + 3, code("w101"))
        startSDK(level: 1)
        XCTAssertEqual(0, try aiEvents().count)
    }

    /// Calls that miss what they need are ignored with one log code each.
    func test_invalidCalls_areIgnoredWithAWarning() throws {
        startSDK(level: 1)
        let w700 = code("w700")
        let module = try XCTUnwrap(CountlyAIInternal.sharedInstance())

        XCTAssertNil(module.recordInteraction(nil, method: "recordInteraction", timer: nil))
        module.recordToolCalls(nil, method: "recordToolCalls")
        ai.recordToolCalls(CountlyAIToolRun(runID: "", tools: [CountlyAIToolCall(name: "x")]))
        ai.recordToolCalls(CountlyAIToolRun(runID: " ", tools: [CountlyAIToolCall(name: "x")]))
        ai.recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: []))
        ai.recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: " ")]))

        XCTAssertEqual(0, try aiEvents().count)
        XCTAssertEqual(w700 + 7, code("w700"))
    }

    /// Invalid values are left out, each with a log code, and the rest of the call is recorded.
    func test_invalidValues_areLeftOutAndTheRestIsRecorded() throws {
        startSDK()
        let w700 = code("w700")
        let w750 = code("w750")
        let interaction = CountlyAIInteraction()
        interaction.model = "  "
        interaction.status = CLYAIStatus(rawValue: 9)!
        let usage = CountlyAIUsage(input: -1, output: -5)
        interaction.usage = usage
        interaction.latencyMs = -3
        interaction.tools = [CountlyAIToolCall(name: "ok"), CountlyAIToolCall(name: " ")]
        interaction.generationIndex = -1
        interaction.apiHostType = "cloud"
        interaction.endedAt = Date(timeIntervalSince1970: -5)

        let info = try XCTUnwrap(ai.recordInteraction(interaction))

        let segmentation = try at(byKey(try aiEvents(), Self.interaction), 0)
        assertSegmentation([
            "prompt_id": info.eventID,
            "parent_event_key": Self.interaction,
            "generation_index": 0,
            "model": "unknown",
            "provider": "unknown",
            "api_host_type": "unknown",
            "status": "unknown",
            "finish_reason": "not_reported",
            "usage_state": "not_reported",
            "cost_priced": "no_usage",
            "tools_requested": "ok",
            "tool_request_count": 1,
        ], withoutEnvelope(segmentation))
        XCTAssertEqual(CLYAIStatus.unknown, info.status)
        XCTAssertEqual(w700 + 3, code("w700"))
        XCTAssertEqual(w750 + 5, code("w750"))
    }

    /// Values of a type a property does not have, as Objective-C code can pass them, are left out and the rest is recorded.
    func test_valuesOfTheWrongType_areLeftOut() throws {
        startSDK(level: 2)
        let interaction = CountlyAIInteraction()
        let wrong: [String: Any] = [
            "modelRequested": 1, "provider": 2, "apiBaseURL": 3, "apiHostType": 4, "finishReason": 5, "error": 6, "usage": "many", "latencyMs": "slow",
            "endedAt": "yesterday", "runID": 7, "generationIndex": "first", "threadID": 8, "requestConfig": ["temperature": 1], "tools": "search",
            "textInput": 9, "providerMetadata": ["not", "a", "dictionary"],
        ]
        for (name, value) in wrong {
            interaction.setValue(value, forKey: name)
        }
        interaction.model = "gpt-4o"

        let info = try XCTUnwrap(ai.recordInteraction(interaction))
        let feedback = CountlyAIFeedback(promptID: "run-1", ratingLabel: "scorer")
        feedback.setValue("high", forKey: "score")
        ai.recordFeedback(feedback)

        let events = try aiEvents()
        XCTAssertTrue(isLowercaseUUID(info.runID))
        assertSegmentation([
            "prompt_id": info.eventID,
            "parent_event_key": Self.interaction,
            "generation_index": 0,
            "model": "gpt-4o",
            "provider": "openai",
            "api_host_type": "unknown",
            "status": "unknown",
            "finish_reason": "not_reported",
            "usage_state": "not_reported",
            "cost_priced": "no_usage",
        ], withoutEnvelope(try at(byKey(events, Self.interaction), 0)))
        assertSegmentation(["prompt_id": "run-1", "parent_event_key": "run", "rating": "scorer", "rating_kind": "other"], withoutEnvelope(try at(byKey(events, Self.feedback), 0)))
    }

    /// A part of a call that is not of its type, such as one taken from parsed JSON, is left out with a warning, as a wrong text is.
    func test_aPartOfTheWrongType_isLeftOutWithAWarning() throws {
        startSDK()
        let settings = CountlyAIRequestConfig()
        settings.setValue("yes", forKey: "stream")
        let parts: [(String, Any)] = [
            ("usage", ["input": 10]), ("tools", "search"), ("providerMetadata", ["not", "a", "dictionary"]), ("requestConfig", ["stream": true]), ("requestConfig", settings),
        ]
        for (name, value) in parts {
            let before = code("w700")
            let interaction = CountlyAIInteraction()
            interaction.setValue(value, forKey: name)

            XCTAssertNotNil(ai.recordInteraction(interaction), name)

            XCTAssertEqual(before + 1, code("w700"), name)
            let row = try XCTUnwrap(byKey(aiEvents(), Self.interaction).last)
            let expected = ["api_host_type", "cost_priced", "finish_reason", "generation_index", "model", "parent_event_key", "prompt_id", "provider", "status", "usage_state"]
            XCTAssertEqual(expected, withoutEnvelope(row).keys.sorted(), name)
        }
    }

    /// A boolean, which Objective-C passes as a number too, is no count, duration, position, setting, price or score.
    func test_aBoolean_isNotTakenForANumber() throws {
        let yes = NSNumber(value: true)
        let price = CountlyAIModelPrice()
        price.inputPerMillion = yes
        startSDK { $0.ai().setModelPrice(price, forModel: "my-model") }
        let settings = CountlyAIRequestConfig()
        settings.temperature = yes
        settings.stream = yes
        let interaction = CountlyAIInteraction()
        interaction.model = "my-model"
        interaction.usage = CountlyAIUsage(input: 10, output: 5)
        interaction.usage?.cacheRead = yes
        interaction.latencyMs = yes
        interaction.generationIndex = yes
        interaction.requestConfig = settings
        let rating = CountlyAIFeedback(promptID: "run-1", ratingLabel: "scorer")
        rating.score = yes

        let info = try XCTUnwrap(ai.recordInteraction(interaction))
        ai.recordFeedback(rating)

        XCTAssertEqual(0, info.generationIndex)
        let events = try aiEvents()
        assertSegmentation([
            "prompt_id": info.eventID,
            "parent_event_key": Self.interaction,
            "generation_index": 0,
            "model": "my-model",
            "provider": "unknown",
            "api_host_type": "unknown",
            "status": "unknown",
            "finish_reason": "not_reported",
            "usage_state": "reported",
            "usage_input": 10,
            "usage_input_fresh": 10,
            "usage_output": 5,
            "usage_total": 15,
            "cost_priced": "unpriced_model",
            "config_stream": true,
        ], withoutEnvelope(try at(byKey(events, Self.interaction), 0)))
        assertSegmentation(["prompt_id": "run-1", "parent_event_key": "run", "rating": "scorer", "rating_kind": "other"], withoutEnvelope(try at(byKey(events, Self.feedback), 0)))
    }

    /// Half of a character, which JSON can not hold, is replaced in every text of a call and a rating, also inside argument
    /// values and metadata, and loses nothing.
    func test_halfACharacter_isReplacedInEveryTextOfACall() throws {
        startSDK(level: 2)
        let half = TestUtils.halfCharacter
        let whole = "a\u{FFFD}b"
        let tool = CountlyAIToolCall(name: half)
        tool.callID = half
        tool.arguments = ["text": half, "nested": [half: [half]]]
        let interaction = CountlyAIInteraction()
        interaction.model = half
        interaction.runID = half
        interaction.threadID = half
        interaction.status = .error
        interaction.error = half
        interaction.textInput = half
        interaction.textOutput = NSString(format: " {\"text\": \"%@\"} ", half as NSString) as String
        interaction.providerMetadata = [half: [half]]
        interaction.tools = [tool]

        let info = try XCTUnwrap(ai.recordInteraction(interaction))
        let rating = CountlyAIFeedback(promptID: half, rating: .thumbsUp)
        rating.comment = half
        ai.recordFeedback(rating)

        let events = try sentEvents()
        XCTAssertEqual([Self.interaction, Self.toolUsed, Self.parameter, Self.parameter, Self.feedback], keys(events))
        let call = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual([whole, whole, whole, whole, whole], ["model", "run_id", "thread_id", "error", "text_input_preview"].map { call[$0] as? String })
        XCTAssertEqual("{\"text\": \"a\u{FFFD}b\"}", call["text_output_preview"] as? String)
        XCTAssertEqual([whole: [whole]] as NSDictionary, call["provider_metadata"] as? NSDictionary)
        XCTAssertEqual(info.eventID, call["event_id"] as? String)
        let used = try at(byKey(events, Self.toolUsed), 0)
        XCTAssertEqual([whole, whole], ["tool_name", "call_id"].map { used[$0] as? String })
        XCTAssertEqual(["{\"a\u{FFFD}b\":[\"a\u{FFFD}b\"]}", whole], byKey(events, Self.parameter).map { $0["param_value"] as? String })
        let rated = try at(byKey(events, Self.feedback), 0)
        XCTAssertEqual([whole, whole], ["prompt_id", "comment"].map { rated[$0] as? String })
    }

    /// Values out of range are left out with one log code each: a request setting that is not finite, a tool of a type that
    /// is not known, a tool status a tool can not have, an argument that can not be written as JSON.
    func test_valuesOutOfRange_areLeftOutWithOneWarningEach() throws {
        startSDK(level: 2)
        let w700 = code("w700")
        let w750 = code("w750")
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o"
        let request = CountlyAIRequestConfig()
        request.temperature = NSNumber(value: Double.infinity)
        interaction.requestConfig = request
        let tool = CountlyAIToolCall(name: "t")
        tool.type = CLYAIToolType(rawValue: 9)!
        tool.status = .incomplete
        tool.arguments = ["bad": NSObject(), "nan": Double.nan, "good": 1]
        interaction.tools = [tool]

        XCTAssertNotNil(ai.recordInteraction(interaction))

        let events = try aiEvents()
        XCTAssertTrue(only(try at(byKey(events, Self.interaction), 0), "config_").isEmpty)
        let row = try at(byKey(events, Self.toolUsed), 0)
        XCTAssertEqual("function_call", row["type"] as? String)
        XCTAssertEqual("unknown", row["status"] as? String)
        let params = byKey(events, Self.parameter)
        XCTAssertEqual(1, params.count)
        XCTAssertEqual("good", params.first?["param_name"] as? String)
        XCTAssertEqual("1", params.first?["param_value"] as? String)
        XCTAssertEqual(w700 + 2, code("w700"))
        XCTAssertEqual(w750 + 1, code("w750"))
    }

    /// Invalid options keep their defaults and are reported when the SDK starts; changing the config afterwards changes
    /// nothing, and the options of another config are not shared.
    func test_invalidOptions_keepTheirDefaultsAndWarnAtStart() throws {
        let other = CountlyConfig()
        other.ai().setObservabilityLevel(2)
        other.ai().setEnvironment("staging")
        var started: CountlyConfig?
        startSDK { config in
            config.ai().setObservabilityLevel(3)
            config.ai().setObservabilityLevel(-1)
            config.ai().setTextPreviewLength(0)
            config.ai().setParamValueLength(9000)
            config.ai().setEnvironment("")
            config.ai().setTags(["ok", ""])
            let price = CountlyAIModelPrice()
            price.inputPerMillion = 1
            config.ai().setModelPrice(price, forModel: "")
            config.ai().setModelPrice(CountlyAIModelPrice(), forModel: "m")
            let negative = CountlyAIModelPrice()
            negative.inputPerMillion = -1
            config.ai().setModelPrice(negative, forModel: "m")
            config.ai().perform(#selector(CountlyAIConfig.setRunIDProvider(_:)), with: nil)
            config.ai().perform(#selector(CountlyAIConfig.setPromptCallback(_:)), with: nil)
            started = config
        }
        let module = try XCTUnwrap(CountlyAIInternal.sharedInstance())
        started?.ai().setObservabilityLevel(1)

        XCTAssertEqual(0, module.level)
        XCTAssertEqual(200, module.previewLength)
        XCTAssertEqual(8192, module.paramLength)
        XCTAssertEqual("production", module.environment)
        XCTAssertEqual(["ok"], module.tags)
        XCTAssertTrue(module.prices.isEmpty)
        XCTAssertEqual(11, code("w121"))
    }

    /// A prompt, an answer or an argument that looks like JSON without being any never loses its call.
    func test_textThatIsBrokenJSON_neverLosesItsCall() throws {
        startSDK(level: 2) { $0.ai().setTextPreviewLength(10) }
        let texts = [
            String(repeating: "[", count: 100_000),
            String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000),
            "[" + String(repeating: "7", count: 300_000) + "]",
            "{\"a\": \"[[[\"" + String(repeating: ", \"b\": {", count: 50_000),
        ]
        for text in texts {
            let interaction = CountlyAIInteraction()
            interaction.model = "gpt-4o"
            interaction.textInput = text
            interaction.textOutput = text
            let tool = CountlyAIToolCall(name: "search")
            tool.arguments = ["q": text]
            interaction.tools = [tool]
            XCTAssertNotNil(ai.recordInteraction(interaction))
        }

        let events = try sentEvents()
        let rows = byKey(events, Self.interaction)
        let previews = texts.map { String($0.prefix(9)) + Self.marker }
        XCTAssertEqual(previews, rows.map { $0["text_input_preview"] as? String })
        XCTAssertEqual(previews, rows.map { $0["text_output_preview"] as? String })
        XCTAssertEqual(texts.map { $0.count }, byKey(events, Self.parameter).map { $0["param_value_length"] as? Int })
    }

    /// Two counts can each be a number while their sum or their cost is none: the call is recorded with the counts, without that
    /// sum and without a price.
    func test_aSumOrACostThatNoNumberCanHold_isLeftOut() throws {
        startSDK()
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o"
        let usage = CountlyAIUsage()
        usage.input = 1.7e308
        usage.output = 1.7e308
        interaction.usage = usage

        let info = try XCTUnwrap(ai.recordInteraction(interaction))

        let events = try sentEvents()
        XCTAssertEqual([Self.interaction], keys(events))
        assertSegmentation([
            "prompt_id": info.eventID,
            "parent_event_key": Self.interaction,
            "generation_index": 0,
            "model": "gpt-4o",
            "provider": "openai",
            "api_host_type": "unknown",
            "status": "unknown",
            "finish_reason": "not_reported",
            "usage_state": "reported",
            "usage_input": 1.7e308,
            "usage_input_fresh": 1.7e308,
            "usage_output": 1.7e308,
            "cost_priced": "unpriced_model",
        ], withoutEnvelope(try at(byKey(events, Self.interaction), 0)))
    }

    /// Metadata and arguments nested deeper than 100 levels and an index no integer holds are left out, and the call is still sent.
    func test_valuesTooDeepOrTooLargeForJSON_doNotLoseTheCall() throws {
        startSDK(level: 2)
        let w206 = code("w206")
        let w750 = code("w750")
        let nested = { (levels: Int) -> [Any] in (1..<levels).reduce([]) { value, _ in [value] } }
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o"
        interaction.generationIndex = 1e300
        interaction.providerMetadata = ["whole": nested(100), "deep": nested(101), "deeper": nested(3000)]
        let tool = CountlyAIToolCall(name: "search")
        tool.arguments = ["deep": nested(3000), "q": "x"]
        interaction.tools = [tool]

        let info = try XCTUnwrap(ai.recordInteraction(interaction))

        let events = try sentEvents()
        let row = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual(info.eventID, row["event_id"] as? String)
        XCTAssertEqual(["whole"], (row["provider_metadata"] as? [String: Any])?.keys.sorted())
        XCTAssertEqual(0, row["generation_index"] as? Int)
        XCTAssertEqual(0, info.generationIndex)
        XCTAssertEqual(["q"], byKey(events, Self.parameter).map { $0["param_name"] as? String })
        XCTAssertEqual(w206 + 2, code("w206"))
        XCTAssertEqual(w750 + 1, code("w750"))
    }

    /// While the server turns tracking off nothing is recorded, with one log code for each call.
    func test_serverTrackingOff_recordsNothing() throws {
        startSDK(level: 1) { config in
            config.sdkBehaviorSettings = ServerConfigBuilder().tracking(false).build()
        }
        let w505 = code("w505")

        XCTAssertNil(ai.recordInteraction(sampleInteraction()))
        ai.recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: "fetch")]))

        XCTAssertEqual(0, try queuedEvents().count)
        XCTAssertEqual(w505 + 2, code("w505"))
    }
}
