//
//  CountlyAIValuesTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// The value rules of AI observability: names, endpoint kinds, cut text, previews, argument text, token parts and cost. Ports
/// of the value tests of the other Countly SDKs, so that every SDK sends the same values for the same call.
class CountlyAIValuesTests: XCTestCase {
    private let marker = "\u{2026}"

    /// Finish reasons map to the table ignoring case and hyphens; an unknown one maps to "other" and keeps the raw value.
    func test_finishReasons_mapToTheTableIgnoringCaseAndHyphens() {
        let cases: [(String?, String, String?)] = [
            ("stop", "stop", nil), ("end_turn", "stop", nil), ("stop_sequence", "stop", nil), ("COMPLETE", "stop", nil),
            ("STOP", "stop", nil), ("length", "length", nil), ("MAX_TOKENS", "length", nil), ("tool_calls", "tool_calls", nil),
            ("tool-calls", "tool_calls", nil), ("tool_use", "tool_calls", nil), ("function_call", "tool_calls", nil),
            ("TOOL_CALL", "tool_calls", nil), ("content-filter", "content_filter", nil), ("SAFETY", "content_filter", nil),
            ("RECITATION", "content_filter", nil), ("BLOCKLIST", "content_filter", nil), ("PROHIBITED_CONTENT", "content_filter", nil),
            ("SPII", "content_filter", nil), ("ERROR", "error", nil), ("MALFORMED_FUNCTION_CALL", "error", nil),
            ("FINISH_REASON_UNSPECIFIED", "other", "FINISH_REASON_UNSPECIFIED"), ("pause_turn", "other", "pause_turn"),
            (nil, "not_reported", nil), ("", "not_reported", nil),
        ]
        for (raw, expected, expectedRaw) in cases {
            var rawReason: NSString?
            XCTAssertEqual(expected, CountlyAIUtils.normalizedFinishReason(raw, rawReason: &rawReason), String(describing: raw))
            XCTAssertEqual(expectedRaw, rawReason as String?, String(describing: raw))
        }
    }

    /// Provider IDs are reduced to their lower case root.
    func test_providerIDs_areReducedToTheirLowerCaseRoot() {
        let cases: [(String?, String?)] = [("openai.responses", "openai"), ("OpenAI/chat", "openai"), (" anthropic ", "anthropic"), ("google.generative-ai", "google"), ("", nil), (nil, nil)]
        for (provider, expected) in cases {
            XCTAssertEqual(expected, CountlyAIUtils.normalizedProvider(provider), String(describing: provider))
        }
    }

    /// The vendor is read from the start of the model name.
    func test_theVendor_isReadFromTheModelName() {
        let cases: [(String?, String?)] = [
            ("gpt-4o-mini", "openai"), ("o3-mini", "openai"), ("openai/gpt-4.1", "openai"), ("text-embedding-3-small", "openai"),
            ("claude-sonnet-4-5", "anthropic"), ("us.anthropic.claude-3-5-sonnet-20240620-v1:0", "anthropic"),
            ("models/gemini-2.5-flash", "google"), ("command-r-plus", "cohere"), ("mistral-large-latest", "mistral"),
            ("Meta-Llama-3.1-8B-Instruct", "meta"), ("deepseek-chat", "deepseek"), ("grok-3", "xai"), ("qwen2.5-72b", "alibaba"),
            ("my-fine-tune", nil), (nil, nil),
        ]
        for (model, expected) in cases {
            XCTAssertEqual(expected, CountlyAIUtils.provider(fromModel: model), String(describing: model))
        }
    }

    /// The kind of endpoint and its host are read from the base URL.
    func test_theEndpointKindAndHost_areReadFromTheBaseURL() {
        let cases: [(String?, String, String?)] = [
            ("https://api.openai.com/v1", "vendor_direct", "api.openai.com"),
            ("https://api.anthropic.com", "vendor_direct", "api.anthropic.com"),
            ("https://us-central1-aiplatform.googleapis.com/v1", "vendor_direct", "us-central1-aiplatform.googleapis.com"),
            ("https://bedrock-runtime.us-east-1.amazonaws.com", "vendor_direct", "bedrock-runtime.us-east-1.amazonaws.com"),
            ("https://runtime.sagemaker.eu-west-1.amazonaws.com", "vendor_direct", "runtime.sagemaker.eu-west-1.amazonaws.com"),
            ("https://proxy.eu-west-1.amazonaws.com", "gateway", "proxy.eu-west-1.amazonaws.com"),
            ("https://my-res.openai.azure.com/openai", "azure_openai", "my-res.openai.azure.com"),
            ("https://x.cognitiveservices.azure.com", "azure_openai", "x.cognitiveservices.azure.com"),
            ("https://user:secret@ai-gateway.example.com:8443/v1?key=abc", "gateway", "ai-gateway.example.com"),
            ("http://localhost:11434/v1", "local_infra", "localhost"),
            ("localhost:11434/v1", "local_infra", "localhost"),
            ("api.openai.com/v1", "vendor_direct", "api.openai.com"),
            ("http://ollama.local", "local_infra", "ollama.local"),
            ("http://models.internal/v1", "local_infra", "models.internal"),
            ("http://10.1.2.3:8000", "local_infra", "10.1.2.3"),
            ("http://172.20.0.5", "local_infra", "172.20.0.5"),
            ("http://172.32.0.5", "gateway", "172.32.0.5"),
            ("http://192.168.0.7:8000", "local_infra", "192.168.0.7"),
            ("http://169.254.1.1", "local_infra", "169.254.1.1"),
            ("http://127.0.0.1:1234", "local_infra", "127.0.0.1"),
            ("http://[::1]:8000", "local_infra", "::1"),
            ("http://[fd12:3456::1]/v1", "local_infra", "fd12:3456::1"),
            ("http://[fe80::1]/v1", "local_infra", "fe80::1"),
            ("HTTPS://API.OPENAI.COM/v1", "vendor_direct", "api.openai.com"),
            ("http://[broken", "unknown", nil),
            (nil, "unknown", nil),
            ("", "unknown", nil),
        ]
        for (url, expected, expectedHost) in cases {
            var host: NSString?
            XCTAssertEqual(expected, CountlyAIUtils.apiHostType(ofBaseURL: url, host: &host), String(describing: url))
            XCTAssertEqual(expectedHost, host as String?, String(describing: url))
        }
    }

