//
//  CountlySessionReplayTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// Session replay settings and the rules it decides with: defaults, behavior settings, sampling, triggers, study
/// scopes, IDs and the answers of the server to an upload.
final class CountlySessionReplayTests: CountlySessionReplayTestCase {

    /// Whether an event matches a trigger rule.
    private func matches(_ key: String, _ segmentation: [String: Any]?, _ rule: Any) -> Bool {
        return CountlySessionReplayInternal.event(withKey: key, segmentation: segmentation, matchesRule: rule)
    }

    /// Fails unless the statuses mean the same for the chunk that was sent, each with the JSON of the answer.
    private func assertOutcome(_ expected: CLYSROutcome, _ statuses: [Int], _ reply: Any?, line: UInt = #line) {
        for status in statuses {
            let outcome = CountlySessionReplayUploader.outcome(ofStatus: status, reply: reply)
            XCTAssertEqual(outcome, expected, "\(status) with \(reply ?? "nothing")", line: line)
        }
    }

    func test_settings_defaultsWithoutBehaviorSettings() {
        let settings = CountlySessionReplayInternal.resolvedSettings(nil, options: nil, now: 1000)
        let withoutRecording = CountlySessionReplayInternal.resolvedSettings([:], options: nil, now: 1000)

        XCTAssertEqual(settings[kCountlySRSettingEnabled] as? Bool, false, "off until something turns it on")
        XCTAssertEqual(withoutRecording[kCountlySRSettingEnabled] as? Bool, false)
        XCTAssertEqual(settings[kCountlySRSettingSampleRate] as? Double, 1)
        XCTAssertEqual(settings[kCountlySRSettingWindow] as? Int, 40)
        XCTAssertEqual(settings[kCountlySRSettingAfter] as? Int, 10)
        XCTAssertEqual(settings[kCountlySRSettingMaxDuration] as? Int, 300)
        XCTAssertEqual(settings[kCountlySRSettingMaxBytes] as? Int, 2000000)
        XCTAssertEqual(settings[kCountlySRSettingMaxPerDay] as? Int, 10)
        XCTAssertEqual(settings[kCountlySRSettingCrashFatal] as? Bool, true)
        XCTAssertEqual(settings[kCountlySRSettingCrashNonfatal] as? Bool, true)
        XCTAssertEqual(settings[kCountlySRSettingMaskAllText] as? Bool, false)
        XCTAssertEqual(settings[kCountlySRSettingMaskSensitiveText] as? Bool, true)
        XCTAssertNil(settings[kCountlySRSettingStudy])
    }

    func test_settings_behaviorSettingsOverrideDefaults() {
        let behaviorSettings: [String: Any] = [
            "rec": true, "rec_sr": 0.25, "rec_w": 60, "rec_a": 5, "rec_md": 120, "rec_mb": 500000, "rec_pd": 3,
            "rec_tcf": false, "rec_tcn": false, "rec_te": ["checkout_failed"], "rec_tv": ["Checkout"],
            "rec_mask": "strict"
        ]
        let settings = CountlySessionReplayInternal.resolvedSettings(behaviorSettings, options: nil, now: 1000)

        XCTAssertEqual(settings[kCountlySRSettingEnabled] as? Bool, true)
        XCTAssertEqual(settings[kCountlySRSettingSampleRate] as? Double, 0.25)
        XCTAssertEqual(settings[kCountlySRSettingWindow] as? Int, 60)
        XCTAssertEqual(settings[kCountlySRSettingAfter] as? Int, 5)
        XCTAssertEqual(settings[kCountlySRSettingMaxDuration] as? Int, 120)
        XCTAssertEqual(settings[kCountlySRSettingMaxBytes] as? Int, 500000)
        XCTAssertEqual(settings[kCountlySRSettingMaxPerDay] as? Int, 3)
        XCTAssertEqual(settings[kCountlySRSettingCrashFatal] as? Bool, false)
        XCTAssertEqual(settings[kCountlySRSettingCrashNonfatal] as? Bool, false)
        XCTAssertEqual(settings[kCountlySRSettingEvents] as? [String], ["checkout_failed"])
        XCTAssertEqual(settings[kCountlySRSettingViews] as? [String], ["Checkout"])
        XCTAssertEqual(settings[kCountlySRSettingMaskAllText] as? Bool, true)
    }

