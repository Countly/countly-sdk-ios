//
//  CountlySessionReplayConfigTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// The options an app gives: which are in force, which values are not valid, and what the server sets in their place.
final class CountlySessionReplayConfigTests: CountlySessionReplayTestCase {

    /// The settings that are kept as the server and the app give them, by the key of the server.
    private let names = [
        "rec": kCountlySRSettingEnabled, "rec_sr": kCountlySRSettingSampleRate, "rec_w": kCountlySRSettingWindow,
        "rec_a": kCountlySRSettingAfter, "rec_md": kCountlySRSettingMaxDuration, "rec_mb": kCountlySRSettingMaxBytes,
        "rec_pd": kCountlySRSettingMaxPerDay, "rec_tcf": kCountlySRSettingCrashFatal,
        "rec_tcn": kCountlySRSettingCrashNonfatal, "rec_te": kCountlySRSettingEvents, "rec_tv": kCountlySRSettingViews
    ]
    private let unknownLevel = CountlySessionReplayMaskingLevel(rawValue: 9)!
    /// The stream requests name while the screen is recorded.
    private var stream: String? { CountlyConnectionManager.sharedInstance().recordingStreamID }

    override func tearDown() {
        // the options stay until the SDK halts
        Countly.sharedInstance().halt(true)
        super.tearDown()
    }

    /// A config with options.
    private func options(_ set: (CountlySessionReplayConfig) -> Void) -> CountlySessionReplayConfig {
        let config = CountlySessionReplayConfig()
        set(config)
        return config
    }

    /// Calls a setter as Objective-C code can, with nothing or with something of another type.
    private func call(_ setter: String, _ value: Any?, on config: CountlySessionReplayConfig) {
        config.perform(NSSelectorFromString(setter), with: value)
    }

    /// Every setting in force, by the key the server has for it.
    private func inForce(_ server: [String: Any]?, _ config: CountlySessionReplayConfig) -> NSMutableDictionary {
        let settings = CountlySessionReplayInternal.resolvedSettings(server, options: config.getOptions(), now: 0)
        let values = NSMutableDictionary()
        for (key, name) in names {
            values[key] = settings[name]
        }
        values["rec_mask"] = CountlySessionReplayInternal.hidesEverywhere(of: settings).rawValue
        values["rec_part"] = settings[kCountlySRSettingShowsEnd] as? Bool == true ? "end" : "start"
        let screens = settings[kCountlySRSettingHiddenScreens] as? [[String: Any]] ?? []
        values["rec_scr"] = screens.map { "\($0["v"] ?? "") \($0["m"] ?? "")" }
        return values
    }

    /// Fails unless an option is in force while the server does not set the same, the setting of the server is once it
    /// does, and every other setting stays as it is by default.
    private func assertOption(_ key: String, _ config: CountlySessionReplayConfig, _ byTheApp: Any,
                              _ setting: Any, _ byTheServer: Any, line: UInt = #line) {
        let expected = inForce(nil, CountlySessionReplayConfig())
        XCTAssertFalse((byTheApp as AnyObject).isEqual(expected[key]), "the option changes something", line: line)
        expected[key] = byTheApp
        XCTAssertEqual(inForce(nil, config), expected, "no settings of the server", line: line)
        XCTAssertEqual(inForce(["tracking": true], config), expected, "none for it", line: line)

        XCTAssertFalse((byTheServer as AnyObject).isEqual(byTheApp), "the server changes something", line: line)
        expected[key] = byTheServer
        XCTAssertEqual(inForce([key: setting], config), expected, "one for it", line: line)
        XCTAssertEqual(config.getWarnings(), [], line: line)
    }

    /// What a recording that is made with settings tells of them.
    private func told(_ server: [String: Any]?, _ config: CountlySessionReplayConfig, at time: Int64) -> NSDictionary {
        let settings = CountlySessionReplayInternal.resolvedSettings(server, options: config.getOptions(), now: 0)
        return NSDictionary(dictionary: CountlySessionReplayInternal.toldSettings(settings, at: time))
    }

