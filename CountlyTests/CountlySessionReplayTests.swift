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

    /// How long the uploader waits before sending a chunk again after the answer.
    private func retryDelay(_ status: Int, _ reply: [String: Any]?) -> TimeInterval {
        return CountlySessionReplayUploader.retryDelay(forStatus: status, reply: reply)
    }

    func test_settings_defaultsWithoutBehaviorSettings() {
        let settings = CountlySessionReplayInternal.resolvedSettings(nil, maskAllText: false, now: 1000)
        let withoutRecording = CountlySessionReplayInternal.resolvedSettings([:], maskAllText: false, now: 1000)

        XCTAssertEqual(settings[kCountlySRSettingEnabled] as? Bool, false, "off until the server turns it on")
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
        XCTAssertNil(settings[kCountlySRSettingStudy])
    }

    func test_settings_behaviorSettingsOverrideDefaults() {
        let behaviorSettings: [String: Any] = [
            "rec": true, "rec_sr": 0.25, "rec_w": 60, "rec_a": 5, "rec_md": 120, "rec_mb": 500000, "rec_pd": 3,
            "rec_tcf": false, "rec_tcn": false, "rec_te": ["checkout_failed"], "rec_tv": ["Checkout"],
            "rec_mask": "strict"
        ]
        let settings = CountlySessionReplayInternal.resolvedSettings(behaviorSettings, maskAllText: false, now: 1000)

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

    func test_settings_maskLevelsOtherThanStrictKeepTheDeveloperChoice() {
        let inputs = CountlySessionReplayInternal.resolvedSettings(["rec_mask": "inputs"], maskAllText: false, now: 1)
        XCTAssertEqual(inputs[kCountlySRSettingMaskAllText] as? Bool, false)
        let none = CountlySessionReplayInternal.resolvedSettings(["rec_mask": "none"], maskAllText: true, now: 1)
        XCTAssertEqual(none[kCountlySRSettingMaskAllText] as? Bool, true)
    }

    func test_settings_aMaskLevelThisVersionDoesNotKnowMasksEveryText() {
        let level = ["rec_mask": "a level to come"]
        let later = CountlySessionReplayInternal.resolvedSettings(level, maskAllText: false, now: 1)
        XCTAssertEqual(later[kCountlySRSettingMaskAllText] as? Bool, true)
        let wrongType = CountlySessionReplayInternal.resolvedSettings(["rec_mask": 5], maskAllText: false, now: 1)
        XCTAssertEqual(wrongType[kCountlySRSettingMaskAllText] as? Bool, false, "a value of the wrong type is ignored")
    }

    func test_settings_studyIsUsedOnlyUntilItEnds() {
        let study: [String: Any] = ["id": "study1", "until": 5000, "md": 600, "idle": 300, "ia": true, "av": false]

        let running = CountlySessionReplayInternal.resolvedSettings(["rec_st": study], maskAllText: false, now: 4999)
        XCTAssertEqual((running[kCountlySRSettingStudy] as? [String: Any])?["id"] as? String, "study1")

        let ended = CountlySessionReplayInternal.resolvedSettings(["rec_st": study], maskAllText: false, now: 5000)
        XCTAssertNil(ended[kCountlySRSettingStudy])

        let withoutID = CountlySessionReplayInternal.resolvedSettings(
            ["rec_st": ["until": 5000]], maskAllText: false, now: 1)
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

    func test_retryDelay_forEveryAnswerOfTheServer() {
        XCTAssertEqual(retryDelay(200, ["ok": true]), 0)
        XCTAssertEqual(retryDelay(200, ["ok": true, "duplicate": true]), 0)
        XCTAssertEqual(retryDelay(0, nil), 30, "no answer at all")
        XCTAssertEqual(retryDelay(409, ["retry_after": 60]), 60)
        XCTAssertEqual(retryDelay(429, ["retry_after": 3600]), 3600)
        XCTAssertEqual(retryDelay(429, ["retry_after": 99999]), 3600, "never longer than an hour")
        XCTAssertEqual(retryDelay(503, nil), 60)
        XCTAssertEqual(retryDelay(409, ["error": "Recording id belongs to another device"]), -1)
        XCTAssertEqual(retryDelay(403, nil), -1)
        XCTAssertEqual(retryDelay(413, nil), -1)
        XCTAssertEqual(retryDelay(400, nil), -1)
    }
}
#endif
