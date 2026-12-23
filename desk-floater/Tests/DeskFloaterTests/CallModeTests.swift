import ApplicationServices
import CoreAudio
import XCTest
@testable import DeskFloater

/// Which output devices a Call mode hold silences, and how a call's mute
/// control is read.
final class CallModeTests: XCTestCase {
    // MARK: silencing the sound

    func testAMutableOutputIsMutedItself() {
        let targets = OutputSilencer.targets(defaultOutput: 5, canMute: { $0 == 5 || $0 == 6 },
                                             subDevices: { _ in [6] })
        XCTAssertEqual(targets, [5])
    }

    /// A Multi-Output Device cannot be muted as a whole, so the devices inside
    /// it that can be are muted instead.
    func testAMultiOutputDeviceIsMutedThroughTheDevicesInsideIt() {
        let targets = OutputSilencer.targets(defaultOutput: 59, canMute: { $0 == 40 || $0 == 70 },
                                             subDevices: { $0 == 59 ? [40, 63, 70] : [] })
        XCTAssertEqual(targets, [40, 70], "a device inside that cannot be muted is skipped")
    }

    func testNoKnownOutputSilencesNothing() {
        XCTAssertEqual(OutputSilencer.targets(defaultOutput: AudioDeviceID(kAudioObjectUnknown),
                                              canMute: { _ in true }, subDevices: { _ in [1] }), [])
        XCTAssertEqual(OutputSilencer.targets(defaultOutput: 8, canMute: { _ in false },
                                              subDevices: { _ in [] }), [])
    }

    // MARK: the call's microphone

    func testTheMuteControlsLabelTellsWhetherTheMicrophoneIsOn() {
        XCTAssertEqual(CallMic.state(ofLabel: "Mute audio"), .on, "Zoom's Meeting menu, unmuted")
        XCTAssertEqual(CallMic.state(ofLabel: "Unmute Audio"), .off, "Zoom's Meeting menu, muted")
        XCTAssertEqual(CallMic.state(ofLabel: "Turn off microphone (⌘ + d)"), .on, "Meet, unmuted")
        XCTAssertEqual(CallMic.state(ofLabel: " Turn on microphone"), .off, "Meet, muted")
        XCTAssertNil(CallMic.state(ofLabel: "Turn off camera"))
        XCTAssertNil(CallMic.state(ofLabel: "Microphone settings"))
    }

    func testOnlyAWindowNamingMeetIsSearchedForMeetsControl() {
        XCTAssertTrue(CallMic.isMeetTitle("Meet - abc-defg-hij"))
        XCTAssertTrue(CallMic.isMeetTitle("Weekly sync - Google Meet"))
        XCTAssertTrue(CallMic.isMeetTitle("Meet \u{2013} abc-defg-hij"))
        XCTAssertTrue(CallMic.isMeetTitle("Meet"))
        XCTAssertFalse(CallMic.isMeetTitle("Inbox - Gmail"))
        XCTAssertFalse(CallMic.isMeetTitle("Meeting notes - Google Docs"))
        XCTAssertFalse(CallMic.isMeetTitle("Meetup"))
    }

    // MARK: stand-ins

