//
//  CountlyAIFeedbackTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// AI observability: the rating event of an answer, by a feedback, by the IDs of a recorded call or by raw IDs, and
/// what makes the SDK leave a rating out.
class CountlyAIFeedbackTests: CountlyAITestCase {

    /// A rating names what it rates (a run, or one call of a run) and its kind: binary, score, category or other.
    func test_feedback_namesWhatItRatesAndItsKind() throws {
        startSDK { config in
            config.ai().setEnvironment("staging")
            config.ai().setTags(["team,support", "beta"])
        }
        let first = CountlyAIFeedback(promptID: "run-1", rating: .thumbsDown)
        first.category = "irrelevant_answer"
        first.comment = "Wrong order"
        first.model = "gpt-4o"
        first.provider = "openai.chat"
        first.threadID = "th-1"
        first.agentName = "support-agent"
        let scored = CountlyAIFeedback(promptID: "gen-2", ratingLabel: "answer_relevancy")
        scored.runID = "run-1"
        scored.score = 0.8
        let categorized = CountlyAIFeedback(promptID: "run-1", ratingLabel: "flagged")
        categorized.category = "harmful"

        ai().recordFeedback(first)
        ai().recordFeedback(scored)
        ai().recordFeedback(categorized)
        ai().recordFeedback(CountlyAIFeedback(promptID: "run-1", ratingLabel: "flagged"))

        let rows = byKey(try aiEvents(), Self.feedback)
        XCTAssertEqual(4, rows.count)
        let linkFields = ["prompt_id", "run_id", "parent_event_key", "rating_kind"]
        let links = rows.map { row in linkFields.map { row[$0] as? String ?? "" } }
        XCTAssertEqual([
            ["run-1", "run-1", "run", "binary"],
            ["gen-2", "run-1", Self.interaction, "score"],
            ["run-1", "run-1", "run", "category"],
            ["run-1", "run-1", "run", "other"]
        ], links)
        let envelope = try at(rows, 0).filter { Self.envelope.contains($0.key) && $0.key != "event_id" }
        assertSegmentation([
            "run_id": "run-1", "schema_version": 2, "sdk_version": TestUtils.SDK_VERSION,
            "sdk_core_version": TestUtils.SDK_VERSION, "sdk_adapter": "manual", "environment": "staging",
            "source": "api", "thread_id": "th-1", "tags": "team\u{ff0c}support,beta"
        ], envelope)
        XCTAssertTrue(isLowercaseUUID(try at(rows, 0)["event_id"] as? String))
        assertSegmentation([
            "prompt_id": "run-1",
            "parent_event_key": "run",
            "rating": "thumbs_down",
            "rating_kind": "binary",
            "category": "irrelevant_answer",
            "comment": "Wrong order",
            "model": "gpt-4o",
            "provider": "openai",
            "agent_name": "support-agent"
        ], withoutEnvelope(try at(rows, 0)))
        XCTAssertEqual(0.8, try at(rows, 1)["score"] as? Double)
    }

    /// Rating by the IDs of a recorded call rates its run and names the model, provider and conversation of the call; a
    /// model or provider that was not known is left out.
    func test_feedbackByPromptInfo_ratesTheRunOfTheCall() throws {
        startSDK()
        let info = try XCTUnwrap(ai().recordInteraction(sampleInteraction()))
        let unknown = try XCTUnwrap(ai().recordInteraction(CountlyAIInteraction()))

        ai().recordFeedback(info, rating: .thumbsUp)
        ai().recordFeedback(unknown, rating: .thumbsDown)

        let rows = byKey(try aiEvents(), Self.feedback)
        XCTAssertEqual(2, rows.count)
        XCTAssertEqual(info.runID, try at(rows, 0)["run_id"] as? String)
        XCTAssertEqual("support-chat-91c2", try at(rows, 0)["thread_id"] as? String)
        assertSegmentation([
            "prompt_id": info.runID,
            "parent_event_key": "run",
            "rating": "thumbs_up",
            "rating_kind": "binary",
            "model": "gpt-4o-mini-2024-07-18",
            "provider": "openai"
        ], withoutEnvelope(try at(rows, 0)))
        XCTAssertNil(try at(rows, 1)["thread_id"])
        assertSegmentation(
            ["prompt_id": unknown.runID, "parent_event_key": "run", "rating": "thumbs_down", "rating_kind": "binary"],
            withoutEnvelope(try at(rows, 1)))
    }

