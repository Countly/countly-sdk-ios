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

/// AI observability: the AI events a model call, its tool calls and its run become, field for field, at each observability
/// level. Ports of the AI tests of the other Countly SDKs.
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
}
