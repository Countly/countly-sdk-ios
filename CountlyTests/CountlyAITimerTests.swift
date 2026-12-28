//
//  CountlyAITimerTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// AI observability: calls that are open for a while. What a timer measures, what a halt, the end of the app, another
/// user and a changed consent do with an open call, and calls around the start of the SDK.
class CountlyAITimerTests: CountlyAITestCase {
    /// The timer measures the latency and the time to first token, and fills in the model and provider it was started
    /// with.
    func test_timer_measuresLatencyAndTimeToFirstToken() throws {
        startSDK()

        let timer = ai().startInteraction(model: "gemini-2.5-flash", provider: "google")
        timer.firstToken()
        let info = try XCTUnwrap(timer.end(usage: CountlyAIUsage(input: 1000, output: 200), status: .success))

        let row = try at(byKey(try aiEvents(), Self.interaction), 0)
        XCTAssertEqual(info.eventID, row["event_id"] as? String)
        XCTAssertEqual("gemini-2.5-flash", row["model"] as? String)
        XCTAssertEqual("google", row["provider"] as? String)
        XCTAssertEqual("success", row["status"] as? String)
        XCTAssertEqual("priced", row["cost_priced"] as? String)
        let latency = try XCTUnwrap((row["latency_total"] as? NSNumber)?.int64Value)
        let ttft = try XCTUnwrap((row["latency_ttft"] as? NSNumber)?.int64Value)
        XCTAssertTrue(ttft >= 0 && ttft <= latency)
        XCTAssertEqual(latency, (row["run_latency_total"] as? NSNumber)?.int64Value)
    }

    /// The run of a timed call is settled when the call starts, because the next run can have begun when it ends: the
    /// run ID provider is asked then, once. A run ID the app gives at the end wins.
    func test_timer_belongsToTheRunThatWasOpenWhenItStarted() throws {
        var answers: [String?] = ["turn-1", "turn-1", "turn-2", nil]
        startSDK { $0.ai().setRunIDProvider { answers.removeFirst() } }

        let first = ai().startInteraction(model: "gpt-4o", provider: nil)
        let given = ai().startInteraction(model: "gpt-4o", provider: nil)
        let second = ai().startInteraction(model: "gpt-4o", provider: nil)
        let unnamed = ai().startInteraction(model: "gpt-4o", provider: nil)
        XCTAssertTrue(answers.isEmpty)
        let values = CountlyAIInteraction()
        values.runID = "own-run"

        XCTAssertEqual("turn-2", second.fail(error: nil)?.runID)
        XCTAssertEqual("turn-1", first.end(usage: nil, status: .success)?.runID)
        XCTAssertEqual("own-run", given.end(values)?.runID)
        XCTAssertTrue(isLowercaseUUID(unnamed.end(usage: nil, status: .success)?.runID))
        XCTAssertEqual(
            ["turn-2", "turn-1", "own-run"],
            byKey(try aiEvents(), Self.interaction).prefix(3).map { $0["run_id"] as? String ?? "" })
    }

    /// Values the app gives at the end win over the timer's, the rest comes from the timer; a timer ends once.
    func test_timer_endsOnce_andTheAppsValuesWin() throws {
        startSDK()
        let w700 = code("w700")
        let timer = ai().startInteraction(model: "m-1", provider: "Acme.Cloud")
        let values = CountlyAIInteraction()
        values.model = "gpt-4o"
        values.finishReason = "stop"
        values.threadID = "t-1"
        values.latencyMs = 77

        XCTAssertNotNil(timer.end(values))
        XCTAssertNil(timer.end(usage: CountlyAIUsage(input: 1, output: 1), status: .success))
        XCTAssertNil(timer.fail(error: "late"))

        XCTAssertEqual(w700 + 2, code("w700"))
        let rows = byKey(try aiEvents(), Self.interaction)
        XCTAssertEqual(1, rows.count)
        XCTAssertEqual("gpt-4o", try at(rows, 0)["model"] as? String)
        XCTAssertEqual("acme", try at(rows, 0)["provider"] as? String)
        XCTAssertEqual("stop", try at(rows, 0)["finish_reason"] as? String)
        XCTAssertEqual("t-1", try at(rows, 0)["thread_id"] as? String)
        XCTAssertEqual(77, try at(rows, 0)["latency_total"] as? Int)
        XCTAssertNil(try at(rows, 0)["latency_ttft"])
        XCTAssertEqual(["provider_id": "Acme.Cloud"], try at(rows, 0)["provider_metadata"] as? [String: String])
    }

