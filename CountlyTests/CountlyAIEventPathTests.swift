//
//  CountlyAIEventPathTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// AI observability: the way of the AI events through the SDK, past consent, server switches, limits and the order and
/// the times of the queue.
class CountlyAIEventPathTests: CountlyAITestCase {
    /// AI events need the events consent: without it nothing is recorded, with it the call is recorded.
    func test_aiEvents_needTheEventsConsent() throws {
        startSDK(level: 1) { config in
            config.requiresConsent = true
            config.consents = [.viewTracking, .crashReporting]
        }

        XCTAssertNil(ai().recordInteraction(sampleInteraction()))
        ai().recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: "fetch")]))
        XCTAssertEqual(0, try aiEvents().count)

        Countly.sharedInstance().giveConsent(forFeatures: [.events])
        XCTAssertNotNil(ai().recordInteraction(sampleInteraction()))
        XCTAssertEqual([Self.interaction, Self.toolUsed], keys(try aiEvents()))
    }

    /// The server can require consent while the app runs. What was recorded before is sent, a call that is still open
    /// then is not recorded, and calls are recorded again once the requirement is lifted.
    func test_consentRequirementThatChangesWhileRunning_decidesWhichCallsAreRecorded() throws {
        startSDK()
        XCTAssertNotNil(ai().recordInteraction(sampleInteraction()))
        let open = ai().startInteraction(model: "gpt-4o", provider: nil)

        CountlyConsentManager.sharedInstance().applyConsentRequirement(true)
        XCTAssertNil(open.end(usage: nil, status: .success))
        XCTAssertNil(ai().recordInteraction(sampleInteraction()))
        XCTAssertEqual(["success"], byKey(try sentEvents(), Self.interaction).map { $0["status"] as? String })

        CountlyConsentManager.sharedInstance().applyConsentRequirement(false)
        XCTAssertNotNil(ai().recordInteraction(sampleInteraction()))
        XCTAssertEqual(2, byKey(try sentEvents(), Self.interaction).count)
    }

    /// The run ID provider is code of the app. When the events consent is withdrawn, another user comes or the SDK
    /// starts again while it runs, the call it runs for is not recorded, also not for that user or in that run.
    func test_whatChangesWhileTheRunIDProviderRuns_dropsTheCall() throws {
        let changes: [String: () -> Void] = [
            "no consent": { Countly.sharedInstance().cancelConsent(forFeature: .events) },
            "another user": {
                Countly.sharedInstance().changeDeviceIDWithoutMerge("second_user")
                Countly.sharedInstance().giveConsent(forFeature: .events)
            },
            "another run": {
                Countly.sharedInstance().halt(true)
                self.startSDK()
            }
        ]
        for (name, change) in changes {
            for isTimed in [false, true] {
                var answers = 0
                startSDK { config in
                    config.requiresConsent = true
                    config.consents = [.events]
                    config.ai().setRunIDProvider {
                        answers += 1
                        change()
                        return "run-1"
                    }
                }
                let info =
                    isTimed
                    ? ai().startInteraction(model: "gpt-4o", provider: nil).end(usage: nil, status: .success)
                    : ai().recordInteraction(sampleInteraction())

                XCTAssertEqual(1, answers, name)
                XCTAssertNil(info, "\(name), timed: \(isTimed)")
                XCTAssertEqual([], keys(try aiEvents()), "\(name), timed: \(isTimed)")
                Countly.sharedInstance().halt(true)
            }
        }
    }

    /// AI events recorded through the AI interface are internal: the server's custom event switch and event filter do
    /// not drop them. A raw event with the same key stays a custom event and is dropped.
    func test_aiEvents_areInternal_serverSwitchesAndFiltersDoNotDropThem() throws {
        startSDK { config in
            config.sdkBehaviorSettings = ServerConfigBuilder()
                .customEventTracking(false).eventBlacklist([Self.interaction]).build()
        }

        Countly.sharedInstance().recordEvent("custom")
        Countly.sharedInstance().recordEvent(Self.interaction)
        XCTAssertNotNil(ai().recordInteraction(sampleInteraction()))

        let events = try queuedEvents()
        XCTAssertEqual([Self.interaction], keys(events))
        XCTAssertEqual("manual", try at(byKey(events, Self.interaction), 0)["sdk_adapter"] as? String)
    }

    /// A raw event with an AI key keeps the custom event path: the value limit cuts it and it joins the chain of custom
    /// events.
    func test_rawEventWithAnAIKey_keepsTheCustomEventPath() throws {
        startSDK()

        Countly.sharedInstance().recordEvent(
            Self.interaction, segmentation: ["model": String(repeating: "a", count: 300)])

        let raw = try at(try queuedEvents(), 0)
        XCTAssertEqual(Self.interaction, raw["key"] as? String)
        XCTAssertEqual(256, (raw["segmentation"] as? [String: Any])?["model"].map { ($0 as? String ?? "").count })
        XCTAssertEqual("", raw["peid"] as? String)
    }

    /// AI events do not move the chain of custom events: they carry no previous event ID and the next custom event
    /// points at the custom event before them.
    func test_aiEvents_doNotMoveTheChainOfCustomEvents() throws {
        startSDK()

        Countly.sharedInstance().recordEvent("first")
        XCTAssertNotNil(ai().recordInteraction(sampleInteraction()))
        Countly.sharedInstance().recordEvent("second")

        let events = try queuedEvents()
        XCTAssertEqual(["first", Self.interaction, "second"], keys(events))
        XCTAssertNil(try at(events, 1)["peid"])
        XCTAssertEqual(try at(events, 0)["id"] as? String, try at(events, 2)["peid"] as? String)
    }

    /// With visibility tracking on, AI events carry the visibility key like every other event, and never the previous
    /// event and current view names that only custom events carry.
    func test_aiEvents_carryTheVisibilityKeyButNoViewNames() throws {
        startSDK { config in
            config.experimental().enableVisibiltyTracking = true
            config.experimental().enablePreviousNameRecording = true
        }
        defer {
            CountlyConfig().experimental().enableVisibiltyTracking = false
            CountlyConfig().experimental().enablePreviousNameRecording = false
        }

        Countly.sharedInstance().recordEvent("custom")
        XCTAssertNotNil(ai().recordInteraction(sampleInteraction()))

        let events = try queuedEvents()
        XCTAssertEqual(["custom", Self.interaction], keys(events))
        let custom = try XCTUnwrap(try at(events, 0)["segmentation"] as? [String: Any])
        XCTAssertNotNil(custom["cly_pen"])
        let segmentation = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual(1, segmentation["cly_v"] as? Int)
        XCTAssertNil(segmentation["cly_pen"])
        XCTAssertNil(segmentation["cly_cvn"])
    }

    /// The internal limits cut the strings the app gives, but not the SDK's own keys and values, not the previews (they
    /// have caps of their own) and not the number of fields.
    func test_limits_cutGivenTextButKeepOwnValuesPreviewsAndEveryField() throws {
        startSDK(level: 2) { config in
            config.sdkInternalLimits().setMaxValueSize(10)
            config.sdkInternalLimits().setMaxSegmentationValues(2)
            config.sdkInternalLimits().setMaxKeyLength(5)
        }
        let w202 = code("w202")
        let interaction = sampleInteraction()
        interaction.textInput = String(repeating: "a", count: 250)
        interaction.error = String(repeating: "x", count: 50)
        let tool = CountlyAIToolCall(name: "search_orders_by_customer")
        tool.arguments = ["query": String(repeating: "y", count: 40)]
        interaction.tools = [tool]

        XCTAssertNotNil(ai().recordInteraction(interaction))

        let events = try aiEvents()
        let parent = try at(byKey(events, Self.interaction), 0)
        XCTAssertEqual("gpt-4o-min", parent["model"] as? String)
        XCTAssertEqual(String(repeating: "x", count: 10), parent["error"] as? String)
        XCTAssertEqual("support-ch", parent["thread_id"] as? String)
        XCTAssertEqual("api.openai", parent["api_host"] as? String)
        assertSegmentation(Self.sampleCosts, costs(parent))
        XCTAssertEqual(Self.interaction, parent["parent_event_key"] as? String)
        XCTAssertEqual(176, parent["usage_input_fresh"] as? Int)
        XCTAssertEqual("search_ord", parent["tools_requested"] as? String)
        XCTAssertEqual(String(repeating: "a", count: 199) + Self.marker, parent["text_input_preview"] as? String)
        XCTAssertTrue(isLowercaseUUID(parent["run_id"] as? String))
        XCTAssertGreaterThan(parent.count, 30)
        let param = try at(byKey(events, Self.parameter), 0)
        XCTAssertEqual("query", param["param_name"] as? String)
        XCTAssertEqual(String(repeating: "y", count: 40), param["param_value"] as? String)
        XCTAssertGreaterThanOrEqual(code("w202") - w202, 6)
    }

    /// The IDs that join the events of a run are sent whole, however small the value size limit is; other IDs are cut
    /// to it.
    func test_theIDsThatJoinEvents_areNeverCut() throws {
        let runID = UUID().uuidString.lowercased()
        let parentID = UUID().uuidString.lowercased()
        let providedID = UUID().uuidString.lowercased()
        startSDK(level: 2) { config in
            config.sdkInternalLimits().setMaxValueSize(20)
            config.ai().setRunIDProvider { providedID }
        }
        let tool = CountlyAIToolCall(name: "search")
        tool.arguments = ["q": "x"]
        let interaction = CountlyAIInteraction()
        interaction.runID = runID
        interaction.parentRunID = parentID
        interaction.threadID = String(repeating: "t", count: 30)
        interaction.tools = [tool]

        let info = try XCTUnwrap(ai().recordInteraction(interaction))
        ai().recordToolCalls(CountlyAIToolRun(runID: runID, tools: [tool]))
        ai().recordFeedback(CountlyAIFeedback(promptID: runID, rating: .thumbsUp))
        ai().recordFeedback(promptID: info.eventID, runID: runID, rating: .thumbsDown)
        ai().recordFeedback(info, rating: .thumbsUp)
        let provided = try XCTUnwrap(ai().recordInteraction(CountlyAIInteraction()))

        XCTAssertEqual(runID, info.runID)
        XCTAssertEqual(providedID, provided.runID)
        let events = try aiEvents()
        let rows = events.map { $0["segmentation"] as? [String: Any] ?? [:] }
        XCTAssertEqual(
            [
                Self.interaction, Self.toolUsed, Self.parameter, Self.toolUsed, Self.parameter, Self.feedback,
                Self.feedback, Self.feedback, Self.interaction
            ], keys(events))
        XCTAssertEqual(Array(repeating: runID, count: 8) + [providedID], rows.map { $0["run_id"] as? String })
        XCTAssertEqual(
            [info.eventID, info.eventID, info.eventID, runID, runID, runID, info.eventID, runID, provided.eventID],
            rows.map { $0["prompt_id"] as? String })
        XCTAssertEqual(parentID, try at(rows, 0)["parent_prompt_id"] as? String)
        XCTAssertEqual(String(repeating: "t", count: 20), try at(rows, 0)["thread_id"] as? String)
    }

    /// Every event of one call gets the same time, and a valid end time of the app wins over the time of recording.
    func test_everyEventOfOneCall_getsTheSameTime_andEndedAtWins() throws {
        startSDK(level: 2)
        let endedMs = Int64(Date().timeIntervalSince1970 * 1000) - 3_600_000
        let ended = Date(timeIntervalSince1970: Double(endedMs) / 1000)
        let before = Int64(Date().timeIntervalSince1970 * 1000)
        let first = sampleInteraction()
        first.endedAt = ended

        XCTAssertNotNil(ai().recordInteraction(first))
        XCTAssertNotNil(ai().recordInteraction(sampleInteraction()))

        let events = try aiEvents()
        XCTAssertEqual(6, events.count)
        let calendar = Calendar(identifier: .gregorian)
        for event in events.prefix(3) {
            XCTAssertEqual(endedMs, (event["timestamp"] as? NSNumber)?.int64Value)
            XCTAssertEqual(calendar.component(.hour, from: ended), event["hour"] as? Int)
            XCTAssertEqual(calendar.component(.weekday, from: ended) - 1, event["dow"] as? Int)
        }
        let second = try XCTUnwrap((try at(events, 3)["timestamp"] as? NSNumber)?.int64Value)
        XCTAssertGreaterThanOrEqual(second, before)
        for event in events.dropFirst(3) {
            XCTAssertEqual(second, (event["timestamp"] as? NSNumber)?.int64Value)
        }
    }

    /// An end time that is no date, such as milliseconds given as seconds, is replaced by the time of recording.
    func test_anEndTimeThatIsNoDate_isReplacedByTheCurrentTime() throws {
        startSDK(level: 1)
        let w750 = code("w750")
        let start = Int64(Date().timeIntervalSince1970 * 1000)
        for seconds in [1_767_225_600_000, 253_402_300_800, 1e30, Double.infinity, Double.nan] {
            let interaction = CountlyAIInteraction()
            interaction.endedAt = Date(timeIntervalSince1970: seconds)
            XCTAssertNotNil(ai().recordInteraction(interaction))
        }
        let run = CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: "fetch")])
        run.endedAt = Date(timeIntervalSince1970: 1e30)
        ai().recordToolCalls(run)
        let last = CountlyAIInteraction()
        last.endedAt = Date(timeIntervalSince1970: 253_402_300_799)
        XCTAssertNotNil(ai().recordInteraction(last))

        let times = try sentEvents().compactMap { ($0["timestamp"] as? NSNumber)?.int64Value }
        XCTAssertEqual(7, times.count)
        for time in times.prefix(6) {
            XCTAssertTrue((start...start + 60_000).contains(time), "\(time) is not now")
        }
        XCTAssertEqual(253_402_300_799_000, times.last)
        XCTAssertEqual(w750 + 6, code("w750"))
    }

    /// While the server turns tracking off nothing is recorded, with one log code for each call.
    func test_serverTrackingOff_recordsNothing() throws {
        startSDK(level: 1) { config in
            config.sdkBehaviorSettings = ServerConfigBuilder().tracking(false).build()
        }
        let w505 = code("w505")

        XCTAssertNil(ai().recordInteraction(sampleInteraction()))
        ai().recordToolCalls(CountlyAIToolRun(runID: "run-1", tools: [CountlyAIToolCall(name: "fetch")]))

        XCTAssertEqual(0, try queuedEvents().count)
        XCTAssertEqual(w505 + 2, code("w505"))
    }
}