    /// Text is cut with the marker inside the cap, by characters, never inside a character made of two UTF-16 units.
    func test_text_isCutWithAMarkerInsideTheCap() {
        assertCut("hello", false, CountlyAIUtils.cutText("hello", cap: 5))
        assertCut("hell" + marker, true, CountlyAIUtils.cutText("hello!", cap: 5))
        assertCut(marker, true, CountlyAIUtils.cutText("hello", cap: 1))
        assertCut("ab\u{1F600}" + marker, true, CountlyAIUtils.cutText("ab\u{1F600}cd", cap: 4))
        assertCut("", false, CountlyAIUtils.cutText("", cap: 3))
        XCTAssertEqual(5, CountlyAIUtils.length(ofText: "ab\u{1F600}cd"))
    }

    /// A preview keeps a plain text as it is and a JSON text trimmed while it fits.
    func test_previews_keepPlainTextAndTrimJSON() {
        assertCut("  plain text  ", false, CountlyAIUtils.preview(of: "  plain text  ", cap: 200))
        XCTAssertNil(CountlyAIUtils.preview(of: nil, cap: 200))
        XCTAssertNil(CountlyAIUtils.preview(of: "", cap: 200))
        assertCut("{\"a\": [1, 2]}", false, CountlyAIUtils.preview(of: " {\"a\": [1, 2]} ", cap: 20))
        assertCut("{\"a\": \"" + marker, true, CountlyAIUtils.preview(of: "{\"a\": \"long value\"}", cap: 8))
        assertCut(" {not json ", false, CountlyAIUtils.preview(of: " {not json ", cap: 20))
        assertCut(" [1] x ", false, CountlyAIUtils.preview(of: " [1] x ", cap: 20))
    }

    /// A preview reads a text as JSON up to 100 levels and numbers of 100 digits; beyond that it is plain text, which is not
    /// trimmed. Brackets and digits inside the texts of the JSON do not count.
    func test_previews_readJSONUpTo100LevelsAndNumbersOf100Digits() {
        let cases: [(String, Bool)] = [
            (String(repeating: "[", count: 100) + String(repeating: "]", count: 100), true),
            (String(repeating: "[", count: 101) + String(repeating: "]", count: 101), false),
            (String(repeating: "{\"a\":", count: 101) + "1" + String(repeating: "}", count: 101), false),
            ("[" + String(repeating: "\"[{\",", count: 500) + "1]", true),
            ("[" + String(repeating: "\"\\\"[[\",", count: 500) + "1]", true),
            ("[" + String(repeating: "\"\\\\\",[],", count: 500) + "1]", true),
            ("[" + String(repeating: "[],", count: 500) + "1]", true),
            ("[" + String(repeating: "7", count: 100) + "]", true),
            ("[" + String(repeating: "7", count: 101) + "]", false),
            ("[-0." + String(repeating: "7", count: 100) + "]", false),
            ("[" + String(repeating: "7", count: 60) + "," + String(repeating: "7", count: 60) + "]", true),
            ("[\"" + String(repeating: "7", count: 5000) + "\"]", true),
            (String(repeating: "[", count: 100_000), false),
        ]
        for (index, (text, isJSON)) in cases.enumerated() {
            XCTAssertEqual(isJSON ? text : " \(text) ", CountlyAIUtils.preview(of: " \(text) ", cap: 200_000)?.text, "case \(index)")
        }
    }

    /// Tool argument values are sent as text: a string as it is, any other value as JSON, nothing for a value JSON can not
    /// hold.
    func test_toolArgumentValues_areSentAsJSONText() {
        XCTAssertEqual("C-1042", CountlyAIUtils.paramText(of: "C-1042"))
        XCTAssertEqual("42", CountlyAIUtils.paramText(of: 42))
        XCTAssertEqual("1.5", CountlyAIUtils.paramText(of: 1.5))
        XCTAssertEqual("true", CountlyAIUtils.paramText(of: true))
        XCTAssertEqual("null", CountlyAIUtils.paramText(of: nil))
        XCTAssertEqual("null", CountlyAIUtils.paramText(of: NSNull()))
        XCTAssertEqual("{\"b\":[1,\"x\"]}", CountlyAIUtils.paramText(of: ["b": [1, "x"]]))
        XCTAssertEqual("\u{e7}ok", CountlyAIUtils.paramText(of: "\u{e7}ok"))
        XCTAssertEqual("{\"name\":\"\u{e7}ok\"}", CountlyAIUtils.paramText(of: ["name": "\u{e7}ok"]))
        XCTAssertEqual("{\"url\":\"https://x.example/a\"}", CountlyAIUtils.paramText(of: ["url": "https://x.example/a"]))
        XCTAssertEqual("{\"a\":1,\"b\":2}", CountlyAIUtils.paramText(of: ["b": 2, "a": 1]))
        XCTAssertNil(CountlyAIUtils.paramText(of: NSObject()))
        XCTAssertNil(CountlyAIUtils.paramText(of: Double.nan))
        XCTAssertNil(CountlyAIUtils.paramText(of: ["n": Double.nan]))
    }