    /// A failed call records the error status and text, with the measured latency.
    func test_timer_fail_recordsTheErrorStatusAndText() throws {
        startSDK()

        let info = try XCTUnwrap(ai().startInteraction(model: "gpt-4o", provider: nil).fail(error: "timeout"))

        XCTAssertEqual(CLYAIStatus.error, info.status)
        let row = try at(byKey(try aiEvents(), Self.interaction), 0)
        XCTAssertEqual("error", row["status"] as? String)
        XCTAssertEqual("timeout", row["error"] as? String)
        XCTAssertEqual("openai", row["provider"] as? String)
        XCTAssertGreaterThanOrEqual((row["latency_total"] as? NSNumber)?.int64Value ?? -1, 0)
    }

    /// A value the SDK ignores, such as a blank model or a negative latency, counts as missing: the timer's own value
    /// is used.
    func test_timer_fillsInForValuesThatAreIgnored() throws {
        startSDK()
        let timer = ai().startInteraction(model: "gemini-2.5-flash", provider: "google")
        timer.firstToken()
        let values = CountlyAIInteraction()
        values.model = " "
        values.provider = ""
        values.latencyMs = -5
        values.timeToFirstTokenMs = NSNumber(value: Double.nan)

        XCTAssertNotNil(timer.end(values))

        let row = try at(byKey(try aiEvents(), Self.interaction), 0)
        XCTAssertEqual("gemini-2.5-flash", row["model"] as? String)
        XCTAssertEqual("google", row["provider"] as? String)
        XCTAssertNotNil(row["latency_total"])
        XCTAssertNotNil(row["latency_ttft"])
    }

    /// The calls that are still open when the SDK stops are recorded as incomplete, without an error, with what their
    /// timers know until then, because nothing can be recorded after it. A call that ended or that the app dropped adds
    /// none.
    func test_halt_recordsTheCallsThatAreStillOpen() throws {
        startSDK(level: 2) { $0.ai().setRunIDProvider { "turn-1" } }
        let answering = ai().startInteraction(model: "gpt-4o", provider: "Acme.Cloud")
        answering.firstToken()
        let waiting = ai().startInteraction(model: "gemini-2.5-flash", provider: nil)
        XCTAssertNotNil(ai().startInteraction(model: "ended", provider: nil).end(usage: nil, status: .success))
        autoreleasepool { _ = ai().startInteraction(model: "dropped", provider: nil) }

        Countly.sharedInstance().halt(false)
        startSDK()

        let events = try sentEvents()
        let open = byKey(events, Self.interaction).filter { $0["status"] as? String == "incomplete" }.sorted {
            ($0["model"] as? String ?? "") < ($1["model"] as? String ?? "")
        }
        XCTAssertEqual(3, events.count)
        XCTAssertEqual(["gemini-2.5-flash", "gpt-4o"], open.map { $0["model"] as? String })
        XCTAssertEqual(["google", "acme"], open.map { $0["provider"] as? String })
        XCTAssertEqual(["turn-1", "turn-1"], open.map { $0["run_id"] as? String })
        XCTAssertEqual([false, true], open.map { $0.keys.contains("latency_ttft") })
        for row in open {
            XCTAssertNotNil(row["latency_total"])
            XCTAssertNil(row["error"])
            XCTAssertEqual("not_reported", row["usage_state"] as? String)
        }
        XCTAssertNil(answering.end(usage: nil, status: .success))
        XCTAssertNil(waiting.fail(error: "late"))
        XCTAssertEqual(3, try sentEvents().count)
    }

