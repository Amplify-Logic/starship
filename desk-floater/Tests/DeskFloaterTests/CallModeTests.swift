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
        XCTAssertFalse(CallMic.isMeetTitle("Inbox - Gmail"))
    }

    // MARK: quitting

    /// What the stand-in controls were asked to do, from any thread.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []
        func add(_ entry: String) { lock.withLock { entries.append(entry) } }
        var all: [String] { lock.withLock { entries } }
    }

    private func controls(_ log: Log, muteTakes: TimeInterval = 0) -> CallControls {
        CallControls(
            silence: {
                log.add("silence")
                return [OutputSilencer.Saved(device: 5, wasMuted: 0)]
            },
            restoreSound: { log.add("sound back \($0.map(\.device))") },
            muteCall: {
                Thread.sleep(forTimeInterval: muteTakes)
                log.add("mute call")
                return .muted(pid: 7, app: .zoom)
            },
            restoreCall: { log.add("call back \($0 == .muted(pid: 7, app: .zoom))") })
    }

    /// Quitting while Right Option is held must not leave the Mac silent or
    /// the call muted, even when the call is still being muted.
    @MainActor
    func testQuittingDuringAHoldPutsTheSoundAndTheCallBack() {
        let log = Log()
        let model = FloaterModel(repoRoot: "/nonexistent", fmHome: "/nonexistent",
                                 callControls: controls(log, muteTakes: 0.3))
        model.holdCall()
        model.leaveCallForQuit()
        XCTAssertEqual(log.all, ["silence", "sound back [5]", "mute call", "call back true"])
    }

    @MainActor
    func testAnAppThatDoesNotAnswerDoesNotKeepTheFloaterFromQuitting() {
        let log = Log()
        let model = FloaterModel(repoRoot: "/nonexistent", fmHome: "/nonexistent",
                                 callControls: controls(log, muteTakes: 2))
        model.holdCall()
        let started = Date()
        model.leaveCallForQuit(limit: 0.2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        XCTAssertEqual(log.all, ["silence", "sound back [5]"], "the sound is back at once")
    }

    /// A voice Call mode muted speaks again after a restart; one that was
    /// muted before stays muted.
    @MainActor
    func testQuittingInCallModeUnmutesOnlyAVoiceCallModeMuted() throws {
        for mutedBefore in [false, true] {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("call-mode-\(UUID().uuidString)")
            let bin = root.appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let script = bin.appendingPathComponent("fm-speak.sh")
            try "#!/bin/sh\necho \"$1\" >> \"$FM_HOME/asked\"\n"
                .write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

            let model = FloaterModel(repoRoot: root.path, fmHome: root.path, callControls: controls(Log()))
            model.muted = mutedBefore
            model.setCallMode(true)
            model.leaveCallForQuit()
            let asked = (try? String(contentsOf: root.appendingPathComponent("asked"), encoding: .utf8)) ?? ""
            XCTAssertEqual(asked.contains("--unmute"), !mutedBefore)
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
