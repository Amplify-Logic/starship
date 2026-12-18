import CoreAudio
import XCTest
@testable import DeskFloater

/// Call mode's kept switch, which output devices a hold silences, and how a
/// call's mute control is read.
final class CallModeTests: XCTestCase {
    private var home: String!

    override func setUp() {
        super.setUp()
        home = (NSTemporaryDirectory() as NSString).appendingPathComponent("call-mode-test-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: home)
        super.tearDown()
    }

    // MARK: the switch

    func testAHomeThatNeverTouchedCallModeStartsWithItOff() {
        XCTAssertEqual(CallModeSwitch.load(home: home), CallModeSwitch.State(on: false, mutedVoice: false))
    }

    func testCallModeSurvivesARestartWithWhetherItMutedTheVoice() {
        for state in [CallModeSwitch.State(on: true, mutedVoice: true),
                      CallModeSwitch.State(on: true, mutedVoice: false)] {
            XCTAssertTrue(CallModeSwitch.save(state, home: home))
            XCTAssertEqual(CallModeSwitch.load(home: home), state)
        }
        XCTAssertTrue(CallModeSwitch.save(CallModeSwitch.State(on: false, mutedVoice: false), home: home))
        XCTAssertFalse(FileManager.default.fileExists(atPath: CallModeSwitch.path(home: home)),
                       "off leaves no file behind")
        XCTAssertEqual(CallModeSwitch.load(home: home), CallModeSwitch.State(on: false, mutedVoice: false))
    }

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
}