    /// A fractional number of an argument is written with the fewest digits that read back as the same number, also inside a
    /// dictionary or an array, and a number too small for a decimal number still reads back.
    func test_toolArgumentNumbers_haveTheFewestDigitsThatReadBack() throws {
        let cases: [(Any, String)] = [
            (19.99, "19.99"), (0.1, "0.1"), (-2.675, "-2.675"), (0.1 + 0.2, "0.30000000000000004"), (Float(0.1), "0.1"), (100.0, "100"),
            (["price": 19.99, "list": [0.7, 3, true]] as [String: Any], "{\"list\":[0.7,3,true],\"price\":19.99}"),
        ]
        for (value, expected) in cases {
            XCTAssertEqual(expected, CountlyAIUtils.paramText(of: value))
        }

        for value in [1e-200, 5e-324, 1.7976931348623157e308, 1.0000000000000002] {
            XCTAssertEqual(value, Double(try XCTUnwrap(CountlyAIUtils.paramText(of: value))))
        }
    }

    /// Values JSON can hold are kept as provider metadata; others are not.
    func test_providerMetadataValues_areJSONValues() {
        XCTAssertTrue(CountlyAIUtils.isJSONValue("fp_1"))
        XCTAssertTrue(CountlyAIUtils.isJSONValue(3))
        XCTAssertTrue(CountlyAIUtils.isJSONValue(NSNull()))
        XCTAssertTrue(CountlyAIUtils.isJSONValue(["a": [1, true]]))
        XCTAssertFalse(CountlyAIUtils.isJSONValue(NSObject()))
        XCTAssertFalse(CountlyAIUtils.isJSONValue(Double.infinity))
        XCTAssertFalse(CountlyAIUtils.isJSONValue(["a": [Date()]]))
        XCTAssertFalse(CountlyAIUtils.isJSONValue(nil))
    }

    /// A value nested deeper than 100 levels is no JSON value, one that holds itself included.
    func test_valuesNestedDeeperThan100Levels_areNoJSONValues() {
        XCTAssertTrue(CountlyAIUtils.isJSONValue(nested(100)))
        XCTAssertFalse(CountlyAIUtils.isJSONValue(nested(101)))
        XCTAssertEqual(String(repeating: "[", count: 100) + String(repeating: "]", count: 100), CountlyAIUtils.paramText(of: nested(100)))
        XCTAssertNil(CountlyAIUtils.paramText(of: nested(101)))

        let list = NSMutableArray()
        list.add(list)
        XCTAssertFalse(CountlyAIUtils.isJSONValue(list))
        XCTAssertNil(CountlyAIUtils.paramText(of: ["list": list]))
        list.removeAllObjects()
    }

    /// Names with commas keep the list readable, because the server splits the list at commas.
    func test_namesWithCommas_keepTheListReadable() {
        XCTAssertEqual("search\u{ff0c}orders,refund", CountlyAIUtils.joinNames(["search,orders", "refund"]))
    }

    /// Token parts never add up to more than their total: each part is cut to what the earlier ones left.
    func test_usageParts_neverAddUpToMoreThanTheirTotal() {
        let usage = CountlyAIUsage(input: 100, output: 10)
        usage.cacheRead = 80
        usage.cacheWrite = 30
        usage.reasoning = 4
        usage.outputAudio = 9
        let split = CountlyAIUtils.splitUsage(usage)
        XCTAssertEqual([
            "usage_input": 100,
            "usage_input_fresh": 0,
            "usage_cache_read": 80,
            "usage_cache_write": 20,
            "usage_output": 10,
            "usage_reasoning": 4,
            "usage_output_audio": 6,
            "usage_output_text": 0,
            "usage_total": 110,
        ], split.fields() as NSDictionary)
        XCTAssertTrue(split.clamped)

        let whole = CountlyAIUsage(input: 10, output: 5)
        whole.cacheRead = 0
        let wholeSplit = CountlyAIUtils.splitUsage(whole)
        XCTAssertEqual(["usage_input": 10, "usage_input_fresh": 10, "usage_cache_read": 0, "usage_output": 5, "usage_total": 15], wholeSplit.fields() as NSDictionary)
        XCTAssertFalse(wholeSplit.clamped)
        XCTAssertEqual(0, wholeSplit.part("reasoning"))

        XCTAssertFalse(CountlyAIUtils.splitUsage(CountlyAIUsage()).reported)
        XCTAssertFalse(CountlyAIUtils.splitUsage(nil).reported)
        let impossible = CountlyAIUsage()
        impossible.input = NSNumber(value: Double.infinity)
        impossible.output = -1
        XCTAssertFalse(CountlyAIUtils.splitUsage(impossible).reported)
    }