    /// Each option holds until the server sets the same, whatever that is.
    func test_eachOption_isInForceUntilTheServerSetsTheSame() {
        assertOption("rec", options { $0.enableRecording() }, true, false, false)
        assertOption("rec_mask", options { $0.setMaskingLevel(.inputs) }, 0, "strict", 3)
        assertOption("rec_mask", options { $0.setMaskingLevel(.partial) }, 2, "inputs", 0)
        assertOption("rec_part", options { $0.setShownPart(.end) }, "end", "start", "start")
        let screens = options {
            $0.maskScreen("Account*", level: .strict)
            $0.blockScreen("Pin")
        }
        assertOption("rec_scr", screens, ["Account* 3", "Pin 4"], [["v": "Help", "m": "sensitive"]], ["Help 1"])
        assertOption("rec_sr", options { $0.setSampleRate(0.25) }, 0.25, 0.5, 0.5)
        assertOption("rec_w", options { $0.setSecondsBeforeTrigger(20) }, 20, 30, 30)
        assertOption("rec_a", options { $0.setSecondsAfterTrigger(5) }, 5, 0, 0)
        assertOption("rec_md", options { $0.setMaxDuration(60) }, 60, 120, 120)
        assertOption("rec_mb", options { $0.setMaxBytes(500_000) }, 500_000, 1_000_000, 1_000_000)
        assertOption("rec_pd", options { $0.setMaxPerDay(3) }, 3, 4, 4)
        assertOption("rec_tcf", options { $0.setTriggerCrashes(fatal: false, nonfatal: true) }, false, true, true)
        assertOption("rec_tcn", options { $0.setTriggerCrashes(fatal: true, nonfatal: false) }, false, true, true)
        assertOption("rec_te", options { $0.setTriggerEvents(["buy", "pay"]) }, ["buy", "pay"], ["sell"], ["sell"])
        assertOption("rec_tv", options { $0.setTriggerViews(["Cart"]) }, ["Cart"], [String](), [String]())
    }

    /// Every level hides what it says, on all screens and on one. One that does not exist hides every text, and all of
    /// a screen that is named with it.
    func test_theMaskingLevels_hideWhatTheySay() {
        let levels: [CountlySessionReplayMaskingLevel] = [.inputs, .sensitive, .partial, .strict, unknownLevel]
        for (level, hides) in zip(levels, [0, 1, 2, 3, 3]) {
            let config = options { $0.setMaskingLevel(level) }
            XCTAssertEqual(inForce(nil, config)["rec_mask"] as? Int, hides, "\(level.rawValue)")
            XCTAssertEqual(config.getWarnings().count, level == unknownLevel ? 1 : 0)
        }

        let config = options {
            $0.maskScreen("Order*", level: .sensitive)
            $0.maskScreen("OrderList", level: .partial)
            $0.maskScreen("OrderCard", level: .strict)
            $0.maskScreen("OrderPin", level: unknownLevel)
        }
        let settings = CountlySessionReplayInternal.resolvedSettings(nil, options: config.getOptions(), now: 0)
        let rules = settings[kCountlySRSettingHiddenScreens] as? [[AnyHashable: Any]]
        let hides = ["Home", "OrderDone", "OrderList", "OrderCard", "OrderPin"].map {
            CountlySessionReplayInternal.rules(rules, hideOnScreenNamed: [$0]).rawValue
        }
        XCTAssertEqual(hides, [0, 1, 2, 3, 4])
        XCTAssertEqual(config.getWarnings().count, 1)
    }

    /// A masking level of the server that this version does not know hides every text, whatever the app asked for.
    func test_aLevelOfTheServerThatIsNotKnown_hidesMoreThanTheOption() {
        let config = options { $0.setMaskingLevel(.inputs) }
        XCTAssertEqual(inForce(["rec_mask": "a level to come"], config)["rec_mask"] as? Int, 3)
    }

