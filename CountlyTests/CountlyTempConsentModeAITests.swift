//
//  CountlyTempConsentModeAITests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest

@testable import Countly

/// What the temporary consent mode does with model calls, their tool calls and their ratings.
class CountlyTempConsentModeAITests: TempConsentModeTestCase {

    // MARK: - A yes and a no

    /**
     * <pre>
     * A yes sends the model calls, tool calls and ratings of before with their own times, and a call that is still open
     * then is recorded when it ends.
     *
     * 1- Record a model call with a tool, a rating and the tool call of a run undecided, and start another call
     * 2- Verify nothing is sent and nothing is stored
     * 3- Give all consents, end the open call, and verify everything arrives, the first events with their own times
     * </pre>
     */
    func test_giveAll_sendsTheCallsOfBefore() throws {
        sdk.start(with: aiConfig())
        let recordedFrom = now()
        let info = try XCTUnwrap(ai().recordInteraction(call("before")))
        ai().recordFeedback(info, rating: .thumbsUp)
        ai().recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: "fetch")]))
        let open = ai().startInteraction(model: "open", provider: nil)
        let recordedUntil = now()
        settle()
        XCTAssertEqual([], server.received.map { $0.kind })
        XCTAssertEqual([], storedKinds())
        letTimePass()

        sdk.giveAllConsents()
        XCTAssertNotNil(open.end(usage: nil, status: .success))
        assertArrived([
            "interaction before", "tool_used search", "interaction_feedback before", "tool_used fetch",
            "interaction open"
        ])
        let times = server.received("events").first?.events.map { $0["timestamp"] as? Int64 ?? 0 } ?? []
        XCTAssertEqual(4, times.count)
        XCTAssertTrue(times.allSatisfy((recordedFrom...recordedUntil).contains), "\(times)")
    }

    /**
     * <pre>
     * A no deletes the model calls and ratings of before. A call that was open then is not recorded when it ends, also
     * not when the user says yes in between.
     *
     * 1- Record a model call and a rating undecided, and start two more calls
     * 2- Remove all consents, end the first open call, and verify it is not recorded
     * 3- Give all consents, end the second one, and verify only a call made after the yes arrives
     * </pre>
     */
    func test_removeAll_deletesTheCallsOfBefore() throws {
        sdk.start(with: aiConfig())
        let info = try XCTUnwrap(ai().recordInteraction(call("deleted")))
        ai().recordFeedback(info, rating: .thumbsUp)
        let first = ai().startInteraction(model: "open at the no", provider: nil)
        let second = ai().startInteraction(model: "open at the yes", provider: nil)

        sdk.cancelConsentForAllFeatures()
        XCTAssertNil(first.end(usage: nil, status: .success))
        XCTAssertNil(ai().recordInteraction(call("after the no")))

        sdk.giveAllConsents()
        XCTAssertNil(second.end(usage: nil, status: .success))
        XCTAssertNotNil(ai().recordInteraction(call("after the yes")))
        assertArrived(["interaction after the yes", "tool_used search"])
    }

    /**
     * <pre>
     * A call that is open when the user takes the consent back is not recorded, also when it ends after the user gave
     * it again.
     *
     * 1- Give all consents, start a call, remove all consents and give them again
     * 2- End the call and verify it is not recorded, while a call that starts then is
     * </pre>
     */
    func test_removeAllAfterAYes_theOpenCallIsNotRecorded() {
        sdk.start(with: aiConfig())
        sdk.giveAllConsents()
        let open = ai().startInteraction(model: "open at the no", provider: nil)
        sdk.cancelConsentForAllFeatures()
        sdk.giveAllConsents()

        XCTAssertNil(open.end(usage: nil, status: .success))
        let next = ai().startInteraction(model: "after the yes", provider: nil)
        XCTAssertNotNil(next.end(usage: nil, status: .success))
        assertArrived(["interaction after the yes"])
    }

    // MARK: - The end of a run and another user

    /**
     * <pre>
     * A run that ends undecided leaves nothing of its model calls, the open one included.
     *
     * 1- Record a call and start another one undecided, and end the run by halting the SDK, or by closing the app
     * 2- Verify nothing is stored, start again, give all consents, and verify no call arrives
     * </pre>
     */
    func test_endOfAnUndecidedRun_leavesNoCall() {
        for closesTheApp in [false, true] {
            sdk.start(with: aiConfig())
            XCTAssertNotNil(ai().recordInteraction(call("deleted")))
            let open = ai().startInteraction(model: "open", provider: nil)
            if closesTheApp { systemCalls("applicationWillTerminate:") }
            startAgain(with: aiConfig())
            XCTAssertNil(open.end(usage: nil, status: .success))
            XCTAssertEqual([], storedKinds())

            sdk.giveAllConsents()
            assertArrived([], "closes the app: \(closesTheApp)")
            endRun()
        }
    }

    /**
     * <pre>
     * A device ID change without merge deletes the calls of a user who has not decided. After a yes it sends the open
     * call for the user who made it.
     *
     * 1- Record a call and start another one undecided, change the device ID without merge, and end the open call
     * 2- Record a call as the next user, give all consents, and verify only this call arrives
     * 3- Start a call, change the device ID again, and verify the call arrives as incomplete for the user who made it
     * </pre>
     */
    func test_withoutMerge_theCallsStayWithTheirUser() {
        sdk.start(with: aiConfig())
        XCTAssertNotNil(ai().recordInteraction(call("deleted")))
        let deleted = ai().startInteraction(model: "open", provider: nil)
        sdk.changeDeviceIDWithoutMerge("second_user")
        XCTAssertNil(deleted.end(usage: nil, status: .success))
        XCTAssertNotNil(ai().recordInteraction(call("of the second user")))
        sdk.giveAllConsents()
        assertArrived(["interaction of the second user", "tool_used search"])
        XCTAssertTrue(server.received("events").allSatisfy { $0.parameters["device_id"] as? String == "second_user" })

        server.forgetReceived()
        let open = ai().startInteraction(model: "open", provider: nil)
        sdk.changeDeviceIDWithoutMerge("third_user")
        XCTAssertNil(open.end(usage: nil, status: .success))
        waitForRequest("events")
        settle()
        XCTAssertEqual(["interaction open"], receivedCalls())
        let request = server.received("events").first
        XCTAssertEqual("second_user", request?.parameters["device_id"] as? String)
        let segmentation = request?.events.first?["segmentation"] as? [String: Any]
        XCTAssertEqual("incomplete", segmentation?["status"] as? String)
    }

    // MARK: - Threads

    /**
     * <pre>
     * A decision or another user that comes from another thread in the middle of a call counts before or after the
     * whole call, so that none of its events is left for later.
     *
     * 1- Record a model call with a tool, the tool calls of a run and a rating undecided, and in the middle of each
     *    refuse the consent, or change the device ID without merge, on another thread
     * 2- Give all consents and verify nothing of the interrupted call is sent
     * </pre>
     */
    func test_aDecisionOnAnotherThread_leavesNothingOfTheCallItInterrupts() {
        let rating = CountlyAIFeedback(promptID: "late", rating: .thumbsUp)
        rating.score = NSNumber(value: Double.nan)
        let run = CountlyAIToolRun(
            runID: "late", tools: [CountlyAIToolCall(name: "first"), CountlyAIToolCall(name: "second")])
        let calls: [(text: String, record: () -> Void)] = [
            ("recording an AI event", { _ = self.ai().recordInteraction(self.call("late")) }),
            ("recording an AI event", { self.ai().recordToolCalls(run) }),
            ("the score must be a finite number", { self.ai().recordFeedback(rating) })
        ]
        let decisions: [(name: String, decide: () -> Void)] = [
            ("a no", { self.sdk.cancelConsentForAllFeatures() }),
            ("another user", { self.sdk.changeDeviceIDWithoutMerge("next_user") })
        ]
        for (index, (text, record)) in calls.enumerated() {
            for (name, decide) in decisions {
                let interruption = MidCallInterruption(at: text, decide)
                let config = aiConfig()
                config.internalLogLevel = CLYInternalLogLevelVerbose
                config.loggerDelegate = interruption
                sdk.start(with: config)
                record()
                let message = "call \(index), \(name)"
                XCTAssertEqual(.success, interruption.finished.wait(timeout: .now() + patience), message)

                sdk.giveAllConsents()
                assertArrived([], message)
                endRun()
            }
        }
    }

    /**
     * <pre>
     * The run ID provider of the app runs without a lock of the SDK, and a call that was refused meanwhile is dropped.
     *
     * 1- Have the provider remove all consents on another thread, and wait until that is done
     * 2- Record a call without a run ID undecided and verify the provider did not wait in vain and nothing is recorded
     * 3- Start a call the same way, give all consents, and verify it is not recorded when it ends
     * </pre>
     */
    func test_aRefusalWhileTheRunIDProviderRuns_dropsTheCall() {
        var outcomes: [DispatchTimeoutResult] = []
        let refuse = { self.onAnotherThread { self.sdk.cancelConsentForAllFeatures() } }
        sdk.start(
            with: aiConfig {
                $0.setRunIDProvider {
                    outcomes.append(refuse())
                    return "run-1"
                }
            })
        XCTAssertNil(ai().recordInteraction(call("recorded")))
        sdk.giveAllConsents()
        let open = ai().startInteraction(model: "started", provider: nil)
        sdk.giveAllConsents()
        XCTAssertNil(open.end(usage: nil, status: .success))

        XCTAssertEqual([.success, .success], outcomes)
        assertArrived([])
    }

    /**
     * <pre>
     * The prompt callback of the app runs without a lock of the SDK, also for a call that a change of the user ends, so
     * it can wait for another thread that records.
     *
     * 1- Have the callback record an event on another thread, and wait until that is done
     * 2- Record a call undecided, start another one and change the device ID without merge
     * 3- Verify the callback got both calls and never waited in vain
     * </pre>
     */
    func test_thePromptCallback_canWaitForAnotherThread() {
        var outcomes: [String: DispatchTimeoutResult] = [:]
        sdk.start(
            with: aiConfig {
                $0.setPromptCallback { info in
                    outcomes[info.model] = self.onAnotherThread { self.sdk.recordEvent("from the callback") }
                }
            })
        XCTAssertNotNil(ai().recordInteraction(call("recorded")))
        let open = ai().startInteraction(model: "open", provider: nil)
        sdk.changeDeviceIDWithoutMerge("next_user")

        XCTAssertNil(open.end(usage: nil, status: .success))
        XCTAssertEqual(["recorded": .success, "open": .success], outcomes)
    }

    // MARK: - Helpers

    /// The AI interface of the SDK.
    private func ai() -> CountlyAI { sdk.ai() }

    /// A configuration whose user has not decided, with an event for each tool call, and without sessions of its own.
    private func aiConfig(_ adjust: (CountlyAIConfig) -> Void = { _ in }) -> CountlyConfig {
        let config = undecidedConfig()
        config.manualSessionHandling = true
        config.ai().setObservabilityLevel(1)
        adjust(config.ai())
        return config
    }

    /// A model call that used one tool.
    private func call(_ model: String) -> CountlyAIInteraction {
        let interaction = CountlyAIInteraction()
        interaction.model = model
        interaction.status = .success
        interaction.tools = [CountlyAIToolCall(name: "search")]
        return interaction
    }

    /// Runs a block on another thread, and returns whether it ended while this thread waited for it.
    private func onAnotherThread(_ block: @escaping () -> Void) -> DispatchTimeoutResult {
        let ended = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            block()
            ended.signal()
        }
        return ended.wait(timeout: .now() + patience)
    }

    /// The AI events the server has, each by its key without the common part, and the tool or the model it names.
    private func receivedCalls() -> [String] {
        server.received("events").flatMap { $0.events }.compactMap { event in
            guard let key = event["key"] as? String, key.hasPrefix("[CLY]_llm_") else { return nil }
            let segmentation = event["segmentation"] as? [String: Any]
            let name = segmentation?["tool_name"] ?? segmentation?["model"] ?? ""
            return "\(key.dropFirst("[CLY]_llm_".count)) \(name)"
        }
    }

    /// Records an event of the app, sends everything, and verifies which AI events the server has once that arrived.
    private func assertArrived(
        _ expected: [String], _ message: String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        sdk.recordEvent("last")
        sdk.attemptToSendStoredRequests()
        let arrived = TestUtils.waitUntil("the last event to arrive", timeout: patience) {
            self.server.received("events").flatMap { $0.events }.contains { $0["key"] as? String == "last" }
        }
        XCTAssertTrue(arrived, "\(message), no last event", file: file, line: line)
        XCTAssertEqual(expected, receivedCalls(), message, file: file, line: line)
    }
}