    /// Closing the app ends the open calls too, and stores them for the next start.
    func test_termination_recordsTheCallsThatAreStillOpen() throws {
        startSDK()
        let open = ai().startInteraction(model: "gpt-4o", provider: nil)

        Countly.sharedInstance().perform(
            NSSelectorFromString("applicationWillTerminate:"), with: Notification(name: Notification.Name("test")))

        let rows = byKey(try sentEvents(), Self.interaction)
        XCTAssertEqual(["incomplete"], rows.map { $0["status"] as? String })
        XCTAssertNil(open.end(usage: nil, status: .success))
    }

    /// A call that is open when the app changes to another user belongs to the user who started it: it is recorded as
    /// incomplete before the change, so no text of one user reaches the next. The same user with a new ID keeps the
    /// call open.
    func test_changeOfTheUser_recordsTheOpenCallsForTheUserWhoStartedThem() throws {
        startSDK { $0.deviceID = "user-1" }
        let open = ai().startInteraction(model: "gpt-4o", provider: nil)

        Countly.sharedInstance().changeDeviceID(withMerge: "user-1b")
        XCTAssertEqual(0, try aiEvents().count + sentEvents().count)
        Countly.sharedInstance().changeDeviceIDWithoutMerge("user-2")
        XCTAssertNil(open.end(usage: nil, status: .success))

        XCTAssertEqual(["user-1b"], usersOfTheRequestsWithACall())
        XCTAssertEqual(["incomplete"], byKey(try sentEvents(), Self.interaction).map { $0["status"] as? String })
    }

    /// In the background the SDK is suspended and sends nothing on its own, and the open call still goes out for the
    /// user who started it.
    func test_changeOfTheUserInTheBackground_recordsTheOpenCallsForTheUserWhoStartedThem() throws {
        startSDK { $0.deviceID = "user-1" }
        let open = ai().startInteraction(model: "gpt-4o", provider: nil)
        Countly.sharedInstance().perform(NSSelectorFromString("suspend"))

        Countly.sharedInstance().changeDeviceIDWithoutMerge("user-2")
        XCTAssertNil(open.end(usage: nil, status: .success))

        XCTAssertEqual(0, try aiEvents().count, "nothing waits for the next user")
        XCTAssertEqual(["user-1"], usersOfTheRequestsWithACall())
        XCTAssertEqual(["incomplete"], byKey(try sentEvents(), Self.interaction).map { $0["status"] as? String })
    }

    /// A call that is open when the events consent changes is not recorded: neither when the consent was removed, also
    /// when it is given again before the call ends, nor when the call began without it. Changes that leave the events
    /// consent as it was keep the call.
    func test_openCallWhoseConsentChanged_isNotRecorded() throws {
        let sdk = Countly.sharedInstance()
        let require = { CountlyConsentManager.sharedInstance().applyConsentRequirement($0) }
        let give = { sdk.giveConsent(forFeature: .events) }
        let remove = { sdk.cancelConsent(forFeature: .events) }
        let views = { sdk.giveConsent(forFeature: .viewTracking); sdk.cancelConsent(forFeature: .viewTracking) }
        let all = { sdk.cancelConsentForAllFeatures(); sdk.giveAllConsents() }

        let dropping: [() -> Void] = [remove, { remove(); give() }, all]
        for change in dropping {
            XCTAssertFalse(try isRecorded(consents: [.events], after: change))
        }
        XCTAssertFalse(try isRecorded(consents: [.viewTracking], after: give))
        XCTAssertFalse(try isRecorded(consents: nil, after: { require(true); require(false) }))

        let keeping: [() -> Void] = [{}, give, views, { require(false); require(true) }]
        for change in keeping {
            XCTAssertTrue(try isRecorded(consents: [.events], after: change))
        }
        XCTAssertTrue(try isRecorded(consents: nil, after: { remove(); give() }))
    }

