//
//  CountlyAILogTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// AI observability: what the calls of the app and the options of the config leave in the log.
class CountlyAILogTests: CountlyAITestCase {
    /// What a user or a model wrote, and what a tool was given.
    private let texts = ["asked text", "answered text", "reasoned text", "error text", "comment text", "argument text"]
    private let logger = InfoLineRecorder()

    /// Every call the app can make leaves one line at the info level, which names the method and says what the call is
    /// about. No line quotes a text or an argument, because the server can ask for the log.
    func test_everyCall_leavesOneLineThatQuotesNoText() throws {
        startSDK(level: 2) { $0.loggerDelegate = self.logger }
        var recorded: CountlyAIPromptInfo?
        assertLine(
            "CountlyAI recordInteraction:",
            ["model: gpt-4o-mini-2024-07-18", "provider: openai", "threadID: support-chat-91c2", "toolCount: 1"]
        ) {
            recorded = ai().recordInteraction(interactionWithTexts())
        }

        let info = try XCTUnwrap(recorded)
        assertLine("CountlyAI recordFeedbackForPromptInfo:rating:", ["runID: \(info.runID)", "rating: [1]"]) {
            ai().recordFeedback(info, rating: .thumbsDown)
        }
        assertLine(
            "CountlyAI recordFeedbackWithPromptID:runID:rating:",
            ["promptID: [event-1]", "runID: [run-1]", "rating: [0]"]
        ) {
            ai().recordFeedback(promptID: "event-1", runID: "run-1", rating: .thumbsUp)
        }

        let feedback = CountlyAIFeedback(promptID: "run-2", ratingLabel: "4 stars")
        feedback.comment = "comment text"
        assertLine(
            "CountlyAI recordFeedback:", ["promptID: run-2", "rating: 4 stars", "commentProvided: YES"]
        ) {
            ai().recordFeedback(feedback)
        }

        let run = CountlyAIToolRun(runID: "run-3", tools: try XCTUnwrap(interactionWithTexts().tools))
        assertLine("CountlyAI recordToolCalls:", ["runID: run-3", "toolCount: 1"]) {
            ai().recordToolCalls(run)
        }
        XCTAssertEqual(6, try aiEvents().filter { $0["key"] as? String != Self.parameter }.count)
    }

    /// The calls of a timer leave one line each. The first token leaves one for the call that counts only, because an
    /// app can report every token of an answer.
    func test_everyCallOfATimer_leavesOneLineThatQuotesNoText() {
        startSDK(level: 2) { $0.loggerDelegate = self.logger }
        var timers: [CountlyAIInteractionTimer] = []
        for _ in 0..<3 {
            assertLine(
                "CountlyAI startInteractionWithModel:provider:", ["model: [gpt-4o]", "provider: [azure]"]
            ) {
                timers.append(ai().startInteraction(model: "gpt-4o", provider: "azure"))
            }
        }

        assertLine("CountlyAIInteractionTimer firstToken", ["model: [gpt-4o]"]) {
            timers[0].firstToken()
            timers[0].firstToken()
        }
        assertLine(
            "CountlyAIInteractionTimer endWithUsage:status:",
            ["model: [gpt-4o]", "status: [1]", "usageProvided: [YES]"]
        ) {
            timers[0].end(usage: CountlyAIUsage(input: 1, output: 2), status: .success)
        }
        assertLine(
            "CountlyAIInteractionTimer endWithInteraction:", ["model: [gpt-4o]", "threadID: support-chat-91c2"]
        ) {
            timers[1].end(interactionWithTexts())
        }
        assertLine("CountlyAIInteractionTimer failWithError:", ["model: [gpt-4o]", "errorProvided: [YES]"]) {
            timers[2].fail(error: "error text")
        }
        XCTAssertEqual([], logger.lines { timers[0].firstToken() })
    }

    /// The options are logged when the SDK starts, and code of the app only as given or not.
    func test_start_logsTheOptions() {
        let lines = logger.lines {
            startSDK(level: 1) { config in
                config.loggerDelegate = self.logger
                config.ai().setEnvironment("staging")
                config.ai().setSource("chat")
                config.ai().setTags(["beta", "ios"])
                config.ai().setRunIDProvider { "run-1" }
            }
        }

        XCTAssertEqual(1, lines.count, "\(lines)")
        for detail in [
            "observabilityLevel: [1]", "environment: [staging]", "source: [chat]", "tagCount: [2]",
            "modelPriceCount: [0]", "runIDProviderProvided: [YES]", "promptCallbackProvided: [NO]"
        ] {
            XCTAssertTrue(lines.joined().contains(detail), "\(detail) is missing in \(lines)")
        }
    }

    /// The sample call with every text a call can carry.
    private func interactionWithTexts() -> CountlyAIInteraction {
        let interaction = sampleInteraction()
        interaction.textInput = "asked text"
        interaction.textOutput = "answered text"
        interaction.textReasoning = "reasoned text"
        interaction.error = "error text"
        interaction.tools?.first?.arguments = ["customer": "argument text"]
        return interaction
    }

    /// Runs the call and asserts its one line: it opens with the method, holds the details and quotes no text.
    private func assertLine(_ method: String, _ details: [String], line: UInt = #line, _ call: () -> Void) {
        let lines = logger.lines(of: call)
        XCTAssertEqual(1, lines.count, "\(method) \(lines)", line: line)
        let logged = lines.joined(separator: "\n")
        XCTAssertTrue(logged.contains(" -[\(method)] "), "\(method) is missing in \(logged)", line: line)
        for detail in details {
            XCTAssertTrue(logged.contains(detail), "\(detail) is missing in \(logged)", line: line)
        }
        for text in texts {
            XCTAssertFalse(logged.contains(text), "\(text) is quoted in \(logged)", line: line)
        }
    }
}

/// Keeps the lines that the AI classes log at the info level.
private final class InfoLineRecorder: NSObject, CountlyLoggerDelegate {
    private var kept: [String] = []

    /// The lines that are logged while the call runs.
    func lines(of call: () -> Void) -> [String] {
        kept = []
        call()
        return kept
    }

    /// Keeps a line of an AI class at the info level.
    func internalLog(_ log: String, with level: CLYInternalLogLevel) {
        guard level == CLYInternalLogLevelInfo, log.contains("[CountlyAI") else { return }
        kept.append(log)
    }
}
