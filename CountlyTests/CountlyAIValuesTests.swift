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

/// The value rules of AI observability: names, endpoint kinds, cut text, previews and argument text. Ports of the value
/// tests of the other Countly SDKs, so that every SDK sends the same values for the same call.
class CountlyAIValuesTests: XCTestCase {
    private let marker = "\u{2026}"

    /// Finish reasons map to the table ignoring case and hyphens; an unknown one maps to "other" and keeps the raw
    /// value.
    func test_finishReasons_mapToTheTableIgnoringCaseAndHyphens() {
        let cases: [[String?]] = [
            ["stop", "stop", nil], ["end_turn", "stop", nil], ["stop_sequence", "stop", nil], ["COMPLETE", "stop", nil],
            ["STOP", "stop", nil], ["length", "length", nil], ["MAX_TOKENS", "length", nil],
            ["tool_calls", "tool_calls", nil],
            ["tool-calls", "tool_calls", nil], ["tool_use", "tool_calls", nil], ["function_call", "tool_calls", nil],
            ["TOOL_CALL", "tool_calls", nil], ["content-filter", "content_filter", nil],
            ["SAFETY", "content_filter", nil],
            ["RECITATION", "content_filter", nil], ["BLOCKLIST", "content_filter", nil],
            ["PROHIBITED_CONTENT", "content_filter", nil],
            ["SPII", "content_filter", nil], ["ERROR", "error", nil], ["MALFORMED_FUNCTION_CALL", "error", nil],
            ["FINISH_REASON_UNSPECIFIED", "other", "FINISH_REASON_UNSPECIFIED"], ["pause_turn", "other", "pause_turn"],
            [nil, "not_reported", nil], ["", "not_reported", nil]
        ]
        for row in cases {
            let raw = row[0], expected = row[1], expectedRaw = row[2]
            var rawReason: NSString?
            XCTAssertEqual(
                expected, CountlyAIUtils.normalizedFinishReason(raw, rawReason: &rawReason), String(describing: raw))
            XCTAssertEqual(expectedRaw, rawReason as String?, String(describing: raw))
        }
    }

    /// Provider IDs are reduced to their lower case root.
    func test_providerIDs_areReducedToTheirLowerCaseRoot() {
        let cases: [(String?, String?)] = [
            ("openai.responses", "openai"), ("OpenAI/chat", "openai"), (" anthropic ", "anthropic"),
            ("google.generative-ai", "google"), ("", nil), (nil, nil)
        ]
        for (provider, expected) in cases {
            XCTAssertEqual(expected, CountlyAIUtils.normalizedProvider(provider), String(describing: provider))
        }
    }

    /// The vendor is read from the start of the model name.
    func test_theVendor_isReadFromTheModelName() {
        let cases: [(String?, String?)] = [
            ("gpt-4o-mini", "openai"), ("o3-mini", "openai"), ("openai/gpt-4.1", "openai"),
            ("text-embedding-3-small", "openai"),
            ("claude-sonnet-4-5", "anthropic"), ("us.anthropic.claude-3-5-sonnet-20240620-v1:0", "anthropic"),
            ("models/gemini-2.5-flash", "google"), ("command-r-plus", "cohere"), ("mistral-large-latest", "mistral"),
            ("Meta-Llama-3.1-8B-Instruct", "meta"), ("deepseek-chat", "deepseek"), ("grok-3", "xai"),
            ("qwen2.5-72b", "alibaba"),
            ("my-fine-tune", nil), (nil, nil)
        ]
        for (model, expected) in cases {
            XCTAssertEqual(expected, CountlyAIUtils.provider(fromModel: model), String(describing: model))
        }
    }

