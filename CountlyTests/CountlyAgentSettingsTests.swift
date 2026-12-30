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
        let handled = NSException(name: NSExceptionName("AgentCrash"), reason: "handled", userInfo: nil)
        Countly.sharedInstance().record(handled, isFatal: false, stackTrace: nil, segmentation: nil)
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

    /// With ignoreAgents a run with evidence fetches the behavior settings only: nothing asks for remote config, A/B
    /// tests, feedback widgets or content, and the app's completion handlers get an error. A person's run asks for all.
    func test_ignoreAgents_stopsTheFetchesOfARunWithEvidence() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        start { $0.ignoreAgents = true }
        TestUtils.waitUntil("the behavior settings are fetched", timeout: 5) { self.fetched() == ["sc"] }

        XCTAssertEqual([CountlyAgentSignals.ignoredError().localizedDescription], Set(fetchEverything()))
        XCTAssertEqual(["sc"], fetched(), "nothing else reached the network")

        forgetEvidence()
        _ = fetchEverything()
        let everywhere: Set = ["sc", "rc", "ab_fetch_variants", "ab_fetch_experiments", "ab_enroll_variant"]
        #if os(iOS)
            let expected = everywhere.union(["feedback", "queue", "/o/feedback/widget"])
        #else
            let expected = everywhere
        #endif
        TestUtils.waitUntil("a person's run fetches all of them", timeout: 5) { self.fetched() == expected }
    }

    /// An enrollment that is not sent leaves the remote config values the app already has.
    func test_ignoreAgents_refusedEnrollment_keepsTheRemoteConfigValues() {
        start { $0.ignoreAgents = true }
        let value: CountlyRCData = CountlyRCData(value: "kept", isCurrentUsersData: true)
        let values = NSMutableDictionary(dictionary: ["key": value])
        CountlyRemoteConfigInternal.sharedInstance().setValue(values, forKey: "cachedRemoteConfig")
        let answered = expectation(description: "the enrollment is refused")
        Countly.sharedInstance().remoteConfig().testingEnroll(intoVariant: "key", variantName: "variant") { _, error in
            XCTAssertEqual(CountlyAgentSignals.ignoredError().localizedDescription, error?.localizedDescription)
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)

        XCTAssertEqual("kept", Countly.sharedInstance().remoteConfig().getValue("key").value as? String)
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

    /// What was fetched: the "method" of every request that reached the mock, or its path when it has none.
    private func fetched() -> Set<String> {
        return Set(zip(sentRequests, sentParameters).map { request, parameters in
            TestUtils.parseQueryString(parameters)["method"] as? String ?? request.url?.path ?? ""
        })
    }

    /// Asks for everything an app can fetch, and returns what each completion handler was told.
    private func fetchEverything() -> [String] {
        let answered = expectation(description: "every completion handler is called")
        var answers: [String] = []
        let keep: (Error?) -> Void = { error in
            answers.append(error?.localizedDescription ?? "no error")
            answered.fulfill()
        }
        answered.expectedFulfillmentCount = 4
        let remoteConfig = Countly.sharedInstance().remoteConfig()
        remoteConfig.downloadKeys { _, error, _, _ in keep(error) }
        remoteConfig.testingDownloadVariantInformation { _, error in keep(error) }
        remoteConfig.testingDownloadExperimentInformation { _, error in keep(error) }
        remoteConfig.testingEnroll(intoVariant: "key", variantName: "variant") { _, error in keep(error) }
        #if os(iOS)
            answered.expectedFulfillmentCount = 6
            Countly.sharedInstance().feedback().getAvailableFeedbackWidgets { _, error in keep(error) }
            Countly.sharedInstance().presentRatingWidget(withID: "widget") { error in keep(error) }
            CountlyContentBuilderInternal.sharedInstance().perform(NSSelectorFromString("fetchContents"))
        #endif
        wait(for: [answered], timeout: 10)
        return answers
    }
}