    /// What the stand-in controls were asked to do, from any thread.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []
        func add(_ entry: String) { lock.withLock { entries.append(entry) } }
        var all: [String] { lock.withLock { entries } }
    }

    private func controls(_ log: Log, muteTakes: TimeInterval = 0,
                          result: CallMic.Hold = .muted(pid: 7, app: .zoom),
                          restore: @escaping @Sendable (CallMic.Hold) -> Bool = { _ in true }) -> CallControls {
        CallControls(
            silence: {
                log.add("silence")
                return [OutputSilencer.Saved(device: 5, wasMuted: 0)]
            },
            restoreSound: { log.add("sound back \($0.map(\.device))") },
            muteCall: {
                Thread.sleep(forTimeInterval: muteTakes)
                log.add("mute call")
                return result
            },
            restoreCall: {
                log.add("call back \($0 == .muted(pid: 7, app: .zoom))")
                return restore($0)
            })
    }

    /// A home whose bin/fm-speak.sh notes what it was asked in `asked`.
    private func makeHome() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("call-mode-\(UUID().uuidString)")
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let script = bin.appendingPathComponent("fm-speak.sh")
        try "#!/bin/sh\necho \"$1\" >> \"$FM_HOME/asked\"\n"
            .write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return root
    }

    private func asked(_ home: URL) -> String {
        (try? String(contentsOf: home.appendingPathComponent("asked"), encoding: .utf8)) ?? ""
    }

    /// A floater on a stand-in microphone whose engine takes `buildTakes` to
    /// build, as macOS voice processing takes a second or two.
    @MainActor
    private func makeModel(_ home: URL, _ controls: CallControls, buildTakes: TimeInterval = 0,
                           buildFails: Bool = false, micAllowed: Bool = true) -> FloaterModel {
        let system = FakeSystem()
        let capture = VoiceCapture(makeEngine: {
            Thread.sleep(forTimeInterval: buildTakes)
            if buildFails {
                throw NSError(domain: "FakeEngine", code: 1)
            }
            return FakeEngine(system: system)
        })
        let model = FloaterModel(repoRoot: home.path, fmHome: home.path, callControls: controls,
                                 capture: capture, askMicrophone: { micAllowed })
        model.screenTrusted = true
        model.keysTrusted = true
        return model
    }

    /// Every way of recording: how it starts and how it ends.
    private struct Way {
        let name: String
        let begin: @MainActor (FloaterModel) -> Void
        let end: @MainActor (FloaterModel) -> Void
    }

    private let ways = [
        Way(name: "Right Option", begin: { $0.hotkeyTalkBegan() }, end: { $0.hotkeyTalkEnded() }),
        Way(name: "Talk", begin: { $0.pressBegan() }, end: { $0.pressEnded() }),
        Way(name: "Show", begin: { $0.showPressBegan() }, end: { $0.showPressEnded() }),
        Way(name: "dictation", begin: { $0.toggleDictation() }, end: { $0.toggleDictation() })
    ]

    @MainActor
    private func waitUntil(_ what: String, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<250 {
            if condition() {
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("timed out: \(what)")
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    // MARK: recording

    @MainActor
    func testEveryWayOfRecordingMutesTheCallAndSaysSpeakNowOnlyOnceItIs() async throws {
        for way in ways {
            let log = Log()
            let model = makeModel(try makeHome(), controls(log, muteTakes: 0.6))
            model.setCallMode(true)
            way.begin(model)
            try await waitUntil("\(way.name) records") { model.mode == .recording }
            XCTAssertEqual(model.status, "Getting ready…", "\(way.name): the call may still hear")
            try await waitUntil("\(way.name) is ready") { model.status != "Getting ready…" }
            XCTAssertEqual(model.status, way.name == "dictation" ? "Dictating… tap to end" : "Speak now", way.name)
            XCTAssertEqual(log.all, ["silence", "mute call"], way.name)
            way.end(model)
            XCTAssertEqual(model.mode, .busy, way.name)
            try await waitUntil("\(way.name) puts the call back") { log.all.count == 4 }
            XCTAssertEqual(Set(log.all.suffix(2)), ["sound back [5]", "call back true"], way.name)
            try await waitUntil("\(way.name) finishes") { model.mode == .idle }
        }
    }

    @MainActor
    func testEveryWayOfRecordingSaysWhenTheCallIsNotMuted() async throws {
        for way in ways {
            let model = makeModel(try makeHome(), controls(Log(), result: .noCall))
            model.setCallMode(true)
            way.begin(model)
            try await waitUntil("\(way.name) warns") { model.status == "Speak now - call not muted" }
            try await pause(0.35)
            way.end(model)
            try await waitUntil("\(way.name) finishes") { model.mode == .idle }
        }
    }

    @MainActor
    func testWithCallModeOffNoWayOfRecordingTouchesTheCall() async throws {
        for way in ways {
            let log = Log()
            let model = makeModel(try makeHome(), controls(log))
            way.begin(model)
            try await waitUntil("\(way.name) records") { model.mode == .recording }
            XCTAssertEqual(model.status, way.name == "dictation" ? "Dictating… tap to end" : "Listening…")
            try await pause(0.35)
            way.end(model)
            try await waitUntil("\(way.name) finishes") { model.mode == .idle }
            XCTAssertEqual(log.all, [], way.name)
        }
    }

    @MainActor
    func testARecordingThatCannotStartPutsTheCallBack() async throws {
        for (micAllowed, status) in [(false, "Mic denied"), (true, "Record error")] {
            let log = Log()
            let model = makeModel(try makeHome(), controls(log), buildFails: true, micAllowed: micAllowed)
            model.setCallMode(true)
            model.pressBegan()
            try await waitUntil(status) { model.status == status }
            XCTAssertEqual(model.mode, .idle)
            try await waitUntil("\(status): the call is back") { log.all.count == 4 }
            XCTAssertTrue(log.all.contains("sound back [5]"))
            XCTAssertEqual(log.all.last, "call back true")
        }
    }

    @MainActor
    func testTurningCallModeOnDuringARecordingMutesTheCall() async throws {
        let log = Log()
        let model = makeModel(try makeHome(), controls(log))
        model.pressBegan()
        try await waitUntil("records") { model.mode == .recording }
        model.setCallMode(true)
        try await waitUntil("the call is muted") { model.status == "Speak now" }
        XCTAssertEqual(log.all, ["silence", "mute call"])
        try await pause(0.35)
        model.pressEnded()
        try await waitUntil("the call is back") { log.all.count == 4 }
    }

    /// The slow engine must not make a brief press look like a long one.
    @MainActor
    func testABriefPressWhileTheMicrophoneGetsReadySendsNothing() async throws {
        for way in ways where way.name != "Talk" {
            let log = Log()
            let model = makeModel(try makeHome(), controls(log), buildTakes: 0.6)
            model.setCallMode(true)
            way.begin(model)
            try await pause(0.05)
            way.end(model)
            XCTAssertEqual(model.mode, .idle, "\(way.name) is cancelled at once")
            try await pause(0.8)
            XCTAssertEqual(model.mode, .idle, "\(way.name): the late engine starts no recording")
            XCTAssertEqual(log.all.filter { $0.contains("back") }.count, 2, way.name)
        }
    }

    @MainActor
    func testAPressRightAfterACancelledOneRecordsOnce() async throws {
        let model = makeModel(try makeHome(), controls(Log()), buildTakes: 1)
        model.setCallMode(true)
        model.hotkeyTalkBegan()
        try await pause(0.05)
        model.hotkeyTalkEnded()
        try await pause(0.5)
        model.hotkeyTalkBegan()
        try await pause(0.55)
        XCTAssertEqual(model.mode, .starting, "the cancelled press's engine does not start this one")
        try await waitUntil("records") { model.mode == .recording }
        model.hotkeyTalkEnded()
        XCTAssertEqual(model.mode, .busy)
    }

    @MainActor
    func testAClickOnTalkKeepsListeningUntilTheNextClick() async throws {
        let model = makeModel(try makeHome(), controls(Log()), buildTakes: 0.6)
        model.setCallMode(true)
        model.pressBegan()
        try await pause(0.05)
        model.pressEnded()
        try await waitUntil("listens") { model.status == "Listening… (click to stop)" }
        XCTAssertEqual(model.mode, .recording)
        model.pressBegan()
        XCTAssertEqual(model.mode, .busy, "the second click sends it")
        model.pressEnded()
        try await waitUntil("finishes") { model.mode == .idle }
    }

    // MARK: putting things back

    /// Dictating, then switching to another tab of Meet's window, hides the
    /// call's control by the time the recording ends.
    @MainActor
    func testACallWhoseControlIsGoneIsSaidToBeStillMuted() async throws {
        let model = makeModel(try makeHome(), controls(Log(), restore: {
            CallMic.restore($0, find: { _, _ in nil }, press: { _ in true })
        }))
        model.setCallMode(true)
        model.toggleDictation()
        try await waitUntil("listens") { model.status == "Dictating… tap to end" }
        model.toggleDictation()
        try await waitUntil("finishes") { model.mode == .idle }
        try await waitUntil("says so at rest") { model.idleStatus == "Call still muted" }
    }

    @MainActor
    func testACallWhoseControlCannotBePressedIsSaidToBeStillMuted() async throws {
        let model = makeModel(try makeHome(), controls(Log(), restore: {
            CallMic.restore($0, find: { _, _ in (AXUIElementCreateSystemWide(), .off) }, press: { _ in false })
        }))
        model.setCallMode(true)
        model.hotkeyTalkBegan()
        try await waitUntil("listens") { model.status == "Speak now" }
        model.hotkeyTalkChorded()
        XCTAssertEqual(model.mode, .idle)
        try await waitUntil("says so") { model.status == "Call still muted" }
    }

    /// The warning can last for the rest of the session, so it gives way to
    /// what needs the captain now and comes back after.
    @MainActor
    func testTheStillMutedWarningGivesWayToShotsAndMissingKeys() async throws {
        let model = makeModel(try makeHome(), controls(Log(), restore: { _ in false }))
        model.setCallMode(true)
        model.hotkeyTalkBegan()
        try await waitUntil("listens") { model.status == "Speak now" }
        model.hotkeyTalkChorded()
        try await waitUntil("warns") { model.idleStatus == "Call still muted" }
        model.shotCount = 1
        XCTAssertEqual(model.idleStatus, "1 shot stacked")
        model.shotCount = 0
        model.keysTrusted = false
        XCTAssertEqual(model.idleStatus, "Keys off - click !")
        model.keysTrusted = true
        XCTAssertEqual(model.idleStatus, "Call still muted")
    }

    /// A second recording made while the call is out of sight must not hide
    /// that the first one left it muted; one that mutes the call again shows
    /// its microphone was back on.
    @MainActor
    func testTheStillMutedWarningOutlastsARecordingThatFindsNoCall() async throws {
        let mutes = Log()
        var calls = controls(Log(), restore: { _ in mutes.all.count > 1 })
        calls.muteCall = {
            mutes.add("mute")
            return mutes.all.count == 2 ? .noCall : .muted(pid: 7, app: .zoom)
        }
        let model = makeModel(try makeHome(), calls)
        model.setCallMode(true)
        model.hotkeyTalkBegan()
        try await waitUntil("listens") { model.status == "Speak now" }
        model.hotkeyTalkChorded()
        try await waitUntil("warns") { model.idleStatus == "Call still muted" }

        model.setCallMode(false)
        model.setCallMode(true)
        XCTAssertEqual(model.idleStatus, "Call still muted")
        model.hotkeyTalkBegan()
        try await waitUntil("listens again") { model.status.hasPrefix("Speak now") }
        XCTAssertEqual(model.status, "Speak now - call still muted")
        model.hotkeyTalkChorded()
        try await pause(0.2)
        XCTAssertEqual(model.idleStatus, "Call still muted")

        model.hotkeyTalkBegan()
        try await waitUntil("mutes the call") { model.status == "Speak now" }
        model.hotkeyTalkChorded()
        try await waitUntil("the warning goes") { model.idleStatus == "Call mode" }
    }

    /// Quitting during a recording must not leave the Mac silent or the call
    /// muted, even when the call is still being muted.
    @MainActor
    func testQuittingDuringARecordingPutsTheSoundAndTheCallBack() throws {
        for way in ways {
            let log = Log()
            let model = makeModel(try makeHome(), controls(log, muteTakes: 0.3))
            model.setCallMode(true)
            way.begin(model)
            model.leaveCallForQuit()
            XCTAssertEqual(log.all, ["silence", "sound back [5]", "mute call", "call back true"], way.name)
        }
    }

    @MainActor
    func testAnAppThatDoesNotAnswerKeepsNeitherTheFloaterNorTheVoice() throws {
        let log = Log()
        let home = try makeHome()
        let model = makeModel(home, controls(log, muteTakes: 5))
        model.setCallMode(true)
        model.hotkeyTalkBegan()
        let started = Date()
        model.leaveCallForQuit(limit: 2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
        XCTAssertEqual(log.all, ["silence", "sound back [5]"], "the sound is back at once")
        XCTAssertTrue(asked(home).contains("--unmute"), "the voice does not wait for the call")
    }

    @MainActor
    func testAMuteTheCaptainChoseDuringCallModeOutlastsIt() throws {
        let model = makeModel(try makeHome(), controls(Log()))
        model.setCallMode(true)
        model.toggleMute()
        XCTAssertFalse(model.muted)
        model.toggleMute()
        model.setCallMode(false)
        XCTAssertTrue(model.muted)
    }

    /// A voice Call mode muted speaks again after a restart; one that was
    /// muted before stays muted.
    @MainActor
    func testQuittingInCallModeUnmutesOnlyAVoiceCallModeMuted() throws {
        for mutedBefore in [false, true] {
            let home = try makeHome()
            let model = makeModel(home, controls(Log()))
            model.muted = mutedBefore
            model.setCallMode(true)
            model.leaveCallForQuit()
            XCTAssertEqual(asked(home).contains("--unmute"), !mutedBefore)
        }
    }

    @MainActor
    func testAPlainKillQuitsThroughTheApp() {
        let quit = expectation(description: "asked to quit")
        let signal = QuitSignal { quit.fulfill() }
        kill(getpid(), SIGTERM)
        wait(for: [quit], timeout: 5)
        withExtendedLifetime(signal) {}
    }
}