    /// The kind of endpoint and its host are read from the base URL.
    func test_theEndpointKindAndHost_areReadFromTheBaseURL() {
        let cases: [[String?]] = [
            ["https://api.openai.com/v1", "vendor_direct", "api.openai.com"],
            ["https://api.anthropic.com", "vendor_direct", "api.anthropic.com"],
            [
                "https://us-central1-aiplatform.googleapis.com/v1", "vendor_direct",
                "us-central1-aiplatform.googleapis.com"
            ],
            [
                "https://bedrock-runtime.us-east-1.amazonaws.com", "vendor_direct",
                "bedrock-runtime.us-east-1.amazonaws.com"
            ],
            [
                "https://runtime.sagemaker.eu-west-1.amazonaws.com", "vendor_direct",
                "runtime.sagemaker.eu-west-1.amazonaws.com"
            ],
            ["https://proxy.eu-west-1.amazonaws.com", "gateway", "proxy.eu-west-1.amazonaws.com"],
            ["https://my-res.openai.azure.com/openai", "azure_openai", "my-res.openai.azure.com"],
            ["https://x.cognitiveservices.azure.com", "azure_openai", "x.cognitiveservices.azure.com"],
            ["https://user:secret@ai-gateway.example.com:8443/v1?key=abc", "gateway", "ai-gateway.example.com"],
            ["http://localhost:11434/v1", "local_infra", "localhost"],
            ["localhost:11434/v1", "local_infra", "localhost"],
            ["api.openai.com/v1", "vendor_direct", "api.openai.com"],
            ["http://ollama.local", "local_infra", "ollama.local"],
            ["http://models.internal/v1", "local_infra", "models.internal"],
            ["http://10.1.2.3:8000", "local_infra", "10.1.2.3"],
            ["http://172.20.0.5", "local_infra", "172.20.0.5"],
            ["http://172.32.0.5", "gateway", "172.32.0.5"],
            ["http://192.168.0.7:8000", "local_infra", "192.168.0.7"],
            ["http://169.254.1.1", "local_infra", "169.254.1.1"],
            ["http://127.0.0.1:1234", "local_infra", "127.0.0.1"],
            ["http://[::1]:8000", "local_infra", "::1"],
            ["http://[fd12:3456::1]/v1", "local_infra", "fd12:3456::1"],
            ["http://[fe80::1]/v1", "local_infra", "fe80::1"],
            ["HTTPS://API.OPENAI.COM/v1", "vendor_direct", "api.openai.com"],
            ["http://[broken", "unknown", nil],
            [nil, "unknown", nil],
            ["", "unknown", nil]
        ]
        for row in cases {
            let url = row[0], expected = row[1], expectedHost = row[2]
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

    /// A preview reads a text as JSON up to 100 levels and numbers of 100 digits; beyond that it is plain text, which
    /// is not trimmed. Brackets and digits inside the texts of the JSON do not count.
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
            (String(repeating: "[", count: 100_000), false)
        ]
        for (index, (text, isJSON)) in cases.enumerated() {
            XCTAssertEqual(
                isJSON ? text : " \(text) ", CountlyAIUtils.preview(of: " \(text) ", cap: 200_000)?.text,
                "case \(index)")
        }
    }

    /// Tool argument values are sent as text: a string as it is, any other value as JSON, nothing for a value JSON can
    /// not hold.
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
        XCTAssertEqual(
            "{\"url\":\"https://x.example/a\"}", CountlyAIUtils.paramText(of: ["url": "https://x.example/a"]))
        XCTAssertEqual("{\"a\":1,\"b\":2}", CountlyAIUtils.paramText(of: ["b": 2, "a": 1]))
        XCTAssertNil(CountlyAIUtils.paramText(of: NSObject()))
        XCTAssertNil(CountlyAIUtils.paramText(of: Double.nan))
        XCTAssertNil(CountlyAIUtils.paramText(of: ["n": Double.nan]))
    }

    /// A fractional number of an argument is written with the fewest digits that read back as the same number, also
    /// inside a dictionary or an array, and a number too small for a decimal number still reads back.
    func test_toolArgumentNumbers_haveTheFewestDigitsThatReadBack() throws {
        let cases: [(Any, String)] = [
            (19.99, "19.99"), (0.1, "0.1"), (-2.675, "-2.675"), (0.1 + 0.2, "0.30000000000000004"), (Float(0.1), "0.1"),
            (100.0, "100"),
            (["price": 19.99, "list": [0.7, 3, true]] as [String: Any], "{\"list\":[0.7,3,true],\"price\":19.99}")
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
        XCTAssertEqual(
            String(repeating: "[", count: 100) + String(repeating: "]", count: 100),
            CountlyAIUtils.paramText(of: nested(100)))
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

    /// Counts are sent as whole numbers.
    func test_counts_areWholeNumbers() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            CountlyAIUtils.number(ofCount: 176), CountlyAIUtils.number(ofCount: 1.5)
        ])
        XCTAssertEqual("[176,1.5]", String(data: data, encoding: .utf8))
    }

    /// An empty array inside so many arrays, itself included.
    private func nested(_ levels: Int) -> [Any] {
        return (1..<levels).reduce([]) { value, _ in [value] }
    }

    /// Asserts a cut text and whether it was cut.
    private func assertCut(
        _ text: String, _ truncated: Bool, _ cut: CountlyAICutText?, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(text, cut?.text, file: file, line: line)
        XCTAssertEqual(truncated, cut?.truncated, file: file, line: line)
    }
}
