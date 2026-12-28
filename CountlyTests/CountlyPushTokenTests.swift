//
//  CountlyPushTokenTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

#if os(iOS) || os(visionOS) || os(macOS)

import UserNotifications
import XCTest
@testable import Countly

/// The notification settings of an app that may show notifications. A test can not make the ones of the system.
private final class AllowedNotificationSettings: NSObject {
    @objc let authorizationStatus: Int = UNAuthorizationStatus.authorized.rawValue
}

/// Stands in for the notification center of the system, which a test bundle without an app does not have.
private final class NotificationCenterStandIn: NSObject {
    /// Whether the SDK waits for the settings until the test calls `answer`, as the system answers later.
    var isHolding = false
    private var waiting: [(UNNotificationSettings) -> Void] = []

    @objc(getNotificationSettingsWithCompletionHandler:)
    func getNotificationSettings(completionHandler: @escaping (UNNotificationSettings) -> Void) {
        waiting.append(completionHandler)
        if !isHolding { answer() }
    }

    /// Tells every caller that waits that the app may show notifications.
    func answer() {
        let settings = unsafeBitCast(AllowedNotificationSettings(), to: UNNotificationSettings.self)
        let callers = waiting
        waiting = []
        callers.forEach { $0(settings) }
    }
}

/// The push token belongs to the device, and only the user who is there now may have it on the server.
final class CountlyPushTokenTests: TempConsentModeTestCase {
    private let center = NotificationCenterStandIn()
    private var restoreCenter: (() -> Void)?

    override func setUpWithError() throws {
        try super.setUpWithError()
        let method = try XCTUnwrap(class_getClassMethod(UNUserNotificationCenter.self,
                                                        NSSelectorFromString("currentNotificationCenter")))
        let current: @convention(block) (AnyObject) -> AnyObject = { [center] _ in center }
        let original = method_setImplementation(method, imp_implementationWithBlock(current))
        restoreCenter = { method_setImplementation(method, original) }
    }

    override func tearDownWithError() throws {
        // the push module goes on after a halt, with its token
        setToken(nil)
        restoreCenter?()
        try super.tearDownWithError()
    }

    /**
     * <pre>
     * A device ID change without merge takes the token from the user who leaves and gives it to the next one.
     *
     * 1- Start with a token and change the device ID without merge, twice
     * 2- Verify each user loses the token under their own device ID before the next one gets it
     * </pre>
     */
    func test_withoutMerge_theTokenGoesToTheNextUser() {
        start(with: plainConfig())
        sdk.changeDeviceIDWithoutMerge("next_user")
        sdk.changeDeviceIDWithoutMerge("last_user")
        checkTokenRequests(["deviceId gets it", "deviceId loses it", "next_user gets it", "next_user loses it",
                            "last_user gets it"])
    }

    /**
     * <pre>
     * While consent is required, the next user gets the token only once they gave the consent.
     *
     * 1- Start with a token and all consents, and change the device ID without merge
     * 2- Send the token as the app, and verify the server only took it from the first user
     * 3- Give all consents, receive the token, and verify the next user gets it
     * </pre>
     */
    func test_withoutMerge_whileConsentIsRequired_theNextUserGetsItWithTheirConsent() {
        start(with: consentConfig())
        sdk.changeDeviceIDWithoutMerge("next_user")
        sdk.recordPushNotificationToken()
        checkTokenRequests(["deviceId gets it", "deviceId loses it"])

        sdk.giveAllConsents()
        receiveToken()
        checkTokenRequests(["deviceId gets it", "deviceId loses it", "next_user gets it"])
    }

    /**
     * <pre>
     * The system tells the permission state later. A token that waits for it when the user changes is not sent for the
     * next user, who asks for their own.
     *
     * 1- Start with and without a consent requirement, and have the token wait for the permission state
     * 2- Change the device ID without merge, and only then tell the permission state
     * 3- Verify the next user gets the token once, and not at all without their consent
     * </pre>
     */
    func test_withoutMerge_aTokenThatWaitsForThePermissionStateIsDropped() {
        let cases: [(config: CountlyConfig, expected: [String])] = [
            (consentConfig(), []),
            (plainConfig(), ["next_user gets it"])
        ]
        for (config, expected) in cases {
            center.isHolding = true
            start(with: config)
            sdk.changeDeviceIDWithoutMerge("next_user")
            center.isHolding = false
            center.answer()
            checkTokenRequests(expected)
            endRun()
        }
        sdk.start(with: plainConfig())
    }

