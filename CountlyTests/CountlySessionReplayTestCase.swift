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
extension CountlySessionReplayRecorder {

    /// The node of a view in the last read scene, or of its nearest ancestor that is in it. 0 when none is.
    func nodeID(for view: UIView?) -> Int {
        let ids = value(forKey: "ids") as? NSMapTable<AnyObject, NSNumber>
        let scene = value(forKey: "lastScene") as? NSDictionary
        var current = view
        while let candidate = current {
            if let nodeID = ids?.object(forKey: candidate), scene?[nodeID] != nil {
                return nodeID.intValue
            }
            current = candidate.superview
        }
        return 0
    }
}

/// A finger a test moves, as an app can not make a touch itself.
final class Finger: UITouch {
    var place = CGPoint.zero
    var now = UITouch.Phase.began
    var time = ProcessInfo.processInfo.systemUptime
    weak var target: UIView?
    weak var shownIn: UIWindow?
    override var phase: UITouch.Phase { now }
    override var timestamp: TimeInterval { time }
    override var view: UIView? { target }
    override var window: UIWindow? { shownIn }
    override func location(in view: UIView?) -> CGPoint { place }
}

/// The touch event of one finger.
final class FingerEvent: UIEvent {
    let finger: Finger
    init(_ finger: Finger) { self.finger = finger }
    override var type: UIEvent.EventType { .touches }
    override var allTouches: Set<UITouch>? { [finger] }
}

/// A window named as the ones the system shows its keyboard in.
@objc(UIRemoteKeyboardTestWindow)
final class KeyboardWindow: UIWindow {}

/// What the Session Replay tests share: the nodes of a frame the recorder read, and the SDK started with Session
/// Replay on.
class CountlySessionReplayTestCase: CountlyBaseTestCase {

    /// A recorder and the frame it read.
    typealias ReadScreen = (recorder: CountlySessionReplayRecorder, frame: [Any])

    /// Starts the SDK with session replay on, its consent given and recording turned on by the behavior settings, which
    /// have the given ones too. When consent is required, no other consent is given.
    @discardableResult
    func startRecording(_ behaviorSettings: [String: Any], requiresConsent: Bool = false) -> CountlyConfig {
        let turnedOn: [String: Any] = ["rec": true]
        return start(with: turnedOn.merging(behaviorSettings) { _, given in given }, requiresConsent: requiresConsent)
    }

    /// Starts the SDK with session replay on, its consent given and no behavior settings but the given ones. No text is
    /// hidden unless they say so.
    @discardableResult
    func start(with behaviorSettings: [String: Any], requiresConsent: Bool = false,
               configure: (CountlyConfig) -> Void = { _ in }) -> CountlyConfig {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = requiresConsent
        config.consents = [CLYConsent.sessionReplay]
        let showsTexts: [String: Any] = ["rec_mask": "inputs"]
        config.sdkBehaviorSettings = serverAnswer(showsTexts.merging(behaviorSettings) { _, given in given })
        configure(config)
        CountlySessionReplay.sharedInstance().enable(with: nil)
        Countly.sharedInstance().start(with: config)
        return config
    }

