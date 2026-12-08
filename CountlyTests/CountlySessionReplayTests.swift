//
//  CountlySessionReplayTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import SwiftUI
import XCTest
@testable import Countly

#if os(iOS)
/// Session replay: which settings are in use, what makes a recording, the consent it needs, and how the screen is read
/// as a scene of nodes placed relative to their parents.
final class CountlySessionReplayTests: CountlyBaseTestCase {

    // MARK: - Settings

    func test_settings_defaultsWithoutBehaviorSettings() {
        let settings = CountlySessionReplayInternal.resolvedSettings(nil, maskAllText: false, now: 1000)

        XCTAssertEqual(settings[kCountlySRSettingEnabled] as? Bool, true)
        XCTAssertEqual(settings[kCountlySRSettingSampleRate] as? Double, 1)
        XCTAssertEqual(settings[kCountlySRSettingWindow] as? Int, 40)
        XCTAssertEqual(settings[kCountlySRSettingAfter] as? Int, 10)
        XCTAssertEqual(settings[kCountlySRSettingMaxDuration] as? Int, 300)
        XCTAssertEqual(settings[kCountlySRSettingMaxBytes] as? Int, 2000000)
        XCTAssertEqual(settings[kCountlySRSettingMaxPerDay] as? Int, 10)
        XCTAssertEqual(settings[kCountlySRSettingCrashFatal] as? Bool, true)
        XCTAssertEqual(settings[kCountlySRSettingCrashNonfatal] as? Bool, true)
        XCTAssertEqual(settings[kCountlySRSettingMaskAllText] as? Bool, false)
        XCTAssertNil(settings[kCountlySRSettingStudy])
    }

    func test_settings_behaviorSettingsOverrideDefaults() {
        let behaviorSettings: [String: Any] = [
            "rec": false, "rec_sr": 0.25, "rec_w": 60, "rec_a": 5, "rec_md": 120, "rec_mb": 500000, "rec_pd": 3,
            "rec_tcf": false, "rec_tcn": false, "rec_te": ["checkout_failed"], "rec_tv": ["Checkout"], "rec_mask": "strict",
        ]
        let settings = CountlySessionReplayInternal.resolvedSettings(behaviorSettings, maskAllText: false, now: 1000)

        XCTAssertEqual(settings[kCountlySRSettingEnabled] as? Bool, false)
        XCTAssertEqual(settings[kCountlySRSettingSampleRate] as? Double, 0.25)
        XCTAssertEqual(settings[kCountlySRSettingWindow] as? Int, 60)
        XCTAssertEqual(settings[kCountlySRSettingAfter] as? Int, 5)
        XCTAssertEqual(settings[kCountlySRSettingMaxDuration] as? Int, 120)
        XCTAssertEqual(settings[kCountlySRSettingMaxBytes] as? Int, 500000)
        XCTAssertEqual(settings[kCountlySRSettingMaxPerDay] as? Int, 3)
        XCTAssertEqual(settings[kCountlySRSettingCrashFatal] as? Bool, false)
        XCTAssertEqual(settings[kCountlySRSettingCrashNonfatal] as? Bool, false)
        XCTAssertEqual(settings[kCountlySRSettingEvents] as? [String], ["checkout_failed"])
        XCTAssertEqual(settings[kCountlySRSettingViews] as? [String], ["Checkout"])
        XCTAssertEqual(settings[kCountlySRSettingMaskAllText] as? Bool, true)
    }

    func test_settings_maskLevelsOtherThanStrictKeepTheDeveloperChoice() {
        XCTAssertEqual(CountlySessionReplayInternal.resolvedSettings(["rec_mask": "inputs"], maskAllText: false, now: 1)[kCountlySRSettingMaskAllText] as? Bool, false)
        XCTAssertEqual(CountlySessionReplayInternal.resolvedSettings(["rec_mask": "none"], maskAllText: true, now: 1)[kCountlySRSettingMaskAllText] as? Bool, true)
    }

    func test_settings_studyIsUsedOnlyUntilItEnds() {
        let study: [String: Any] = ["id": "study1", "until": 5000, "md": 600, "idle": 300, "ia": true, "av": false]

        let running = CountlySessionReplayInternal.resolvedSettings(["rec_st": study], maskAllText: false, now: 4999)
        XCTAssertEqual((running[kCountlySRSettingStudy] as? [String: Any])?["id"] as? String, "study1")

        let ended = CountlySessionReplayInternal.resolvedSettings(["rec_st": study], maskAllText: false, now: 5000)
        XCTAssertNil(ended[kCountlySRSettingStudy])

        let withoutID = CountlySessionReplayInternal.resolvedSettings(["rec_st": ["until": 5000]], maskAllText: false, now: 1)
        XCTAssertNil(withoutID[kCountlySRSettingStudy])
    }

    // MARK: - Sampling, triggers, scope, ids

    func test_sampleUnit_isTheShareTheOtherSDKsCompute() {
        XCTAssertEqual(CountlySessionReplayInternal.sampleUnit(forDeviceID: "device-1"), 0.7871438900474459, accuracy: 1e-12)
        XCTAssertEqual(CountlySessionReplayInternal.sampleUnit(forDeviceID: "abc"), 0.10265976446680725, accuracy: 1e-12)
        XCTAssertEqual(CountlySessionReplayInternal.sampleUnit(forDeviceID: ""), 0.5043428998906165, accuracy: 1e-12)
    }

    func test_eventRule_keyOnly() {
        XCTAssertTrue(CountlySessionReplayInternal.event(withKey: "checkout_failed", segmentation: nil, matchesRule: "checkout_failed"))
        XCTAssertFalse(CountlySessionReplayInternal.event(withKey: "checkout", segmentation: nil, matchesRule: "checkout_failed"))
        XCTAssertTrue(CountlySessionReplayInternal.event(withKey: "checkout_failed", segmentation: ["a": 1], matchesRule: ["key": "checkout_failed"]))
        XCTAssertFalse(CountlySessionReplayInternal.event(withKey: "checkout_failed", segmentation: nil, matchesRule: 5))
    }

