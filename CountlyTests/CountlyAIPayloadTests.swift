//
//  CountlyAIPayloadTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// An object that can not be copied, as an app can pass by mistake.
private final class UncopyableArguments {}

/// AI observability: arguments, metadata, texts and sums that are hard to copy, to cut or to write as JSON never lose
/// the call.
class CountlyAIPayloadTests: CountlyAITestCase {
    /// Provider metadata is taken as it is when the call is recorded: a later change of a nested value by the app does
    /// not reach the event, and does not make the queue drop it.
    func test_providerMetadata_isNotSharedWithTheApp() throws {
        startSDK()
        let parts = NSMutableArray(array: ["a"])
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o"
        interaction.providerMetadata = ["usage": ["parts": parts] as NSDictionary]

        XCTAssertNotNil(ai().recordInteraction(interaction))
        parts.add("later")
        parts.add(NSObject())

        let row = try at(byKey(try aiEvents(), Self.interaction), 0)
        XCTAssertEqual(["usage": ["parts": ["a"]]] as NSDictionary, row["provider_metadata"] as? NSDictionary)
    }

    /// Provider metadata has the limits of a segmentation at every depth: names and texts are cut to them.
    func test_providerMetadata_namesAndTextsAreCut() throws {
        startSDK { config in
            config.sdkInternalLimits().setMaxKeyLength(4)
            config.sdkInternalLimits().setMaxValueSize(6)
            config.ai().setEnvironment("test")
        }
        let w201 = code("w201")
        let w202 = code("w202")
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o"
        interaction.providerMetadata = [
            "short": "whole", "text": "longer than six", "list": ["first text", 7, ["nested": "second text"]],
            "map": ["inner": ["deepest": "third text"]]
        ]

        XCTAssertNotNil(ai().recordInteraction(interaction))

        let row = try at(byKey(try sentEvents(), Self.interaction), 0)
        let expected: [String: Any] = [
            "shor": "whole", "text": "longer", "list": ["first ", 7, ["nest": "second"]],
            "map": ["inne": ["deep": "third "]]
        ]
        XCTAssertEqual(expected as NSDictionary, row["provider_metadata"] as? NSDictionary)
        XCTAssertEqual(w201 + 4, code("w201"))
        XCTAssertEqual(w202 + 4, code("w202"))
    }

    /// Provider metadata holds no more values than a segmentation, nested ones included. A list that is too long is
    /// left out whole and takes no place from the values beside it.
    func test_providerMetadata_aListThatIsTooLong_isLeftOut() throws {
        startSDK()
        let w203 = code("w203")
        let interaction = CountlyAIInteraction()
        interaction.provider = "OpenAI.Local"
        interaction.providerMetadata = [
            "openai": ["logprobs": Array(repeating: 0.5, count: 100_000), "service_tier": "default"],
            "region": "eu"
        ]

        XCTAssertNotNil(ai().recordInteraction(interaction))

        let row = try at(byKey(try sentEvents(), Self.interaction), 0)
        let expected: [String: Any] = [
            "openai": ["service_tier": "default"], "region": "eu", "provider_id": "OpenAI.Local"
        ]
        XCTAssertEqual(expected as NSDictionary, row["provider_metadata"] as? NSDictionary)
        XCTAssertEqual(w203 + 1, code("w203"))
    }

    /// Each value of the provider metadata takes one of the places a segmentation has, a list or dictionary one more
    /// than its content. The places go to the entries in the order of their names, and one warning tells that some are
    /// left out.
    func test_providerMetadata_takesThePlacesInTheOrderOfTheNames() throws {
        let given: [String: Any] = ["a": 1, "b": [1, [2]], "c": ["x": 1, "y": 2], "d": NSNull()]
        let expected: [Int: [String: Any]] = [
            1: ["a": 1],
            4: ["a": 1, "c": ["x": 1, "y": 2]],
            5: ["a": 1, "b": [1, [2]]],
            6: ["a": 1, "b": [1, [2]], "c": [String: Any]()],
            7: ["a": 1, "b": [1, [2]], "c": ["x": 1]],
            8: ["a": 1, "b": [1, [2]], "c": ["x": 1, "y": 2]],
            9: given
        ]
        for (places, metadata) in expected {
            startSDK { $0.sdkInternalLimits().setMaxSegmentationValues(UInt(places)) }
            let w203 = code("w203")
            let interaction = CountlyAIInteraction()
            interaction.providerMetadata = given
            XCTAssertNotNil(ai().recordInteraction(interaction))
            XCTAssertEqual(places < 9 ? w203 + 1 : w203, code("w203"), "\(places) places")

            let row = try at(byKey(try aiEvents(), Self.interaction), 0)
            XCTAssertEqual(metadata as NSDictionary, row["provider_metadata"] as? NSDictionary, "\(places) places")
            Countly.sharedInstance().halt(true)
        }
    }