    /// A value of the server that is not valid counts as missing, so the option stays in force.
    func test_aValueOfTheServerThatIsNotValid_leavesTheOption() {
        let config = options {
            $0.enableRecording()
            $0.setMaskingLevel(.inputs)
            $0.setShownPart(.end)
            $0.blockScreen("Card")
            $0.setSampleRate(0.5)
            $0.setSecondsBeforeTrigger(20)
            $0.setTriggerCrashes(fatal: false, nonfatal: false)
            $0.setTriggerEvents(["pay"])
        }
        let server: [String: Any] = [
            "rec": "no", "rec_mask": 5, "rec_part": "middle", "rec_scr": "Pin", "rec_sr": "all", "rec_w": "many",
            "rec_tcf": "yes", "rec_te": "buy"
        ]
        XCTAssertEqual(inForce(server, config), inForce(nil, config))
    }

    /// A value that is not valid leaves the one before, with one warning.
    func test_aValueThatIsNotValid_leavesTheOneBefore() {
        let config = options {
            $0.setShownPart(.end)
            $0.blockScreen("Account")
            $0.setSampleRate(0.5)
            $0.setSecondsBeforeTrigger(20)
            $0.setSecondsAfterTrigger(5)
            $0.setMaxDuration(60)
            $0.setMaxBytes(500_000)
            $0.setMaxPerDay(3)
            $0.setTriggerEvents(["buy"])
            $0.setTriggerViews(["Cart"])
        }
        let before = NSDictionary(dictionary: config.getOptions())
        let calls: [() -> Void] = [
            { config.setShownPart(CountlySessionReplayShownPart(rawValue: 2)!) },
            { config.maskScreen("Pin", level: .inputs) }, { config.maskScreen("", level: .strict) },
            { config.blockScreen("") },
            { self.call("blockScreen:", nil, on: config) }, { self.call("blockScreen:", 5, on: config) },
            { config.setSampleRate(.nan) }, { config.setSampleRate(.infinity) },
            { config.setSampleRate(-0.01) }, { config.setSampleRate(1.01) },
            { config.setSecondsBeforeTrigger(4) }, { config.setSecondsBeforeTrigger(601) },
            { config.setSecondsAfterTrigger(-1) }, { config.setSecondsAfterTrigger(601) },
            { config.setMaxDuration(9) }, { config.setMaxDuration(3601) },
            { config.setMaxBytes(99_999) }, { config.setMaxBytes(50_000_001) },
            { config.setMaxPerDay(0) }, { config.setMaxPerDay(1001) },
            { self.call("setTriggerEvents:", nil, on: config) }, { self.call("setTriggerViews:", "Pin", on: config) }
        ]
        for (index, call) in calls.enumerated() {
            call()
            XCTAssertEqual(config.getWarnings().count, index + 1, "one for each: \(config.getWarnings())")
            XCTAssertEqual(NSDictionary(dictionary: config.getOptions()), before, config.getWarnings().last ?? "")
        }
    }

    /// The first and the last number of each range are valid.
    func test_theEdgesOfTheRanges_areValid() {
        let least = options {
            $0.setSampleRate(0)
            $0.setSecondsBeforeTrigger(5)
            $0.setSecondsAfterTrigger(0)
            $0.setMaxDuration(10)
            $0.setMaxBytes(100_000)
            $0.setMaxPerDay(1)
        }
        let most = options {
            $0.setSampleRate(1)
            $0.setSecondsBeforeTrigger(600)
            $0.setSecondsAfterTrigger(600)
            $0.setMaxDuration(3600)
            $0.setMaxBytes(50_000_000)
            $0.setMaxPerDay(1000)
        }
        for config in [least, most] {
            XCTAssertEqual(config.getOptions().count, 6)
            XCTAssertEqual(config.getWarnings(), [])
        }
    }