    /// Without an output count the output, its parts and its cost are left out, and the input is priced.
    func test_aMissingOutputCount_leavesOutItsPartsAndItsCostAndPricesTheInput() {
        let usage = CountlyAIUsage()
        usage.input = 1000
        usage.cacheRead = 400
        usage.reasoning = 7
        usage.outputAudio = 3
        let split = CountlyAIUtils.splitUsage(usage)
        XCTAssertEqual(["usage_input": 1000, "usage_input_fresh": 600, "usage_cache_read": 400, "usage_total": 1000], split.fields() as NSDictionary)
        XCTAssertTrue(split.reported)
        XCTAssertFalse(split.clamped)

        let cost = CountlyAICost.cost(ofModel: "gpt-4o", usage: split, overrides: [])
        XCTAssertEqual("priced", cost.priced)
        assertCosts(["cost_input": 0.0015, "cost_cache_read": 0.0005, "cost_total": 0.002, "cost_cache_saved": 0.0005], cost.fields())
    }

    /// Without an input count the call has no cost, whether its model has a price or not.
    func test_aMissingInputCount_leavesTheCallWithoutACost() {
        let usage = CountlyAIUsage()
        usage.output = 50
        usage.reasoning = 20
        usage.cacheRead = 5
        usage.inputAudio = 4
        let split = CountlyAIUtils.splitUsage(usage)
        XCTAssertEqual(["usage_output": 50, "usage_reasoning": 20, "usage_output_text": 30, "usage_total": 50], split.fields() as NSDictionary)
        XCTAssertTrue(split.reported)
        XCTAssertFalse(split.clamped)

        for model in ["gpt-4o", "no-such-model"] {
            let cost = CountlyAICost.cost(ofModel: model, usage: split, overrides: [])
            XCTAssertEqual("no_usage", cost.priced, model)
            XCTAssertTrue(cost.fields().isEmpty, model)
        }
    }

    /// A reported count of 0 is a count.
    func test_aReportedCountOf0_isACount() {
        let split = CountlyAIUtils.splitUsage(CountlyAIUsage(input: 10, output: 0))
        XCTAssertEqual(["usage_input": 10, "usage_input_fresh": 10, "usage_output": 0, "usage_total": 10], split.fields() as NSDictionary)
        let cost = CountlyAICost.cost(ofModel: "gpt-4o", usage: split, overrides: [])
        assertCosts(["cost_input": 0.000025, "cost_output": 0, "cost_total": 0.000025], cost.fields())
    }

    /// Counts are sent as whole numbers.
    func test_counts_areWholeNumbers() throws {
        let data = try JSONSerialization.data(withJSONObject: [CountlyAIUtils.number(ofCount: 176), CountlyAIUtils.number(ofCount: 1.5)])
        XCTAssertEqual("[176,1.5]", String(data: data, encoding: .utf8))
    }

    /// Model keys lose vendor and region prefixes and version suffixes.
    func test_modelKeys_loseVendorAndRegionPrefixesAndVersionSuffixes() {
        let cases = [
            ("gpt-4o-mini-2024-07-18", "gpt-4o-mini-2024-07-18"), ("openai/gpt-4o", "gpt-4o"),
            ("us.anthropic.claude-3-5-sonnet-20240620-v1:0", "claude-3-5-sonnet-20240620"), ("models/gemini-2.5-flash", "gemini-2.5-flash"),
            ("Azure/GPT-4o", "gpt-4o"), ("llama3:8", "llama3"),
        ]
        for (model, expected) in cases {
            XCTAssertEqual(expected, CountlyAIUtils.normalizedModelKey(model), model)
        }
    }

    /// A Bedrock name is read without its region, and an ARN only from the part after its last "/".
    func test_aBedrockName_isReadWithoutItsRegionOrARN() {
        let prefixes = [
            "us.", "eu.", "apac.", "global.", "arn:aws:bedrock:us-east-1:123456789012:inference-profile/us.",
            "bedrock/arn:aws:bedrock:eu-west-1:123456789012:inference-profile/eu.", "arn:aws:bedrock:us-east-1::foundation-model/",
        ]
        for prefix in prefixes {
            let model = prefix + "anthropic.claude-sonnet-4-5-20250929-v1:0"
            XCTAssertEqual("claude-sonnet-4-5-20250929", CountlyAIUtils.normalizedModelKey(model), model)
            XCTAssertEqual("anthropic", CountlyAIUtils.provider(fromModel: model), model)
            XCTAssertEqual([3, 15], rates(model), model)
        }
    }

    /// The Bedrock regions with higher prices name the vendor only, so their models have no price.
    func test_aBedrockRegionWithHigherPrices_namesOnlyTheVendor() {
        for prefix in ["jp.", "au.", "in.", "ca.", "us-gov.", "bedrock/jp.", "arn:aws-us-gov:bedrock:us-gov-west-1:123456789012:inference-profile/us-gov."] {
            let model = prefix + "anthropic.claude-sonnet-4-5-20250929-v1:0"
            XCTAssertEqual("anthropic", CountlyAIUtils.provider(fromModel: model), model)
            XCTAssertNil(rates(model), model)
        }
    }

    /// An ARN that names no model has no vendor and no price.
    func test_anARNThatNamesNoModel_isUnknown() {
        for model in ["arn:aws:bedrock:us-east-1:123456789012:application-inference-profile/a1b2c3d4e5f6", "arn:aws:sagemaker:us-east-1:123456789012:endpoint"] {
            XCTAssertNil(CountlyAIUtils.provider(fromModel: model), model)
            XCTAssertNil(rates(model), model)
        }
    }

    /// A Gemini name is read without the vendor prefix "gemini/".
    func test_aGeminiName_isReadWithoutItsVendorPrefix() {
        XCTAssertEqual("gemini-2.5-flash", CountlyAIUtils.normalizedModelKey("gemini/gemini-2.5-flash"))
        XCTAssertEqual("google", CountlyAIUtils.provider(fromModel: "gemini/gemini-2.5-flash"))
        XCTAssertEqual([0.3, 2.5], rates("gemini/gemini-2.5-flash"))
    }

