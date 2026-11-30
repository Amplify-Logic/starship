import AppKit
import Foundation

/// The owner's own look and defaults for the floater, read from the home's
/// private add-on (bin/fm-addon.sh), so a change to how the floater looks or
/// behaves is an entry on the owner's layer rather than an edit to this code.
///
/// The add-on's `desk-floater/settings` holds `key = value` lines; blank lines
/// and lines starting with # are ignored, and so is any key or value this does
/// not read, so a home with no add-on, no file or an odd line keeps the
/// built-in look.
///
/// Colours take one `#rrggbb` for both appearances, or two, light then dark:
///   paper, ink, soft, line, wash, warn   the card's paper, words and edges
///   accent                               Talk at rest, offers and badges
///   stop                                 the Stop button
///   alert                                the muted voice and warning badges
/// Behaviour defaults, used for each key the owner has not picked in the
/// right-click menu, whose pick in state/desk-voice/reply-motion then wins
/// until a refine sets that key here again (bin/fm-refine.sh):
///   motion   off, calm or full (ReplyMotion.Style)
///   stay     seconds an unexpanded reply stays up, 3 to 600
/// The floater reads the file at launch; a refine that changes it restarts a
/// running floater.
struct FloaterLook: Equatable {
    struct Pair: Equatable {
        let light: NSColor
        let dark: NSColor
    }

    static let colorKeys: Set<String> = ["paper", "ink", "soft", "line", "wash", "warn", "accent", "stop", "alert"]

    /// The relative path of the settings file inside the add-on.
    static let file = "desk-floater/settings"

    var colors: [String: Pair] = [:]
    /// `motion=` and `stay=` lines for ReplyMotion.parse, read ahead of the
    /// home's own choice so that choice wins.
    var motionDefaults = ""

    /// The look every view draws with; FloaterModel sets it at launch.
    nonisolated(unsafe) static var current = FloaterLook()

    static func parse(_ text: String) -> FloaterLook {
        var look = FloaterLook()
        var motion: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let key = parts[0], value = parts[1]
            if colorKeys.contains(key) {
                if let pair = pair(value) { look.colors[key] = pair }
            } else if key == "motion" || key == "stay" {
                motion.append("\(key)=\(value)")
            }
        }
        look.motionDefaults = motion.joined(separator: "\n")
        return look
    }

    /// `#rrggbb`, or `#rrggbb #rrggbb` for light then dark.
    static func pair(_ value: String) -> Pair? {
        let hexes = value.split(whereSeparator: \.isWhitespace).map(String.init)
        guard (1...2).contains(hexes.count) else { return nil }
        let colors = hexes.compactMap(color)
        guard colors.count == hexes.count else { return nil }
        return Pair(light: colors[0], dark: colors[colors.count - 1])
    }

    static func color(_ hex: String) -> NSColor? {
        guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xff) / 255,
                       green: CGFloat((value >> 8) & 0xff) / 255,
                       blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    /// The settings file's text from the home's add-on, or nil when the home
    /// has no usable add-on or the add-on has no such file.
    static func settingsText(repoRoot: String, fmHome: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: (repoRoot as NSString).appendingPathComponent("bin/fm-addon.sh"))
        proc.arguments = ["root"]
        var environment = ProcessInfo.processInfo.environment
        environment["FM_HOME"] = fmHome
        environment.removeValue(forKey: "FM_CONFIG_OVERRIDE")
        environment.removeValue(forKey: "FM_ROOT_OVERRIDE")
        proc.environment = environment
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0,
              let root = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !root.isEmpty else { return nil }
        return try? String(contentsOfFile: (root as NSString).appendingPathComponent(file), encoding: .utf8)
    }

    static func load(repoRoot: String, fmHome: String) -> FloaterLook {
        parse(settingsText(repoRoot: repoRoot, fmHome: fmHome) ?? "")
    }
}