    /**
     * <pre>
     * A device ID change with merge keeps the user, whose token the server moves by itself.
     *
     * 1- Start with a token, and change the device ID with merge and then without
     * 2- Verify the merge sends no token request, and the token is taken from the merged device ID
     * </pre>
     */
    func test_withMerge_theUserKeepsTheToken() {
        start(with: plainConfig())
        sdk.changeDeviceID(withMerge: "merged")
        sdk.changeDeviceIDWithoutMerge("next_user")
        checkTokenRequests(["deviceId gets it", "merged loses it", "next_user gets it"])
    }

    /**
     * <pre>
     * Temporary device ID mode starts another user, whose token waits for the real device ID like every request.
     *
     * 1- Start with a token, enter the mode, and verify the first user loses the token at once
     * 2- Leave the mode with a device ID, and change it without merge
     * 3- Verify the user of the mode gets and loses the token under the real device ID
     * </pre>
     */
    func test_temporaryDeviceID_theTokenGetsTheRealDeviceID() {
        start(with: plainConfig())
        sdk.enableTemporaryDeviceIDMode()
        checkTokenRequests(["deviceId gets it", "deviceId loses it"])

        sdk.changeDeviceIDWithoutMerge("real_user")
        sdk.changeDeviceIDWithoutMerge("next_user")
        checkTokenRequests(["deviceId gets it", "deviceId loses it", "real_user gets it", "real_user loses it",
                            "next_user gets it"])
    }

    /**
     * <pre>
     * Nothing is taken from a user who does not have the token.
     *
     * 1- Start without a token, change the device ID without merge, and verify there is no token request
     * 2- Receive the token, clear it as the app, and change the device ID without merge
     * 3- Verify the token is cleared once, and the last user gets it
     * </pre>
     */
    func test_withoutMerge_aUserWithoutTheTokenLosesNothing() {
        sdk.start(with: plainConfig())
        sdk.changeDeviceIDWithoutMerge("next_user")
        checkTokenRequests([])

        receiveToken()
        sdk.clearPushNotificationToken()
        sdk.changeDeviceIDWithoutMerge("last_user")
        checkTokenRequests(["next_user gets it", "next_user loses it", "last_user gets it"])
    }

    /**
     * <pre>
     * The SDK remembers over a restart who has the token.
     *
     * 1- Start with a token, and start again without one, as the system gives it later
     * 2- Change the device ID without merge, and verify the token is taken from the first user
     * 3- Do the same while the user of the second run is undecided about the consent, and verify nothing is sent
     *    until the next user says yes
     * </pre>
     */
    func test_tokenOfAnEarlierRun_isTakenFromItsUser() {
        start(with: plainConfig())
        checkTokenRequests(["deviceId gets it"])
        setToken(nil)
        startAgain(with: plainConfig())
        sdk.changeDeviceIDWithoutMerge("next_user")
        checkTokenRequests(["deviceId gets it", "deviceId loses it"])

        endRun()
        start(with: plainConfig())
        checkTokenRequests(["deviceId gets it"])
        startAgain(with: undecidedConfig())
        sdk.changeDeviceIDWithoutMerge("next_user")
        checkTokenRequests(["deviceId gets it"])
        sdk.giveAllConsents()
        receiveToken()
        checkTokenRequests(["deviceId gets it", "next_user gets it"])
    }

    // MARK: - The token

    /// A configuration that requires consent and gives all of them.
    private func consentConfig() -> CountlyConfig {
        let config = plainConfig()
        config.requiresConsent = true
        config.enableAllConsents = true
        return config
    }

    /// Starts the SDK and receives the token of the device.
    private func start(with config: CountlyConfig) {
        sdk.start(with: config)
        receiveToken()
    }

    /// Does what the SDK does when the system gives it the token of the device.
    private func receiveToken() {
        setToken("token")
        sdk.recordPushNotificationToken()
    }

    /// Sets the token that the push module has, while the SDK runs.
    private func setToken(_ token: String?) {
        let push = CountlyPushNotifications.sharedInstance() as CountlyPushNotifications?
        push?.setValue(token, forKey: "token")
    }

    /// Checks the token requests that arrived since the start of the test, in their order.
    private func checkTokenRequests(_ expected: [String], file: StaticString = #filePath, line: UInt = #line) {
        waitForRequest("token_session", count: expected.count, file: file, line: line)
        settle()
        let requests = server.received("token_session").map { request -> String in
            let token = request.parameters["ios_token"] as? String ?? ""
            return "\(request.parameters["device_id"] ?? "") \(token.isEmpty ? "loses it" : "gets it")"
        }
        XCTAssertEqual(expected, requests, file: file, line: line)
    }
}

#endif