    /// Whether a call is recorded that begins with these consents and ends after the change. Without a list no consent
    /// is required.
    private func isRecorded(consents: [CLYConsent]?, after change: () -> Void) throws -> Bool {
        startSDK { config in
            guard let consents = consents else { return }
            config.requiresConsent = true
            config.consents = consents
        }
        defer { Countly.sharedInstance().halt(true) }
        let open = ai().startInteraction(model: "gpt-4o", provider: nil)
        change()
        let isRecorded = open.end(usage: nil, status: .success) != nil
        XCTAssertEqual(isRecorded ? [Self.interaction] : [], keys(try aiEvents()))
        return isRecorded
    }

    /// The device ID of each queued request that carries a model call, in the order of the queue.
    private func usersOfTheRequestsWithACall() -> [String] {
        let requests = (TestUtils.getCurrentRQ() ?? []).map { TestUtils.parseQueryString($0) }
        return requests.filter { ($0["events"] as? String)?.contains(Self.interaction) == true }.map {
            $0["device_id"] as? String ?? ""
        }
    }

    /// The SDK keeps no timer alive, and forgets one that ended.
    func test_timers_areForgottenWhenTheyEndOrTheAppDropsThem() throws {
        startSDK()
        let module = try XCTUnwrap(CountlyAIInternal.sharedInstance())
        weak var dropped: CountlyAIInteractionTimer?
        autoreleasepool {
            let timer = ai().startInteraction(model: "gpt-4o", provider: nil)
            dropped = timer
        }
        let open = ai().startInteraction(model: "gpt-4o", provider: nil)
        let ended = ai().startInteraction(model: "gpt-4o", provider: nil)
        XCTAssertNotNil(ended.end(usage: nil, status: .success))

        XCTAssertNil(dropped)
        XCTAssertEqual([open], module.openTimers())
    }

    /// A timer of an SDK that was stopped since it started records nothing, also after the SDK was started again.
    func test_timer_afterHalt_recordsNothing() throws {
        startSDK()
        let timer = ai().startInteraction(model: "gpt-4o", provider: "openai")
        Countly.sharedInstance().halt(true)
        startSDK()

        XCTAssertNil(timer.end(usage: CountlyAIUsage(input: 1, output: 1), status: .success))

        XCTAssertEqual(0, try aiEvents().count)
        XCTAssertEqual(1, code("w101"))
    }

    /// A call that another thread records while the SDK starts is recorded with the options of the config, not with the
    /// defaults.
    func test_aCallWhileTheSDKStarts_isRecordedWithTheOptionsOfTheConfig() throws {
        let logger = CallWhileStarting(at: "apm module starting") {
            self.ai().recordInteraction(self.sampleInteraction())
        }
        startSDK(level: 1) { config in
            config.loggerDelegate = logger
            config.ai().setEnvironment("staging")
            let price = CountlyAIModelPrice()
            price.inputPerMillion = 1000
            price.outputPerMillion = 0
            price.cacheReadPerMillion = 0
            config.ai().setModelPrice(price, forModel: "gpt-4o-mini")
        }

        XCTAssertTrue(logger.isDone)
        let events = try aiEvents()
        XCTAssertEqual([Self.interaction, Self.toolUsed], keys(events))
        let row = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual("staging", row["environment"] as? String)
        XCTAssertEqual(0.176, (row["cost_total"] as? NSNumber)?.doubleValue)
    }

    /// Before the SDK starts the AI interface is there, and its calls record nothing.
    func test_beforeStart_callsRecordNothing() throws {
        let w101 = code("w101")
        let timer = ai().startInteraction(model: "gpt-4o", provider: nil)

        XCTAssertNil(ai().recordInteraction(sampleInteraction()))
        ai().recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: "fetch")]))
        XCTAssertNil(timer.fail(error: "timeout"))

        XCTAssertEqual(w101 + 3, code("w101"))
        startSDK(level: 1)
        XCTAssertEqual(0, try aiEvents().count)
    }
}