    func test_eventRule_segmentationConditions() {
        let rule: [String: Any] = ["key": "[CLY]_star_rating", "sg": ["rating": ["$lte": 2], "platform": "iOS"]]

        XCTAssertTrue(CountlySessionReplayInternal.event(withKey: "[CLY]_star_rating", segmentation: ["rating": 2, "platform": "iOS"], matchesRule: rule))
        XCTAssertFalse(CountlySessionReplayInternal.event(withKey: "[CLY]_star_rating", segmentation: ["rating": 3, "platform": "iOS"], matchesRule: rule))
        XCTAssertFalse(CountlySessionReplayInternal.event(withKey: "[CLY]_star_rating", segmentation: ["rating": 1, "platform": "Android"], matchesRule: rule))
        XCTAssertFalse(CountlySessionReplayInternal.event(withKey: "[CLY]_star_rating", segmentation: ["platform": "iOS"], matchesRule: rule), "a missing value matches nothing")

        let range: [String: Any] = ["key": "paid", "sg": ["amount": ["$gt": 10, "$lt": 20], "plan": ["$ne": "free"]]]
        XCTAssertTrue(CountlySessionReplayInternal.event(withKey: "paid", segmentation: ["amount": 15, "plan": "pro"], matchesRule: range))
        XCTAssertFalse(CountlySessionReplayInternal.event(withKey: "paid", segmentation: ["amount": 20, "plan": "pro"], matchesRule: range))
        XCTAssertFalse(CountlySessionReplayInternal.event(withKey: "paid", segmentation: ["amount": 15, "plan": "free"], matchesRule: range))

        let unknown: [String: Any] = ["key": "paid", "sg": ["amount": ["$regex": "1"]]]
        XCTAssertFalse(CountlySessionReplayInternal.event(withKey: "paid", segmentation: ["amount": 15], matchesRule: unknown), "an unknown operator matches nothing")
    }

    func test_scopePattern_asteriskStandsForAnyText() {
        XCTAssertTrue(CountlySessionReplayInternal.name("Checkout", matchesScopePattern: "Checkout"))
        XCTAssertTrue(CountlySessionReplayInternal.name("Checkout.Payment", matchesScopePattern: "Checkout*"))
        XCTAssertTrue(CountlySessionReplayInternal.name("Shop/Checkout/Done", matchesScopePattern: "*Checkout*"))
        XCTAssertFalse(CountlySessionReplayInternal.name("Cart", matchesScopePattern: "Checkout*"))
        XCTAssertFalse(CountlySessionReplayInternal.name("Checkout2", matchesScopePattern: "Checkout"))
        XCTAssertTrue(CountlySessionReplayInternal.name("a.b", matchesScopePattern: "a.b"))
        XCTAssertFalse(CountlySessionReplayInternal.name("axb", matchesScopePattern: "a.b"), "only the asterisk is a wildcard")
    }

    func test_randomID_isAPrefixAnd24HexCharacters() throws {
        let identifier = CountlySessionReplayInternal.randomID(withPrefix: "r")
        let pattern = try NSRegularExpression(pattern: "^r[0-9a-f]{24}$")
        XCTAssertEqual(pattern.numberOfMatches(in: identifier, range: NSRange(location: 0, length: identifier.utf16.count)), 1, identifier)
        XCTAssertNotEqual(identifier, CountlySessionReplayInternal.randomID(withPrefix: "r"))
    }

    // MARK: - Upload answers