    /// The longest matching price wins, and prices of the developer merge into the table's.
    func test_theLongestMatchingPriceWins_andDeveloperPricesMerge() throws {
        XCTAssertEqual(0.15, CountlyAICost.price(ofModel: "gpt-4o-mini-2024-07-18", overrides: [])?.inputPerMillion?.doubleValue)
        XCTAssertEqual(2.5, CountlyAICost.price(ofModel: "gpt-4o-2024-11-20", overrides: [])?.inputPerMillion?.doubleValue)
        XCTAssertNil(CountlyAICost.price(ofModel: "unknown-model", overrides: []))

        let contract = CountlyAIModelPrice()
        contract.inputPerMillion = 2.0
        let options = CountlyAIConfig()
        options.setModelPrice(contract, forModel: "gpt-4o")
        let merged = try XCTUnwrap(CountlyAICost.price(ofModel: "gpt-4o-2024-11-20", overrides: options.getModelPrices()))
        XCTAssertEqual(2.0, merged.inputPerMillion?.doubleValue)
        XCTAssertEqual(10, merged.outputPerMillion?.doubleValue)
        XCTAssertEqual(1.25, merged.cacheReadPerMillion?.doubleValue)

        let custom = CountlyAIModelPrice()
        custom.outputPerMillion = 4.0
        options.setModelPrice(custom, forModel: "my-model")
        let own = try XCTUnwrap(CountlyAICost.price(ofModel: "my-model-v2", overrides: options.getModelPrices()))
        XCTAssertEqual(0, own.inputPerMillion?.doubleValue)
        XCTAssertEqual(4.0, own.outputPerMillion?.doubleValue)
        XCTAssertNil(own.cacheReadPerMillion)
    }

    /// The dated, numbered and renamed versions of a model cost what the model costs.
    func test_aVersionOfAModel_hasThePriceOfTheModel() {
        let cases: [(String, [Double])] = [
            ("gpt-4o-2024-08-06", [2.5, 10]), ("gemini-2.5-flash-preview-05-20", [0.3, 2.5]), ("claude-sonnet-4-5@20250929", [3, 15]),
            ("us.anthropic.claude-sonnet-4-5-20250929-v1:0", [3, 15]), ("claude-sonnet-4-5-v2.1", [3, 15]), ("o1-preview", [15, 60]),
            ("gpt-5-codex", [1.25, 10]), ("gpt-5.1-codex-max", [1.25, 10]), ("gpt-5-chat-latest", [1.25, 10]),
            ("gpt-5-search-api-2025-10-14", [1.25, 10]), ("gpt-4o-audio-preview", [2.5, 10]), ("gemini-3.1-pro-preview-customtools", [2, 12]),
            ("gemini-2.0-flash-exp", [0.1, 0.4]), ("gemini-2.0-flash-001", [0.1, 0.4]), ("command-r-08-2024", [0.15, 0.6]),
            ("OpenAI/GPT-4o-Mini-2024-07-18", [0.15, 0.6]),
        ]
        for (model, expected) in cases {
            XCTAssertEqual(expected, rates(model), model)
        }
    }

    /// Another variant can cost many times more or less, so a model that is not in the table has no price until the app sets
    /// one. One or two digits are the next model, not a version.
    func test_aVariantWithoutAPriceOfItsOwn_isNotPricedAsItsShorterName() {
        let models = [
            "o1-mini", "gpt-4o-prod", "gpt-4o-", "gpt-4o2", "gpt-5-32k", "gpt-4.1-2", "gpt-4.1-10", "gpt-4o-2024-08", "gpt-4o-123456789",
            "claude-opus-4-1-2", "claude-sonnet-4-5-6@20250929", "openai/", "",
        ]
        for model in models {
            XCTAssertNil(rates(model), model)
            let cost = CountlyAICost.cost(ofModel: model, usage: CountlyAIUtils.splitUsage(CountlyAIUsage(input: 5, output: 5)), overrides: [])
            XCTAssertEqual("unpriced_model", cost.priced, model)
            XCTAssertTrue(cost.fields().isEmpty, model)
        }
    }

    /// The name of a model can come from a user of the app or from a server, so a long one that is no version is read at once.
    func test_aNameWithManyVersions_isReadAtOnce() {
        let read = expectation(description: "the name is read")
        DispatchQueue.global().async {
            XCTAssertNil(CountlyAICost.price(ofModel: "gpt-4o" + String(repeating: "-2024-08-06", count: 2000) + "X", overrides: []))
            read.fulfill()
        }
        wait(for: [read], timeout: 60)
    }

