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

/// A screen to read: a window with a card that holds a title and a field, and a list that holds a row.
struct CountlySessionReplayTestScreen {
    let window: UIWindow
    let card: UIView
    let title: UILabel
    let field: UITextField
    let list: UIScrollView
    let row: UILabel

    /// Builds the screen and shows its window.
    static func make() -> CountlySessionReplayTestScreen {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.backgroundColor = .white

        let card = UIView(frame: CGRect(x: 20, y: 100, width: 350, height: 200))
        card.backgroundColor = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        card.layer.cornerRadius = 12
        window.addSubview(card)

        let title = UILabel(frame: CGRect(x: 16, y: 24, width: 200, height: 22))
        title.text = "Payment"
        title.font = .systemFont(ofSize: 17, weight: .bold)
        card.addSubview(title)

        let field = UITextField(frame: CGRect(x: 16, y: 60, width: 300, height: 40))
        field.text = "4111 1111"
        card.addSubview(field)

        let list = UIScrollView(frame: CGRect(x: 0, y: 400, width: 390, height: 300))
        list.contentSize = CGSize(width: 390, height: 2000)
        list.contentOffset = CGPoint(x: 0, y: 120)
        window.addSubview(list)

        // a plain container, which is not drawn and so is not a node
        let container = UIView(frame: CGRect(x: 10, y: 100, width: 370, height: 60))
        list.addSubview(container)

        let row = UILabel(frame: CGRect(x: 6, y: 30, width: 200, height: 20))
        row.text = "Wireless headphones"
        container.addSubview(row)

        window.isHidden = false
        return CountlySessionReplayTestScreen(
            window: window, card: card, title: title, field: field, list: list, row: row)
    }
}
#endif