    func test_retryDelay_forEveryAnswerOfTheServer() {
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 200, reply: ["ok": true]), 0)
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 200, reply: ["ok": true, "duplicate": true]), 0)
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 0, reply: nil), 30, "no answer at all")
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 409, reply: ["retry_after": 60]), 60)
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 429, reply: ["retry_after": 3600]), 3600)
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 429, reply: ["retry_after": 99999]), 3600, "never longer than an hour")
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 503, reply: nil), 60)
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 409, reply: ["error": "Recording id belongs to another device"]), -1)
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 403, reply: nil), -1)
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 413, reply: nil), -1)
        XCTAssertEqual(CountlySessionReplayUploader.retryDelay(forStatus: 400, reply: nil), -1)
    }

    // MARK: - Consent and the stream on requests

    func test_consent_isNotImpliedWhenNoConsentIsRequired() {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = false
        Countly.sharedInstance().start(with: config)

        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForEvents)
        XCTAssertFalse(CountlyConsentManager.sharedInstance().consentForSessionReplay)
        XCTAssertFalse(TestUtils.getCurrentRQ()?.contains { $0.contains("consent=") } ?? true)

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.sessionReplay)

        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForSessionReplay)
        let consentRequests = (TestUtils.getCurrentRQ() ?? []).filter { $0.contains("consent=") }
        XCTAssertEqual(consentRequests.count, 1)
        XCTAssertEqual(TestUtils.parseQueryString(consentRequests[0])["consent"] as? [String: Int], ["session_replay": 1])

        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.sessionReplay)

        XCTAssertFalse(CountlyConsentManager.sharedInstance().consentForSessionReplay)
        let afterCancel = (TestUtils.getCurrentRQ() ?? []).filter { $0.contains("consent=") }
        XCTAssertEqual(afterCancel.count, 2)
        XCTAssertEqual(TestUtils.parseQueryString(afterCancel[1])["consent"] as? [String: Int], ["session_replay": 0])
    }

    func test_consent_otherConsentsDoNotGiveIt() {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = true
        config.consents = [CLYConsent.events, CLYConsent.sessions]
        Countly.sharedInstance().start(with: config)

        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForEvents)
        XCTAssertFalse(CountlyConsentManager.sharedInstance().consentForSessionReplay)

        Countly.sharedInstance().giveConsent(forFeature: CLYConsent.sessionReplay)
        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForSessionReplay)

        Countly.sharedInstance().cancelConsentForAllFeatures()
        XCTAssertFalse(CountlyConsentManager.sharedInstance().consentForSessionReplay)
    }

    func test_requests_carryTheStreamOnlyWhileTheScreenIsRecorded() {
        let config = TestUtils.createBaseConfig()
        Countly.sharedInstance().start(with: config)

        XCTAssertNil(TestUtils.parseQueryString(CountlyConnectionManager.sharedInstance().queryEssentials())["rsid"])

        CountlyConnectionManager.sharedInstance().recordingStreamID = "s0123456789abcdef01234567"
        XCTAssertEqual(TestUtils.parseQueryString(CountlyConnectionManager.sharedInstance().queryEssentials())["rsid"] as? String, "s0123456789abcdef01234567")

        CountlyConnectionManager.sharedInstance().recordingStreamID = nil
        XCTAssertNil(TestUtils.parseQueryString(CountlyConnectionManager.sharedInstance().queryEssentials())["rsid"])
    }

    func test_notEnabled_recordsNothingEvenWithConsent() {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = false
        config.consents = [CLYConsent.sessionReplay]
        Countly.sharedInstance().start(with: config)

        XCTAssertTrue(CountlyConsentManager.sharedInstance().consentForSessionReplay)
        XCTAssertNil(CountlyConnectionManager.sharedInstance().recordingStreamID)
        XCTAssertNil(CountlySessionReplay.sharedInstance().sendRecording(withReason: "test"))
    }

    func test_interface_isThereBeforeStartMarksViewsAndIgnoresTheRest() {
        let view = UIView()
        let sessionReplay: CountlySessionReplay? = CountlySessionReplay.sharedInstance()
        XCTAssertNotNil(sessionReplay)

        sessionReplay?.maskView(view)
        XCTAssertTrue(CountlySessionReplayRecorder.isViewMasked(view), "a mark made before the SDK starts is kept")
        XCTAssertNil(sessionReplay?.sendRecording(withReason: "before start"))

        sessionReplay?.unmaskView(view)
        XCTAssertFalse(CountlySessionReplayRecorder.isViewMasked(view))
    }

    func test_enable_afterTheSDKStartedRecordsAtOnce() {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = false
        config.consents = [CLYConsent.sessionReplay]
        Countly.sharedInstance().start(with: config)
        XCTAssertNil(CountlyConnectionManager.sharedInstance().recordingStreamID)

        CountlySessionReplay.sharedInstance().enable(with: nil)
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID)

        CountlySessionReplay.sharedInstance().enable(with: nil)
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "a second call changes nothing")
    }

    // MARK: - Recording with behavior settings

    /// Starts the SDK with session replay on, its consent given and the given behavior settings.
    @discardableResult
    private func startRecording(_ behaviorSettings: [String: Any]) -> CountlyConfig {
        let config = TestUtils.createBaseConfig()
        config.requiresConsent = false
        config.consents = [CLYConsent.sessionReplay]
        CountlySessionReplay.sharedInstance().enable(with: nil)
        let settings = try! JSONSerialization.data(withJSONObject: ["v": 1, "t": 1, "c": behaviorSettings])
        config.sdkBehaviorSettings = String(decoding: settings, as: UTF8.self)
        Countly.sharedInstance().start(with: config)
        return config
    }

    /// Applies behavior settings as a fetched answer does.
    private func applyBehaviorSettings(_ behaviorSettings: [String: Any], config: CountlyConfig) {
        CountlyServerConfig.sharedInstance().populate(NSMutableDictionary(dictionary: ["v": 2, "t": 2, "c": behaviorSettings]), config: config)
    }

    /// The tap events in the event queue.
    private func actionEvents() -> [CountlyEvent] {
        return (TestUtils.getCurrentEQ() ?? []).filter { $0.key == "[CLY]_action" }
    }

    /// A study answer that runs for another hour, with the given interaction flag.
    private func studyAnswer(collectsInteractions: Any) -> [String: Any] {
        let until = Int64(Date().timeIntervalSince1970 * 1000) + 3_600_000
        return ["id": "study1", "until": until, "ia": collectsInteractions]
    }

    func test_study_anInteractionFlagOfAnotherTypeCollectsNoTapsAndNeverCrashes() {
        startRecording(["rec_st": studyAnswer(collectsInteractions: NSNull())])
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "the study records")

        CountlySessionReplayInternal.sharedInstance().recordTap(point: CGPoint(x: 10, y: 10), view: UIButton(), timestamp: 1)
        XCTAssertTrue(actionEvents().isEmpty)
    }

    func test_study_collectsTapsWhenItAsksForThem() {
        startRecording(["rec_st": studyAnswer(collectsInteractions: true)])

        CountlySessionReplayInternal.sharedInstance().recordTap(point: CGPoint(x: 10, y: 10), view: UIButton(), timestamp: 1)
        XCTAssertEqual(actionEvents().count, 1)
        XCTAssertEqual(actionEvents().first?.segmentation?["type"] as? String, "click")
    }

    func test_settings_trackingTurnedOffByTheServerStopsRecording() {
        let config = startRecording([:])
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "the buffer records")

        applyBehaviorSettings(["tracking": false], config: config)
        XCTAssertNil(CountlyConnectionManager.sharedInstance().recordingStreamID)

        applyBehaviorSettings([:], config: config)
        XCTAssertNotNil(CountlyConnectionManager.sharedInstance().recordingStreamID, "records again once tracking is back")
    }

    func test_settings_numbersOutOfTheirRangeAreDroppedAndTheDefaultsUsed() {
        let config = startRecording([:])
        applyBehaviorSettings(["rec_sr": 1.5, "rec_w": 86400, "rec_a": -1, "rec_md": 1e12, "rec_mb": 10, "rec_pd": 0, "rec_tcf": false], config: config)

        let kept = CountlyServerConfig.sharedInstance().sessionReplaySettings() as? [String: Any] ?? [:]
        XCTAssertEqual(Set(kept.keys), ["rec_tcf"], "only the value in range is kept")
        let settings = CountlySessionReplayInternal.resolvedSettings(kept, maskAllText: false, now: 1000)
        XCTAssertEqual(settings[kCountlySRSettingWindow] as? Int, 40)
        XCTAssertEqual(settings[kCountlySRSettingAfter] as? Int, 10)

        applyBehaviorSettings(["rec_sr": 0, "rec_w": 600, "rec_a": 0, "rec_pd": 1000], config: config)
        let edges = CountlyServerConfig.sharedInstance().sessionReplaySettings() as? [String: Any] ?? [:]
        XCTAssertEqual(edges.count, 4, "the ends of each range are kept")
    }

    func test_settings_strictMaskingDropsTheChunksKeptWithText() {
        let config = startRecording([:])
        let replay = CountlySessionReplayInternal.sharedInstance()
        replay.seal()
        XCTAssertEqual((replay.value(forKey: "buffer") as? [Any])?.count, 1)

        applyBehaviorSettings(["rec_mask": "strict"], config: config)
        XCTAssertEqual((replay.value(forKey: "buffer") as? [Any])?.count, 0)

        replay.seal()
        XCTAssertEqual((replay.value(forKey: "buffer") as? [Any])?.count, 1, "keeps what it reads from now on")
    }

    // MARK: - Waiting chunks

    /// The waiting chunks an uploader keeps in a directory.
    private func chunkFiles(_ directory: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "srjob" }
    }

    /// Queues a small chunk of one recording.
    private func addChunk(_ uploader: CountlySessionReplayUploader, sequence: Int) {
        uploader.addChunk(Data([1, 2, 3]), deviceID: "device", recordingID: "r1", stream: "s1", sequence: sequence, isFinal: false, chunkStart: 1, chunkEnd: 2, meta: ["kind": "triggered"])
    }

    /// The waiting chunks of the uploader session replay uses now, read from their files, oldest first.
    private func waitingJobs(_ directory: URL) -> [[String: Any]] {
        return chunkFiles(directory).sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap {
            (try? PropertyListSerialization.propertyList(from: Data(contentsOf: $0), format: nil)) as? [String: Any]
        }
    }

    /// The directory the uploader of session replay keeps its waiting chunks in.
    private func uploaderDirectory() throws -> URL {
        let uploader = try XCTUnwrap(CountlySessionReplayInternal.sharedInstance().value(forKey: "uploader") as? NSObject)
        return try XCTUnwrap(uploader.value(forKey: "directory") as? URL)
    }

    func test_consent_withdrawnDeletesTheChunksWaitingToBeSent() throws {
        startRecording(["networking": false])
        let uploader = try XCTUnwrap(CountlySessionReplayInternal.sharedInstance().value(forKey: "uploader") as? CountlySessionReplayUploader)
        let directory = try uploaderDirectory()
        addChunk(uploader, sequence: 0)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is on disk") { chunkFiles(directory).count == 1 })

        Countly.sharedInstance().cancelConsent(forFeature: CLYConsent.sessionReplay)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is deleted") { chunkFiles(directory).isEmpty })

        addChunk(uploader, sequence: 1)
        XCTAssertTrue(TestUtils.waitUntil("a later chunk is kept") { chunkFiles(directory).count == 1 }, "the uploader still takes chunks")
    }

    func test_sendRecording_offTheMainThreadReturnsTheIDItRecordsUnder() throws {
        startRecording(["networking": false])
        var recordingID: String?
        DispatchQueue.global().sync {
            recordingID = CountlySessionReplay.sharedInstance().sendRecording(withReason: "from a queue")
        }

        let returned = try XCTUnwrap(recordingID)
        XCTAssertTrue(TestUtils.waitUntil("the recording is made on the main thread") {
            CountlySessionReplayInternal.sharedInstance().value(forKey: "lastRecordingID") as? String == returned
        })
    }

    func test_triggeredRecording_queuesItsChunksInOrderTheLastOneFinal() throws {
        startRecording(["networking": false, "rec_a": 0])
        let replay = CountlySessionReplayInternal.sharedInstance()
        replay.seal()
        replay.seal()
        let directory = try uploaderDirectory()

        let recordingID = try XCTUnwrap(CountlySessionReplay.sharedInstance().sendRecording(withReason: "checkout failed"))
        XCTAssertTrue(TestUtils.waitUntil("the recording is queued") { waitingJobs(directory).contains { $0["final"] as? Bool == true } })

        let jobs = waitingJobs(directory).filter { $0["rid"] as? String == recordingID }
        XCTAssertGreaterThanOrEqual(jobs.count, 2)
        XCTAssertEqual(jobs.compactMap { $0["seq"] as? Int }.sorted(), Array(0..<jobs.count))
        XCTAssertEqual(jobs.filter { $0["final"] as? Bool == true }.count, 1)
        let meta = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(jobs.first?["meta"] as? Data)) as? [String: Any])
        XCTAssertEqual((meta["trigger"] as? [String: Any])?["key"] as? String, "checkout failed")
        XCTAssertEqual(meta["kind"] as? String, "triggered")
    }

    func test_uploader_stoppedWithRemovalDeletesWaitingChunksAndTakesNoMore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let uploader = CountlySessionReplayUploader(directory: directory)

        addChunk(uploader, sequence: 0)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is on disk") { chunkFiles(directory).count == 1 })

        uploader.stopRemovingChunks(true)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is deleted") { chunkFiles(directory).isEmpty })

        addChunk(uploader, sequence: 1)
        TestUtils.waitUntil("a chunk after the stop is not kept", timeout: 0.5) { !chunkFiles(directory).isEmpty }
        XCTAssertTrue(chunkFiles(directory).isEmpty)
    }

    func test_uploader_stoppedWithoutRemovalKeepsWaitingChunksForTheNextStart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let uploader = CountlySessionReplayUploader(directory: directory)

        addChunk(uploader, sequence: 0)
        XCTAssertTrue(TestUtils.waitUntil("the chunk is on disk") { chunkFiles(directory).count == 1 })

        uploader.stopRemovingChunks(false)
        addChunk(uploader, sequence: 1)
        TestUtils.waitUntil("a chunk after the stop is not kept", timeout: 0.5) { chunkFiles(directory).count > 1 }
        XCTAssertEqual(chunkFiles(directory).count, 1)
    }

    // MARK: - Reading the screen

    private func node(_ frame: [Any], id: Int) -> [Any]? {
        return (frame[4] as? [[Any]])?.first { $0[0] as? Int == id }
    }

    private func nodes(_ frame: [Any], kind: Int) -> [[Any]] {
        return (frame[4] as? [[Any]] ?? []).filter { $0[2] as? Int == kind }
    }

    private func makeScreen() -> (window: UIWindow, card: UIView, title: UILabel, field: UITextField, list: UIScrollView, row: UILabel) {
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
        return (window, card, title, field, list, row)
    }

    func test_recorder_readsTheScreenAsNodesRelativeToTheirParents() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        XCTAssertEqual(frame[0] as? Int, 1000)
        XCTAssertEqual(frame[1] as? Int, 1, "a keyframe")
        XCTAssertEqual((frame[5] as? [Any])?.count, 0)

        let windowID = recorder.nodeID(for: screen.window)
        let cardID = recorder.nodeID(for: screen.card)
        let windowNode = try XCTUnwrap(node(frame, id: windowID))
        XCTAssertEqual(windowNode[1] as? Int, 0, "a window is a root")

        let cardNode = try XCTUnwrap(node(frame, id: cardID))
        XCTAssertEqual(cardNode[1] as? Int, windowID)
        XCTAssertEqual(Array(cardNode[3...6]) as? [Int], [20, 100, 350, 200])
        let cardStyle = try XCTUnwrap(cardNode[7] as? [String])
        XCTAssertEqual(cardStyle.count, 11)
        XCTAssertEqual(cardStyle[0], "rgb(255, 0, 0)")
        XCTAssertEqual(cardStyle[3], "12px")

        let titleNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.title)))
        XCTAssertEqual(titleNode[1] as? Int, cardID, "placed in its parent, not on the screen")
        XCTAssertEqual(titleNode[2] as? Int, 1)
        XCTAssertEqual(Array(titleNode[3...6]) as? [Int], [16, 24, 200, 22])
        XCTAssertEqual(titleNode[8] as? String, "Payment")
        let titleStyle = try XCTUnwrap(titleNode[7] as? [String])
        XCTAssertEqual(titleStyle[4], "17px")
        XCTAssertEqual(titleStyle[5], "700")
        XCTAssertEqual(titleStyle[6], "system-ui")
    }

    func test_recorder_neverReadsWhatWasTyped() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let fieldNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.field)))
        XCTAssertEqual(fieldNode[2] as? Int, 3)
        XCTAssertEqual(fieldNode[8] as? String, "*********", "only the length of the typed text")
        XCTAssertEqual((fieldNode[9] as? Int ?? 0) & 2, 2, "marked as masked")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("4111"))
    }

    func test_recorder_aSecretFieldNeverTellsHowLongItIs() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        func makeField(_ y: CGFloat, _ text: String, _ configure: (UITextField) -> Void = { _ in }) -> UITextField {
            let field = UITextField(frame: CGRect(x: 20, y: y, width: 300, height: 40))
            field.text = text
            configure(field)
            window.addSubview(field)
            return field
        }
        let short = makeField(100, "pw") { $0.isSecureTextEntry = true }
        let long = makeField(150, "a much longer password 1234567890") { $0.isSecureTextEntry = true }
        let shownCode = makeField(200, "123456") { $0.textContentType = .oneTimeCode }
        let shownPassword = makeField(250, "correct horse battery staple") { $0.textContentType = .newPassword }
        let plain = makeField(300, "4111 1111")
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let secret = String(repeating: "*", count: 8)
        for field in [short, long, shownCode, shownPassword] {
            XCTAssertEqual(node(frame, id: recorder.nodeID(for: field))?[8] as? String, secret)
        }
        XCTAssertEqual(node(frame, id: recorder.nodeID(for: plain))?[8] as? String, "*********", "an ordinary field keeps the length")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        let json = String(decoding: data, as: UTF8.self)
        for typed in ["pw", "longer", "correct", "123456", "4111"] {
            XCTAssertFalse(json.contains(typed), typed)
        }
    }

    func test_recorder_aScrollViewKeepsItsOffsetAndItsChildrenTheirPlaceInTheContent() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let listID = recorder.nodeID(for: screen.list)
        let listNode = try XCTUnwrap(node(frame, id: listID))
        XCTAssertEqual(listNode[2] as? Int, 8)
        XCTAssertEqual((listNode[9] as? Int ?? 0) & 16, 16, "a scroll view clips")
        XCTAssertEqual(listNode[10] as? [Int], [0, 120])

        // the container between them is not a node, so its place is added to the row's
        let rowNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.row)))
        XCTAssertEqual(rowNode[1] as? Int, listID)
        XCTAssertEqual(Array(rowNode[3...6]) as? [Int], [16, 130, 200, 20])

        screen.list.contentOffset = CGPoint(x: 0, y: 100)
        let scrolled = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1250))
        let upserts = try XCTUnwrap(scrolled[4] as? [[Any]])
        XCTAssertEqual(scrolled[1] as? Int, 0)
        XCTAssertEqual(upserts.count, 1, "a scroll changes one node, not the ones inside it")
        XCTAssertEqual(upserts[0][0] as? Int, listID)
        XCTAssertEqual(upserts[0][10] as? [Int], [0, 100])
    }

    func test_recorder_sendsOnlyWhatChanged() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]
        _ = recorder.captureFrame(true, timestamp: 1000)

        XCTAssertNil(recorder.captureFrame(false, timestamp: 1250), "nothing changed")

        screen.title.text = "Payment failed"
        let changed = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1500))
        let upserts = try XCTUnwrap(changed[4] as? [[Any]])
        XCTAssertEqual(upserts.count, 1)
        XCTAssertEqual(upserts[0][0] as? Int, recorder.nodeID(for: screen.title))
        XCTAssertEqual(upserts[0][8] as? String, "Payment failed")

        // removing a view lists it once, and not the views inside it
        let cardID = recorder.nodeID(for: screen.card)
        screen.card.removeFromSuperview()
        let removed = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1750))
        XCTAssertEqual((removed[4] as? [[Any]])?.count, 0)
        XCTAssertEqual(removed[5] as? [Int], [cardID])
    }

    func test_recorder_aViewMovedOutOfARemovedParentIsSentAgainWithWhatIsInsideIt() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let panel = UIView(frame: CGRect(x: 0, y: 320, width: 390, height: 60))
        panel.backgroundColor = .blue
        screen.window.addSubview(panel)
        let badge = UIView(frame: CGRect(x: 10, y: 10, width: 100, height: 40))
        badge.backgroundColor = .green
        panel.addSubview(badge)
        let badgeText = UILabel(frame: CGRect(x: 4, y: 4, width: 80, height: 20))
        badgeText.text = "New"
        badge.addSubview(badgeText)
        _ = recorder.captureFrame(true, timestamp: 1000)

        let panelID = recorder.nodeID(for: panel)
        screen.window.addSubview(badge)
        panel.removeFromSuperview()

        let frame = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1250))
        XCTAssertEqual(frame[5] as? [Int], [panelID])
        let sentAgain = Set((frame[4] as? [[Any]] ?? []).compactMap { $0[0] as? Int })
        XCTAssertEqual(sentAgain, [recorder.nodeID(for: badge), recorder.nodeID(for: badgeText)])
    }

    func test_recorder_maskedAndBlockedViews() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        CountlySessionReplayRecorder.setView(screen.card, masked: true)
        CountlySessionReplayRecorder.setView(screen.list, blocked: true)
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let titleNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.title)))
        XCTAssertEqual(titleNode[8] as? String, "*******", "the text of a masked view keeps its length only")
        XCTAssertEqual((titleNode[9] as? Int ?? 0) & 2, 2)

        let listNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: screen.list)))
        XCTAssertEqual(listNode[2] as? Int, 6, "a blocked view is an empty box")
        XCTAssertEqual(recorder.nodeID(for: screen.row), recorder.nodeID(for: screen.list), "nothing inside it is read")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("Payment"))
        XCTAssertFalse(json.contains("Wireless"))
    }

    func test_recorder_maskAllTextHidesEveryText() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]
        recorder.maskAllText = true

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let texts = nodes(frame, kind: 1).compactMap { $0[8] as? String }
        XCTAssertEqual(Set(texts), ["*******", "******** **********"])
    }

    func test_recorder_hiddenViewsAndViewsOffScreenAreNotRead() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        screen.card.isHidden = true
        let far = UILabel(frame: CGRect(x: 0, y: 1500, width: 100, height: 20))
        far.text = "Far below"
        screen.list.addSubview(far)

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let texts = nodes(frame, kind: 1).compactMap { $0[8] as? String }
        XCTAssertEqual(texts, ["Wireless headphones"])
    }

    func test_recorder_aSegmentedControlKeepsItsLabelsAndItsChosenSegment() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let control = UISegmentedControl(items: ["Standard", "Express"])
        control.frame = CGRect(x: 20, y: 100, width: 300, height: 32)
        control.selectedSegmentIndex = 1
        window.addSubview(control)
        window.isHidden = false
        control.layoutIfNeeded()

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let controlID = recorder.nodeID(for: control)
        XCTAssertEqual(nodes(frame, kind: 4).count, 0, "the pictures it is drawn from are not boxes")
        XCTAssertEqual(Set(nodes(frame, kind: 1).compactMap { $0[8] as? String }), ["Standard", "Express"])
        let selection = try XCTUnwrap((frame[4] as? [[Any]])?.first { $0[1] as? Int == controlID && $0[2] as? Int == 0 && ($0[7] as? [String])?[3] == "7px" })
        XCTAssertEqual(Array(selection[3...6]) as? [Int], [152, 2, 146, 28], "the second of two segments")

        control.selectedSegmentIndex = 0
        let changed = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1250))
        let moved = try XCTUnwrap((changed[4] as? [[Any]])?.first { $0[0] as? Int == selection[0] as? Int })
        XCTAssertEqual(moved[3] as? Int, 2)
    }

    func test_recorder_anIconIsABoxInItsTintColor() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let icon = UIImageView(image: UIImage(systemName: "heart.fill"))
        icon.frame = CGRect(x: 10, y: 10, width: 24, height: 24)
        icon.tintColor = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
        window.addSubview(icon)
        let empty = UIImageView(frame: CGRect(x: 50, y: 10, width: 24, height: 24))
        window.addSubview(empty)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let images = nodes(frame, kind: 4)
        XCTAssertEqual(images.count, 1, "an image view without a picture is not a box")
        XCTAssertEqual(images[0][0] as? Int, recorder.nodeID(for: icon))
        XCTAssertEqual((images[0][7] as? [String])?[0], "rgba(0, 0, 255, 0.35)")
    }

    /// The light box a text SwiftUI drew is recorded as.
    private let textSkeleton = "rgba(128, 128, 128, 0.22)"

    func test_recorder_swiftUIDrawnViewsAreReadAsWhereTheyAreNeverWhatTheyAre() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)
        let card = UIView(frame: CGRect(x: 20, y: 100, width: 350, height: 160))
        card.backgroundColor = .white
        hosting.addSubview(card)
        let text = FakeTextView(frame: CGRect(x: 16, y: 16, width: 200, height: 20))
        card.addSubview(text)
        let picture = FakeImageView(frame: CGRect(x: 16, y: 50, width: 90, height: 90))
        card.addSubview(picture)
        let canvas = FakeCanvasView(frame: CGRect(x: 120, y: 50, width: 90, height: 40))
        card.addSubview(canvas)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertEqual(nodes(frame, kind: 6).count, 0, "a SwiftUI root is not one blocked box")
        let textNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: text).intValue))
        XCTAssertEqual(textNode[2] as? Int, 0)
        XCTAssertEqual(textNode[1] as? Int, recorder.nodeID(for: card))
        XCTAssertEqual(Array(textNode[3...6]) as? [Int], [16, 16, 200, 20])
        XCTAssertEqual((textNode[7] as? [String])?[0], textSkeleton)
        XCTAssertTrue(textNode[8] is NSNull, "no text is read")
        XCTAssertEqual(node(frame, id: recorder.nodeID(forObject: picture).intValue)?[2] as? Int, 4, "a picture is a picture box")
        XCTAssertEqual(node(frame, id: recorder.nodeID(for: canvas))?[2] as? Int, 5, "a canvas is a media box")
    }

    func test_recorder_swiftUILayersWithoutViewsAreReadInTheOrderTheyAreDrawn() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let hosting = FakeUIHostingView(frame: window.bounds)
        window.addSubview(hosting)

        let background = CALayer()
        background.frame = CGRect(x: 0, y: 100, width: 390, height: 300)
        background.backgroundColor = UIColor.blue.cgColor
        background.cornerRadius = 12
        hosting.layer.addSublayer(background)
        let text = CGDrawingLayer()
        text.frame = CGRect(x: 16, y: 16, width: 120, height: 20)
        background.addSublayer(text)
        let gradient = CAGradientLayer()
        gradient.frame = CGRect(x: 16, y: 50, width: 200, height: 20)
        gradient.colors = [UIColor.red.cgColor, UIColor.yellow.cgColor]
        background.addSublayer(gradient)
        let picture = ImageLayer()
        picture.frame = CGRect(x: 16, y: 80, width: 40, height: 40)
        background.addSublayer(picture)
        let field = UITextField(frame: CGRect(x: 16, y: 420, width: 300, height: 30))
        field.text = "secret words"
        hosting.addSubview(field)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        let backgroundNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: background).intValue))
        XCTAssertEqual(Array(backgroundNode[3...6]) as? [Int], [0, 100, 390, 300])
        XCTAssertEqual((backgroundNode[7] as? [String])?[0], "rgb(0, 0, 255)")
        XCTAssertEqual((backgroundNode[7] as? [String])?[3], "12px")
        let textNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: text).intValue))
        XCTAssertEqual(textNode[1] as? Int, recorder.nodeID(forObject: background).intValue, "placed in the layer it is drawn in")
        XCTAssertEqual((textNode[7] as? [String])?[0], textSkeleton)
        XCTAssertEqual((node(frame, id: recorder.nodeID(forObject: gradient).intValue)?[7] as? [String])?[0], "rgb(255, 0, 0)", "a gradient is its first color")
        XCTAssertEqual(node(frame, id: recorder.nodeID(forObject: picture).intValue)?[2] as? Int, 4)

        let fieldNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: field)))
        XCTAssertEqual(fieldNode[8] as? String, "************", "a field among the layers is still never read")
        let order = (frame[4] as? [[Any]] ?? []).compactMap { $0[0] as? Int }
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: recorder.nodeID(forObject: background).intValue)), try XCTUnwrap(order.firstIndex(of: recorder.nodeID(for: field))), "the layer drawn first comes first")
    }

    func test_recorder_aRealSwiftUIScreenIsReadWithoutItsTexts() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: SwiftUIFixture())
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        var frame: [Any] = []
        TestUtils.waitUntil("SwiftUI has drawn the screen", timeout: 5) {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            CATransaction.flush()
            frame = recorder.captureFrame(true, timestamp: 1000) ?? []
            return nodes(frame, kind: 4).count >= 1 && nodes(frame, kind: 5).count >= 1
        }

        let allNodes = frame.count > 4 ? frame[4] as? [[Any]] ?? [] : []
        let textBoxes = allNodes.filter { ($0[7] as? [String])?[0] == textSkeleton }
        XCTAssertGreaterThanOrEqual(textBoxes.count, 2, "each SwiftUI text is a light box")
        XCTAssertGreaterThanOrEqual(nodes(frame, kind: 4).count, 1, "the picture")
        XCTAssertGreaterThanOrEqual(nodes(frame, kind: 5).count, 1, "the canvas")
        XCTAssertTrue(allNodes.contains { ($0[7] as? [String])?[3] == "12px" }, "the rounded rectangle")
        XCTAssertEqual(nodes(frame, kind: 3).first?[8] as? String, "*****", "the field shows one placeholder a character")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("typed"))
        XCTAssertFalse(json.contains("Payment due"))
    }

    func test_textCut_neverSplitsACharacterMadeOfSeveralUnits() {
        XCTAssertEqual(CountlySessionReplayRecorder.text("ab\u{1F600}c", cutTo: 3), "ab")
        XCTAssertEqual(CountlySessionReplayRecorder.text("ab\u{1F600}c", cutTo: 4), "ab\u{1F600}")
        XCTAssertEqual(CountlySessionReplayRecorder.text("abc", cutTo: 3), "abc")
    }

    func test_recorder_aLongTextCutAtAnEmojiStillMakesAChunk() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let label = UILabel(frame: CGRect(x: 0, y: 0, width: 390, height: 400))
        label.text = String(repeating: "a", count: 299) + "\u{1F600}" + "tail"
        window.addSubview(label)
        window.isHidden = false
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]

        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        let labelNode = try XCTUnwrap(node(frame, id: recorder.nodeID(for: label)))
        XCTAssertEqual(labelNode[8] as? String, String(repeating: "a", count: 299))
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: recorder.packChunk([frame])))
    }

    /// A label with a text, placed in a window.
    private func addLabel(_ text: String, frame: CGRect, to window: UIWindow) -> UILabel {
        let label = UILabel(frame: frame)
        label.text = text
        window.addSubview(label)
        return label
    }

    /// A marker laid over a part of a window.
    private func addMarker(_ mode: CountlySessionReplayMarkerMode, frame: CGRect, to window: UIWindow) -> CountlySessionReplayMarkerView {
        let marker = CountlySessionReplayMarkerView(frame: frame)
        marker.mode = mode
        window.addSubview(marker)
        return marker
    }

    func test_marker_blocksWhatItCoversAndMasksOnlyWhatOverlapsIt() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let covered = addLabel("Card holder", frame: CGRect(x: 20, y: 110, width: 150, height: 20), to: window)
        let overlapping = addLabel("Secret label", frame: CGRect(x: 20, y: 300, width: 200, height: 20), to: window)
        let open = addLabel("Open label", frame: CGRect(x: 20, y: 500, width: 200, height: 20), to: window)
        let block = addMarker(.block, frame: CGRect(x: 10, y: 100, width: 300, height: 100), to: window)
        _ = addMarker(.mask, frame: CGRect(x: 0, y: 290, width: 100, height: 40), to: window)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertNil(node(frame, id: recorder.nodeID(forObject: covered).intValue), "what a block covers is not read")
        let blockNode = try XCTUnwrap(node(frame, id: recorder.nodeID(forObject: block).intValue))
        XCTAssertEqual(blockNode[2] as? Int, 6)
        XCTAssertEqual(blockNode[1] as? Int, 0, "a block is drawn over the screen")
        XCTAssertEqual(Array(blockNode[3...6]) as? [Int], [10, 100, 300, 100])
        XCTAssertEqual(node(frame, id: recorder.nodeID(for: overlapping))?[8] as? String, "****** *****")
        XCTAssertEqual(node(frame, id: recorder.nodeID(for: open))?[8] as? String, "Open label", "a marker does not mask the whole window")
        XCTAssertTrue(recorder.isViewUnderMarker(overlapping))
        XCTAssertFalse(recorder.isViewUnderMarker(open))
    }

    func test_marker_doesNothingWhileItIsNotActive() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let label = addLabel("Card holder", frame: CGRect(x: 20, y: 110, width: 150, height: 20), to: window)
        let marker = addMarker(.block, frame: CGRect(x: 10, y: 100, width: 300, height: 100), to: window)
        marker.isActive = false
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertEqual(node(frame, id: recorder.nodeID(for: label))?[8] as? String, "Card holder")
        XCTAssertEqual(nodes(frame, kind: 6).count, 0)
    }

    func test_marker_notLaidOutYetMasksEveryTextOfTheFrame() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let label = addLabel("Card holder", frame: CGRect(x: 20, y: 500, width: 150, height: 20), to: window)
        _ = addMarker(.block, frame: .zero, to: window)
        window.isHidden = false

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        let frame = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))

        XCTAssertEqual(node(frame, id: recorder.nodeID(for: label))?[8] as? String, "**** ******")
    }

    func test_marker_swiftUIModifiersBlockAndMaskWhatTheyAreOn() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: SwiftUIMarkerFixture())
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds

        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [window]
        var frame: [Any] = []
        TestUtils.waitUntil("SwiftUI has laid out the markers", timeout: 5) {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            CATransaction.flush()
            frame = recorder.captureFrame(true, timestamp: 1000) ?? []
            return nodes(frame, kind: 6).count == 1
        }

        let block = try XCTUnwrap(nodes(frame, kind: 6).first)
        XCTAssertEqual(Array(block[5...6]) as? [Int], [200, 80], "the blocked card is one box")
        let allNodes = frame[4] as? [[Any]] ?? []
        XCTAssertFalse(allNodes.contains { ($0[7] as? [String])?[3] == "12px" }, "nothing inside the block is read")

        let data = try JSONSerialization.data(withJSONObject: recorder.packChunk([frame]))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("Secret label"))
        XCTAssertTrue(json.contains("****** *****"), "the masked label is placeholders")
        XCTAssertTrue(json.contains("Open label"))
    }

    func test_recorder_packsAChunkWithItsStylesOnce() throws {
        let screen = makeScreen()
        let recorder = CountlySessionReplayRecorder()
        recorder.windowsOverride = [screen.window]

        let keyframe = try XCTUnwrap(recorder.captureFrame(true, timestamp: 1000))
        screen.title.text = "Paid"
        let diff = try XCTUnwrap(recorder.captureFrame(false, timestamp: 1250))
        let data = recorder.packChunk([keyframe, diff])

        let styles = try XCTUnwrap(data["styles"] as? [[String]])
        XCTAssertEqual(Set(styles.map { $0.joined(separator: "|") }).count, styles.count, "every style is listed once")
        let frames = try XCTUnwrap(data["frames"] as? [[Any]])
        XCTAssertEqual(frames.count, 2)
        for frame in frames {
            for packedNode in frame[4] as? [[Any]] ?? [] {
                let styleIndex = try XCTUnwrap(packedNode[7] as? Int)
                XCTAssertTrue(styles.indices.contains(styleIndex))
            }
        }
        XCTAssertNotNil(data["captureMs"] as? Int)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: data))
    }
}

