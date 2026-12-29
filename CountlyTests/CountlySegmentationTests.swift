//
//  CountlyEventTests.swift
//  CountlyTests
//
//  Created by Muhammad Junaid Akram on 25/06/2024.
//  Copyright © 2024 Countly. All rights reserved.
//

import Foundation
import Foundation
import XCTest
@testable import Countly

class CountlySegmentationTests: CountlyBaseTestCase {

    /// A character that the limits would cut in half, such as an emoji, is left out whole: half of it is text JSON can
    /// not hold, and the queue would drop the event.
    func test_limits_doNotSplitACharacter() throws {
        cleanupState()
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        config.eventSendThreshold = 100
        config.sdkInternalLimits().setMaxValueSize(10)
        config.sdkInternalLimits().setMaxKeyLength(10)
        Countly.sharedInstance().start(with: config)
        let split = String(repeating: "a", count: 9) + "\u{1F600}b"

        Countly.sharedInstance().recordEvent("k" + split, segmentation: [split: split])
        Countly.sharedInstance().recordEvent(
            "whole", segmentation: ["key": String(repeating: "a", count: 8) + "\u{1F600}b"])

        let recorded = try XCTUnwrap(
            CountlyPersistency.sharedInstance().value(forKey: "recordedEvents") as? [CountlyEvent])
        XCTAssertEqual(["kaaaaaaaaa", "whole"], recorded.map { $0.key })
        XCTAssertEqual("aaaaaaaaa", recorded[0].segmentation["aaaaaaaaa"] as? String)
        XCTAssertEqual("aaaaaaaa\u{1F600}", recorded[1].segmentation["key"] as? String)
        XCTAssertTrue(recorded.allSatisfy { JSONSerialization.isValidJSONObject($0.dictionaryRepresentation()) })
    }

    /// A number that is infinite, or as large as a number gets, costs neither its event nor the others of the batch.
    func test_anInfiniteOrHugeNumber_costsNoEvent() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordEvent("before")
        Countly.sharedInstance().recordEvent(
            "infinite", segmentation: ["ratio": Double.infinity, "list": [-Double.infinity, 1]], count: 1,
            sum: .infinity, duration: .infinity)
        Countly.sharedInstance().recordEvent(
            "huge", segmentation: ["ratio": Double.greatestFiniteMagnitude], count: 1, sum: .greatestFiniteMagnitude,
            duration: .greatestFiniteMagnitude)
        CountlyConnectionManager.sharedInstance().sendEvents()

