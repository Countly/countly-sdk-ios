//
//  CountlyAgentSettingsTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// The developer's options and the behavior settings "ags" and "iga" of agent signals, and what ignoring a run does.
final class CountlyAgentSettingsTests: CountlyAgentSignalsTestCase {

    /// "ags" off in the behavior settings wins over the developer's default.
    func test_agentSignalsSettingOff_sendsNoAgentMetric() {
        start { $0.sdkBehaviorSettings = self.behaviorSettings(["ags": false]) }
        Countly.sharedInstance().beginSession()

        XCTAssertFalse(CountlyServerConfig.sharedInstance().agentSignalsEnabled())
        XCTAssertNil(metrics(of: queuedRequest(with: "begin_session"))?["_agent"])
        XCTAssertNil(queueEvent("off")?["metrics"])
    }

    /// "ags" on in the behavior settings wins over the developer's disableAgentSignals.
    func test_agentSignalsSettingOn_winsOverTheDeveloper() {
        start {
            $0.disableAgentSignals = true
            $0.sdkBehaviorSettings = self.behaviorSettings(["ags": true])
        }

        XCTAssertEqual("ag", metrics(of: queueEvent("on"))?["_agent"] as? String)
    }

    /// A behavior settings answer without a valid "ags" puts the developer's value back: a value that is not a
    /// boolean counts as missing.
    func test_agentSignalsSettingRemoved_fallsBackToTheDeveloper() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let release = holdBehaviorSettingsAnswer(behaviorSettings(["ags": "yes", "lkl": 100]))
        start {
            $0.disableAgentSignals = true
            $0.sdkBehaviorSettings = self.behaviorSettings(["ags": true])
        }
        XCTAssertEqual("ag", metrics(of: queueEvent("before_answer"))?["_agent"] as? String)

        release.signal()
        waitForStoredSettings { $0["lkl"] as? Int == 100 }
        XCTAssertNil(queueEvent("after_answer")?["metrics"], "the developer turned the metric off")
    }

    /// With ignoreAgents a run with evidence queues nothing at all and sends no health check.
    func test_ignoreAgents_queuesNothingFromARunWithEvidence() {
        start { $0.ignoreAgents = true }
        Countly.sharedInstance().beginSession()
        Countly.sharedInstance().recordEvent("ignored")
        Countly.sharedInstance().record(NSException(name: NSExceptionName("AgentCrash"), reason: "handled", userInfo: nil),
                                        isFatal: false, stackTrace: nil, segmentation: nil)
        Countly.user().name = "Agent" as CountlyUserDetailsNullableString
        Countly.user().save()
        Countly.sharedInstance().recordMetrics(nil)
        CountlyConnectionManager.sharedInstance().sendEvents()

        XCTAssertEqual([], queue())
        // watchOS sends past the mock, where the health check can not be seen
        if TestPlatform.canInterceptHTTP {
            TestUtils.waitUntil("the behavior settings are fetched", timeout: 5) {
                self.sentRequests.contains { $0.url?.absoluteString.contains("method=sc") == true }
            }
            XCTAssertFalse(sentRequests.contains { $0.url?.query?.contains("hc=") == true }, "no health check is sent")
        }
    }

    /// With ignoreAgents a crash report is not sent at once either.
    func test_ignoreAgents_sendsNoImmediateCrashReport() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        start { $0.ignoreAgents = true }
        CountlyConnectionManager.sharedInstance().sendCrashReport("{}", immediately: true)

        XCTAssertFalse(sentParameters.contains { TestUtils.parseQueryString($0)["crash"] != nil })
        XCTAssertEqual([], queue())
    }

    /// With ignoreAgents a person's run, which shows no evidence, is sent as before, until the app labels it.
    func test_ignoreAgents_sendsARunWithoutEvidence() {
        start { $0.ignoreAgents = true }
        forgetEvidence()
        Countly.sharedInstance().beginSession()
        let event = queueEvent("person")

        XCTAssertNotNil(queuedRequest(with: "begin_session"))
        XCTAssertNotNil(event)
        XCTAssertNil(event?["metrics"], "nothing to report")

        let queued = queue().count
        Countly.sharedInstance().setAgent("acme")
        Countly.sharedInstance().recordEvent("labelled")
        CountlyConnectionManager.sharedInstance().sendEvents()
        XCTAssertEqual(queued, queue().count, "a labelled run is ignored from then on")
    }

    /// With ignoreAgents a device ID merge still goes out, as the device ID changes either way, but without the metric.
    func test_ignoreAgents_sendsADeviceIDMergeWithoutTheMetric() {
        start {
            $0.ignoreAgents = true
            $0.deviceID = "visitor"
        }
        Countly.sharedInstance().changeDeviceID(withMerge: "member")

        let merge = queuedRequest(with: "old_device_id")
        XCTAssertEqual("visitor", merge?["old_device_id"] as? String)
        XCTAssertEqual("member", merge?["device_id"] as? String)
        XCTAssertNil(merge?["metrics"], "the server must not label the user")
        XCTAssertEqual(1, queue().count, "nothing else is queued")
    }

    /// "iga" from the server applies to what is recorded from then on: requests queued before it stay.
    func test_ignoreAgentsSettingAtRuntime_keepsWhatIsQueued() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let release = holdBehaviorSettingsAnswer(behaviorSettings(["iga": true]))
        start()
        Countly.sharedInstance().beginSession()
        XCTAssertNotNil(queueEvent("before_answer"))
        let queued = queue()

        release.signal()
        waitForStoredSettings { $0["iga"] as? Bool == true }
        Countly.sharedInstance().recordEvent("after_answer")
        CountlyConnectionManager.sharedInstance().sendEvents()

        XCTAssertTrue(CountlyServerConfig.sharedInstance().agentsIgnored())
        XCTAssertEqual(queued, queue(), "the queued requests stay and nothing new is queued")
    }

    /// "iga" off in the behavior settings wins over the developer's ignoreAgents.
    func test_ignoreAgentsSettingOff_winsOverTheDeveloper() {
        start {
            $0.ignoreAgents = true
            $0.sdkBehaviorSettings = self.behaviorSettings(["iga": false])
        }
        Countly.sharedInstance().beginSession()

        XCTAssertEqual("ag", metrics(of: queuedRequest(with: "begin_session"))?["_agent"] as? String)
    }

    /// "agb" asks for a behaviour check that Apple platforms do not run: it is dropped and changes nothing.
    func test_agentBehaviorSetting_isDroppedAsUnknown() {
        start { $0.sdkBehaviorSettings = self.behaviorSettings(["agb": true, "lkl": 100]) }

        let stored = CountlyPersistency.sharedInstance().retrieveServerConfig()?["c"] as? [String: Any]
        XCTAssertEqual(100, stored?["lkl"] as? Int, "the settings were applied")
        XCTAssertNil(stored?["agb"])
        XCTAssertEqual("ag", metrics(of: queueEvent("behavior"))?["_agent"] as? String)
    }
}
