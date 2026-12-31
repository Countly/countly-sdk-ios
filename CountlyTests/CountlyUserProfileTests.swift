//
//  CountlyUserProfileTests.swift
//  CountlyTests
//
//  Created by Muhammad Junaid Akram on 29/05/2024.
//  Copyright © 2024 Countly. All rights reserved.
//

import Foundation

import XCTest
@testable import Countly

// M:Manual Sessions enabled
// A:Automatic sessions enabled
// H:Hybrid Sessions enabled
// CR:Consent Required
// CNR:Consent not Required
// CG:Consent given (All)
// CNG:Consent not given (All)

class CountlyUserProfileTests: CountlyBaseTestCase {

    override func setUp() {
        super.setUp()
        // Initialize or reset necessary objects here
        Countly.sharedInstance().halt(true)
        // The shared SDK limits are restored by CountlyBaseTestCase.setUpWithError.
    }

    override func tearDown() {
        // Ensure everything is cleaned up properly
        super.tearDown()
        Countly.sharedInstance().halt(true)
    }
    // Run this test first if you are facing cache not clear or instances are not reset properly
    // This is a dummy test to cover the edge case clear the cache when SDK is not initialized
    func testDummy() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        Countly.sharedInstance().halt(true)
    }

    func test_200_CNR_A() {
        let config = createBaseConfig()
        config.requiresConsent = false
        Countly.sharedInstance().start(with: config)
        sendUserProperty()
        setUserData()
        XCTAssertEqual(2, CountlyPersistency.sharedInstance().remainingRequestCount())
        if let queuedRequests = CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String] {
            XCTAssertTrue(queuedRequests[0].contains("begin_session=1"), "Begin session failed.")
            validateUserDetails(request: queuedRequests[1])
        }
    }

    func test_201_CR_CG_A() {
        let config = createBaseConfig()
        config.requiresConsent = true
        config.enableAllConsents = true
        Countly.sharedInstance().start(with: config)
        sendUserProperty()
        setUserData()
        XCTAssertEqual(3, CountlyPersistency.sharedInstance().remainingRequestCount())
        if let queuedRequests = CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String] {
            XCTAssertTrue(queuedRequests[0].contains("begin_session=1"), "Begin session failed.")
            XCTAssertTrue(queuedRequests[1].contains("consent="), "Set all consents failed.")
            validateUserDetails(request: queuedRequests[2])
        }
    }

    func test_202_CR_CNG_A() {
        let config = createBaseConfig()
        config.requiresConsent = true
        config.enableAllConsents = false

        Countly.sharedInstance().start(with: config)
        sendUserProperty()
        setUserData()
        // consents, location. Both are enqueued asynchronously, so poll rather than assuming
        // they have landed by the time this line runs.
        TestUtils.waitUntil("the consent and location requests to be queued") {
            CountlyPersistency.sharedInstance().remainingRequestCount() == 2
        }
        XCTAssertEqual(2, CountlyPersistency.sharedInstance().remainingRequestCount())
    }

    func test_203_CNR_A() {
        let config = createBaseConfig()
        config.requiresConsent = false
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordEvent("A")
        Countly.sharedInstance().recordEvent("B")

        setSameData()
        Countly.sharedInstance().recordEvent("C")
        setSameData()
        Countly.sharedInstance().recordEvent("D")
        setSameData()
        Countly.sharedInstance().recordEvent("E")

        XCTAssertEqual(7, CountlyPersistency.sharedInstance().remainingRequestCount())
        guard let queuedRequests =  CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }
        XCTAssertTrue(queuedRequests[0].contains("begin_session=1"), "Begin session failed.")
        validateEvents(request: queuedRequests[1], keysToCheck: ["A", "B"])
        validateCustomUserDetails(request: queuedRequests[2], propertiesToCheck: ["a12345": 4])
        validateEvents(request: queuedRequests[3], keysToCheck: ["C"])
        validateCustomUserDetails(request: queuedRequests[4], propertiesToCheck: ["a12345": 4])
        validateEvents(request: queuedRequests[5], keysToCheck: ["D"])
        validateCustomUserDetails(request: queuedRequests[6], propertiesToCheck: ["a12345": 4])

        guard let recordedEvents =  CountlyPersistency.sharedInstance()
            .value(forKey: "recordedEvents") as? [CountlyEvent] else {
            fatalError("Failed to get recordedEvents from CountlyPersistency")
        }
        XCTAssertEqual(1, recordedEvents.count)

        XCTAssertEqual("E", recordedEvents[0].key, "Recorded event should be with key 'E'")

    }

    func test_205_CR_CG_A() {
        let config = createBaseConfig()
        config.requiresConsent = true
        config.enableAllConsents = true
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordEvent("A")
        Countly.sharedInstance().recordEvent("B")

        setSameData()
        Countly.sharedInstance().recordEvent("C")
        setSameData()
        Countly.sharedInstance().recordEvent("D")
        setSameData()
        Countly.sharedInstance().recordEvent("E")

        XCTAssertEqual(8, CountlyPersistency.sharedInstance().remainingRequestCount())
        guard let queuedRequests =  CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }
        XCTAssertTrue(queuedRequests[0].contains("begin_session=1"), "Begin session failed.")
        XCTAssertTrue(queuedRequests[1].contains("consent="), "Set all consets failed.")
        validateEvents(request: queuedRequests[2], keysToCheck: ["A", "B"])
        validateCustomUserDetails(request: queuedRequests[3], propertiesToCheck: ["a12345": 4])
        validateEvents(request: queuedRequests[4], keysToCheck: ["C"])
        validateCustomUserDetails(request: queuedRequests[5], propertiesToCheck: ["a12345": 4])
        validateEvents(request: queuedRequests[6], keysToCheck: ["D"])
        validateCustomUserDetails(request: queuedRequests[7], propertiesToCheck: ["a12345": 4])
    }

    func test_206_CR_CNG_A() {
        let config = createBaseConfig()
        config.requiresConsent = true
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordEvent("A")
        Countly.sharedInstance().recordEvent("B")

        setSameData()
        Countly.sharedInstance().recordEvent("C")
        setSameData()
        Countly.sharedInstance().recordEvent("D")
        setSameData()
        Countly.sharedInstance().recordEvent("E")
        XCTAssertEqual(2, CountlyPersistency.sharedInstance().remainingRequestCount()) // consents, location
    }

    func test_207_CNR_M() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        Countly.sharedInstance().beginSession()

        Countly.sharedInstance().recordEvent("A")
        Countly.sharedInstance().recordEvent("B")

        setSameData()
        Countly.sharedInstance().endSession()

        Countly.sharedInstance().recordEvent("C")
        setUserData()
        Countly.sharedInstance().endSession()

        Countly.sharedInstance().changeDeviceID(withMerge: "merge_id")
        setSameData()
        Countly.sharedInstance().changeDeviceIDWithoutMerge("non_merge_id")
        setSameData()
        Countly.sharedInstance().recordEvent("D")

        XCTAssertEqual(9, CountlyPersistency.sharedInstance().remainingRequestCount())
        guard let queuedRequests =  CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }
        XCTAssertTrue(queuedRequests[0].contains("begin_session=1"), "Begin session failed.")
        validateEvents(request: queuedRequests[1], keysToCheck: ["A", "B"])
        validateCustomUserDetails(request: queuedRequests[2], propertiesToCheck: ["a12345": 4])
        XCTAssertTrue(queuedRequests[3].contains("end_session=1"), "End session failed.")
        validateEvents(request: queuedRequests[4], keysToCheck: ["C"])
        validateCustomUserDetails(request: queuedRequests[5], propertiesToCheck: getUserDataMap())
        XCTAssertTrue(queuedRequests[6].contains("device_id=merge_id"), "Merge device id failed")
        validateCustomUserDetails(request: queuedRequests[7], propertiesToCheck: ["a12345": 4])
        XCTAssertTrue(queuedRequests[8].contains("device_id=non_merge_id"), "Non Merge device id failed")
        validateCustomUserDetails(request: queuedRequests[8], propertiesToCheck: ["a12345": 4])

        guard let recordedEvents =  CountlyPersistency.sharedInstance()
            .value(forKey: "recordedEvents") as? [CountlyEvent] else {
            fatalError("Failed to get recordedEvents from CountlyPersistency")
        }
        XCTAssertEqual(1, recordedEvents.count)

        XCTAssertEqual("D", recordedEvents[0].key, "Recorded event should be with key 'D'")
    }

    func test_208_CR_CG_M() {
        let config = createBaseConfig()
        config.requiresConsent = true
        config.enableAllConsents = true
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        Countly.sharedInstance().beginSession()

        Countly.sharedInstance().recordEvent("A")
        Countly.sharedInstance().recordEvent("B")

        setSameData()
        Countly.sharedInstance().endSession()

        Countly.sharedInstance().recordEvent("C")
        setUserData()
        Countly.sharedInstance().endSession()

        Countly.sharedInstance().changeDeviceID(withMerge: "merge_id")
        setSameData()
        Countly.sharedInstance().changeDeviceIDWithoutMerge("non_merge_id")

        // Give all consent again here, else features will not work because device id without merge change has cancelled
        // all consents
        setSameData()
        Countly.sharedInstance().recordEvent("D")

        XCTAssertEqual(10, CountlyPersistency.sharedInstance().remainingRequestCount())
        guard let queuedRequests =  CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }
        XCTAssertTrue(queuedRequests[0].contains("consent="), "Set all consets failed.")
        XCTAssertTrue(queuedRequests[1].contains("begin_session=1"), "Begin session failed.")

        validateEvents(request: queuedRequests[2], keysToCheck: ["A", "B"])
        validateCustomUserDetails(request: queuedRequests[3], propertiesToCheck: ["a12345": 4])
        XCTAssertTrue(queuedRequests[4].contains("end_session=1"), "End session failed.")
        validateEvents(request: queuedRequests[5], keysToCheck: ["C"])
        validateCustomUserDetails(request: queuedRequests[6], propertiesToCheck: getUserDataMap())
        XCTAssertTrue(queuedRequests[7].contains("device_id=merge_id"), "Merge device id failed")
        validateCustomUserDetails(request: queuedRequests[8], propertiesToCheck: ["a12345": 4])
        XCTAssertTrue(queuedRequests[9].contains("location="), "Empty location should send in this case.")