    /// The name that matches the most of a model decides between the prices of the app and the table, compared as typed and
    /// without vendor prefix; of two names that match the same, the one the app set first is used.
    func test_theMostExactName_decidesBetweenDeveloperPricesAndTheTable() {
        let cases: [(String, [(String, Double, Double)], [Double]?)] = [
            ("gpt-5.3-2026-02-10", [("gpt-5.3", 7, 8)], [7, 8]),
            ("gpt-4o-prod", [("gpt-4o", 7, 8)], [7, 8]),
            ("gpt-5-mini", [("gpt-5", 7, 8)], [0.25, 2]),
            ("gpt-5-mini-2025-08-07", [("gpt-5", 7, 8)], [0.25, 2]),
            ("openai/gpt-5-mini-2025-08-07", [("openai/gpt-5", 7, 8)], [0.25, 2]),
            ("gpt-5-mini-2025-08-07", [("gpt-5-mini-2025", 7, 8)], [7, 8]),
            ("gpt-4o-2024-08-06", [("gpt-4o", 1, 2), ("gpt-4o-2024", 3, 4), ("gpt-4o-2024-08-06", 7, 8)], [7, 8]),
            ("gpt-5.3", [("openai/gpt-5.3", 7, 8)], [7, 8]),
            ("gpt-5.3-2026-02-10", [("OpenAI/GPT-5.3", 7, 8)], [7, 8]),
            ("azure/gpt-5.3", [("openai/gpt-5.3", 1, 2), ("azure/gpt-5.3", 7, 8)], [7, 8]),
            ("azure/gpt-5.3-2026-02-10", [("openai/gpt-5.3", 1, 2), ("azure/gpt-5.3", 7, 8)], [7, 8]),
            ("gpt-5.3", [("openai/gpt-5.3", 7, 8), ("azure/gpt-5.3", 1, 2)], [7, 8]),
            ("gpt-5.3", [("azure/gpt-5.3", 7, 8), ("openai/gpt-5.3", 1, 2)], [7, 8]),
            ("gpt-5.3", [("azure/gpt-5.3", 5, 6), ("openai/gpt-5.3", 1, 2), ("azure/gpt-5.3", 7, 8)], [7, 8]),
            ("My-Model-2", [("My-Model", 7, 8)], [7, 8]),
            ("openai/house-model", [("openai/", 7, 8)], [7, 8]),
            ("gpt-4o-2024-08-06", [("openai/", 7, 8)], [2.5, 10]),
            ("other-model", [("openai/", 7, 8)], nil),
        ]
        for (model, own, expected) in cases {
            XCTAssertEqual(expected, rates(model, own), "\(model) with \(own)")
        }
    }

    /// A price is copied when the app sets it, so changing the object later changes no cost.
    func test_aPrice_isCopiedWhenTheAppSetsIt() {
        let price = CountlyAIModelPrice()
        price.inputPerMillion = 2
        let config = CountlyAIConfig()
        config.setModelPrice(price, forModel: "my-model")

        price.inputPerMillion = 100
        price.outputPerMillion = 100

        let cost = CountlyAICost.cost(ofModel: "my-model", usage: CountlyAIUtils.splitUsage(CountlyAIUsage(input: 1_000_000, output: 1_000_000)), overrides: config.getModelPrices())
        XCTAssertEqual(["cost_input": 2, "cost_output": 0, "cost_total": 2], cost.fields() as NSDictionary)
    }

    /// The rates a price of the app leaves out come from the table, also when its name is a dated, prefixed or capitalized
    /// name of a model of the table, or a variant of it; they are 0 only for a model the table does not know.
    func test_theRatesADeveloperPriceLeavesOut_comeFromTheTable() {
        let cases = [
            ("openai/gpt-4o", "openai/gpt-4o"), ("openai/gpt-4o", "gpt-4o-2024-11-20"), ("gpt-4o-2024-08-06", "gpt-4o-2024-08-06"),
            ("GPT-4o", "gpt-4o"), ("GPT-4o", "GPT-4o"), ("gpt-4o", "gpt-4o-prod"), ("gpt-4o-", "gpt-4o-2024-11-20"),
        ]
        let usage = CountlyAIUtils.splitUsage(CountlyAIUsage(input: 1_000_000, output: 1_000_000))
        for (name, model) in cases {
            let cost = CountlyAICost.cost(ofModel: model, usage: usage, overrides: config(output: 8, of: name).getModelPrices())
            XCTAssertEqual(["cost_input": 2.5, "cost_output": 8, "cost_total": 10.5], cost.fields() as NSDictionary, "\(model) with a price for \(name)")
        }

        let unknown = CountlyAICost.cost(ofModel: "gpt-5.3-2026-02-10", usage: usage, overrides: config(output: 8, of: "gpt-5.3").getModelPrices())
        XCTAssertEqual(["cost_input": 0, "cost_output": 8, "cost_total": 8], unknown.fields() as NSDictionary)
    }

    /// The price list holds the 134 models of every Countly SDK, each under the name a lookup reads.
    func test_thePriceList_hasEveryModelUnderTheNameALookupReads() {
        let prices = CountlyAICost.prices()
        XCTAssertEqual(134, prices.count)
        XCTAssertEqual([], prices.keys.filter { CountlyAIUtils.normalizedModelKey($0) != $0 })
    }

    /// A current model has the rates of its vendor: input, output, cache read, cache write and reasoning.
    func test_aCurrentModel_hasItsListedPrice() {
        let cases: [(String, [Double?])] = [
            ("gpt-6.2-sol", [2, 10, 0.1, 2.5, nil]), ("gpt-5.6", [5, 30, 0.5, 6.25, nil]), ("o1-pro", [150, 600, nil, nil, nil]),
            ("gpt-4-0613", [30, 60, nil, nil, nil]), ("gpt-4-0125-preview", [10, 30, nil, nil, nil]), ("claude-opus-5-6", [4, 20, 0.2, 5, nil]),
            ("claude-opus-5-6-20261201", [4, 20, 0.2, 5, nil]), ("us.anthropic.claude-haiku-5-5-v1:0", [0.1, 0.5, 0.01, 0.125, nil]),
            ("gemini-4-carbon", [4, 20, 0.2, nil, 20]), ("gemini/gemini-3.8-flash", [0.75, 3.75, 0.075, nil, 3.75]),
            ("command-r-plus-08-2024", [2.5, 10, nil, nil, nil]), ("command-a-03-2025", [2.5, 10, nil, nil, nil]),
            ("gemini-2.5-flash", [0.3, 2.5, 0.03, nil, 2.5]), ("claude-3-haiku-20240307", [0.25, 1.25, 0.03, 0.3, nil]),
        ]
        for (model, expected) in cases {
            let price = CountlyAICost.price(ofModel: model, overrides: [])
            XCTAssertEqual(expected, [price?.inputPerMillion, price?.outputPerMillion, price?.cacheReadPerMillion, price?.cacheWritePerMillion, price?.reasoningPerMillion].map { $0?.doubleValue }, model)
        }
    }