    /// Behavior settings as the text the server answers with.
    func serverAnswer(_ behaviorSettings: [String: Any]) -> String {
        let answer: [String: Any] = ["v": 1, "t": 1, "c": behaviorSettings]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: answer)) ?? Data(), as: UTF8.self)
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

    /// A window with the views in it, read once.
    func read(_ views: [UIView]) throws -> ReadScreen {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        views.forEach(window.addSubview)
        window.isHidden = false
        window.layoutIfNeeded()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        return (recorder, try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000)))
    }

    /// A picture in one color.
    func image(_ color: UIColor, _ size: CGSize, cornerRadius: CGFloat = 0) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { _ in
            color.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: cornerRadius).fill()
        }
    }

    /// The middle of a view, in its window.
    func middle(of view: UIView) -> CGPoint {
        view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }

    /// The place and the size of a node.
    func box(_ node: [Any]?) -> [Int]? {
        node?[3...6].compactMap { $0 as? Int }
    }

    /// The node of a view.
    func node(of view: UIView, _ read: ReadScreen) -> [Any]? {
        (read.frame[4] as? [[Any]])?.first { $0[0] as? Int == read.recorder.nodeID(for: view) }
    }

    /// Reads views and layers in a SwiftUI root.
    func readHosted(_ views: [UIView], layers: [CALayer] = []) throws -> ReadScreen {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)
        views.forEach(hosting.addSubview)
        layers.forEach(hosting.layer.addSublayer)
        window.isHidden = false
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        return (recorder, try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000)))
    }

    /// A length of a style in points, 0 when there is none.
    func pixels(_ length: String?) -> Double {
        Double((length ?? "").replacingOccurrences(of: "px", with: "")) ?? 0
    }

    /// The light box a text SwiftUI drew is recorded as.
    let textSkeleton = "rgba(128, 128, 128, 0.22)"

    /// The click events in the event queue.
    func actionEvents() -> [CountlyEvent] {
        return (TestUtils.getCurrentEQ() ?? []).filter { $0.key == "[CLY]_action" }
    }

    /// A study answer that runs for another hour, with the given interaction flag.
    func studyAnswer(collectsInteractions: Any) -> [String: Any] {
        let until = Int64(Date().timeIntervalSince1970 * 1000) + 3_600_000
        return ["id": "study1", "until": until, "ia": collectsInteractions]
    }

    /// The waiting chunks an uploader keeps in a directory.
    func chunkFiles(_ directory: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "srjob" }
    }

    /// Queues a small chunk of one recording.
    func addChunk(_ uploader: CountlySessionReplayUploader, sequence: Int, deviceID: String = "device",
                  deviceIDType: UInt = 0, recordingID: String = "r1") {
        uploader.addChunk(Data([1, 2, 3]), deviceID: deviceID, deviceIDType: deviceIDType, recordingID: recordingID,
                          stream: "s1", sequence: sequence, isFinal: false, chunkStart: 1, chunkEnd: 2,
                          meta: ["kind": "triggered"], owner: nil)
    }

    /// The waiting chunks of the uploader session replay uses now, read from their files, oldest first.
    func waitingJobs(_ directory: URL) -> [[String: Any]] {
        return chunkFiles(directory).sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap {
            (try? PropertyListSerialization.propertyList(from: Data(contentsOf: $0), format: nil)) as? [String: Any]
        }
    }

    /// The directory the uploader of session replay keeps its waiting chunks in.
    func uploaderDirectory() throws -> URL {
        let replay = CountlySessionReplayInternal.sharedInstance()
        let uploader = try XCTUnwrap(replay.value(forKey: "uploader") as? NSObject)
        return try XCTUnwrap(uploader.value(forKey: "directory") as? URL)
    }

    /// Starts the SDK as an app does, with consent required, the given ones given and every request answered by a stub
    /// that reports it to the given handler.
    func startWithStubbedServer(consents: [CLYConsent], salt: String? = nil,
                                onRequest: @escaping (URLRequest) -> Void) {
        MockURLProtocol.requestHandler = { request in
            onRequest(request)
            let url = request.url ?? URL(fileURLWithPath: "/")
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
            return (Data("{\"result\":\"Success\"}".utf8), response, nil)
        }
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = true
        config.consents = consents
        if let salt = salt {
            config.secretSalt = salt
        }
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        config.urlSessionConfiguration = sessionConfig
        Countly.sharedInstance().start(with: config)
    }

    /// Whether a request is a chunk upload.
    func isChunkUpload(_ request: URLRequest) -> Bool {
        return request.url?.path.hasSuffix("/i/session-replays/chunk") == true
    }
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
