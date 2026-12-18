//
//  CountlyOtelEncodingTests.swift
//  CountlyTests
//

import XCTest

@testable import Countly
@testable import CountlyOtel

/// The rules of the OTLP/JSON form, checked without a server.
final class CountlyOtelEncodingTests: XCTestCase {

    private func encoded(_ value: Any?, limit: UInt = 1024) -> NSDictionary? {
        CLYOtelAnyValue(value, limit).map { $0 as NSDictionary }
    }

    func test_times_areNanosecondsAsDecimalStrings() {
        XCTAssertEqual(CLYOtelNanoString(CLYOtelNanosFromMillis(1_797_326_433_306)), "1797326433306000000")
        XCTAssertEqual(CLYOtelNanosFromMillis(0), 0)
        XCTAssertEqual(CLYOtelNanosFromMillis(-5), 0)
        // a year far away must not wrap around
        XCTAssertEqual(CLYOtelNanosFromMillis(Int64.max), 9_223_372_036_854_000_000)
        XCTAssertEqual(Double(CLYOtelNow()) / 1e9, Date().timeIntervalSince1970, accuracy: 5)
    }

    func test_exportDelay_isLongerInLowPowerMode() throws {
        let method = try XCTUnwrap(
            class_getInstanceMethod(
                type(of: ProcessInfo.processInfo), #selector(getter: ProcessInfo.isLowPowerModeEnabled)))
        func setLowPowerMode(_ isOn: Bool) -> IMP {
            let answer: @convention(block) (ProcessInfo) -> Bool = { _ in isOn }
            return method_setImplementation(method, imp_implementationWithBlock(answer))
        }
        let original = setLowPowerMode(false)
        defer { method_setImplementation(method, original) }
        XCTAssertEqual(CLYOtelExportDelay(5000), 5)
        _ = setLowPowerMode(true)
        XCTAssertEqual(CLYOtelExportDelay(5000), 20)
    }

    func test_randomIDs_areLowercaseHexOfTheRightLengthAndDiffer() {
        let traceIDs = Set((0..<200).map { _ in CLYOtelRandomID(16) })
        let spanIDs = Set((0..<200).map { _ in CLYOtelRandomID(8) })
        XCTAssertEqual(traceIDs.count, 200)
        XCTAssertEqual(spanIDs.count, 200)
        traceIDs.forEach { XCTAssertEqual(CLYOtelValidID($0, 32), $0) }
        spanIDs.forEach { XCTAssertEqual(CLYOtelValidID($0, 16), $0) }
    }

    func test_validID_rejectsWrongLengthsDigitsAndZeros() {
        XCTAssertEqual(CLYOtelValidID("00F067AA0BA902B7", 16), "00f067aa0ba902b7")
        XCTAssertNil(CLYOtelValidID(nil, 16))
        XCTAssertNil(CLYOtelValidID("", 16))
        XCTAssertNil(CLYOtelValidID("00f067aa0ba902b", 16))
        XCTAssertNil(CLYOtelValidID("00f067aa0ba902bg", 16))
        XCTAssertNil(CLYOtelValidID("0000000000000000", 16))
    }

    func test_anyValue_keepsTheTypeOfEveryValue() {
        XCTAssertEqual(encoded("text"), ["stringValue": "text"])
        XCTAssertEqual(encoded(true), ["boolValue": true])
        XCTAssertEqual(encoded(false), ["boolValue": false])
        XCTAssertEqual(encoded(1), ["intValue": "1"])
        XCTAssertEqual(encoded(Int64.min), ["intValue": "-9223372036854775808"])
        XCTAssertEqual(encoded(Int64.max), ["intValue": "9223372036854775807"])
        XCTAssertEqual(encoded(UInt64.max), ["doubleValue": 18_446_744_073_709_551_615.0])
        XCTAssertEqual(encoded(1.5), ["doubleValue": 1.5])
        XCTAssertEqual(encoded(2.0), ["doubleValue": 2.0])
        XCTAssertEqual(encoded(NSDecimalNumber(string: "3.25")), ["doubleValue": 3.25])
        XCTAssertEqual(
            encoded(["a", 1] as [Any]), ["arrayValue": ["values": [["stringValue": "a"], ["intValue": "1"]]]])
        XCTAssertEqual(encoded(["k": true]), ["kvlistValue": ["values": [["key": "k", "value": ["boolValue": true]]]]])
    }

    func test_anyValue_leavesOutWhatJSONCannotCarry() {
        XCTAssertNil(encoded(nil))
        XCTAssertNil(encoded(Double.nan))
        XCTAssertNil(encoded(Double.infinity))
        XCTAssertNil(encoded(-Double.infinity))
        XCTAssertNil(encoded(NSNull()))
        XCTAssertNil(encoded(Date()))
        XCTAssertEqual(
            encoded(["a", NSNull(), Date(), "b"] as [Any]),
            ["arrayValue": ["values": [["stringValue": "a"], ["stringValue": "b"]]]])
    }

    func test_anyValue_stopsAtAContainerThatHoldsItself() {
        let endless = NSMutableArray()
        endless.add(endless)
        endless.add("end")
        let encoded = encoded(endless)
        XCTAssertNotNil(encoded)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(encoded as Any))
        endless.removeAllObjects()
    }

    func test_cleanString_neverSplitsACharacter() {
        XCTAssertEqual(CLYOtelCleanString("abcdef", 3), "abc")
        XCTAssertEqual(CLYOtelCleanString("abc", 3), "abc")
        XCTAssertEqual(CLYOtelCleanString("ab\u{1F600}cd", 3), "ab")
        XCTAssertEqual(CLYOtelCleanString("ab\u{1F600}cd", 4), "ab\u{1F600}")
        let halfOfAnEmoji = NSString(characters: [0x61, 0xD83D], length: 2) as String
        XCTAssertTrue(JSONSerialization.isValidJSONObject(["value": CLYOtelCleanString(halfOfAnEmoji, 10)]))
        XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: ["value": CLYOtelCleanString(halfOfAnEmoji, 10)]))
    }

    func test_redactedURL_hidesSecretsAndKeepsTheRest() {
        let cases = [
            "https://example.com/a?page=2&token=abc": "https://example.com/a?page=2&token=REDACTED",
            "https://example.com/a?Access-Token=abc#top": "https://example.com/a?Access-Token=REDACTED#top",
            "https://example.com/a?client_secret=abc&x=1": "https://example.com/a?client_secret=REDACTED&x=1",
            "https://example.com/a?X-Amz-Signature=abc&X-Amz-Date=1":
                "https://example.com/a?X-Amz-Signature=REDACTED&X-Amz-Date=1",
            "https://example.com/a?api%5Fkey=abc": "https://example.com/a?api%5Fkey=REDACTED",
            "https://example.com/cb#access_token=abc&state=1": "https://example.com/cb#access_token=REDACTED&state=1",
            "https://example.com/#/route?password=abc": "https://example.com/#/route?password=REDACTED",
            "https://user:pass@example.com/a": "https://REDACTED@example.com/a",
            "https://example.com/a?mail=a@b.c": "https://example.com/a?mail=a@b.c",
            "https://example.com/a?token=&token": "https://example.com/a?token=&token",
            "/a?reset_token=abc&x-api-key=abc&new_password=abc&SAMLResponse=abc&auth_key=abc&id_token_hint=abc":
                "/a?reset_token=REDACTED&x-api-key=REDACTED&new_password=REDACTED&SAMLResponse=REDACTED"
                + "&auth_key=REDACTED&id_token_hint=REDACTED",
            "/a?monkey=1&tokens=2&author=3": "/a?monkey=1&tokens=2&author=3",
            "https://example.com/tokens/a?q=token=1": "https://example.com/tokens/a?q=token=1",
            "https://example.com": "https://example.com",
            "/path?sig=abc;b=2": "/path?sig=REDACTED;b=2"
        ]
        for (url, expected) in cases {
            XCTAssertEqual(CLYOtelRedactedURL(url, false), expected)
        }
        XCTAssertEqual(CLYOtelRedactedURL("app_key=abc&page=2", true), "app_key=REDACTED&page=2")
    }

    func test_redactedText_hidesTheSecretsOfEveryURLInIt() {
        let cases = [
            "GET https://ann:pass@example.com/a?token=abc failed (/b?page=2&sig=abc).":
                "GET https://REDACTED@example.com/a?token=REDACTED failed (/b?page=2&sig=REDACTED).",
            "no URL here, a@b.c wrote: token=abc": "no URL here, a@b.c wrote: token=abc",
            "": ""
        ]
        for (text, expected) in cases {
            XCTAssertEqual(CLYOtelRedactedText(text), expected)
        }
        let start = Date()
        _ = CLYOtelRedactedText(String(repeating: "?", count: 65_536))
        _ = CLYOtelRedactedText(String(repeating: "a", count: 65_536) + "#")
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func test_URLStartsWith_comparesServersAndWholePathSegments() throws {
        func startsWith(_ url: String, _ prefix: String, scheme: Bool = true) -> Bool {
            CLYOtelURLStartsWith(URL(string: url), URL(string: prefix), scheme)
        }
        XCTAssertTrue(startsWith("https://example.com/countly/i?a=1", "https://example.com/countly"))
        XCTAssertTrue(startsWith("https://EXAMPLE.com:443/countly", "https://example.com/countly/"))
        XCTAssertTrue(startsWith("https://example.com/anything", "https://example.com"))
        XCTAssertFalse(startsWith("https://example.com/countly-api", "https://example.com/countly"))
        XCTAssertFalse(startsWith("https://example.com/api", "https://example.com/countly"))
        XCTAssertFalse(startsWith("https://example.com.evil.test/", "https://example.com"))
        XCTAssertFalse(startsWith("https://example.com:8443/", "https://example.com"))
        XCTAssertFalse(startsWith("http://example.com/", "https://example.com"))
        XCTAssertTrue(startsWith("http://example.com/", "https://example.com", scheme: false))
        XCTAssertFalse(CLYOtelURLStartsWith(nil, URL(string: "https://example.com"), true))
    }

    func test_propagateTargets_matchHostsSubdomainsAndURLs() throws {
        func isTarget(_ url: String, _ targets: [String]) throws -> Bool {
            CountlyOtelNetworkInstrumentation.isURL(try XCTUnwrap(URL(string: url)), inTargets: targets)
        }
        XCTAssertTrue(try isTarget("https://api.example.com/v1", ["api.example.com"]))
        XCTAssertTrue(try isTarget("https://API.example.com/v1", ["Api.Example.com"]))
        XCTAssertFalse(try isTarget("https://other.example.com/v1", ["api.example.com"]))
        XCTAssertFalse(try isTarget("https://api.example.com.evil.test/", ["api.example.com"]))
        XCTAssertFalse(try isTarget("https://evil.test/?api.example.com", ["api.example.com"]))
        XCTAssertTrue(try isTarget("https://a.b.example.com/", ["*.example.com"]))
        XCTAssertTrue(try isTarget("https://example.com/", ["*.example.com"]))
        XCTAssertFalse(try isTarget("https://badexample.com/", ["*.example.com"]))
        XCTAssertFalse(try isTarget("https://example.com/", ["*."]))
        XCTAssertTrue(try isTarget("https://example.com/v1/cart", ["https://example.com/v1"]))
        XCTAssertFalse(try isTarget("https://example.com/v2/cart", ["https://example.com/v1"]))
        XCTAssertFalse(try isTarget("http://example.com/v1/cart", ["https://example.com/v1"]))
        XCTAssertFalse(try isTarget("https://example.com/", []))
    }

    func test_traceparent_isReadOnlyWhenValid() {
        let context = CountlyOtelSpanContext.init(
            fromTraceparent: "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01")
        XCTAssertEqual(context?.traceID, "4bf92f3577b34da6a3ce929d0e0e4736")
        XCTAssertEqual(context?.spanID, "00f067aa0ba902b7")
        XCTAssertEqual(context?.isSampled, true)
        XCTAssertEqual(
            CountlyOtelSpanContext.init(fromTraceparent: "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-00")?
                .isSampled, false)
        XCTAssertNil(CountlyOtelSpanContext.init(fromTraceparent: nil))
        XCTAssertNil(CountlyOtelSpanContext.init(fromTraceparent: "nonsense"))
        XCTAssertNil(
            CountlyOtelSpanContext.init(fromTraceparent: "00-00000000000000000000000000000000-00f067aa0ba902b7-01"))
        XCTAssertNil(
            CountlyOtelSpanContext.init(fromTraceparent: "ff-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01"))
    }
}