//        XCTAssertTrue(queuedRequests[9].contains("device_id=non_merge_id"), "Non Merge device id failed")
//        validateCustomUserDetails(request: queuedRequests[9], propertiesToCheck: ["a12345": 4])
    }

    func test_209_CR_CNG_M() {
        let config = createBaseConfig()
        config.requiresConsent = true
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        Countly.sharedInstance().beginSession()

        Countly.sharedInstance().recordEvent("A")
        Countly.sharedInstance().recordEvent("B")

        setSameData()
        Countly.sharedInstance().endSession()

        Countly.sharedInstance().recordEvent("C")
        setUserData()
        Countly.sharedInstance().endSession()

        Countly.sharedInstance().changeDeviceID(withMerge: "merge_id")
        setSameData()
        Countly.sharedInstance().changeDeviceIDWithoutMerge("non_merge_id")
        setSameData()
        Countly.sharedInstance().recordEvent("D")

        XCTAssertEqual(3,
                       CountlyPersistency.sharedInstance().remainingRequestCount()) // consents, location, device id
                       // change
        guard let queuedRequests =  CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }
        XCTAssertTrue(queuedRequests[2].contains("device_id=merge_id"), "Merge device id failed")
        XCTAssertTrue(queuedRequests[2].contains("old_device_id="), "Merge device id failed")
    }

    // Test case for Consent Not Required with Manual Sessions enabled
    func test_210_CNR_M() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        config.updateSessionPeriod = 5.0
        Countly.sharedInstance().start(with: config)
        setUserData()

        // Create an expectation for the timer
        let expectation = self.expectation(description: "Wait for timer")

        // Schedule a block to fulfill the expectation after 6 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            expectation.fulfill()
        }

        // Wait for the expectation to be fulfilled, with a timeout
        waitForExpectations(timeout: 10, handler: nil)

        // After waiting, perform the assertions

        XCTAssertEqual(1, CountlyPersistency.sharedInstance().remainingRequestCount())
        guard let queuedRequests =  CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }

        validateCustomUserDetails(request: queuedRequests[0], propertiesToCheck: getUserDataMap())
    }

    func test_eventSaveScenario_sessionCallsTriggersSave_M() {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.enableOrientationTracking = false
        Countly.sharedInstance().start(with: config)

        Countly.user().set("beforeBeginSession", value: "1")
        Countly.sharedInstance().beginSession()

        Countly.user().set("beforeUpdateSession", value: "1")
        Countly.sharedInstance().updateSession()

        Countly.user().set("beforeEndSession", value: "1")
        Countly.sharedInstance().endSession()

        XCTAssertEqual(6, CountlyPersistency.sharedInstance().remainingRequestCount())
        guard let queuedRequests =  CountlyPersistency.sharedInstance().value(forKey: "queuedRequests") as? [String]
            else {
            fatalError("Failed to get queuedRequests from CountlyPersistency")
        }
        validateCustomUserDetails(request: queuedRequests[0], propertiesToCheck: ["beforeBeginSession": "1"])
        XCTAssertTrue(queuedRequests[1].contains("begin_session=1"), "Begin session failed.")
        validateCustomUserDetails(request: queuedRequests[2], propertiesToCheck: ["beforeUpdateSession": "1"])
        XCTAssertTrue(queuedRequests[3].contains("session_duration=0"), "Update session failed.")
        validateCustomUserDetails(request: queuedRequests[4], propertiesToCheck: ["beforeEndSession": "1"])
        XCTAssertTrue(queuedRequests[5].contains("end_session=1"), "End session failed.")
    }

    func validateEvents(request: String, keysToCheck: [String]) {
        let parsedRequest = TestUtils.parseQueryString(request)
        let events = parsedRequest["events"]
        XCTAssertNotNil(events, "events are nil")
        if (events) != nil {
            guard let eventsString = events as? String,
                  let jsonData = eventsString.data(using: .utf8) else {
                XCTFail("Failed to convert events JSON string to Data")
                return
            }
            do {
                // Decode JSON data into an array of CountlyEventStruct
                let countlyEvents = try JSONDecoder().decode([CountlyEventStruct].self, from: jsonData)
                let eventKeysSet = Set(countlyEvents.map { $0.key })

                XCTAssertNotEqual(0, countlyEvents.count, "No events found")
                XCTAssertEqual(keysToCheck.count, eventKeysSet.count, "Events count is not matched")

                for key in keysToCheck {
                    XCTAssertTrue(eventKeysSet.contains(key), "Event with key \(key) does not exist in countlyEvents")
                }
            } catch {
                if let decodingError = error as? DecodingError {
                    switch decodingError {
                    case .dataCorrupted(let context):
                        print("Data corrupted: \(context.debugDescription)")
                    case .keyNotFound(let key, let context):
                        print("Key not found: \(key.stringValue) in context: \(context.debugDescription)")
                    case .typeMismatch(let type, let context):
                        print("Type mismatch: \(type) in context: \(context.debugDescription)")
                    case .valueNotFound(let value, let context):
                        print("Value not found: \(value) in context: \(context.debugDescription)")
                    @unknown default:
                        print("Unknown decoding error")
                    }
                } else {
                    print("Failed to decode JSON: \(error.localizedDescription)")
                }
            }
        }
    }

    func validateCustomUserDetails(request: String, propertiesToCheck: [String: Any]) {
        let parsedRequest = TestUtils.parseQueryString(request)
        let userDetails = parsedRequest["user_details"]
        XCTAssertNotNil(userDetails, "user details are nil")
        if (userDetails) != nil {
            guard let customUserDetails = (userDetails as? [String: Any])?["custom"] else {
                XCTFail("Failed to get custom user details")
                return
            }
            do {
                // Decode JSON data into an array of CountlyEventStruct
                let custom = customUserDetails as! [String: Any]

                XCTAssertNotEqual(0, custom.count, "No custom properties found")
                XCTAssertEqual(propertiesToCheck.count, custom.count, "Custom propeties count is not matched")
                for (key, value) in propertiesToCheck {
                    let customValue = custom[key]
                    XCTAssertNotNil(customValue, "Key \(key) not found in custom properties")

                    // Check if both values are dictionaries
                    if let customDict = customValue as? [String: Any], let checkDict = value as? [String: Any] {
                        // Check if the dictionaries are equal
                        XCTAssertTrue(TestUtils.compareDictionaries(customDict, checkDict),
                                      "Value for key \(key) does not match. Expected: \(checkDict), Found: " +
                                      "\(customDict)")

                    } else { // Convert to string for comparison
                        XCTAssertEqual("\(value)", "\(customValue ?? "nil")", "Value for key \(key) does not match")
                    }
                }

            } catch {
                if let decodingError = error as? DecodingError {
                    switch decodingError {
                    case .dataCorrupted(let context):
                        print("Data corrupted: \(context.debugDescription)")
                    case .keyNotFound(let key, let context):
                        print("Key not found: \(key.stringValue) in context: \(context.debugDescription)")
                    case .typeMismatch(let type, let context):
                        print("Type mismatch: \(type) in context: \(context.debugDescription)")
                    case .valueNotFound(let value, let context):
                        print("Value not found: \(value) in context: \(context.debugDescription)")
                    @unknown default:
                        print("Unknown decoding error")
                    }
                } else {
                    print("Failed to decode JSON: \(error.localizedDescription)")
                }
            }
        }
    }

    func validateUserDetails(request: String) {
        let parsedRequest = TestUtils.parseQueryString(request)
        guard let userDetailsMap = parsedRequest["user_details"] as? [String: Any] else {
            XCTFail("user details is nil or not a dictionary, request: \(request)")
            return
        }
        if true {
            XCTAssertNotNil(userDetailsMap["byear"], "byear should not be nil")
            XCTAssertNotNil(userDetailsMap["email"], "email should not be nil")
            XCTAssertNotNil(userDetailsMap["gender"], "gender should not be nil")
            XCTAssertNotNil(userDetailsMap["gender"], "gender should not be nil")
            XCTAssertNotNil(userDetailsMap["organization"], "organization should not be nil")
            XCTAssertNotNil(userDetailsMap["phone"], "phone should not be nil")
            XCTAssertNotNil(userDetailsMap["picture"], "picture should not be nil")
            XCTAssertNotNil(userDetailsMap["username"], "username should not be nil")

            XCTAssertEqual(1970, userDetailsMap["byear"] as? Int, "byear should be 1970")

            XCTAssertEqual("john@doe.com", userDetailsMap["email"] as? String, "email should be john@doe.com")
            XCTAssertEqual("M", userDetailsMap["gender"] as? String, "gender should be Male")
            XCTAssertEqual("John Doe", userDetailsMap["name"] as? String, "name should be John Doe")
            XCTAssertEqual("United Nations", userDetailsMap["organization"] as? String,
                           "organization should be United Nations")
            XCTAssertEqual("+0123456789", userDetailsMap["phone"] as? String, "phone should be +0123456789")
            XCTAssertEqual("https://s12.postimg.org/qji0724gd/988a10da33b57631caa7ee8e2b5a9036.jpg",
                           userDetailsMap["picture"] as? String,
                           "picture should be https://s12.postimg.org/qji0724gd/988a10da33b57631caa7ee8e2b5a9036.jpg")
            XCTAssertEqual("johndoe", userDetailsMap["username"] as? String, "username should be johndoe")
        }
    }

    func sendUserProperty() {
        // default properties
        Countly.user().name = "John Doe" as CountlyUserDetailsNullableString
        Countly.user().username = "johndoe" as CountlyUserDetailsNullableString
        Countly.user().email = "john@doe.com" as CountlyUserDetailsNullableString
        Countly.user().birthYear = 1970 as CountlyUserDetailsNullableNumber
        Countly.user().organization = "United Nations" as CountlyUserDetailsNullableString
        Countly.user().gender = "M" as CountlyUserDetailsNullableString
        Countly.user().phone = "+0123456789" as CountlyUserDetailsNullableString

        // profile photo
        Countly.user()
            .pictureURL =
            "https://s12.postimg.org/qji0724gd/988a10da33b57631caa7ee8e2b5a9036.jpg" as CountlyUserDetailsNullableString
        // or local image on the device
        Countly.user().pictureLocalPath = "" as any CountlyUserDetailsNullableString
        Countly.user().save()
    }

    func setUserData() {
        Countly.user().set("a12345", value: "My Property")
        Countly.user().increment("b12345")
        Countly.user().increment(by: "c12345", value: 10)
        Countly.user().multiply("d12345", value: 20)
        Countly.user().max("e12345", value: 100)
        Countly.user().min("f12345", value: 50)
        Countly.user().setOnce("g12345", value: "200")
        Countly.user().pushUnique("h12345", value: "morning")
        Countly.user().push("i12345", value: "morning")
        Countly.user().pull("j12345", value: "morning")
    }

    func getUserDataMap() -> [String: Any] {
        // Single-call $push/$pull/$addToSet serialize as the bare value;
        // accumulation across multiple calls upgrades to array.
        let userProperties = ["a12345": "My Property",
                              "b12345": ["$inc": 1],
                              "c12345": ["$inc": 10],
                              "d12345": ["$mul": 20],
                              "e12345": ["$max": 100],
                              "f12345": ["$min": 50],
                              "g12345": ["$setOnce": 200],
                              "h12345": ["$addToSet": "morning"],
                              "i12345": ["$push": "morning"],
                              "j12345": ["$pull": "morning"] ]as [String: Any]
        return userProperties
    }

    func setSameData() {
        Countly.user().set("a12345", value: "1")
        Countly.user().set("a12345", value: "2")
        Countly.user().set("a12345", value: "3")
        Countly.user().set("a12345", value: "4")
    }

    // MARK: - New API tests (Android `ModuleUserProfileTests` parity)

    /// Android parity: `setAndSaveValues` (line 40)
    /// `setProperties` with named + custom keys, then `save`, produces a single
    /// user_details request with named fields at top level and custom keys nested.
    func test_setAndSaveValues_namedAndCustomBundled() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        let userProperties: [String: Any] = [
            "name": "Test Test",
            "username": "test",
            "email": "test@gmail.com",
            "organization": "Tester",
            "phone": "+1234567890",
            "gender": "M",
            "picture": "http://domain.com/test.png",
            "byear": 2000,
            "key1": "value1",
            "key2": "value2"
        ]

        Countly.user().setProperties(userProperties)
        Countly.user().save()

        guard let requestQueue = TestUtils.getCurrentRQ() else {
            XCTFail("RQ is nil"); return
        }
        guard let userDetailsRequest = requestQueue.first(where: { $0.contains("user_details=") }) else {
            XCTFail("No user_details request in RQ"); return
        }

        let parsed = TestUtils.parseQueryString(userDetailsRequest)
        guard let userDetails = parsed["user_details"] as? [String: Any] else {
            XCTFail("user_details missing or not a dict"); return
        }

        XCTAssertEqual("Test Test", userDetails["name"] as? String)
        XCTAssertEqual("test", userDetails["username"] as? String)
        XCTAssertEqual("test@gmail.com", userDetails["email"] as? String)
        XCTAssertEqual("Tester", userDetails["organization"] as? String)
        XCTAssertEqual("+1234567890", userDetails["phone"] as? String)
        XCTAssertEqual("M", userDetails["gender"] as? String)
        XCTAssertEqual("http://domain.com/test.png", userDetails["picture"] as? String)
        XCTAssertEqual(2000, userDetails["byear"] as? Int)

        guard let custom = userDetails["custom"] as? [String: Any] else {
            XCTFail("custom dict missing"); return
        }
        XCTAssertEqual("value1", custom["key1"] as? String)
        XCTAssertEqual("value2", custom["key2"] as? String)
    }

    /// A value JSON can not hold, such as NaN or a date, costs only itself and not the properties saved with it.
    func test_aValueJSONCanNotHold_costsNoOtherProperty() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
        let nan = NSNumber(value: Double.nan)

        Countly.user().custom =
            ["plain": "1", "ratio": nan, "when": Date(), "nested": ["a": 1, "b": nan]] as NSDictionary
        Countly.user().setProperties(["key": "2", "nan": nan, "list": [nan, "x"]])
        Countly.user().max("top", value: NSNumber(value: Double.infinity))
        Countly.user().push("tags", values: ["vip", nan])
        Countly.user().save()

        let request = try XCTUnwrap(TestUtils.getCurrentRQ()?.first { $0.contains("&user_details=") })
        XCTAssertEqual(
            ["custom": ["plain": "1", "nested": ["a": 1], "key": "2", "list": ["x"], "tags": ["$push": ["vip"]]]]
                as NSDictionary,
                       TestUtils.parseQueryString(request)["user_details"] as? NSDictionary)
    }

    /// Android parity: `testClear` (line 289)
    /// After `clear`, `hasUnsyncedChanges` returns false and `save` produces no
    /// user_details request.
    func test_clear_dropsAllPendingChanges() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.user().setProperties([
            "name": "Test",
            "email": "test@example.com",
            "key1": "value1"
        ])
        XCTAssertTrue(Countly.user().hasUnsyncedChanges())

        // `Countly.user().clear()` is ambiguous from Swift due to a duplicated
        // `clear` import (Countly module + bridging-header view of
        // CountlyUserDetails.h). Resolving via runtime selector lookup.
        _ = Countly.user().perform(NSSelectorFromString("clear"))
        XCTAssertFalse(Countly.user().hasUnsyncedChanges())

        let rqBefore = TestUtils.getCurrentRQ()?.count ?? 0
        Countly.user().save()
        let rqAfter = TestUtils.getCurrentRQ()?.count ?? 0
        XCTAssertEqual(rqBefore, rqAfter, "save() after clear() must not enqueue a request")
    }

    /// Android parity: `testCustomModifiers` (line 272)
    /// Multiple `pushUnique` calls on the same key accumulate into an array
    /// (the array-merge fix). Scalar values like `$inc` and `$mul` stay as numbers.
    func test_customModifiers_addToSetAccumulates() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.user().increment(by: "key_inc", value: 1)
        Countly.user().multiply("key_mul", value: 2)
        Countly.user().pushUnique("key_set", value: "test1")
        Countly.user().pushUnique("key_set", value: "test2")
        Countly.user().save()

        guard let requestQueue = TestUtils.getCurrentRQ(),
              let request = requestQueue.first(where: { $0.contains("user_details=") }) else {
            XCTFail("No user_details request"); return
        }

        let parsed = TestUtils.parseQueryString(request)
        guard let userDetails = parsed["user_details"] as? [String: Any],
              let custom = userDetails["custom"] as? [String: Any] else {
            XCTFail("custom missing"); return
        }

        XCTAssertEqual(1, (custom["key_inc"] as? [String: Any])?["$inc"] as? Int)
        XCTAssertEqual(2, (custom["key_mul"] as? [String: Any])?["$mul"] as? Int)

        guard let setEntry = custom["key_set"] as? [String: Any],
              let setArray = setEntry["$addToSet"] as? [Any] else {
            XCTFail("key_set should hold an $addToSet array"); return
        }
        XCTAssertEqual(2, setArray.count)
        XCTAssertEqual("test1", setArray[0] as? String)
        XCTAssertEqual("test2", setArray[1] as? String)
    }

    /// Android parity: `testCustomData` (line 243)
    /// `setProperty` with a custom key lands in the custom dict.
    func test_setProperty_customKeyLandsInCustom() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.user().setProperties(["key1": "value1", "key2": "value2"])
        Countly.user().setProperty("key_prop", value: "value_prop")
        Countly.user().save()

        guard let requestQueue = TestUtils.getCurrentRQ(),
              let request = requestQueue.first(where: { $0.contains("user_details=") }) else {
            XCTFail("No user_details request"); return
        }

        let parsed = TestUtils.parseQueryString(request)
        guard let userDetails = parsed["user_details"] as? [String: Any],
              let custom = userDetails["custom"] as? [String: Any] else {
            XCTFail("custom missing"); return
        }
        XCTAssertEqual("value1", custom["key1"] as? String)
        XCTAssertEqual("value2", custom["key2"] as? String)
        XCTAssertEqual("value_prop", custom["key_prop"] as? String)
    }

    /// Android parity: `internalLimit_testCustomData` (line 441)
    /// With maxKeyLength=10, custom keys longer than 10 are truncated and merge.
    /// Note (Android difference): Android does NOT truncate predefined keys;
    /// iOS doesn't pass predefined names through key truncation either since the
    /// named-field switch matches the full constant.
    func test_internalLimit_truncatesCustomKeys() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        config.sdkInternalLimits().setMaxKeyLength(10)
        Countly.sharedInstance().start(with: config)

        Countly.user().setProperties([
            "hair_color_id": 4567,
            "hair_color_tone": "bold"
        ])
        Countly.user().setProperty("hair_color", value: "black")
        Countly.user().setProperty("hair_skin_tone", value: "yellow")
        Countly.user().save()

        guard let requestQueue = TestUtils.getCurrentRQ(),
              let request = requestQueue.first(where: { $0.contains("user_details=") }) else {
            XCTFail("No user_details request"); return
        }

        let parsed = TestUtils.parseQueryString(request)
        guard let userDetails = parsed["user_details"] as? [String: Any],
              let custom = userDetails["custom"] as? [String: Any] else {
            XCTFail("custom missing"); return
        }
        XCTAssertEqual("black", custom["hair_color"] as? String,
                       "hair_color_id (truncated to hair_color), then hair_color_tone (also truncated to " +
                       "hair_color), then hair_color literal — last write wins")
        XCTAssertEqual("yellow", custom["hair_skin_"] as? String,
                       "hair_skin_tone truncated to hair_skin_")
    }

    /// Android parity: `internalLimit_testCustomModifiers` (line 468)
    /// With maxKeyLength=10, two `push` calls on different long keys whose
    /// truncated form collides should accumulate into the same array.
    /// This exercises the truncated-key merge fix and the array-merge fix together.
    func test_internalLimit_pushKeysCollideAndAccumulate() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        config.sdkInternalLimits().setMaxKeyLength(10)
        Countly.sharedInstance().start(with: config)

        Countly.user().push("key_push_reminder", value: "test1")
        Countly.user().push("key_push_rock", value: "test3")
        Countly.user().save()

        guard let requestQueue = TestUtils.getCurrentRQ(),
              let request = requestQueue.first(where: { $0.contains("user_details=") }) else {
            XCTFail("No user_details request"); return
        }

        let parsed = TestUtils.parseQueryString(request)
        guard let userDetails = parsed["user_details"] as? [String: Any],
              let custom = userDetails["custom"] as? [String: Any] else {
            XCTFail("custom missing"); return
        }

        guard let entry = custom["key_push_r"] as? [String: Any],
              let pushArray = entry["$push"] as? [Any] else {
            XCTFail("Expected key_push_r with $push array"); return
        }
        XCTAssertEqual(2, pushArray.count)
        XCTAssertEqual("test1", pushArray[0] as? String)
        XCTAssertEqual("test3", pushArray[1] as? String)
    }

    /// Android parity: `internalLimit_setProperties_maxValueSizePicture` (line 591)
    /// Picture URL uses the picture-specific limit (4096), independent of maxValueSize.
    func test_internalLimit_pictureUsesItsOwnLimit() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        config.sdkInternalLimits().setMaxValueSize(2)
        Countly.sharedInstance().start(with: config)

        let longURL = String(repeating: "a", count: 6000)
        Countly.user().setProperty("picture", value: longURL)
        Countly.user().save()

        guard let requestQueue = TestUtils.getCurrentRQ(),
              let request = requestQueue.first(where: { $0.contains("user_details=") }) else {
            XCTFail("No user_details request"); return
        }

        let parsed = TestUtils.parseQueryString(request)
        guard let userDetails = parsed["user_details"] as? [String: Any] else {
            XCTFail("user_details missing"); return
        }
        let pic = userDetails["picture"] as? String
        XCTAssertEqual(4096, pic?.count, "picture should be truncated to 4096, not maxValueSize=2")
    }

    /// An emoji counts as two characters, so a length limit can fall inside one. The emoji is left out then, because
    /// half of it can not be sent, and neither could the other properties.
    func test_internalLimit_leavesOutAnEmojiAcrossTheLimit() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        config.sdkInternalLimits().setMaxKeyLength(5)
        config.sdkInternalLimits().setMaxValueSize(5)
        config.sdkInternalLimits().setMaxValueSizePicture(5)
        Countly.sharedInstance().start(with: config)

        Countly.user().setProperties(["name": "Anna😀!", "picture": "pict😀ure", "mood😀s": "good😀!", "text": "abc😀def"])
        Countly.user().push("tags😀s", value: "blue😀!")
        Countly.user().save()

        guard let requestQueue = TestUtils.getCurrentRQ(),
              let request = requestQueue.first(where: { $0.contains("user_details=") }) else {
            XCTFail("No user_details request"); return
        }

        let userDetails = TestUtils.parseQueryString(request)["user_details"] as? [String: Any]
        XCTAssertEqual("Anna", userDetails?["name"] as? String)
        XCTAssertEqual("pict", userDetails?["picture"] as? String)
        let custom = userDetails?["custom"] as? [String: Any]
        XCTAssertEqual("good", custom?["mood"] as? String)
        XCTAssertEqual("abc😀", custom?["text"] as? String, "an emoji that just fits is kept")
        XCTAssertEqual(["$push": "blue"], custom?["tags"] as? [String: String])
    }

    /// Android parity: `setUserProperties_null` (line 695)
    /// NSNull values are skipped with a warning; nothing reaches the wire.
    func test_setProperties_nullValuesSkipped() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        let rqBefore = TestUtils.getCurrentRQ()?.count ?? 0
        Countly.user().setProperties(["null_key": NSNull()])
        Countly.user().save()
        let rqAfter = TestUtils.getCurrentRQ()?.count ?? 0
        XCTAssertEqual(rqBefore, rqAfter, "NSNull-only setProperties + save should not enqueue a user_details request")
    }

    // MARK: - iOS-specific Android-parity tests (gaps B, C, A, F, E)

    /// Gap B: empty string for a named string field is sent to the server
    /// as-is — the server clears a field on "" but ignores null, so the
    /// Android-style "" → null conversion would defeat the clear.
    func test_emptyStringForNamedField_isSentAsIs() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.user().setProperties(["name": "Joe"])
        Countly.user().save()
        Countly.user().setProperty("name", value: "")
        Countly.user().save()

        guard let requestQueue = TestUtils.getCurrentRQ() else {
            XCTFail("RQ is nil"); return
        }
        let userDetailsRequests = requestQueue.filter { $0.contains("user_details=") }
        XCTAssertGreaterThanOrEqual(userDetailsRequests.count, 2)

        let lastClearRequest = userDetailsRequests.last!
        let parsed = TestUtils.parseQueryString(lastClearRequest)
        guard let userDetails = parsed["user_details"] as? [String: Any] else {
            XCTFail("user_details missing"); return
        }

        // The empty string must survive serialization untouched (clear-on-server).
        XCTAssertEqual("", userDetails["name"] as? String,
                       "Empty string should be sent as-is. Got: \(String(describing: userDetails["name"]))")
    }

    /// Gap C parity: a negative byear is accepted and serialized as null on
    /// the wire (Android behavior). It counts as a property change, so it
    /// flushes pending events and dirties the cache like any other value.
    func test_negativeBirthYear_serializesAsNull() {
        purgePersistedState()

        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        // A negative byear is a real property change: pending events flush.
        Countly.sharedInstance().recordEvent("pendingEvent")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count ?? -1)

        Countly.user().setProperty("byear", value: -1)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count ?? -1,
                       "byear change should flush pending events")
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count ?? -1)

        Countly.user().save()
        XCTAssertEqual(2, TestUtils.getCurrentRQ()?.count ?? -1)

        guard let requestQueue = TestUtils.getCurrentRQ(), requestQueue.count == 2 else {
            XCTFail("Expected exactly 2 requests, got: \(TestUtils.getCurrentRQ() ?? [])"); return
        }
        validateEvents(request: requestQueue[0], keysToCheck: ["pendingEvent"])

        let parsed = TestUtils.parseQueryString(requestQueue[1])
        guard let userDetails = parsed["user_details"] as? [String: Any] else {
            XCTFail("user_details missing in request: \(requestQueue[1])"); return
        }
        XCTAssertTrue(userDetails["byear"] is NSNull,
                      "Negative byear should serialize as null. Got: \(String(describing: userDetails["byear"]))")
    }

    /// Gap A parity: `picturePath` pointing at a non-existent file is dropped
    /// with a warning; pictureLocalPath remains nil.
    func test_picturePath_nonExistentFile_isDropped() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.user().setProperty("picturePath", value: "/definitely/not/a/real/file.jpg")
        Countly.user().save()

        // No request should fire because pictureLocalPath got nilled out and
        // no other user-detail change happened.
        guard let requestQueue = TestUtils.getCurrentRQ() else {
            XCTFail("RQ is nil"); return
        }
        let userDetailsRequests = requestQueue.filter { $0.contains("user_details=") }
        XCTAssertEqual(0, userDetailsRequests.count,
                       "Non-existent picturePath should not produce a user_details request")
    }

    /// Gap E parity: changing a user property triggers an event-queue flush
    /// (Android `onUserPropertiesChanged`). Walks through an interleaved
    /// set-property / record-event sequence and validates EQ and RQ sizes
    /// after every single call, then the exact request order and contents.
    func test_propertyChange_flushesPendingEvents() {
        purgePersistedState()

        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        // Clean start: nothing queued anywhere.
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count ?? -1)

        // Events recorded with a clean property cache stay in the EQ.
        Countly.sharedInstance().recordEvent("eventA")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count ?? -1)

        Countly.sharedInstance().recordEvent("eventB")
        XCTAssertEqual(2, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(0, TestUtils.getCurrentRQ()?.count ?? -1)

        // Property change drains the EQ into a single events request; the
        // property itself only goes into the cache (no user_details yet).
        Countly.user().setProperty("level", value: 42)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count ?? -1,
                       "Auto-flush should drain the event queue when a user property changes")
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count ?? -1,
                       "Drained events should land in the RQ as one events request")

        // Recording an event with a dirty property cache saves the cache
        // first (user_details request), then queues the event in the EQ.
        Countly.sharedInstance().recordEvent("eventC")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(2, TestUtils.getCurrentRQ()?.count ?? -1,
                       "Recording an event with pending property changes should enqueue a user_details request first")

        // Second property change flushes eventC the same way.
        Countly.user().setProperty("level", value: 43)
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(3, TestUtils.getCurrentRQ()?.count ?? -1)

        // Explicit save drains the cache into a final user_details request.
        Countly.user().save()
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(4, TestUtils.getCurrentRQ()?.count ?? -1)

        // Saving again with a clean cache must not enqueue anything.
        Countly.user().save()
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(4, TestUtils.getCurrentRQ()?.count ?? -1,
                       "save() with no unsynced changes should be a no-op")

        // Strict order: events always precede the user_details request that
        // carries the property state they were recorded under.
        guard let requestQueue = TestUtils.getCurrentRQ(), requestQueue.count == 4 else {
            XCTFail("Expected exactly 4 requests, got: \(TestUtils.getCurrentRQ() ?? [])"); return
        }
        validateEvents(request: requestQueue[0], keysToCheck: ["eventA", "eventB"])
        assertOnlyCustomProperty(requestQueue[1], key: "level", expected: 42)
        validateEvents(request: requestQueue[2], keysToCheck: ["eventC"])
        assertOnlyCustomProperty(requestQueue[3], key: "level", expected: 43)
    }

    /// Gap D parity: `providedUserProperties` from CountlyConfig is applied
    /// at SDK start and saved automatically, leaving a clean property cache.
    /// Then interleaves event recording and a property overwrite, validating
    /// EQ and RQ sizes after every call plus exact request order and contents.
    func test_providedUserPropertiesAtInit_appliedAndSaved() {
        purgePersistedState()

        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        config.providedUserProperties = [
            "email": "init@example.com",
            "favorite_color": "blue"
        ]
        Countly.sharedInstance().start(with: config)

        // Init properties are saved automatically at start: exactly one
        // user_details request, empty EQ, no leftover cache.
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count ?? -1,
                       "providedUserProperties should produce exactly one user_details request at init")

        // Cache was cleared by the init save: this event must stay in the
        // EQ without triggering another user_details request.
        Countly.sharedInstance().recordEvent("postInitEvent")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(1, TestUtils.getCurrentRQ()?.count ?? -1,
                       "Recording an event after the init save should not enqueue a new user_details request")

        // Overwriting an init property flushes the pending event into the
        // RQ; the new value only goes into the cache.
        Countly.user().setProperty("favorite_color", value: "red")
        XCTAssertEqual(0, TestUtils.getCurrentEQ()?.count ?? -1,
                       "Property change should drain the pending event")
        XCTAssertEqual(2, TestUtils.getCurrentRQ()?.count ?? -1)

        // Recording another event saves the dirty cache first, then queues
        // the event.
        Countly.sharedInstance().recordEvent("secondEvent")
        XCTAssertEqual(1, TestUtils.getCurrentEQ()?.count ?? -1)
        XCTAssertEqual(3, TestUtils.getCurrentRQ()?.count ?? -1)

        guard let requestQueue = TestUtils.getCurrentRQ(), requestQueue.count == 3 else {
            XCTFail("Expected exactly 3 requests, got: \(TestUtils.getCurrentRQ() ?? [])"); return
        }

        // Request 0: init save — named field at top level, custom key nested.
        let parsed = TestUtils.parseQueryString(requestQueue[0])
        guard let userDetails = parsed["user_details"] as? [String: Any] else {
            XCTFail("user_details missing in init request: \(requestQueue[0])"); return
        }
        XCTAssertEqual("init@example.com", userDetails["email"] as? String)
        guard let custom = userDetails["custom"] as? [String: Any] else {
            XCTFail("custom missing in init user_details: \(userDetails)"); return
        }
        XCTAssertEqual(1, custom.count, "Init custom payload should hold only favorite_color")
        XCTAssertEqual("blue", custom["favorite_color"] as? String)

        // Request 1: the event recorded under favorite_color=blue.
        validateEvents(request: requestQueue[1], keysToCheck: ["postInitEvent"])

        // Request 2: the overwritten property value.
        assertOnlyCustomProperty(requestQueue[2], key: "favorite_color", expected: "red")

        // The second event is still pending in the EQ.
        XCTAssertEqual("secondEvent", TestUtils.getCurrentEQ()?.first?.key)
    }

    /// A previous (possibly crashed) run can leave persisted requests and a
    /// generated device ID on disk; setUp's halt(true) is a no-op before the
    /// first start in a process. Start + halt(true) wipes storage so the
    /// exact queue-size assertions begin from a truly clean slate.
    private func purgePersistedState() {
        let purgeConfig = createBaseConfig()
        purgeConfig.requiresConsent = false
        purgeConfig.manualSessionHandling = true
        Countly.sharedInstance().start(with: purgeConfig)
        Countly.sharedInstance().halt(true)
    }

    /// Asserts the request carries a user_details payload whose custom
    /// dictionary contains exactly one entry: `key` with `expected` value.
    private func assertOnlyCustomProperty(_ request: String, key: String, expected: Any) {
        let parsed = TestUtils.parseQueryString(request)
        guard let userDetails = parsed["user_details"] as? [String: Any] else {
            XCTFail("user_details missing in request: \(request)"); return
        }
        guard let custom = userDetails["custom"] as? [String: Any] else {
            XCTFail("custom missing in user_details: \(userDetails)"); return
        }
        XCTAssertEqual(1, custom.count, "Expected exactly one custom property, got: \(custom)")
        XCTAssertEqual("\(expected)", "\(custom[key] ?? "nil")", "Custom property '\(key)' mismatch")
    }

    #if os(iOS) || os(visionOS)
    /**
     * <pre>
     * Setting the local picture path to NSNull clears the picture on the server, as its documentation says, instead of
     * queueing a request whose null path crashed every send, and such a request already in the queue goes out as plain
     * user details.
     *
     * 1- Start and set the local picture path to NSNull, then save
     * 2- Verify the user details clear the picture with the empty string and no local picture request is queued
     * 3- Verify a queued request with a null local picture path builds no picture upload
     * </pre>
     */
    func test_pictureLocalPathSetToNull_clearsThePictureWithoutAPictureRequest() throws {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        Countly.user().pictureLocalPath = NSNull()
        Countly.user().save()

        let queue = TestUtils.getCurrentRQ() ?? []
        let userDetails = queue.compactMap { TestUtils.parseQueryString($0)["user_details"] as? [String: Any] }
        XCTAssertTrue(userDetails.contains { $0["picture"] as? String == "" },
                      "the picture is cleared with the empty string: \(queue)")
        XCTAssertFalse(queue.contains { $0.contains("kCountlyLocalPicturePath") }, "no local picture request is queued")

        let legacyRequest = "app_key=key&device_id=id&user_details=" + "{\"kCountlyLocalPicturePath\":null}"
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let upload = CountlyConnectionManager.sharedInstance()
            .perform(NSSelectorFromString("pictureUploadDataForQueryString:"),
                     with: legacyRequest)
        XCTAssertNil(upload, "a queued request with a null path builds no picture upload")
    }

    // MARK: - Uploading a local picture

    /// A request the mock server got, with its body.
    private struct PictureRequest {
        let request: URLRequest
        let body: Data

        /// The body as text, one character for each byte.
        var form: String { String(data: body, encoding: .isoLatin1) ?? "" }
        var isUpload: Bool { form.contains("name=\"pictureFile\"") }
        var query: String { request.url?.query ?? "" }

        /// The bytes of the uploaded picture.
        var picture: Data? {
            guard let part = body.range(of: Data("name=\"pictureFile\"".utf8)),
                let start = body.range(of: Data("\r\n\r\n".utf8), in: part.upperBound..<body.endIndex),
                let end = body.range(of: Data("\r\n--".utf8), in: start.upperBound..<body.endIndex)
            else { return nil }
            return body.subdata(in: start.upperBound..<end.lowerBound)
        }
    }

    /// Writes a file into a new folder whose name has a space, and removes the folder after the test.
    private func pictureFile(_ name: String, _ content: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pictures of \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(name)
        try content.write(to: file)
        return file
    }

    /// A picture of 4 by 4 pixels.
    private func image() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }

    /**
     * Starts the SDK, saves user details while the server holds its answer to the request before them, and returns the
     * requests that arrive up to the event recorded last.
     *
     * - Parameter setPicture: sets the picture
     * - Parameter beforeSending: runs after the save and before the picture request is built
     */
    private func requestsAfterSaving(_ setPicture: () -> Void, beforeSending: () throws -> Void = {}) throws
        -> [PictureRequest] {
        let lock = NSLock()
        var requests: [PictureRequest] = []
        let release = DispatchSemaphore(value: 0)
        let firstArrived = expectation(description: "the request before the picture arrived")
        let lastArrived = expectation(description: "the event after the picture arrived")
        MockURLProtocol.requestHandler = { request in
            var body = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
                    body.append(buffer, count: count)
                }
                stream.close()
            }
            let received = PictureRequest(request: request, body: body)
            if received.query.contains("before_picture") {
                firstArrived.fulfill()
                _ = release.wait(timeout: .now() + 10)
            }
            lock.lock()
            if received.isUpload || received.query.contains("user_details=") { requests.append(received) }
            lock.unlock()
            if received.query.contains("after_picture") { lastArrived.fulfill() }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)
            return (Data(#"{"result":"Success"}"#.utf8), response, nil)
        }
        defer { MockURLProtocol.replyEmptyToEveryRequest() }

        let config = createBaseConfig()
        config.manualSessionHandling = true
        config.disableSDKBehaviorSettingsUpdates = true
        config.eventSendThreshold = 1
        config.secretSalt = "salt"
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig
        Countly.sharedInstance().start(with: config)

        Countly.sharedInstance().recordEvent("before_picture")
        wait(for: [firstArrived], timeout: 10)
        setPicture()
        Countly.user().save()
        try beforeSending()
        Countly.sharedInstance().recordEvent("after_picture")
        release.signal()
        wait(for: [lastArrived], timeout: 10)

        Countly.sharedInstance().halt(true)
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    /**
     * <pre>
     * A local picture is uploaded whether it is given as a path or as a file address, also with a space or a percent
     * sign in it, through "picturePath" and through the deprecated property.
     *
     * 1- Write a picture with spaces and percent signs in its path
     * 2- Set it in each of the ways and save
     * 3- Verify one upload arrives with the picture and its content type
     * </pre>
     */
    func test_localPicture_pathOrFileAddress_isUploaded() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let file = try pictureFile("me 100% %20.png", try XCTUnwrap(image().pngData()))
        let addressWithSpaces = "file://" + file.path.replacingOccurrences(of: "%", with: "%25")
        let ways: [(name: String, set: () -> Void)] = [
            ("path", { Countly.user().setProperty("picturePath", value: file.path) }),
            ("file address", { Countly.user().setProperty("picturePath", value: file.absoluteString) }),
            ("file address with spaces", { Countly.user().setProperty("picturePath", value: addressWithSpaces) }),
            ("setProperties", { Countly.user().setProperties(["picturePath": file.path]) }),
            ("property, path", { Countly.user().pictureLocalPath = file.path as CountlyUserDetailsNullableString }),
            ("property, file address",
             { Countly.user().pictureLocalPath = file.absoluteString as CountlyUserDetailsNullableString })
        ]

        for way in ways {
            let requests = try requestsAfterSaving(way.set)

            XCTAssertEqual(requests.count, 1, way.name)
            let upload = try XCTUnwrap(requests.first, way.name)
            XCTAssertTrue(upload.isUpload, "\(way.name): \(upload.query)")
            XCTAssertEqual(upload.request.httpMethod, "POST", way.name)
            XCTAssertTrue(upload.form.contains("Content-Type: image/png\r\n"), way.name)
            let picture = try XCTUnwrap(upload.picture.flatMap(UIImage.init(data:)), way.name)
            XCTAssertEqual(picture.size, CGSize(width: 4, height: 4), way.name)
        }
    }

    /**
     * <pre>
     * A picture whose file name does not tell its type is uploaded with the type its content tells.
     *
     * 1- Write a PNG, a JPEG and a GIF without a known file extension
     * 2- Set each as the picture and save
     * 3- Verify each upload has the right content type
     * </pre>
     */
    func test_localPicture_withoutKnownExtension_isUploadedByItsContent() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let gif = Data("GIF89a the rest".utf8)
        let jpeg = try XCTUnwrap(image().jpegData(compressionQuality: 1))
        let files = [
            (try pictureFile("avatar", try XCTUnwrap(image().pngData())), "image/png", nil),
            (try pictureFile("avatar.tmp", jpeg), "image/jpeg", jpeg),
            (try pictureFile("avatar.data", gif), "image/gif", gif)
        ]

        for (file, type, content) in files {
            let requests = try requestsAfterSaving({ Countly.user().setProperty("picturePath", value: file.path) })

            let upload = try XCTUnwrap(requests.first, type)
            XCTAssertTrue(upload.form.contains("Content-Type: \(type)\r\n"), type)
            if let content = content { XCTAssertEqual(upload.picture, content, type) }
        }
    }

    /**
     * <pre>
     * When the picture can not be uploaded, its local path is not sent, and the requests behind it still are.
     *
     * 1- Set a picture and save, and delete its file before the request is sent
     * 2- Set a file that is no picture, and one that only has the name of a picture, and save
     * 3- Verify the request arrives without the path and with a valid checksum, and the event behind it arrives
     * </pre>
     */
    func test_localPicture_goneOrNoPicture_pathIsNotSentAndTheQueueGoesOn() throws {
        try TestPlatform.skipUnlessHTTPInterceptable()
        let gone = try pictureFile("gone.png", try XCTUnwrap(image().pngData()))
        let text = try pictureFile("notes.txt", Data("no picture".utf8))
        let damaged = try pictureFile("damaged.png", Data("no picture".utf8))
        let runs = [
            try requestsAfterSaving({ Countly.user().setProperty("picturePath", value: gone.path) },
                                    beforeSending: { try FileManager.default.removeItem(at: gone) }),
            try requestsAfterSaving({ Countly.user().setProperty("picturePath", value: text.path) }),
            try requestsAfterSaving({ Countly.user().setProperty("picturePath", value: damaged.path) })
        ]

        for requests in runs {
            XCTAssertEqual(requests.count, 1)
            let request = try XCTUnwrap(requests.first)
            XCTAssertFalse(request.isUpload)
            XCTAssertFalse(request.query.contains("kCountlyLocalPicturePath"), request.query)
            XCTAssertFalse(request.query.contains("pictures"), request.query)
            let parts = request.query.components(separatedBy: "&checksum256=")
            XCTAssertEqual(parts.count, 2)
            XCTAssertEqual(parts.last, ((parts[0] + "salt") as NSString).cly_SHA256())
        }
    }
    #endif

    // MARK: - Combining changes for the same key before a save

    /// Starts the SDK with manual sessions, so the request queue holds only user details requests.
    func startForCombining() {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)
    }

    /// The decoded user details JSON of every queued user details request, in queue order.
    func queuedUserDetailsJSON() -> [String] {
        return (TestUtils.getCurrentRQ() ?? []).compactMap { request in
            guard let range = request.range(of: "user_details=") else { return nil }
            let encoded = request[range.upperBound...].prefix { $0 != "&" }
            return String(encoded).removingPercentEncoding
        }
    }

    /// The custom properties of every queued user details request, in queue order.
    func queuedCustomProperties() -> [[String: Any]] {
        return (TestUtils.getCurrentRQ() ?? []).compactMap {
            (TestUtils.parseQueryString($0)["user_details"] as? [String: Any])?["custom"] as? [String: Any]
        }
    }

    /// The custom properties of exactly two queued user details requests. Any other count fails the test alone.
    func twoQueuedCustomProperties(file: StaticString = #filePath,
                                   line: UInt = #line) throws -> (first: [String: Any], second: [String: Any]) {
        let custom = queuedCustomProperties()
        XCTAssertEqual(2, custom.count, file: file, line: line)
        return (try XCTUnwrap(custom.first, file: file, line: line), try XCTUnwrap(custom.last, file: file, line: line))
    }

    /// The value a modifier carries for a key in the custom properties of a request.
    func modifierValue(_ custom: [String: Any]?, _ key: String, _ mod: String) -> Any? {
        return (custom?[key] as? [String: Any])?[mod]
    }

    /// Increments of a key add up, and whole numbers stay whole in the request.
    func test_combine_incrementAddsUp() {
        startForCombining()
        Countly.user().increment("k")
        Countly.user().increment(by: "k", value: 2)
        Countly.user().save()

        let json = queuedUserDetailsJSON()
        XCTAssertEqual(1, json.count)
        XCTAssertEqual(true, json.first?.contains("{\"$inc\":3}"), "whole numbers stay whole: \(json)")
    }

    /// An increment with a fraction makes the sum a fraction.
    func test_combine_incrementWithFraction() {
        startForCombining()
        Countly.user().increment(by: "k", value: 1)
        Countly.user().increment(by: "k", value: 0.5)
        Countly.user().save()

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual(1.5, modifierValue(custom.first, "k", "$inc") as? Double)
    }

    /// Increments given as decimal numbers add up as fractions.
    func test_combine_incrementWithDecimalNumbers() {
        startForCombining()
        Countly.user().increment(by: "k", value: NSDecimalNumber(string: "1.25"))
        Countly.user().increment(by: "k", value: NSDecimalNumber(string: "0.5"))
        Countly.user().save()

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual(1.75, modifierValue(custom.first, "k", "$inc") as? Double)
    }

    /// A sum of up to 15 digits is combined. A longer one is not, as the server would store it as text: the pending
    /// increment is saved first.
    func test_combine_incrementAtTheNumberLimit() {
        startForCombining()
        let cases: [(first: Int64, second: Int64, sent: [Int64])] = [
            (999_999_999_999_998, 1, [999_999_999_999_999]),
            (-999_999_999_999_998, -1, [-999_999_999_999_999]),
            (999_999_999_999_999, 1, [999_999_999_999_999, 1]),
            (-999_999_999_999_999, -1, [-999_999_999_999_999, -1])
        ]
        for item in cases {
            Countly.user().increment(by: "k", value: NSNumber(value: item.first))
            Countly.user().increment(by: "k", value: NSNumber(value: item.second))
            Countly.user().save()
        }

        XCTAssertEqual(cases.flatMap { $0.sent },
                       queuedCustomProperties().map { modifierValue($0, "k", "$inc") as? Int64 })
    }

    /// A product past the number limit, past the range of a whole number or past that of a fraction is not combined.
    func test_combine_multiplyPastTheNumberLimitSavesPendingFirst() {
        startForCombining()
        let cases: [(first: NSNumber, second: NSNumber)] = [
            (100_000_000, -100_000_000), (NSNumber(value: Int64.max), 2), (1e200, 1e200),
            (NSNumber(value: 999_999_999_999_999 as Int64), 1.5)
        ]
        for item in cases {
            Countly.user().multiply("k", value: item.first)
            Countly.user().multiply("k", value: item.second)
            Countly.user().save()
        }

        XCTAssertEqual(cases.flatMap { [$0.first.doubleValue, $0.second.doubleValue] },
                       queuedCustomProperties().map { (modifierValue($0, "k", "$mul") as? NSNumber)?.doubleValue })
    }

    /// Multiplications of a key multiply.
    func test_combine_multiplyMultiplies() {
        startForCombining()
        Countly.user().multiply("k", value: 2)
        Countly.user().multiply("k", value: 3)
        Countly.user().save()

        let json = queuedUserDetailsJSON()
        XCTAssertEqual(1, json.count)
        XCTAssertEqual(true, json.first?.contains("{\"$mul\":6}"), "\(json)")
    }

    /// max keeps the highest value.
    func test_combine_maxKeepsHighest() {
        startForCombining()
        Countly.user().max("k", value: 5)
        Countly.user().max("k", value: 3)
        Countly.user().max("k", value: 4)
        Countly.user().save()

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual(5, modifierValue(custom.first, "k", "$max") as? Int)
    }

    /// min keeps the lowest value.
    func test_combine_minKeepsLowest() {
        startForCombining()
        Countly.user().min("k", value: 5)
        Countly.user().min("k", value: 3)
        Countly.user().min("k", value: 4)
        Countly.user().save()

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual(3, modifierValue(custom.first, "k", "$min") as? Int)
    }

    /// setOnce keeps the first value.
    func test_combine_setOnceKeepsFirst() {
        startForCombining()
        Countly.user().setOnce("k", value: "first")
        Countly.user().setOnce("k", value: "second")
        Countly.user().save()

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual("first", modifierValue(custom.first, "k", "$setOnce") as? String)
    }

    /// push, pushUnique and pull collect all values in call order.
    func test_combine_pushPushUniquePullCollectInOrder() {
        startForCombining()
        Countly.user().push("p", value: "a")
        Countly.user().push("p", values: ["b", "c"])
        Countly.user().pushUnique("u", value: "a")
        Countly.user().pushUnique("u", numberValue: 2)
        Countly.user().pull("l", value: "a")
        Countly.user().pull("l", value: "b")
        Countly.user().save()

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual(["a", "b", "c"], modifierValue(custom.first, "p", "$push") as? [String])
        let unique = modifierValue(custom.first, "u", "$addToSet") as? [Any]
        XCTAssertEqual(2, unique?.count)
        XCTAssertEqual("a", unique?.first as? String)
        XCTAssertEqual(2, unique?.last as? Int)
        XCTAssertEqual(["a", "b"], modifierValue(custom.first, "l", "$pull") as? [String])
    }

    /// A different modifier for a key saves the pending one first, so both reach the server in call order.
    func test_combine_differentModifierSavesPendingFirst() throws {
        startForCombining()
        Countly.user().increment("k")
        Countly.user().multiply("k", value: 3)
        XCTAssertEqual(1, queuedCustomProperties().count, "the pending increment is saved when the multiply comes")
        Countly.user().save()

        let (first, second) = try twoQueuedCustomProperties()
        XCTAssertEqual(1, modifierValue(first, "k", "$inc") as? Int)
        XCTAssertEqual(3, modifierValue(second, "k", "$mul") as? Int)
    }

    /// A different modifier after a pending push saves the push first.
    func test_combine_modifierAfterPushSavesPushFirst() throws {
        startForCombining()
        Countly.user().push("k", value: "a")
        Countly.user().pull("k", value: "b")
        Countly.user().save()

        let (first, second) = try twoQueuedCustomProperties()
        XCTAssertEqual("a", modifierValue(first, "k", "$push") as? String)
        XCTAssertEqual("b", modifierValue(second, "k", "$pull") as? String)
    }

    /// A plain value after a modifier saves the modifier first.
    func test_combine_valueAfterModifierSavesModifierFirst() throws {
        startForCombining()
        Countly.user().increment("k")
        Countly.user().set("k", value: "plain")
        Countly.user().save()

        let (first, second) = try twoQueuedCustomProperties()
        XCTAssertEqual(1, modifierValue(first, "k", "$inc") as? Int)
        XCTAssertEqual("plain", second["k"] as? String)
    }

    /// A value set with setProperty after a modifier saves the modifier first.
    func test_combine_setPropertyAfterModifierSavesModifierFirst() throws {
        startForCombining()
        Countly.user().max("k", value: 5)
        Countly.user().setProperty("k", value: 7)
        Countly.user().save()

        let (first, second) = try twoQueuedCustomProperties()
        XCTAssertEqual(5, modifierValue(first, "k", "$max") as? Int)
        XCTAssertEqual(7, second["k"] as? Int)
    }

    /// unSet after a modifier saves the modifier first.
    func test_combine_unSetAfterModifierSavesModifierFirst() throws {
        startForCombining()
        Countly.user().setOnce("k", value: "once")
        Countly.user().unSet("k")
        Countly.user().save()

        let (first, second) = try twoQueuedCustomProperties()
        XCTAssertEqual("once", modifierValue(first, "k", "$setOnce") as? String)
        XCTAssertTrue(second["k"] is NSNull)
    }

    /// A modifier after a plain value saves the value first.
    func test_combine_modifierAfterValueSavesValueFirst() throws {
        startForCombining()
        Countly.user().set("k", numberValue: 10)
        Countly.user().increment("k")
        Countly.user().save()

        let (first, second) = try twoQueuedCustomProperties()
        XCTAssertEqual(10, first["k"] as? Int)
        XCTAssertEqual(1, modifierValue(second, "k", "$inc") as? Int)
    }

    /// A new plain value for a key replaces the pending one without a save.
    func test_combine_valueAfterValueReplaces() {
        startForCombining()
        Countly.user().set("k", value: "1")
        Countly.user().set("k", value: "2")
        Countly.user().save()

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual("2", custom.first?["k"] as? String)
    }

    /// A setProperties call goes out in one request, also when one of its keys has a pending modifier.
    func test_combine_setPropertiesStaysInOneRequest() throws {
        startForCombining()
        Countly.user().increment("k")
        Countly.user().setProperties([
            "name": "Jane",
            "k": 5,
            "alpha": "a",
            "city": "b",
            "plan": "c",
            "tier": "d",
            "zeta": "e"
        ])
        XCTAssertEqual(["{\"custom\":{\"k\":{\"$inc\":1}}}"], queuedUserDetailsJSON(),
                       "only the increment is saved by the call")
        Countly.user().save()

        let (_, second) = try twoQueuedCustomProperties()
        XCTAssertEqual(["alpha", "city", "k", "plan", "tier", "zeta"], second.keys.sorted())
        XCTAssertEqual(5, second["k"] as? Int)
        XCTAssertEqual(true, queuedUserDetailsJSON().last?.contains("\"name\":\"Jane\""))
    }

    /// The properties of the configuration wait for its consents, which the start gives after them.
    func test_propertiesOfTheConfiguration_areSentWithItsConsents() {
        let config = createBaseConfig()
        config.requiresConsent = true
        config.consents = [CLYConsent.userDetails]
        config.manualSessionHandling = true
        config.providedUserProperties = ["name": "Jane", "plan": "pro"]
        Countly.sharedInstance().start(with: config)

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual("pro", custom.first?["plan"] as? String)
        XCTAssertEqual(true, queuedUserDetailsJSON().first?.contains("\"name\":\"Jane\""))
    }

    /// Nothing that was set without the consent goes out once it is given, whichever call or property set it.
    func test_setWithoutConsent_isNotSentOnceTheConsentIsGiven() {
        let config = createBaseConfig()
        config.requiresConsent = true
        config.manualSessionHandling = true
        config.providedUserProperties = ["given_at_start": "value"]
        Countly.sharedInstance().start(with: config)

        Countly.user().name = "Jane" as CountlyUserDetailsNullableString
        Countly.user().setProperties(["email": "jane@example.com", "plan": "pro"])
        Countly.user().increment("k")
        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.userDetails)
        XCTAssertEqual([], queuedUserDetailsJSON())

        Countly.user().set("late", value: "value")
        Countly.user().save()
        XCTAssertEqual(["{\"custom\":{\"late\":\"value\"}}"], queuedUserDetailsJSON())
    }

    /// The custom dictionary follows the same rule: a pending modifier of one of its keys is saved first, a pending
    /// value is replaced.
    func test_combine_customDictionaryAfterOtherChanges() throws {
        startForCombining()
        Countly.user().set("v", value: "old")
        Countly.user().custom = ["v": "new"] as NSDictionary
        Countly.user().increment("k")
        Countly.user().custom = ["k": 10] as NSDictionary
        Countly.user().save()

        let (first, second) = try twoQueuedCustomProperties()
        XCTAssertEqual("new", first["v"] as? String)
        XCTAssertEqual(1, modifierValue(first, "k", "$inc") as? Int)
        XCTAssertEqual(["k"], Array(second.keys))
        XCTAssertEqual(10, second["k"] as? Int)
    }

    /// A key that is not text, which Objective-C takes in a dictionary without a key type, is set as a custom property
    /// under its text.
    func test_setProperties_aKeyThatIsNotText_isSentAsText() {
        let config = createBaseConfig()
        config.manualSessionHandling = true
        Countly.sharedInstance().start(with: config)

        let properties: NSDictionary = [404: "number", "text": "kept"]
        Countly.user().perform(#selector(CountlyUserDetails.setProperties(_:)), with: properties)
        Countly.user().save()

        let request = TestUtils.getCurrentRQ()?.first { $0.contains("&user_details=") }
        XCTAssertEqual(
            ["custom": ["404": "number", "text": "kept"]] as NSDictionary,
            TestUtils.parseQueryString(request ?? "")["user_details"] as? NSDictionary)
    }

    /// A key of the custom dictionary past the key length limit is recognized in its shortened form.
    func test_combine_modifierAfterLongCustomDictionaryKey() throws {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        config.sdkInternalLimits().setMaxKeyLength(10)
        Countly.sharedInstance().start(with: config)

        Countly.user().custom = ["abcdefghijklmno": 10] as NSDictionary
        Countly.user().increment("abcdefghijklmno")
        Countly.user().save()

        let (first, second) = try twoQueuedCustomProperties()
        XCTAssertEqual(10, first["abcdefghij"] as? Int)
        XCTAssertEqual(1, modifierValue(second, "abcdefghij", "$inc") as? Int)
    }

    /// Such a key is also recognized when the limit falls inside an emoji, which the shortened form leaves out.
    func test_combine_modifierAfterCustomDictionaryKeyWithAnEmojiAcrossTheLimit() throws {
        let config = createBaseConfig()
        config.requiresConsent = false
        config.manualSessionHandling = true
        config.sdkInternalLimits().setMaxKeyLength(10)
        Countly.sharedInstance().start(with: config)

        Countly.user().custom = ["abcdefghi😀jkl": 10] as NSDictionary
        Countly.user().increment("abcdefghi😀jkl")
        Countly.user().save()

        let (first, second) = try twoQueuedCustomProperties()
        XCTAssertEqual(10, first["abcdefghi"] as? Int)
        XCTAssertEqual(1, modifierValue(second, "abcdefghi", "$inc") as? Int)
    }

    /// A value that can not be sent is left out alone: a number that is not finite, or an unsupported element of a
    /// list.
    func test_unsupportedValue_keepsTheOtherChanges() {
        startForCombining()
        Countly.user().setProperties([
            "name": "Jane",
            "ratio": Double.nan,
            "scores": [1, Double.infinity, 3],
            "dates": [Date()],
            "none": []
        ])
        Countly.user().set("plain", numberValue: NSNumber(value: -Double.infinity))
        Countly.user().increment(by: "sum", value: NSNumber(value: Double.nan))
        Countly.user().max("best", value: NSNumber(value: Double.infinity))
        Countly.user().max("best", value: 5)
        Countly.user().push("list", values: ["a", Date(), "b"])
        Countly.user().save()

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual(["best", "list", "none", "scores"], custom.first?.keys.sorted(),
                       "a list without any supported element is left out")
        XCTAssertEqual([1, 3], custom.first?["scores"] as? [Int])
        XCTAssertEqual(5, modifierValue(custom.first, "best", "$max") as? Int)
        XCTAssertEqual(["a", "b"], modifierValue(custom.first, "list", "$push") as? [String])
        XCTAssertEqual(true, queuedUserDetailsJSON().first?.contains("\"name\":\"Jane\""))
    }

    /// Changes for different keys still go out in one request.
    func test_combine_differentKeysGoInOneRequest() {
        startForCombining()
        Countly.user().increment("a")
        Countly.user().multiply("b", value: 2)
        Countly.user().push("c", value: "x")
        Countly.user().set("d", value: "y")
        Countly.user().increment("a")
        Countly.user().save()

        let custom = queuedCustomProperties()
        XCTAssertEqual(1, custom.count)
        XCTAssertEqual(2, modifierValue(custom.first, "a", "$inc") as? Int)
        XCTAssertEqual(2, modifierValue(custom.first, "b", "$mul") as? Int)
        XCTAssertEqual("x", modifierValue(custom.first, "c", "$push") as? String)
        XCTAssertEqual("y", custom.first?["d"] as? String)
    }
}