    /// A masking level this version does not know masks every text, and a missing one or what is no level hides what is
    /// sensitive.
    func test_settings_aMaskLevelThisVersionDoesNotKnowMasksEveryText() {
        let hides = { (level: Any?) -> CLYSRHides in
            let server: [String: Any]? = level.map { ["rec_mask": $0] }
            let settings = CountlySessionReplayInternal.resolvedSettings(server, options: nil, now: 1)
            return CountlySessionReplayInternal.hidesEverywhere(of: settings)
        }
        for level in ["strict", "a level to come", "", "none"] {
            XCTAssertEqual(hides(level), .text, level)
        }
        for level in [nil, 5, true, NSNull()] as [Any?] {
            XCTAssertEqual(hides(level), .sensitive, "\(level ?? "no settings")")
        }
        XCTAssertEqual(hides("inputs"), .nothing)
        XCTAssertEqual(hides("sensitive"), .sensitive)
        XCTAssertEqual(hides("partial"), .part)
    }

    /// What is hidden is told in the words of the server, also for a level this version does not know.
    func test_settings_tellWhatTheyHide_inTheWordsOfTheServer() {
        let told = { (server: [String: Any]) -> NSDictionary in
            let settings = CountlySessionReplayInternal.resolvedSettings(server, options: nil, now: 1)
            let values = CountlySessionReplayInternal.toldSettings(settings, at: 0)["values"] as? [String: Any] ?? [:]
            return values.filter { ["rec_mask", "rec_part", "rec_scr"].contains($0.key) } as NSDictionary
        }
        for level in ["inputs", "sensitive", "strict", "a level to come"] {
            let hidden: [String: Any] = [
                "rec_mask": level.contains(" ") ? "strict" : level, "rec_part": "start", "rec_scr": [Any]()
            ]
            XCTAssertEqual(told(["rec_mask": level]), hidden as NSDictionary)
        }
        let rules = [["v": "Account*", "m": "text"], ["v": "Card", "m": "all"], ["v": "Pin", "m": "a level to come"]]
        let toldRules = [["v": "Account*", "m": "text"], ["v": "Card", "m": "all"], ["v": "Pin", "m": "all"]]
        let hidden: [String: Any] = ["rec_mask": "partial", "rec_part": "end", "rec_scr": toldRules]
        XCTAssertEqual(told(["rec_mask": "partial", "rec_part": "end", "rec_scr": rules]), hidden as NSDictionary)
    }

    func test_settings_studyIsUsedOnlyUntilItEnds() {
        let study: [String: Any] = ["id": "study1", "until": 5000, "md": 600, "idle": 300, "ia": true, "av": false]

        let running = CountlySessionReplayInternal.resolvedSettings(["rec_st": study], options: nil, now: 4999)
        XCTAssertEqual((running[kCountlySRSettingStudy] as? [String: Any])?["id"] as? String, "study1")

        let ended = CountlySessionReplayInternal.resolvedSettings(["rec_st": study], options: nil, now: 5000)
        XCTAssertNil(ended[kCountlySRSettingStudy])

        let withoutID = CountlySessionReplayInternal.resolvedSettings(
            ["rec_st": ["until": 5000]], options: nil, now: 1)
        XCTAssertNil(withoutID[kCountlySRSettingStudy])
    }

    func test_sampleUnit_isTheShareTheOtherSDKsCompute() {
        let unit = CountlySessionReplayInternal.sampleUnit(forDeviceID:)
        XCTAssertEqual(unit("device-1"), 0.7871438900474459, accuracy: 1e-12)
        XCTAssertEqual(unit("abc"), 0.10265976446680725, accuracy: 1e-12)
        XCTAssertEqual(unit(""), 0.5043428998906165, accuracy: 1e-12)
    }

    func test_eventRule_keyOnly() {
        XCTAssertTrue(matches("checkout_failed", nil, "checkout_failed"))
        XCTAssertFalse(matches("checkout", nil, "checkout_failed"))
        XCTAssertTrue(matches("checkout_failed", ["a": 1], ["key": "checkout_failed"]))
        XCTAssertFalse(matches("checkout_failed", nil, 5))
    }