/// Stand-ins for the classes SwiftUI uses, which the recorder knows by the end of their names.
private final class FakeUIHostingView: UIView {}
private final class CGDrawingLayer: CALayer {}
private final class ImageLayer: CALayer {}
private final class RBDrawingLayer: CALayer {}

/// A view SwiftUI draws a text into, before iOS 26.
private final class FakeTextView: UIView {
    override class var layerClass: AnyClass { CGDrawingLayer.self }
}

/// A view SwiftUI draws a picture into, before iOS 26.
private final class FakeImageView: UIView {
    override class var layerClass: AnyClass { ImageLayer.self }
}

/// A view SwiftUI draws a canvas into, before iOS 26.
private final class FakeCanvasView: UIView {
    override class var layerClass: AnyClass { RBDrawingLayer.self }
}

/// A UIKit label in SwiftUI.
private struct LabelRepresentable: UIViewRepresentable {
    let text: String

    /// Makes the label.
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.text = text
        return label
    }

    /// Keeps the label as it is.
    func updateUIView(_ label: UILabel, context: Context) {}
}

/// A SwiftUI screen with a blocked card, a masked label and a label left as it is.
private struct SwiftUIMarkerFixture: View {
    /// The screen.
    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.blue)
                Text("Card holder")
            }
            .frame(width: 200, height: 80)
            .countlyBlock()
            LabelRepresentable(text: "Secret label").frame(width: 200, height: 30).countlyMask()
            LabelRepresentable(text: "Open label").frame(width: 200, height: 30)
        }
    }
}

/// A SwiftUI screen with the content the recorder has to read: texts, a picture, a shape, a gradient, a field and a canvas.
private struct SwiftUIFixture: View {
    @State private var name = "typed"

    /// The screen.
    var body: some View {
        VStack(spacing: 8) {
            Text("Payment due").font(.title)
            Text("Second line")
            Image(uiImage: UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
                UIColor.purple.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }).resizable().frame(width: 40, height: 40)
            RoundedRectangle(cornerRadius: 12).fill(Color.blue).frame(width: 120, height: 30)
            LinearGradient(colors: [.red, .yellow], startPoint: .leading, endPoint: .trailing).frame(height: 20)
            TextField("placeholder", text: $name)
            Canvas { context, _ in context.fill(Path(CGRect(x: 0, y: 0, width: 10, height: 10)), with: .color(.green)) }
                .frame(width: 40, height: 20)
        }
        .padding()
    }
}
#endif