    /// Arguments that can not be copied do not stop the app: the tool call is recorded without an argument event.
    func test_toolArguments_thatCanNotBeCopied_areLeftOut() throws {
        startSDK(level: 2)
        let object = CountlyAIToolCall(name: "object")
        object.arguments = NSObject()
        let swift = CountlyAIToolCall(name: "swift")
        swift.arguments = UncopyableArguments()

        ai().recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [object, swift]))

        XCTAssertEqual([Self.toolUsed, Self.toolUsed], keys(try aiEvents()))
    }

    /// The null of parsed JSON in place of the arguments says that there are none, as an empty text does. As the value
    /// of an argument it is sent.
    func test_nullInPlaceOfTheArguments_isNoArgument() throws {
        startSDK(level: 2)
        let given: [Any] = [NSNull(), "", ["q": NSNull()]]
        let interaction = CountlyAIInteraction()
        interaction.tools = given.map { arguments -> CountlyAIToolCall in
            let tool = CountlyAIToolCall(name: "search")
            tool.arguments = arguments
            return tool
        }

        ai().recordInteraction(interaction)

        let events = try sentEvents()
        XCTAssertEqual([Self.interaction, Self.toolUsed, Self.toolUsed, Self.toolUsed, Self.parameter], keys(events))
        XCTAssertEqual(["q"], byKey(events, Self.parameter).map { $0["param_name"] as? String })
        XCTAssertEqual(["null"], byKey(events, Self.parameter).map { $0["param_value"] as? String })
    }

    /// A tool call sends at most as many arguments as a segmentation has values, the first ones by name, with one log
    /// code for each tool call that had more: the model picks the arguments, so it would pick the number of events
    /// otherwise.
    func test_aToolCall_sendsNoMoreArgumentsThanASegmentationHolds() throws {
        startSDK(level: 2)
        let w203 = code("w203")
        let names = (0..<150).map { String(format: "a%03d", $0) }
        let wide = CountlyAIToolCall(name: "wide")
        wide.arguments = Dictionary(uniqueKeysWithValues: names.map { ($0, 1) })
        let next = CountlyAIToolCall(name: "next")
        next.arguments = ["q": "x"]

        ai().recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [wide, wide, next]))

        XCTAssertEqual(
            names.prefix(100) + names.prefix(100) + ["q"],
            byKey(try aiEvents(), Self.parameter).map { $0["param_name"] as? String ?? "" })
        XCTAssertEqual(w203 + 2, code("w203"))
    }

    /// Half of a character, which JSON can not hold, is replaced in every text of a call and a rating, also inside
    /// argument values and metadata, and loses nothing.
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

        let info = try XCTUnwrap(ai().recordInteraction(interaction))
        let rating = CountlyAIFeedback(promptID: half, rating: .thumbsUp)
        rating.comment = half
        ai().recordFeedback(rating)

        let events = try sentEvents()
        XCTAssertEqual([Self.interaction, Self.toolUsed, Self.parameter, Self.parameter, Self.feedback], keys(events))
        let call = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual(
            [whole, whole, whole, whole, whole],
            ["model", "run_id", "thread_id", "error", "text_input_preview"].map { call[$0] as? String })
        XCTAssertEqual("{\"text\": \"a\u{FFFD}b\"}", call["text_output_preview"] as? String)
        XCTAssertEqual([whole: [whole]] as NSDictionary, call["provider_metadata"] as? NSDictionary)
        XCTAssertEqual(info.eventID, call["event_id"] as? String)
        let used = try at(byKey(events, Self.toolUsed), 0)
        XCTAssertEqual([whole, whole], ["tool_name", "call_id"].map { used[$0] as? String })
        XCTAssertEqual(
            ["{\"a\u{FFFD}b\":[\"a\u{FFFD}b\"]}", whole],
            byKey(events, Self.parameter).map { $0["param_value"] as? String })
        let rated = try at(byKey(events, Self.feedback), 0)
        XCTAssertEqual([whole, whole], ["prompt_id", "comment"].map { rated[$0] as? String })
    }

    /// A prompt, an answer or an argument that looks like JSON without being any never loses its call.
    func test_textThatIsBrokenJSON_neverLosesItsCall() throws {
        startSDK(level: 2) { $0.ai().setTextPreviewLength(10) }
        let texts = [
            String(repeating: "[", count: 100_000),
            String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000),
            "[" + String(repeating: "7", count: 300_000) + "]",
            "{\"a\": \"[[[\"" + String(repeating: ", \"b\": {", count: 50_000)
        ]
        for text in texts {
            let interaction = CountlyAIInteraction()
            interaction.model = "gpt-4o"
            interaction.textInput = text
            interaction.textOutput = text
            let tool = CountlyAIToolCall(name: "search")
            tool.arguments = ["q": text]
            interaction.tools = [tool]
            XCTAssertNotNil(ai().recordInteraction(interaction))
        }

        let events = try sentEvents()
        let rows = byKey(events, Self.interaction)
        let previews = texts.map { String($0.prefix(9)) + Self.marker }
        XCTAssertEqual(previews, rows.map { $0["text_input_preview"] as? String })
        XCTAssertEqual(previews, rows.map { $0["text_output_preview"] as? String })
        XCTAssertEqual(texts.map { $0.count }, byKey(events, Self.parameter).map { $0["param_value_length"] as? Int })
    }

    /// Two counts can each be a number while their sum or their cost is none: the call is recorded with the counts,
    /// without that sum and without a price.
    func test_aSumOrACostThatNoNumberCanHold_isLeftOut() throws {
        startSDK()
        let interaction = CountlyAIInteraction()
        interaction.model = "gpt-4o"
        let usage = CountlyAIUsage()
        usage.input = 1.7e308
        usage.output = 1.7e308
        interaction.usage = usage

        let info = try XCTUnwrap(ai().recordInteraction(interaction))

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
            "cost_priced": "unpriced_model"
        ], withoutEnvelope(try at(byKey(events, Self.interaction), 0)))
    }

    /// Metadata and arguments nested deeper than 100 levels and an index no integer holds are left out, and the call is
    /// still sent.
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

        let info = try XCTUnwrap(ai().recordInteraction(interaction))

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
}