    /// Names that are empty or no names are left out of a list, with one warning, and a list replaces the one before.
    func test_aListOfNames_isTakenWithoutTheEmptyOnes() {
        let config = options { $0.setTriggerEvents(["buy", "", "pay"]) }
        call("setTriggerViews:", [5, "Cart"] as [Any], on: config)
        XCTAssertEqual(config.getWarnings().count, 2)
        XCTAssertEqual(inForce(nil, config)["rec_te"] as? [String], ["buy", "pay"])
        XCTAssertEqual(inForce(nil, config)["rec_tv"] as? [String], ["Cart"])
        config.setTriggerEvents([])
        XCTAssertEqual(inForce(nil, config)["rec_te"] as? [String], [])
    }

    /// As many screens can be named as the server can name.
    func test_theFiftyFirstScreen_isLeftOut() {
        let config = CountlySessionReplayConfig()
        for number in 1...51 {
            config.blockScreen("Screen\(number)")
        }
        XCTAssertEqual((inForce(nil, config)["rec_scr"] as? [String])?.count, 50)
        XCTAssertEqual(config.getWarnings().count, 1)
        XCTAssertTrue(config.getWarnings().first?.contains("Screen51") == true)
    }

    /// A recording tells every setting in force, wherever it is from, the share in percent, and when the server gave
    /// its settings.
    func test_everySettingInForce_isTold() {
        let byDefault: [String: Any] = [
            "rec": false, "rec_mask": "sensitive", "rec_part": "start", "rec_scr": [Any](), "rec_sr": 100, "rec_w": 40,
            "rec_a": 10, "rec_md": 300, "rec_mb": 2_000_000, "rec_pd": 10, "rec_tcf": true, "rec_tcn": true,
            "rec_te": [Any](), "rec_tv": [Any]()
        ]
        XCTAssertEqual(told(nil, CountlySessionReplayConfig(), at: 0), ["values": byDefault] as NSDictionary)

        let config = options {
            $0.enableRecording()
            $0.setMaskingLevel(.partial)
            $0.setShownPart(.end)
            $0.maskScreen("Account*", level: .strict)
            $0.blockScreen("Pin")
            $0.setSampleRate(0.995)
            $0.setSecondsBeforeTrigger(20)
            $0.setSecondsAfterTrigger(5)
            $0.setMaxDuration(60)
            $0.setMaxBytes(500_000)
            $0.setMaxPerDay(3)
            $0.setTriggerCrashes(fatal: true, nonfatal: false)
            $0.setTriggerEvents(["buy", "pay"])
            $0.setTriggerViews(["Cart"])
        }
        let screens = [["v": "Account*", "m": "text"], ["v": "Pin", "m": "all"]]
        var values: [String: Any] = [
            "rec": true, "rec_mask": "partial", "rec_part": "end", "rec_scr": screens, "rec_sr": 99.5, "rec_w": 20,
            "rec_a": 5, "rec_md": 60, "rec_mb": 500_000, "rec_pd": 3, "rec_tcf": true, "rec_tcn": false,
            "rec_te": ["buy", "pay"], "rec_tv": ["Cart"]
        ]
        XCTAssertEqual(told(nil, config, at: 0), ["values": values] as NSDictionary)

        let withCondition: [String: Any] = ["key": "sell", "sg": ["amount": 1]]
        let events: [Any] = [withCondition, 7, "sold"]
        let server: [String: Any] = ["rec_mask": "inputs", "rec_sr": 0.5, "rec_w": 30, "rec_te": events]
        let ofTheServer: [String: Any] = ["rec_mask": "inputs", "rec_sr": 50, "rec_w": 30, "rec_te": ["sell", "sold"]]
        values.merge(ofTheServer) { $1 }
        let time: Int64 = 1_681_808_287_464
        XCTAssertEqual(told(server, config, at: time), ["at": time, "values": values] as NSDictionary)
    }

