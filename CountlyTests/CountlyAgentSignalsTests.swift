//
//  CountlyAgentSignalsTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// The "_agent" metric: the evidence a run shows, the app's own label, and the requests that carry them.
final class CountlyAgentSignalsTests: CountlyAgentSignalsTestCase {
    /// What a process looks like at the start, and the tokens it must show.
    private struct EvidenceCase {
        let arguments: [String]
        var environment: [String: String] = [:]
        var testFrameworkLoaded = false
        let expected: [String]
    }

    private let executable = "/path/to/app"

    /// XCTest runs inside this process, so every request of the run says "ag": the session start inside its metrics,
    /// an event request and a handled crash in a metrics parameter of their own.
    func test_testFrameworkInTheProcess_labelsEveryRequest() {
        start()
        Countly.sharedInstance().beginSession()
        let event = queueEvent("agent_event")
        let handled = NSException(name: NSExceptionName("AgentCrash"), reason: "handled", userInfo: nil)
        Countly.sharedInstance().record(handled, isFatal: false, stackTrace: nil, segmentation: nil)

        let session = metrics(of: queuedRequest(with: "begin_session"))
        XCTAssertEqual("ag", session?["_agent"] as? String, "the session start carries the evidence")
        XCTAssertNotNil(session?["_os"], "next to the device metrics")
        XCTAssertEqual(1, metricsParameterCount(inRequestWith: "begin_session"), "in its one metrics parameter")
        XCTAssertEqual(["_agent": "ag"] as NSDictionary, metrics(of: event) as NSDictionary?, "an event request too")
        XCTAssertEqual(["_agent": "ag"] as NSDictionary, metrics(of: queuedRequest(with: "crash")) as NSDictionary?,
                       "and a crash report")
    }

    /// A crash report sent at once, outside the queue, carries the metric too.
    func test_immediateCrashReport_carriesTheAgentMetric() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        start()
        CountlyConnectionManager.sharedInstance().sendCrashReport("{}", immediately: true)

