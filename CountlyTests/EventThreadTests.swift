//
//  CountlyBaseTestCase.swift
//  CountlyTests
//
//  Created by Muhammad Junaid Akram on 27/12/2023.
//  Copyright © 2023 Countly. All rights reserved.
//

import XCTest
@testable import Countly

final class EventRaceReproTests: CountlyBaseTestCase {
    /// What another thread does while the start still applies its settings is ignored, like every call before the
    /// start: at each of these moments some of the queue limits, the consent requirement and the app key of the config
    /// are missing.
    func test_callsOfAnotherThread_countOnceTheStartHasAppliedItsSettings() {
        let moments = [
            "automatic tracking flags seeded", "initializing, appKey", "device ID will be initialized",
            "custom URL session configuration is set"
        ]
        for (moment, requiresConsent) in moments.flatMap({ [($0, false), ($0, true)] }) {
            let label = "\(moment), consent required: \(requiresConsent)"
            cleanupState()
            let logger = CallWhileStarting(at: moment) {
                Countly.sharedInstance().recordEvent("early")
                XCTAssertNil(Countly.sharedInstance().ai().recordInteraction(CountlyAIInteraction()), label)
            }
            let config = createBaseConfig()
            config.manualSessionHandling = true
            config.requiresConsent = requiresConsent
            config.urlSessionConfiguration = URLSessionConfiguration.ephemeral
            config.loggerDelegate = logger
            Countly.sharedInstance().start(with: config)
            XCTAssertTrue(logger.isDone, label)

            Countly.sharedInstance().giveConsent(forFeature: .events)
            Countly.sharedInstance().recordEvent("late")

            XCTAssertEqual(["late"], TestUtils.getCurrentEQ()?.map { $0.key }, label)
            XCTAssertEqual(0, TestUtils.getCurrentRQ()?.filter { $0.contains("&events=") }.count, label)
        }
    }

    /// A start on another thread while the first one still applies its settings is refused.
    func test_aSecondStart_isRefusedWhileTheFirstOneRuns() {
        let other = createBaseConfig()
        other.appKey = "other"
        let logger = CallWhileStarting(at: "initializing, appKey") {
            Countly.sharedInstance().start(with: other)
        }
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.loggerDelegate = logger
        Countly.sharedInstance().start(with: config)

        XCTAssertTrue(logger.isDone)
        XCTAssertEqual(appKey, CountlyConnectionManager.sharedInstance().appKey)
        XCTAssertTrue(CountlyCommon.sharedInstance().hasFinishedInit)
    }

    func testPreviousEventIDRace() {
        // CountlyBaseTestCase.setUpWithError purges the state, including the previous-event
        // chain, left behind by whichever class ran before this one. Without that the first
        // event asserted below inherits a `peid` from the previous test.
        let config = CountlyConfig()
        config.appKey = "appkey"
        config.host = "https://127.0.0.1"
        config.enableDebug = true
        config.requiresConsent = false
        // the tests run inside xctest, which the SDK reports as automation; the agent signal tests turn it back on
        config.disableAgentSignals = true
        config.eventSendThreshold = UInt(10_000)
        config.experimental().enablePreviousNameRecording = true
        // `CountlyConfig.experimental` is a process-wide shared object, so leaving the flag
        // set would turn previous-name recording on for every later test.
        defer { config.experimental().enablePreviousNameRecording = false }
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordEvent("warmup")

        let group = DispatchGroup()
        let workers = 8
        let iterations = 1_000

        for worker in 0..<workers {
            group.enter()
            DispatchQueue.global().async {
                for iteration in 0..<iterations {
                    let seg: [String: Any] = ["step": iteration, "flag": iteration % 2 == 0]
                    Countly.sharedInstance().recordEvent("Login Result #\(worker)-\(iteration)", segmentation: seg)
                }
                group.leave()
            }
        }

        let waitResult = group.wait(timeout: .now() + 300)
        XCTAssertEqual(waitResult, .success)

        CountlyConnectionManager.sharedInstance()?.sendEvents()

        guard let persistency = CountlyPersistency.sharedInstance() else {
            XCTFail("Persistency is not available")
            return
        }

        guard let queuedRequests = persistency.value(forKey: "queuedRequests") as? [String] else {
            XCTFail("Failed to read queued requests")
            return
        }

        struct EventPayload {
            let key: String
            let id: String
            let previousID: String
            let previousName: String
            let timestamp: TimeInterval
        }

        func extractEvents(from request: String) -> [EventPayload] {
            let params = TestUtils.parseQueryString(request)
            guard let eventsJSON = params["events"] as? String,
                  let data = eventsJSON.data(using: .utf8) else {
                return []
            }

            guard let decodedEvents = try? JSONDecoder().decode([CountlyEventStruct].self, from: data) else {
                return []
            }

            return decodedEvents.map { event in
                let previousName = (event.segmentation?[kCountlyPreviousEventName] as? String) ?? ""
                return EventPayload(key: event.key,
                                    id: event.ID,
                                    previousID: event.PEID ?? "",
                                    previousName: previousName,
                                    timestamp: event.timestamp)
            }
        }

        var queuedEvents: [EventPayload] = []
        for request in queuedRequests {
            queuedEvents.append(contentsOf: extractEvents(from: request))
        }

        XCTAssertFalse(queuedEvents.isEmpty, "No events found in queued requests")

        let expectedNonReservedCount = 1 + (workers * iterations)
        // Match only this test's own events. Filtering merely on "not reserved" also picked up a
        // custom event left by a neighbouring test whose flush completed after setUp purged the
        // queue, which showed up as one extra event and a non-empty chain at index 0.
        let nonReservedEvents = queuedEvents
            .filter { $0.key == "warmup" || $0.key.hasPrefix("Login Result #") }

        XCTAssertEqual(nonReservedEvents.count, expectedNonReservedCount)

        var mismatchSummaries: [String] = []

        for (index, event) in nonReservedEvents.enumerated() {
            if index == 0 {
                if !event.previousID.isEmpty || !event.previousName.isEmpty {
                    mismatchSummaries
                        .append("Index 0 expected empty previous metadata but found id=\(event.previousID), " +
                                "name=\(event.previousName)")
                }
                continue
            }

            let priorEvent = nonReservedEvents[index - 1]

            if event.previousID != priorEvent.id {
                mismatchSummaries
                    .append("Index \(index) id=\(event.id) expected prior id=\(priorEvent.id) but was " +
                            "\(event.previousID)")
            }

            if event.previousName != priorEvent.key {
                mismatchSummaries
                    .append("Index \(index) id=\(event.id) expected prior name=\(priorEvent.key) but was " +
                            "\(event.previousName)")
            }
        }

        XCTAssertTrue(mismatchSummaries.isEmpty, mismatchSummaries.joined(separator: "\n"))
    }
}