    /// A model that is not listed yet is not priced as the one before it.
    func test_aModelThatIsNotListedYet_isNotPricedAsTheOneBeforeIt() {
        for model in ["claude-opus-5-7", "claude-fable-5-3", "gpt-5.7", "gpt-6-sol-2", "gpt-4-32k", "jp.anthropic.claude-opus-5-6-v1:0"] {
            XCTAssertNil(rates(model), model)
        }
    }

    /// The first gpt-4o costs more than the versions after it.
    func test_theFirstGPT4o_hasItsOwnPrice() {
        let usage = CountlyAIUsage(input: 1_000_000, output: 1_000_000)
        usage.cacheRead = 400_000
        for model in ["gpt-4o-2024-05-13", "azure/gpt-4o-2024-05-13"] {
            let cost = CountlyAICost.cost(ofModel: model, usage: CountlyAIUtils.splitUsage(usage), overrides: [])
            assertCosts(["cost_input": 3, "cost_cache_read": 2, "cost_output": 15, "cost_total": 20], cost.fields())
        }
    }

    /// Cached input costs the input rate where the vendor gives no discount.
    func test_cachedInput_costsTheInputRateWhereTheVendorGivesNoDiscount() {
        let usage = CountlyAIUsage(input: 1_000_000, output: 0)
        usage.cacheRead = 1_000_000
        for model in ["gpt-5.4-pro", "gpt-5.5-pro"] {
            let cost = CountlyAICost.cost(ofModel: model, usage: CountlyAIUtils.splitUsage(usage), overrides: [])
            assertCosts(["cost_input": 0, "cost_cache_read": 30, "cost_output": 0, "cost_total": 30], cost.fields())
        }
    }

    /// Cost parts bill each token once.
    func test_costParts_billEachTokenOnce() {
        let usage = CountlyAIUsage(input: 1200, output: 310)
        usage.cacheRead = 1024
        let cost = CountlyAICost.cost(ofModel: "gpt-4o-mini-2024-07-18", usage: CountlyAIUtils.splitUsage(usage), overrides: [])
        XCTAssertEqual("priced", cost.priced)
        assertCosts(["cost_input": 0.0000264, "cost_cache_read": 0.0000768, "cost_output": 0.000186, "cost_total": 0.0002892, "cost_cache_saved": 0.0000768], cost.fields())
    }

    /// Cache writes are a part of the input, not an extra.
    func test_cacheWrites_areAPartOfTheInputNotAnExtra() {
        let usage = CountlyAIUsage(input: 10_000, output: 1_000)
        usage.cacheWrite = 8_000
        let cost = CountlyAICost.cost(ofModel: "claude-sonnet-4-5", usage: CountlyAIUtils.splitUsage(usage), overrides: [])
        assertCosts(["cost_input": 0.006, "cost_cache_write": 0.03, "cost_output": 0.015, "cost_total": 0.051], cost.fields())
    }

    /// Reasoning has a rate of its own only where the model has one.
    func test_reasoning_hasItsOwnRateOnlyWhereTheModelHasOne() {
        let usage = CountlyAIUsage(input: 1000, output: 1000)
        usage.reasoning = 600
        let gemini = CountlyAICost.cost(ofModel: "gemini-2.5-flash", usage: CountlyAIUtils.splitUsage(usage), overrides: [])
        assertCosts(["cost_input": 0.0003, "cost_output": 0.001, "cost_reason": 0.0015, "cost_total": 0.0028], gemini.fields())
        let o3 = CountlyAICost.cost(ofModel: "o3-mini", usage: CountlyAIUtils.splitUsage(usage), overrides: [])
        XCTAssertNil(o3.fields()["cost_reason"])
    }

    /// A reasoning rate of 0 is a rate: the app sets it for a model whose reasoning is free.
    func test_aReasoningRateOf0_billsReasoningAt0() {
        let usage = CountlyAIUsage(input: 1_000_000, output: 1_000_000)
        usage.reasoning = 400_000
        let price = CountlyAIModelPrice()
        price.inputPerMillion = 1
        price.outputPerMillion = 2
        price.reasoningPerMillion = 0
        let free = CountlyAIConfig()
        free.setModelPrice(price, forModel: "m")
        let own = CountlyAICost.cost(ofModel: "m", usage: CountlyAIUtils.splitUsage(usage), overrides: free.getModelPrices())
        assertCosts(["cost_input": 1, "cost_output": 1.2, "cost_total": 2.2], own.fields())

        let onlyReasoning = CountlyAIModelPrice()
        onlyReasoning.reasoningPerMillion = 0
        let replaced = CountlyAIConfig()
        replaced.setModelPrice(onlyReasoning, forModel: "gemini-2.5-flash")
        let table = CountlyAICost.cost(ofModel: "gemini-2.5-flash", usage: CountlyAIUtils.splitUsage(usage), overrides: replaced.getModelPrices())
        assertCosts(["cost_input": 0.3, "cost_output": 1.5, "cost_total": 1.8], table.fields())
    }