        let crash = sentParameters.map { TestUtils.parseQueryString($0) }.first { $0["crash"] != nil }
        XCTAssertEqual(["_agent": "ag"] as NSDictionary, metrics(of: crash) as NSDictionary?)
    }

    /// The launch argument and the environment variable declare an automated run; "NO", "0", "false" and an empty
    /// value do not, and neither does a run without them.
    func test_evidenceForArguments_findsOnlyTheDeclarationsAndTheTestFramework() {
        let cases = [
            EvidenceCase(arguments: [executable], expected: []),
            EvidenceCase(arguments: [executable], testFrameworkLoaded: true, expected: ["ag"]),
            EvidenceCase(arguments: [executable, "-CountlyAutomation"], expected: ["th"]),
            EvidenceCase(arguments: [executable, "-CountlyAutomation", "YES"], expected: ["th"]),
            EvidenceCase(arguments: [executable, "-CountlyAutomation", "1"], expected: ["th"]),
            EvidenceCase(arguments: [executable, "-CountlyAutomation", "-Other"], expected: ["th"]),
            EvidenceCase(arguments: [executable, "-CountlyAutomation", "NO"], expected: []),
            EvidenceCase(arguments: [executable, "-CountlyAutomation", "0"], expected: []),
            EvidenceCase(arguments: [executable, "-CountlyAutomation", "False"], expected: []),
            EvidenceCase(arguments: [executable, "-CountlyAutomationOff"], expected: []),
            EvidenceCase(arguments: ["-CountlyAutomation"], expected: []),
            EvidenceCase(arguments: [executable], environment: ["COUNTLY_AUTOMATION": "1"], expected: ["th"]),
            EvidenceCase(arguments: [executable], environment: ["COUNTLY_AUTOMATION": "yes"], expected: ["th"]),
            EvidenceCase(arguments: [executable], environment: ["COUNTLY_AUTOMATION": "0"], expected: []),
            EvidenceCase(arguments: [executable], environment: ["COUNTLY_AUTOMATION": "NO"], expected: []),
            EvidenceCase(arguments: [executable], environment: ["COUNTLY_AUTOMATION": "false"], expected: []),
            EvidenceCase(arguments: [executable], environment: ["COUNTLY_AUTOMATION": ""], expected: []),
            EvidenceCase(arguments: [executable], environment: ["OTHER_AUTOMATION": "1"], expected: []),
            EvidenceCase(arguments: [executable, "-CountlyAutomation", "YES"],
                         environment: ["COUNTLY_AUTOMATION": "1"], testFrameworkLoaded: true, expected: ["ag", "th"])
        ]
        for testCase in cases {
            let found = CountlyAgentSignals.evidence(forArguments: testCase.arguments,
                                                     environment: testCase.environment,
                                                     testFrameworkLoaded: testCase.testFrameworkLoaded)
            XCTAssertEqual(testCase.expected, found, "\(testCase)")
        }
    }

    /// The environment variable of the running process is read at start.
    func test_declarationInTheEnvironment_addsThAfterTheTestFramework() {
        setenv("COUNTLY_AUTOMATION", "1", 1)
        defer { unsetenv("COUNTLY_AUTOMATION") }
        start()
        Countly.sharedInstance().beginSession()

        XCTAssertEqual("ag,th", metrics(of: queuedRequest(with: "begin_session"))?["_agent"] as? String)
    }

    /// Commas and control characters become spaces, spaces collapse, the ends are trimmed and a long label is cut;
    /// an empty or non-string label changes nothing, nil clears it, and a device ID change keeps it.
    func test_setAgent_cleansCutsAndClearsTheLabel() {
        start()
        Countly.sharedInstance().setAgent("  Acme,\u{7}concierge\n\tbot  ")
        XCTAssertEqual("ag,d:Acme concierge bot", metrics(of: queueEvent("cleaned"))?["_agent"] as? String)

        Countly.sharedInstance().setAgent(", \n")
        Countly.sharedInstance().perform(NSSelectorFromString("setAgent:"), with: NSNumber(value: 5))
        XCTAssertEqual("ag,d:Acme concierge bot", metrics(of: queueEvent("kept"))?["_agent"] as? String,
                       "an empty or non-string label is ignored")

        Countly.sharedInstance().changeDeviceIDWithoutMerge("next_user")
        XCTAssertEqual("ag,d:Acme concierge bot", metrics(of: queueEvent("next_user"))?["_agent"] as? String,
                       "the label describes the run, not the user")

        Countly.sharedInstance().setAgent(String(repeating: "x", count: 300))
        let cut = metrics(of: queueEvent("cut"))?["_agent"] as? String
        XCTAssertEqual("ag,d:" + String(repeating: "x", count: 256), cut, "cut to the value size limit")

        Countly.sharedInstance().setAgent(nil)
        XCTAssertEqual("ag", metrics(of: queueEvent("cleared"))?["_agent"] as? String)
    }

    /// Each ignored label is counted as w700 for the health check; a valid label and clearing it are not.
    func test_setAgent_ignoredLabel_isCountedAsW700() {
        start()
        let before = ignoredValueCount()
        Countly.sharedInstance().setAgent("acme")
        Countly.sharedInstance().setAgent(nil)
        XCTAssertEqual(before, ignoredValueCount(), "a valid label and nil are used")

        Countly.sharedInstance().setAgent("")
        XCTAssertEqual(before + 1, ignoredValueCount(), "an empty label")
        Countly.sharedInstance().setAgent(", \n")
        XCTAssertEqual(before + 2, ignoredValueCount(), "a label of separators only")
        Countly.sharedInstance().perform(NSSelectorFromString("setAgent:"), with: NSNumber(value: 5))
        XCTAssertEqual(before + 3, ignoredValueCount(), "a label that is no string")
    }

    /// How often the health check counted an ignored value (w700) so far.
    private func ignoredValueCount() -> Int {
        let codes = CountlyHealthTracker.sharedInstance().healthCheckSnapshot()["lc"] as? [String: Any]
        return (codes?["w700"] as? NSNumber)?.intValue ?? 0
    }

    /// The label cleaning on its own, as the server reads the label to the end of the value.
    func test_cleanedLabel_keepsNoSeparator() {
        XCTAssertEqual("a b c", CountlyAgentSignals.cleanedLabel("a,b,,c"))
        XCTAssertEqual("a b", CountlyAgentSignals.cleanedLabel("\u{0}a\u{1F}\u{7F}b\r\n"))
        XCTAssertEqual("d: agent", CountlyAgentSignals.cleanedLabel("d:,agent"))
        XCTAssertEqual("", CountlyAgentSignals.cleanedLabel(" ,\t"))
    }

    /// The developer turns the metric off: nothing carries it, also with a label, and requests without metrics of
    /// their own stay without them.
    func test_disableAgentSignals_sendsNoAgentMetric() {
        start { $0.disableAgentSignals = true }
        Countly.sharedInstance().setAgent("acme")
        Countly.sharedInstance().beginSession()
        let event = queueEvent("no_agent")

        XCTAssertNil(metrics(of: queuedRequest(with: "begin_session"))?["_agent"])
        XCTAssertNil(event?["metrics"], "an event request has no metrics parameter")
        XCTAssertFalse(queueCarriesAgentMetric(), "\(queue())")
    }

    /// The metric needs the metrics consent: without it no request carries it, once it is given the next ones do.
    func test_metricsConsent_gatesTheAgentMetric() {
        start {
            $0.requiresConsent = true
            $0.consents = [CLYConsent.sessions, CLYConsent.events]
        }
        Countly.sharedInstance().beginSession()
        XCTAssertNil(metrics(of: queuedRequest(with: "begin_session"))?["_agent"], "no metrics consent")
        XCTAssertNil(queueEvent("before_consent")?["metrics"])

        Countly.sharedInstance().giveConsent(forFeatures: [CLYConsent.metrics])
        XCTAssertEqual("ag", metrics(of: queueEvent("after_consent"))?["_agent"] as? String)

        Countly.sharedInstance().cancelConsent(forFeatures: [CLYConsent.metrics])
        XCTAssertNil(queueEvent("withdrawn")?["metrics"])
    }

    /// Requests with metrics of their own carry the metric once, inside them, and a developer's override of it wins.
    func test_requestWithItsOwnMetrics_carriesTheMetricInsideThem() {
        start()
        Countly.sharedInstance().recordMetrics(["_custom": "1"])
        XCTAssertEqual("ag", metrics(of: queuedRequest(with: "metrics"))?["_agent"] as? String)
        XCTAssertEqual(1, metricsParameterCount(inRequestWith: "metrics"))

        CountlyPersistency.sharedInstance().flushQueue()
        Countly.sharedInstance().recordMetrics(["_agent": "custom"])
        XCTAssertEqual("custom", metrics(of: queuedRequest(with: "metrics"))?["_agent"] as? String)
    }

    /// The health check keeps only the app version in its metrics.
    func test_healthCheck_carriesNoAgentMetric() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        start()
        let isHealthCheck: (URLRequest) -> Bool = { $0.url?.query?.contains("hc=") == true }
        TestUtils.waitUntil("the health check is sent") { self.sentRequests.contains(where: isHealthCheck) }

        let healthCheck = sentRequests.first(where: isHealthCheck)
        let sentMetrics = TestUtils.parseQueryString(healthCheck?.url?.query ?? "")["metrics"] as? [String: Any]
        XCTAssertNotNil(healthCheck)
        XCTAssertEqual(["_app_version"], sentMetrics.map { Array($0.keys) })
    }

    /// A label given before the start goes out with the first session, which begins during the start.
    func test_setAgent_beforeTheStart_labelsTheFirstSession() {
        Countly.sharedInstance().setAgent("acme, bot")
        start { $0.manualSessionHandling = false }

        XCTAssertEqual("ag,d:acme bot", metrics(of: queuedRequest(with: "begin_session"))?["_agent"] as? String)
    }

    /// A label given before the start is cut to the limit of the configuration, and halt forgets it as any other.
    func test_setAgent_beforeTheStart_isCutToTheConfiguredLimitAndForgottenByHalt() {
        Countly.sharedInstance().setAgent(String(repeating: "x", count: 300))
        start { $0.sdkInternalLimits().setMaxValueSize(280) }
        let cut = "ag,d:" + String(repeating: "x", count: 280)
        XCTAssertEqual(cut, metrics(of: queueEvent("cut"))?["_agent"] as? String)

        Countly.sharedInstance().halt(true)
        Countly.sharedInstance().setAgent("forgotten")
        Countly.sharedInstance().halt(true)
        start()
        XCTAssertEqual("ag", metrics(of: queueEvent("after_halt"))?["_agent"] as? String)
    }

    /// Halt forgets the label; the evidence is read again at the next start.
    func test_halt_forgetsTheLabel() {
        start()
        Countly.sharedInstance().setAgent("acme")
        Countly.sharedInstance().halt(true)

        start()
        XCTAssertEqual("ag", metrics(of: queueEvent("after_halt"))?["_agent"] as? String)
    }

    /// Events and user properties go out by the label they were recorded under, not by the one set after them.
    func test_setAgent_sendsWhatWasRecordedBeforeUnderTheOldLabel() {
        startAsAPerson()
        Countly.sharedInstance().recordEvent("by_person")
        Countly.sharedInstance().userProfile().setProperty("plan", value: "person")
        Countly.sharedInstance().setAgent("acme")
        XCTAssertNotNil(queuedRequest(with: "events"))
        XCTAssertNotNil(queuedRequest(with: "user_details"))
        XCTAssertFalse(queueCarriesAgentMetric(), "a person recorded them")

        CountlyPersistency.sharedInstance().flushQueue()
        Countly.sharedInstance().recordEvent("by_agent")
        Countly.sharedInstance().userProfile().setProperty("plan", value: "agent")
        Countly.sharedInstance().setAgent(nil)
        XCTAssertEqual("d:acme", metrics(of: queuedRequest(with: "events"))?["_agent"] as? String)
        XCTAssertEqual("d:acme", metrics(of: queuedRequest(with: "user_details"))?["_agent"] as? String)
    }

    /// With agents ignored, what a person recorded before the label is sent and what the agent recorded is not.
    func test_ignoreAgents_keepsThePersonsDataAndDropsTheAgents() {
        startAsAPerson { $0.ignoreAgents = true }
        Countly.sharedInstance().recordEvent("by_person")
        Countly.sharedInstance().userProfile().setProperty("plan", value: "person")
        Countly.sharedInstance().setAgent("acme")
        XCTAssertNotNil(queuedRequest(with: "events"))
        XCTAssertNotNil(queuedRequest(with: "user_details"))

        CountlyPersistency.sharedInstance().flushQueue()
        Countly.sharedInstance().recordEvent("by_agent")
        Countly.sharedInstance().userProfile().setProperty("plan", value: "agent")
        Countly.sharedInstance().setAgent(nil)
        CountlyConnectionManager.sharedInstance().sendEventsWithSaveIfNeeded()
        XCTAssertEqual([], queue())
    }

    /// Nothing of a session that began while agents were ignored is sent once the label is cleared, as the server would
    /// count its duration or its end as a new session. The next session is sent again.
    func test_ignoreAgents_sessionBegunWhileIgnored_sendsNoUpdateOrEnd() {
        startAsAPerson { $0.ignoreAgents = true }
        Countly.sharedInstance().setAgent("acme")
        Countly.sharedInstance().beginSession()
        Countly.sharedInstance().setAgent(nil)
        Countly.sharedInstance().updateSession()
        Countly.sharedInstance().endSession()
        XCTAssertNil(queuedRequest(with: "session_duration"))
        XCTAssertNil(queuedRequest(with: "end_session"))

        Countly.sharedInstance().beginSession()
        Countly.sharedInstance().endSession()
        XCTAssertNotNil(queuedRequest(with: "begin_session"))
        XCTAssertNotNil(queuedRequest(with: "end_session"))
    }

    /// Starts the SDK and takes away the evidence of the test run, as in a run a person drives.
    private func startAsAPerson(_ adjust: (CountlyConfig) -> Void = { _ in }) {
        start(adjust)
        forgetEvidence()
    }
}
