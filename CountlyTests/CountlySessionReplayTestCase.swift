//
//  CountlySessionReplayTestCase.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

#if os(iOS)
/// What the Session Replay tests share: the nodes of a frame the recorder read, and the SDK started with Session
/// Replay on.
class CountlySessionReplayTestCase: CountlyBaseTestCase {

    /// Starts the SDK with session replay on, its consent given and the given behavior settings.
    @discardableResult
    func startRecording(_ behaviorSettings: [String: Any]) -> CountlyConfig {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = false
        config.consents = [CLYConsent.sessionReplay]
        CountlySessionReplay.sharedInstance().enable(with: nil)
        let settings = (try? JSONSerialization.data(withJSONObject: ["v": 1, "t": 1, "c": behaviorSettings])) ?? Data()
        config.sdkBehaviorSettings = String(decoding: settings, as: UTF8.self)
        Countly.sharedInstance().start(with: config)
        return config
    }

    /// Applies behavior settings as a fetched answer does.
    func applyBehaviorSettings(_ behaviorSettings: [String: Any], config: CountlyConfig) {
        let answer = NSMutableDictionary(dictionary: ["v": 2, "t": 2, "c": behaviorSettings])
        CountlyServerConfig.sharedInstance().populate(answer, config: config)
    }

    func node(_ frame: [Any], id: Int) -> [Any]? {
        return (frame[4] as? [[Any]])?.first { $0[0] as? Int == id }
    }

    func nodes(_ frame: [Any], kind: Int) -> [[Any]] {
        return (frame[4] as? [[Any]] ?? []).filter { $0[2] as? Int == kind }
    }

    /// The light box a text SwiftUI drew is recorded as.
    let textSkeleton = "rgba(128, 128, 128, 0.22)"
}
#endif