    /// Rating by the IDs a backend returned: an event ID with its run rates one call, a run ID alone rates the run.
    func test_feedbackByRawIDs_ratesACallOrARun() throws {
        startSDK()

        ai().recordFeedback(promptID: "evt-1", runID: "run-1", rating: .thumbsDown)
        ai().recordFeedback(promptID: "run-2", runID: nil, rating: .thumbsUp)

        let rows = byKey(try aiEvents(), Self.feedback)
        XCTAssertEqual(2, rows.count)
        assertSegmentation(
            [
                "prompt_id": "evt-1", "parent_event_key": Self.interaction, "rating": "thumbs_down",
                "rating_kind": "binary"
            ], withoutEnvelope(try at(rows, 0)))
        XCTAssertEqual("run-1", try at(rows, 0)["run_id"] as? String)
        assertSegmentation(
            ["prompt_id": "run-2", "parent_event_key": "run", "rating": "thumbs_up", "rating_kind": "binary"],
            withoutEnvelope(try at(rows, 1)))
        XCTAssertEqual("run-2", try at(rows, 1)["run_id"] as? String)
    }

    /// Ratings need the events consent: without it nothing is recorded, with it the rating is recorded.
    func test_feedback_needsTheEventsConsent() throws {
        startSDK { config in
            config.requiresConsent = true
            config.consents = [.viewTracking, .crashReporting]
        }

        ai().recordFeedback(CountlyAIFeedback(promptID: "run-1", rating: .thumbsUp))
        ai().recordFeedback(promptID: "run-1", runID: nil, rating: .thumbsUp)
        XCTAssertEqual(0, try aiEvents().count)

        Countly.sharedInstance().giveConsent(forFeatures: [.events])
        ai().recordFeedback(promptID: "run-1", runID: nil, rating: .thumbsUp)
        XCTAssertEqual([Self.feedback], keys(try aiEvents()))
    }

    /// Ratings that miss what they need are ignored with one log code each.
    func test_invalidRatings_areIgnoredWithAWarning() throws {
        startSDK()
        let w700 = code("w700")
        let module = try XCTUnwrap(CountlyAIInternal.sharedInstance())

        module.recordFeedback(nil as CountlyAIFeedback?, method: "recordFeedback")
        module.recordFeedback(nil as CountlyAIPromptInfo?, rating: .thumbsUp, method: "recordFeedback")
        ai().recordFeedback(CountlyAIFeedback(promptID: "", rating: .thumbsUp))
        ai().recordFeedback(CountlyAIFeedback(promptID: "run-1", rating: CLYAIRating(rawValue: 7)!))
        ai().recordFeedback(CountlyAIFeedback(promptID: "run-1", ratingLabel: " "))
        ai().recordFeedback(promptID: " ", runID: nil, rating: .thumbsUp)
        ai().recordFeedback(promptID: "run-1", runID: nil, rating: CLYAIRating(rawValue: -1)!)

        XCTAssertEqual(0, try aiEvents().count)
        XCTAssertEqual(w700 + 7, code("w700"))
    }

    /// A score that is not a finite number is left out with a log code, and the rest of the rating is recorded.
    func test_scoreThatIsNotFinite_isLeftOut() throws {
        startSDK()
        let w750 = code("w750")
        let feedback = CountlyAIFeedback(promptID: "run-1", rating: .thumbsUp)
        feedback.score = NSNumber(value: Double.nan)

        ai().recordFeedback(feedback)

        let row = try at(byKey(try aiEvents(), Self.feedback), 0)
        XCTAssertEqual("binary", row["rating_kind"] as? String)
        XCTAssertNil(row["score"])
        XCTAssertEqual(w750 + 1, code("w750"))
    }

    /// While the server turns tracking off no rating is recorded, with one log code for each call.
    func test_serverTrackingOff_recordsNoRating() throws {
        startSDK { config in
            config.sdkBehaviorSettings = ServerConfigBuilder().tracking(false).build()
        }
        let w505 = code("w505")

        ai().recordFeedback(promptID: "run-1", runID: nil, rating: .thumbsUp)
        ai().recordFeedback(CountlyAIFeedback(promptID: "run-1", ratingLabel: "flagged"))

        XCTAssertEqual(0, try queuedEvents().count)
        XCTAssertEqual(w505 + 2, code("w505"))
    }
}
