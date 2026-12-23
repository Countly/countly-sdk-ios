//
//  CountlyAIInvalidInputTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// AI observability: calls, values and options the SDK can not use are left out with a warning, and the rest is
/// recorded.
class CountlyAIInvalidInputTests: CountlyAITestCase {
    /// Calls that miss what they need are ignored with one log code each.
    func test_invalidCalls_areIgnoredWithAWarning() throws {
        startSDK(level: 1)
        let w700 = code("w700")
        let module = try XCTUnwrap(CountlyAIInternal.sharedInstance())

        XCTAssertNil(module.recordInteraction(nil, method: "recordInteraction", timer: nil))
        module.recordToolCalls(nil, method: "recordToolCalls")
        ai().recordToolCalls(CountlyAIToolRun(runID: "", tools: [CountlyAIToolCall(name: "x")]))
        ai().recordToolCalls(CountlyAIToolRun(runID: " ", tools: [CountlyAIToolCall(name: "x")]))
        ai().recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: []))
        ai().recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: " ")]))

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

        let info = try XCTUnwrap(ai().recordInteraction(interaction))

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
            "tool_request_count": 1
        ], withoutEnvelope(segmentation))
        XCTAssertEqual(CLYAIStatus.unknown, info.status)
        XCTAssertEqual(w700 + 3, code("w700"))
        XCTAssertEqual(w750 + 5, code("w750"))
    }

    /// Values of a type a property does not have, as Objective-C code can pass them, are left out and the rest is
    /// recorded.
    func test_valuesOfTheWrongType_areLeftOut() throws {
        startSDK(level: 2)
        let interaction = CountlyAIInteraction()
        let wrong: [String: Any] = [
            "modelRequested": 1, "provider": 2, "apiBaseURL": 3, "apiHostType": 4, "finishReason": 5, "error": 6,
            "usage": "many", "latencyMs": "slow",
            "endedAt": "yesterday", "runID": 7, "generationIndex": "first", "threadID": 8,
            "requestConfig": ["temperature": 1], "tools": "search",
            "textInput": 9, "providerMetadata": ["not", "a", "dictionary"]
        ]
        for (name, value) in wrong {
            interaction.setValue(value, forKey: name)
        }
        interaction.model = "gpt-4o"

        let info = try XCTUnwrap(ai().recordInteraction(interaction))
        let feedback = CountlyAIFeedback(promptID: "run-1", ratingLabel: "scorer")
        feedback.setValue("high", forKey: "score")
        ai().recordFeedback(feedback)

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
            "cost_priced": "no_usage"
        ], withoutEnvelope(try at(byKey(events, Self.interaction), 0)))
        assertSegmentation(
            ["prompt_id": "run-1", "parent_event_key": "run", "rating": "scorer", "rating_kind": "other"],
            withoutEnvelope(try at(byKey(events, Self.feedback), 0)))
    }

    /// A part of a call that is not of its type, such as one taken from parsed JSON, is left out with a warning, as a
    /// wrong text is.
    func test_aPartOfTheWrongType_isLeftOutWithAWarning() throws {
        startSDK()
        let settings = CountlyAIRequestConfig()
        settings.setValue("yes", forKey: "stream")
        let parts: [(String, Any)] = [
            ("usage", ["input": 10]), ("tools", "search"), ("providerMetadata", ["not", "a", "dictionary"]),
            ("requestConfig", ["stream": true]), ("requestConfig", settings)
        ]
        for (name, value) in parts {
            let before = code("w700")
            let interaction = CountlyAIInteraction()
            interaction.setValue(value, forKey: name)

            XCTAssertNotNil(ai().recordInteraction(interaction), name)

            XCTAssertEqual(before + 1, code("w700"), name)
            let row = try XCTUnwrap(byKey(aiEvents(), Self.interaction).last)
            let expected = [
                "api_host_type", "cost_priced", "finish_reason", "generation_index", "model", "parent_event_key",
                "prompt_id", "provider", "status", "usage_state"
            ]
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

        let info = try XCTUnwrap(ai().recordInteraction(interaction))
        ai().recordFeedback(rating)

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
            "config_stream": true
        ], withoutEnvelope(try at(byKey(events, Self.interaction), 0)))
        assertSegmentation(
            ["prompt_id": "run-1", "parent_event_key": "run", "rating": "scorer", "rating_kind": "other"],
            withoutEnvelope(try at(byKey(events, Self.feedback), 0)))
    }

    /// Values out of range are left out with one log code each: a request setting that is not finite, a tool of a type
    /// that is not known, a tool status a tool can not have, an argument that can not be written as JSON.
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

        XCTAssertNotNil(ai().recordInteraction(interaction))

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
}