        let queued = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("&events=") })
        let events = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: Data(XCTUnwrap(TestUtils.parseQueryString(queued)["events"] as? String).utf8)) as? [[String: Any]]
        )
        XCTAssertEqual(["before", "infinite", "huge"], events.map { $0["key"] as? String })
        XCTAssertEqual(["list": [1]] as NSDictionary, events[1]["segmentation"] as? NSDictionary)
        XCTAssertFalse(events[1].keys.contains("sum") || events[1].keys.contains("dur"))
        XCTAssertEqual(
            [Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude],
            ["sum", "dur"].map { events[2][$0] as? Double })
        XCTAssertEqual(
            ["ratio": Double.greatestFiniteMagnitude] as NSDictionary, events[2]["segmentation"] as? NSDictionary)
    }

    /// Half of a character, which JSON can not hold, goes out as the replacement character in every text of an event.
    /// It costs neither its event nor the others of the batch, and the stored queue holds what is sent.
    func test_halfACharacter_costsNoEvent() throws {
        let half = TestUtils.halfCharacter
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordEvent("before")
        Countly.sharedInstance().recordEvent(half, segmentation: ["value": half, "list": [half, "whole \u{1F600}"]])
        Countly.sharedInstance().recordEvent("key", segmentation: [half: 1])
        CountlyConnectionManager.sharedInstance().sendEvents()

        let queued = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("&events=") })
        let events = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: Data(XCTUnwrap(TestUtils.parseQueryString(queued)["events"] as? String).utf8)) as? [[String: Any]]
        )
        XCTAssertEqual(["before", "a\u{FFFD}b", "key"], events.map { $0["key"] as? String })
        XCTAssertEqual(
            ["value": "a\u{FFFD}b", "list": ["a\u{FFFD}b", "whole \u{1F600}"]] as NSDictionary,
            events[1]["segmentation"] as? NSDictionary)
        XCTAssertEqual(["a\u{FFFD}b": 1] as NSDictionary, events[2]["segmentation"] as? NSDictionary)

        CountlyPersistency.sharedInstance().saveToFileSync()
        Countly.sharedInstance().halt(false)
        Countly.sharedInstance().start(with: config)
        XCTAssertEqual(true, TestUtils.getCurrentRQ()?.contains(queued))
    }

    /// Half of a character costs no user property, and a device ID with one is the same in each request.
    func test_halfACharacter_costsNoUserPropertyAndNoDeviceID() throws {
        let half = TestUtils.halfCharacter
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.deviceID = half
        Countly.sharedInstance().start(with: config)

        Countly.user().name = half as NSString
        Countly.user().set(half, value: half)
        Countly.user().save()

        let request = TestUtils.parseQueryString(
            try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("&user_details=") }))
        XCTAssertEqual(
            ["name": "a\u{FFFD}b", "custom": ["a\u{FFFD}b": "a\u{FFFD}b"]] as NSDictionary,
            request["user_details"] as? NSDictionary)
        XCTAssertEqual("a\u{FFFD}b", request["device_id"] as? String)
    }

    /**
     * <pre>
     * A key that is not text, which Swift takes in every dictionary without a key type, is sent as text and cut to the
     * key limit.
     *
     * 1- Start with a key limit of 5 and a number as a key in the global view segmentation
     * 2- Start and stop a view with a number as a key each time, and verify both events have the keys as text
     * 3- End a custom trace and save custom user properties with a number as a key, and verify both are queued with the
     *    key as text
     * </pre>
     */
    func test_aKeyThatIsNotText_isSentAsText() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.sdkInternalLimits().setMaxKeyLength(5)
        config.globalViewSegmentation = [1: "global"]
        let sdk: Countly = Countly.sharedInstance()
        sdk.start(with: config)

        sdk.views().startView("view", segmentation: [404: "started"])
        sdk.views().stopView(withName: "view", segmentation: [1_234_567: "stopped"])

        let keysOfTheSDK: Set<AnyHashable> = ["name", "segment", "visit", "start"]
        let views = try XCTUnwrap(TestUtils.getCurrentEQ()).map { event in
            event.segmentation.filter { !keysOfTheSDK.contains($0.key) } as NSDictionary
        }
        XCTAssertEqual([["1": "global", "404": "started"], ["1": "global", "12345": "stopped"]], views)

        sdk.startCustomTrace("trace")
        sdk.endCustomTrace("trace", metrics: [404: 5])
        Countly.user().custom = [404: "property"] as NSDictionary
        Countly.user().save()

        let trace = TestUtils.parseQueryString(
            try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("&apm=") }))["apm"] as? [String: Any]
        let metrics = try XCTUnwrap(trace?["apm_metrics"] as? [String: Any])
        XCTAssertEqual(["404", "duration"], metrics.keys.sorted())
        XCTAssertEqual(5, metrics["404"] as? Int)
        let user = TestUtils.parseQueryString(
            try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("&user_details=") }))["user_details"]
        XCTAssertEqual(["custom": ["404": "property"]] as NSDictionary, user as? NSDictionary)
    }

    /// Only the half of a character is replaced, and a text without one stays the same object.
    func test_withoutHalfCharacters_replacesOnlyHalves() {
        let cases: [([unichar], [unichar])] = [
            ([], []), ([0x61, 0x20AC], [0x61, 0x20AC]), ([0xD83D, 0xDE00], [0xD83D, 0xDE00]),
            ([0xD83D], [0xFFFD]), ([0xDE00], [0xFFFD]), ([0xDE00, 0xD83D], [0xFFFD, 0xFFFD]),
            ([0xD83D, 0xD83D, 0xDE00, 0xDE00], [0xFFFD, 0xD83D, 0xDE00, 0xFFFD]),
            ([0x61, 0xD83D, 0x62], [0x61, 0xFFFD, 0x62])
        ]
        for (given, expected) in cases {
            let text = NSString(characters: given, length: given.count)
            let whole = text.cly_withoutHalfCharacters() as NSString
            XCTAssertEqual(expected, (0..<whole.length).map { whole.character(at: $0) }, "\(given)")
            if given == expected {
                XCTAssertTrue(whole === text, "\(given)")
            }
        }
    }

    /// A picture path has a limit of its own, which does not split a character either.
    func test_pictureLimit_doesNotSplitACharacter() {
        cleanupState()
        let config = createBaseConfig()
        config.sdkInternalLimits().setMaxValueSizePicture(10)
        Countly.sharedInstance().start(with: config)

        XCTAssertEqual(
            "aaaaaaaaa", (String(repeating: "a", count: 9) + "\u{1F600}b" as NSString).cly_truncatedPictureValue("test")
        )
    }

    func test_Event_Segmentation() {
        cleanupState()
        let config = createBaseConfig()
        config.requiresConsent = false
        Countly.sharedInstance().start(with: config)

        let segmentation: [String: Any] = [
            "intKey": 42,                       // Int
            "boolKey": true,                    // Bool
            "stringKey": "Hello, World!",       // String
            "arrayKey": ["one", 2, 3.14],       // Array<String, Int, Double>
            "intArrayKey": [1, 2, 3],              // Array<Int>
            "boolArrayKey": [true, false, true],   // Array<Bool>
            "doubleArrayKey": [1.1, 2.2, 3.3],    // Array<Double>
            "stinrgArrayKey": ["one", "two", "three"], // Array<String>
            "doubleKey": 3.14,                  // Double
            "invalidArrayKey": ["one", 2, Date()], // Array containing non-allowed types
            "invalidValueKey": Date()           // Unsupported type (Date)
        ]

        Countly.sharedInstance().recordEvent("EventKey", segmentation: segmentation)
        Countly.sharedInstance().views().startView("exView", segmentation: segmentation)
        Countly.sharedInstance().views().stopAllViews(segmentation)

        // get request queue
        guard let queuedRequests =  CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }
        XCTAssertTrue(queuedRequests[0].contains("begin_session=1"), "Begin session failed.")

        // get event queue
        guard let recordedEvents =  CountlyPersistency.sharedInstance()
            .value(forKey: "recordedEvents") as? [CountlyEvent] else {
            fatalError("Failed to get recordedEvents from CountlyPersistency")
        }
        // two views and one event
        XCTAssertEqual(3, recordedEvents.count)

        let event = recordedEvents[0]
        XCTAssertEqual("EventKey", event.key, "Recorded event should be with key 'EventKey'")

        // One key removed
        XCTAssertEqual(10, event.segmentation.count)
        checkSegmentations(event: event)

        // Check views
        let event2 = recordedEvents[1]
        XCTAssertEqual("[CLY]_view", event2.key, "Recorded event should be with key 'EventKey'")
        XCTAssertEqual(14, event2.segmentation.count)
        checkSegmentations(event: event2)

        let event3 = recordedEvents[2]
        XCTAssertEqual("[CLY]_view", event3.key, "Recorded event should be with key 'EventKey'")
        XCTAssertEqual(12, event3.segmentation.count)
        checkSegmentations(event: event3)

        func checkSegmentations(event: CountlyEvent) {
            // Primitive types
            XCTAssertEqual(42, event.segmentation["intKey"] as! Int, "intKey issue")
            XCTAssertEqual(true, event.segmentation["boolKey"] as! Bool, "boolKey issue")
            XCTAssertEqual("Hello, World!", event.segmentation["stringKey"] as! String, "stringKey issue")
            XCTAssertEqual(3.14, event.segmentation["doubleKey"] as! Double, "doubleKey issue")

            // Array values are kept
            let arrayKey: [Any] = event.segmentation["arrayKey"] as! [Any]
            XCTAssertEqual("one", arrayKey[0] as! String )
            XCTAssertEqual(2, arrayKey[1] as! Int )
            XCTAssertEqual(3.14, arrayKey[2] as! Double )
            XCTAssertEqual(3, arrayKey.count)

            // Int Array values are kept
            let intArray: [Int] = event.segmentation["intArrayKey"] as! [Int]
            XCTAssertEqual(1, intArray[0] )
            XCTAssertEqual(2, intArray[1] )
            XCTAssertEqual(3, intArray[2] )
            XCTAssertEqual(3, intArray.count)

            // Double Array values are kept
            let dbArray: [Double] = event.segmentation["doubleArrayKey"] as! [Double]
            XCTAssertEqual(1.1, dbArray[0] )
            XCTAssertEqual(2.2, dbArray[1] )
            XCTAssertEqual(3.3, dbArray[2] )
            XCTAssertEqual(3, dbArray.count)

            // Bool Array values are kept
            let boolArray: [Bool] = event.segmentation["boolArrayKey"] as! [Bool]
            XCTAssertEqual(true, boolArray[0] )
            XCTAssertEqual(false, boolArray[1] )
            XCTAssertEqual(true, boolArray[2] )
            XCTAssertEqual(3, boolArray.count)

            // String Array values are kept
            let stringArray: [String] = event.segmentation["stinrgArrayKey"] as! [String]
            XCTAssertEqual("one", stringArray[0] )
            XCTAssertEqual("two", stringArray[1] )
            XCTAssertEqual("three", stringArray[2] )
            XCTAssertEqual(3, stringArray.count)

            // Date (unsupported type) is removed
            let invalidArray: [Any] = event.segmentation["invalidArrayKey"] as! [Any]
            XCTAssertEqual("one", invalidArray[0] as! String )
            XCTAssertEqual(2, invalidArray[1] as! Int )
            XCTAssertEqual(2, invalidArray.count)

            // Unsupported type removed
            XCTAssertNil(event.segmentation["invalidValueKey"])

        }
    }
}
