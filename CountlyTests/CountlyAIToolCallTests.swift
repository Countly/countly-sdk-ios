//
//  CountlyAIToolCallTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// AI observability: the events of the tool calls of a model call or of a run, and the arguments and texts that the
/// observability level adds to them. Ports of the AI tests of the other Countly SDKs.
class CountlyAIToolCallTests: CountlyAITestCase {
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

        let info = try XCTUnwrap(ai().recordInteraction(interaction))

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
        assertSegmentation(
            [
                "prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "search_orders",
                "call_id": "call_7Qx2", "type": "function_call", "status": "success", "latency": 95
            ], withoutEnvelope(try at(rows, 0)))
        assertSegmentation(
            [
                "prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "refund",
                "type": "mcp_tool_call", "status": "unknown"
            ], withoutEnvelope(try at(rows, 1)))
        assertSegmentation(
            [
                "prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "search_orders",
                "call_id": "call_8", "type": "function_call", "status": "unknown"
            ], withoutEnvelope(try at(rows, 2)))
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

        XCTAssertNotNil(ai().recordInteraction(interaction))

        let events = try aiEvents()
        let rows = byKey(events, Self.toolUsed)
        XCTAssertEqual(["call_A", "call_B"], rows.map { $0["call_id"] as? String })
        XCTAssertEqual(["success", "error"], rows.map { $0["status"] as? String })
        XCTAssertEqual([nil, "not found"], rows.map { $0["error"] as? String })
        let params = byKey(events, Self.parameter)
        XCTAssertEqual(["call_A", "call_B"], params.map { $0["call_id"] as? String })
        XCTAssertEqual(["A", "B"], params.map { $0["param_value"] as? String })
    }

    /// Observability level 2 adds one event for each argument value, and the text previews, each cut to its cap with
    /// the marker inside it.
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

        let info = try XCTUnwrap(ai().recordInteraction(interaction))

        let events = try aiEvents()
        XCTAssertEqual(
            [Self.interaction, Self.toolUsed, Self.toolUsed, Self.parameter, Self.parameter, Self.parameter],
            keys(events))
        assertSegmentation([
            "text_input_preview": "Where is my" + Self.marker,
            "text_input_preview_state": "truncated",
            "text_output_preview": "It ships to" + Self.marker,
            "text_output_preview_state": "truncated",
            "text_reasoning_preview": "Look it up",
            "text_reasoning_preview_state": "complete"
        ], only(try at(byKey(events, Self.interaction), 0), "text_"))
        let params = byKey(events, Self.parameter)
        assertSegmentation(
            [
                "prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "search_orders",
                "call_id": "c1", "param_name": "customer_id", "param_value": "C-1042", "param_value_state": "complete"
            ], withoutEnvelope(try at(params, 0)))
        assertSegmentation([
            "prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "search_orders",
            "call_id": "c1", "param_name": "filters", "param_value": "{\"open\"" + Self.marker,
            "param_value_state": "truncated", "param_value_length": 13
        ], withoutEnvelope(try at(params, 1)))
        assertSegmentation(
            [
                "prompt_id": info.eventID, "parent_event_key": Self.interaction, "tool_name": "lookup",
                "param_name": "input", "param_value": "plain-i" + Self.marker, "param_value_state": "truncated",
                "param_value_length": 11
            ], withoutEnvelope(try at(params, 2)))
    }

    /// Levels 0 and 1 send no prompt or answer text and no argument values.
    func test_levels0And1_sendNoText() throws {
        for level in 0...1 {
            startSDK(level: level)
            let interaction = sampleInteraction()
            interaction.textInput = "secret prompt"
            interaction.textOutput = "secret answer"
            XCTAssertNotNil(ai().recordInteraction(interaction))

            let events = try aiEvents()
            XCTAssertFalse(keys(events).contains(Self.parameter))
            XCTAssertEqual(level == 0 ? 1 : 2, events.count)
            XCTAssertTrue(only(try at(byKey(events, Self.interaction), 0), "text_").isEmpty)
            Countly.sharedInstance().halt(true)
        }
    }

    /// The tool calls of a run without a model call point at the run; observability level 0 records none.
    func test_toolCallsOfARunWithoutAModelCall_pointAtTheRun() throws {
        startSDK()
        ai().recordToolCalls(CountlyAIToolRun(runID: "run-9", tools: [CountlyAIToolCall(name: "fetch")]))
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
        ai().recordToolCalls(run)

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
            "trace_id": "tr"
        ], withoutEnvelope(row))
    }

    /// The error text of a tool can quote its arguments, so it is sent only at level 2, like them; the error of a model
    /// call is sent at every level.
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

            XCTAssertNotNil(ai().recordInteraction(interaction))
            ai().recordToolCalls(CountlyAIToolRun(runID: "run-9", tools: [failed]))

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