    /// The server takes lists of fifty names of 256 characters, and no settings at all with a longer one.
    func test_longLists_areToldAsFarAsTheServerTakesThem() throws {
        let name = String(repeating: "a", count: 255)
        let names = Array(repeating: name + "\u{1F600} and more", count: 60)
        let config = options {
            $0.setTriggerEvents(names)
            $0.setTriggerViews(names)
            $0.blockScreen(names[0])
        }
        let values = try XCTUnwrap(told(nil, config, at: 0)["values"] as? [String: Any])
        for key in ["rec_te", "rec_tv"] {
            XCTAssertEqual(values[key] as? [String], Array(repeating: name, count: 50), key)
        }
        XCTAssertEqual((values["rec_scr"] as? [[String: String]])?.first?["v"], name)
        XCTAssertEqual((inForce(nil, config)["rec_te"] as? [String])?.count, 60, "all of them are in force")
    }

    /// Half of a character in a name, as an app that cuts its texts leaves it, does not lose the recordings.
    func test_halfOfACharacterInAName_isToldAsJSON() {
        let config = options {
            $0.setTriggerEvents([TestUtils.halfCharacter])
            $0.blockScreen(TestUtils.halfCharacter)
        }
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: told(nil, config, at: 0)))
    }

    /// An app that turns recording on is recorded with its options until the server turns it off, and again when the
    /// server says nothing of it any more.
    func test_recordingTurnedOnByTheApp_followsTheServer() {
        let given = options {
            $0.enableRecording()
            $0.setMaskingLevel(.strict)
        }
        CountlySessionReplay.sharedInstance().enable(with: given)
        let config = TestUtils.createBaseConfig()
        Countly.sharedInstance().start(with: config)
        XCTAssertNotNil(stream, "before the server answered")
        XCTAssertNotNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))
        let replay = CountlySessionReplayInternal.sharedInstance()
        let recording = (replay.value(forKey: "triggeredRecordings") as? [NSDictionary])?.first
        XCTAssertEqual(recording?["settings"] as? NSDictionary, told(nil, given, at: 0))

        applyBehaviorSettings(["rec": false], config: config)
        XCTAssertNil(stream)
        applyBehaviorSettings(["rec_w": 20], config: config)
        XCTAssertNotNil(stream)
    }

    /// The options are read when Session Replay is enabled, what was wrong with them is told once, when the SDK starts,
    /// and a halt forgets them.
    func test_options_areReadOnce_andForgottenByAHalt() {
        let given = options { $0.setSampleRate(7) }
        CountlySessionReplay.sharedInstance().enable(with: given)
        given.enableRecording()
        given.setSampleRate(8)
        let log = WarningLog()
        let config = TestUtils.createBaseConfig()
        config.loggerDelegate = log
        Countly.sharedInstance().start(with: config)
        XCTAssertNil(stream, "turned on too late")
        let told = log.lines.filter { $0.contains("setSampleRate") }
        XCTAssertEqual(told.count, 1)
        let warning = "setSampleRate, omitting the call, the value has to be from 0 to 1, value: [7]"
        XCTAssertTrue(told.first?.hasSuffix(warning) == true, "\(told)")

        let nextRuns: [CountlySessionReplayConfig?] = [given, nil]
        for next in nextRuns {
            Countly.sharedInstance().halt(true)
            CountlySessionReplay.sharedInstance().enable(with: next)
            Countly.sharedInstance().start(with: TestUtils.createBaseConfig())
            XCTAssertEqual(stream != nil, next != nil)
        }
    }
}

/// Keeps what the SDK warns about. Lines can come from any queue.
private final class WarningLog: NSObject, CountlyLoggerDelegate {
    private let lock = NSLock()
    private var kept: [String] = []

    /// The warnings so far, oldest first.
    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return kept
    }

    /// Keeps a warning.
    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard level == CLYInternalLogLevelWarning else { return }
        lock.lock()
        defer { lock.unlock() }
        kept.append(log)
    }
}
#endif
