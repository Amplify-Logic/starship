import AppKit
import ApplicationServices
import CoreAudio
import Foundation

/// Call mode, for when the captain is on a call or watching a video.
///
/// The warm voice-processing engine (VoiceCapture) makes macOS lower every
/// other sound on the Mac, so a call or a video plays quietly while the
/// floater runs. In Call mode the floater lets that engine go and builds one
/// only while Right Option is held, so a capture takes a second or two to
/// start; the status line says when it is listening. While Right Option is
/// held, the Mac's sound is silenced and the call's microphone is muted
/// (CallMic), so the call hears none of the voice note, and both come back on
/// release. Spoken replies are muted through bin/fm-speak.sh for as long as
/// Call mode is on; the reply bubble still shows every reply.
///
/// The choice is kept per home in state/desk-voice/call-mode, so it survives
/// restarting the floater. The file holds `voice-muted` when Call mode muted
/// the voice itself, so leaving Call mode unmutes only a voice it muted.
enum CallModeSwitch {
    struct State: Equatable {
        var on: Bool
        /// Call mode muted the spoken voice, so leaving it unmutes it.
        var mutedVoice: Bool
    }

    static let mutedVoiceLine = "voice-muted"

    static func path(home: String) -> String {
        (home as NSString).appendingPathComponent("state/desk-voice/call-mode")
    }

    static func load(home: String) -> State {
        guard let text = try? String(contentsOfFile: path(home: home), encoding: .utf8) else {
            return State(on: false, mutedVoice: false)
        }
        let lines = text.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        return State(on: true, mutedVoice: lines.contains(mutedVoiceLine))
    }

    /// Keeps the state; false when it could not be kept.
    @discardableResult
    static func save(_ state: State, home: String) -> Bool {
        let file = path(home: home)
        let manager = FileManager.default
        guard state.on else {
            guard manager.fileExists(atPath: file) else { return true }
            return (try? manager.removeItem(atPath: file)) != nil
        }
        let dir = (file as NSString).deletingLastPathComponent
        guard (try? manager.createDirectory(atPath: dir, withIntermediateDirectories: true)) != nil else {
            return false
        }
        let body = state.mutedVoice ? mutedVoiceLine + "\n" : ""
        return manager.createFile(atPath: file, contents: Data(body.utf8))
    }
}

/// Silences the Mac's sound output while Right Option is held in Call mode,
/// and puts each device back as it was.
enum OutputSilencer {
    struct Saved: Equatable {
        var device: AudioDeviceID
        var wasMuted: UInt32
    }

    /// The devices to mute for the default output: the output itself when it
    /// can be muted, else the devices inside it that can (a Multi-Output
    /// Device cannot be muted as a whole).
    static func targets(defaultOutput: AudioDeviceID, canMute: (AudioDeviceID) -> Bool,
                        subDevices: (AudioDeviceID) -> [AudioDeviceID]) -> [AudioDeviceID] {
        guard defaultOutput != AudioDeviceID(kAudioObjectUnknown) else { return [] }
        if canMute(defaultOutput) {
            return [defaultOutput]
        }
        return subDevices(defaultOutput).filter(canMute)
    }

    /// Mutes the output now; what it returns puts it back. Empty when there
    /// was nothing it could mute.
    static func silence() -> [Saved] {
        let devices = targets(defaultOutput: defaultOutput(), canMute: canMute, subDevices: subDevices)
        var saved: [Saved] = []
        for device in devices {
            guard let was = mute(of: device), setMute(1, of: device) else { continue }
            saved.append(Saved(device: device, wasMuted: was))
        }
        return saved
    }

    static func restore(_ saved: [Saved]) {
        for entry in saved {
            _ = setMute(entry.wasMuted, of: entry.device)
        }
    }