    func test_eventRule_segmentationConditions() {
        let rule: [String: Any] = ["key": "[CLY]_star_rating", "sg": ["rating": ["$lte": 2], "platform": "iOS"]]

        XCTAssertTrue(matches("[CLY]_star_rating", ["rating": 2, "platform": "iOS"], rule))
        XCTAssertFalse(matches("[CLY]_star_rating", ["rating": 3, "platform": "iOS"], rule))
        XCTAssertFalse(matches("[CLY]_star_rating", ["rating": 1, "platform": "Android"], rule))
        XCTAssertFalse(matches("[CLY]_star_rating", ["platform": "iOS"], rule), "a missing value matches nothing")

        let range: [String: Any] = ["key": "paid", "sg": ["amount": ["$gt": 10, "$lt": 20], "plan": ["$ne": "free"]]]
        XCTAssertTrue(matches("paid", ["amount": 15, "plan": "pro"], range))
        XCTAssertFalse(matches("paid", ["amount": 20, "plan": "pro"], range))
        XCTAssertFalse(matches("paid", ["amount": 15, "plan": "free"], range))

        let unknown: [String: Any] = ["key": "paid", "sg": ["amount": ["$regex": "1"]]]
        XCTAssertFalse(matches("paid", ["amount": 15], unknown), "an unknown operator matches nothing")
    }

    func test_scopePattern_asteriskStandsForAnyText() {
        XCTAssertTrue(CountlySessionReplayInternal.name("Checkout", matchesScopePattern: "Checkout"))
        XCTAssertTrue(CountlySessionReplayInternal.name("Checkout.Payment", matchesScopePattern: "Checkout*"))
        XCTAssertTrue(CountlySessionReplayInternal.name("Shop/Checkout/Done", matchesScopePattern: "*Checkout*"))
        XCTAssertFalse(CountlySessionReplayInternal.name("Cart", matchesScopePattern: "Checkout*"))
        XCTAssertFalse(CountlySessionReplayInternal.name("Checkout2", matchesScopePattern: "Checkout"))
        XCTAssertTrue(CountlySessionReplayInternal.name("a.b", matchesScopePattern: "a.b"))
        XCTAssertFalse(CountlySessionReplayInternal.name("axb", matchesScopePattern: "a.b"), "only * is a wildcard")
    }

    func test_randomID_isAPrefixAnd24HexCharacters() throws {
        let identifier = CountlySessionReplayInternal.randomID(withPrefix: "r")
        let pattern = try NSRegularExpression(pattern: "^r[0-9a-f]{24}$")
        let whole = NSRange(location: 0, length: identifier.utf16.count)
        XCTAssertEqual(pattern.numberOfMatches(in: identifier, range: whole), 1, identifier)
        XCTAssertNotEqual(identifier, CountlySessionReplayInternal.randomID(withPrefix: "r"))
    }

    /// Only a JSON object with a "result" is an answer of the server. A chunk that is too large is so for a proxy too.
    func test_outcome_forEveryAnswer() {
        let ofTheServer: [String: Any] = ["result": "text"]
        assertOutcome(.delivered, [200, 201], ofTheServer)
        assertOutcome(.refused, [400, 401, 403, 404], ofTheServer)
        for reply in [ofTheServer, ["error": "text"], ["text"], nil] as [Any?] {
            assertOutcome(.putOff, [409, 429], reply)
            assertOutcome(.refused, [413], reply)
            assertOutcome(.noAnswer, [500, 502, 503, 504], reply)
        }
        for reply in [["error": "text"], ["ok": true], ["text"], nil] as [Any?] {
            assertOutcome(.noAnswer, [0, 200, 204, 302, 400, 401, 403, 404], reply)
        }
        assertOutcome(.noAnswer, [302], ofTheServer)
    }

    /// A recording waits as long as the server asks for, a minute when it does not say, at least twice as long as the
    /// last time, and never more than an hour.
    func test_putOffTime_isAskedForByTheServerAndGrows() {
        let time = CountlySessionReplayUploader.putOffTime(forReply:lastTime:)
        let twoMinutes: [String: Any] = ["result": "text", "retry_after": 120]
        XCTAssertEqual(time(twoMinutes, 0), 120)
        XCTAssertEqual(time(twoMinutes, 50), 120)
        XCTAssertEqual(time(twoMinutes, 120), 240)
        XCTAssertEqual(time(twoMinutes, 1920), 3600)
        XCTAssertEqual(time(["retry_after": 99999], 0), 3600)
        for reply in [nil, ["text"], [String: Any](), ["retry_after": 0], ["retry_after": "soon"]] as [Any?] {
            XCTAssertEqual(time(reply, 0), 60, "\(reply ?? "nothing")")
        }
    }
}
#endif