    /// Audio and image input tokens have no rate of their own, so they are billed at the text rate, and the fresh input count
    /// still leaves them out.
    func test_audioAndImageInput_isBilledAtTheTextRate() {
        let usage = CountlyAIUsage(input: 100, output: 5)
        usage.cacheRead = 20
        usage.inputAudio = 30
        usage.inputImage = 10
        let split = CountlyAIUtils.splitUsage(usage)
        let cost = CountlyAICost.cost(ofModel: "gpt-4o", usage: split, overrides: [])
        XCTAssertEqual("priced_modality_approx", cost.priced)
        assertCosts(["cost_input": 0.0002, "cost_cache_read": 0.000025, "cost_output": 0.00005, "cost_total": 0.000275, "cost_cache_saved": 0.000025], cost.fields())
        XCTAssertEqual(40, split.fields()["usage_input_fresh"]?.intValue)
    }

    /// A cost that no number can hold, or a saving of the cache that none can, leaves the call without a price.
    func test_aCostThatNoNumberCanHold_isNoPrice() {
        let price = CountlyAIModelPrice()
        price.inputPerMillion = 1_000_000
        price.cacheReadPerMillion = 0
        let config = CountlyAIConfig()
        config.setModelPrice(price, forModel: "my-model")
        let cases: [(Double, Double?, String, [String])] = [
            (1e302, nil, "priced", ["cost_input", "cost_output", "cost_total"]),
            (1e303, nil, "unpriced_model", []),
            (1e302, 1e302, "priced", ["cost_cache_saved", "cost_input", "cost_output", "cost_total"]),
            (1e303, 1e303, "unpriced_model", []),
        ]
        for (input, cacheRead, priced, fields) in cases {
            let usage = CountlyAIUsage()
            usage.input = input as NSNumber
            usage.output = 0
            usage.cacheRead = cacheRead as NSNumber?
            let cost = CountlyAICost.cost(ofModel: "my-model", usage: CountlyAIUtils.splitUsage(usage), overrides: config.getModelPrices())
            XCTAssertEqual(priced, cost.priced, "\(input), \(String(describing: cacheRead)) of it from the cache")
            XCTAssertEqual(fields, cost.fields().keys.sorted(), "\(input), \(String(describing: cacheRead)) of it from the cache")
        }
    }

    /// The cost marker says why a cost is missing.
    func test_theCostMarker_saysWhyACostIsMissing() {
        let five = CountlyAIUsage(input: 5, output: 5)
        XCTAssertEqual("no_usage", CountlyAICost.cost(ofModel: "gpt-4o", usage: CountlyAIUtils.splitUsage(CountlyAIUsage()), overrides: []).priced)
        XCTAssertEqual("unpriced_model", CountlyAICost.cost(ofModel: nil, usage: CountlyAIUtils.splitUsage(five), overrides: []).priced)
        XCTAssertEqual("unpriced_model", CountlyAICost.cost(ofModel: "my-model", usage: CountlyAIUtils.splitUsage(five), overrides: []).priced)
        let audio = CountlyAIUsage(input: 50, output: 5)
        audio.inputAudio = 20
        XCTAssertEqual("priced_modality_approx", CountlyAICost.cost(ofModel: "gpt-4o", usage: CountlyAIUtils.splitUsage(audio), overrides: []).priced)
        XCTAssertTrue(CountlyAICost.cost(ofModel: "gpt-4o", usage: CountlyAIUtils.splitUsage(CountlyAIUsage()), overrides: []).fields().isEmpty)
    }

    /// The input and output rate a model is priced with, after the app set the prices in their order, or nil without a price.
    private func rates(_ model: String, _ own: [(String, Double, Double)] = []) -> [Double]? {
        let config = CountlyAIConfig()
        for (name, input, output) in own {
            let price = CountlyAIModelPrice()
            price.inputPerMillion = NSNumber(value: input)
            price.outputPerMillion = NSNumber(value: output)
            config.setModelPrice(price, forModel: name)
        }
        guard let price = CountlyAICost.price(ofModel: model, overrides: config.getModelPrices()) else { return nil }
        return [price.inputPerMillion?.doubleValue ?? -1, price.outputPerMillion?.doubleValue ?? -1]
    }

    /// The options of an app that set only the output rate of one model.
    private func config(output: NSNumber, of model: String) -> CountlyAIConfig {
        let price = CountlyAIModelPrice()
        price.outputPerMillion = output
        let config = CountlyAIConfig()
        config.setModelPrice(price, forModel: model)
        return config
    }

    /// An empty array inside so many arrays, itself included.
    private func nested(_ levels: Int) -> [Any] {
        return (1..<levels).reduce([]) { value, _ in [value] }
    }

    /// Asserts a cut text and whether it was cut.
    private func assertCut(_ text: String, _ truncated: Bool, _ cut: CountlyAICutText?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(text, cut?.text, file: file, line: line)
        XCTAssertEqual(truncated, cut?.truncated, file: file, line: line)
    }

    /// Asserts the cost fields, each within a relative billionth.
    private func assertCosts(_ expected: [String: Double], _ actual: [String: NSNumber], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(expected.keys.sorted(), actual.keys.sorted(), file: file, line: line)
        for (key, value) in expected {
            XCTAssertEqual(value, actual[key]?.doubleValue ?? -1, accuracy: value * 1e-9, key, file: file, line: line)
        }
    }
}