    private static var muteAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutput() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return device
    }

    private static func canMute(_ device: AudioDeviceID) -> Bool {
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    private static func subDevices(_ device: AudioDeviceID) -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioAggregateDevicePropertyActiveSubDeviceList, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func mute(of device: AudioDeviceID) -> UInt32? {
        var address = muteAddress
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func setMute(_ value: UInt32, of device: AudioDeviceID) -> Bool {
        var address = muteAddress
        var value = value
        return AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}

/// The microphone of a Zoom or Google Meet call, muted while Right Option is
/// held in Call mode and unmuted again on release.
///
/// It presses the call's own mute control through Accessibility rather than
/// typing the shortcut (Zoom Command-Shift-A, Meet Command-D): Right Option is
/// held at that moment, so a typed shortcut would arrive as a different one
/// with Option added, and it would also read as a key pressed during the hold,
/// which cancels the capture (TalkKey). Command-D in a browser whose front tab
/// is not the call would bookmark the page instead. The control's label says
/// whether the microphone is on, so a call already muted is left alone and is
/// never unmuted by the release.
///
/// Zoom's control is its Meeting menu's Mute audio and Unmute audio; Meet's is
/// the Turn off microphone and Turn on microphone button in a browser window
/// whose title names Meet. Only the English labels are known.
enum CallMic {
    enum App: Equatable, Sendable {
        case zoom
        case meet
    }

    enum State: Equatable {
        /// The microphone is on: pressing the control mutes it.
        case on
        /// The microphone is muted: pressing the control unmutes it.
        case off
    }

    /// What muting at the start of a hold did.
    enum Hold: Equatable, Sendable {
        /// No Zoom or Meet call with a known mute control was found.
        case noCall
        /// The call's microphone was already muted, so it is left alone.
        case alreadyMuted
        /// The floater muted the call's microphone, to unmute on release.
        case muted(pid: pid_t, app: App)
        /// A call was found with its microphone on, and muting it failed.
        case failed
    }

    static let zoomBundle = "us.zoom.xos"
    static let browserBundles: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.apple.Safari", "com.microsoft.edgemac",
        "com.brave.Browser", "company.thebrowser.Browser", "org.mozilla.firefox"
    ]

    /// The microphone state a control's label tells, or nil for any other
    /// control.
    static func state(ofLabel label: String) -> State? {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("mute audio") || text.hasPrefix("turn off microphone") {
            return .on
        }
        if text.hasPrefix("unmute audio") || text.hasPrefix("turn on microphone") {
            return .off
        }
        return nil
    }

    /// Whether a browser window with this title shows a Meet call.
    static func isMeetTitle(_ title: String) -> Bool {
        title.hasPrefix("Meet") || title.contains("Google Meet")
    }

    /// Mutes the call's microphone if one is on. Slow (it reads other apps'
    /// windows), so it runs off the main thread.
    static func muteCall() -> Hold {
        guard AXIsProcessTrusted() else { return .noCall }
        for app in NSWorkspace.shared.runningApplications {
            guard let kind = kind(of: app) else { continue }
            let pid = app.processIdentifier
            guard let (control, state) = findControl(pid: pid, app: kind) else { continue }
            if state == .off {
                return .alreadyMuted
            }
            return press(control) ? .muted(pid: pid, app: kind) : .failed
        }
        return .noCall
    }

    /// Unmutes a microphone `muteCall` muted, if it is still muted.
    static func restore(_ hold: Hold) {
        guard case let .muted(pid, app) = hold,
              let (control, state) = findControl(pid: pid, app: app), state == .off
        else { return }
        _ = press(control)
    }

    private static func kind(of app: NSRunningApplication) -> App? {
        guard let id = app.bundleIdentifier else { return nil }
        if id == zoomBundle {
            return .zoom
        }
        return browserBundles.contains(id) ? .meet : nil
    }

    private static func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    private static func findControl(pid: pid_t, app: App) -> (AXUIElement, State)? {
        let root = AXUIElementCreateApplication(pid)
        switch app {
        case .zoom:
            guard let bar: AXUIElement = attribute(root, kAXMenuBarAttribute) else { return nil }
            return search(bar, depth: 5, budget: 2000)
        case .meet:
            let windows: [AXUIElement] = attribute(root, kAXWindowsAttribute) ?? []
            let meets = windows.filter { isMeetTitle(attribute($0, kAXTitleAttribute) ?? "") }
            guard !meets.isEmpty else { return nil }
            // Chromium browsers build a page's accessibility tree only once
            // they are asked to, and then take a moment to.
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            for attempt in 0..<4 {
                if attempt > 0 {
                    Thread.sleep(forTimeInterval: 0.25)
                }
                for window in meets {
                    if let found = search(window, depth: 60, budget: 8000) {
                        return found
                    }
                }
            }
            return nil
        }
    }

    private static let pressable: Set<String> = [
        kAXButtonRole, kAXMenuItemRole, kAXCheckBoxRole, kAXRadioButtonRole
    ]

    /// Depth-first search for a control whose label tells the microphone's
    /// state, looking at no more than `budget` elements.
    private static func search(_ root: AXUIElement, depth: Int, budget: Int) -> (AXUIElement, State)? {
        var left = budget
        func visit(_ element: AXUIElement, _ depth: Int) -> (AXUIElement, State)? {
            left -= 1
            guard left > 0 else { return nil }
            let role: String = attribute(element, kAXRoleAttribute) ?? ""
            if pressable.contains(role) {
                for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
                    if let label: String = attribute(element, key), let state = state(ofLabel: label) {
                        return (element, state)
                    }
                }
            }
            guard depth > 0 else { return nil }
            let children: [AXUIElement] = attribute(element, kAXChildrenAttribute) ?? []
            for child in children {
                if let found = visit(child, depth - 1) {
                    return found
                }
            }
            return nil
        }
        return visit(root, depth)
    }

    private static func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value as? T
    }
}
