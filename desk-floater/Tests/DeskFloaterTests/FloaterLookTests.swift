import AppKit
import XCTest
@testable import DeskFloater

/// The owner's own look and defaults, read from the home's private add-on, so
/// a refine to the floater is an add-on entry rather than a code change.
final class FloaterLookTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("floater-look-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func rgb(_ color: NSColor?) -> [Int]? {
        guard let srgb = color?.usingColorSpace(.sRGB) else { return nil }
        return [srgb.redComponent, srgb.greenComponent, srgb.blueComponent].map { Int(($0 * 255).rounded()) }
    }

    func testColoursTakeOneValueForBothAppearancesOrLightThenDark() {
        let look = FloaterLook.parse("""
            # the owner's own look
            accent = #ff8800
            paper = #ffffff #101010
            """)
        XCTAssertEqual(rgb(look.colors["accent"]?.light), [255, 136, 0])
        XCTAssertEqual(rgb(look.colors["accent"]?.dark), [255, 136, 0], "one value serves both appearances")
        XCTAssertEqual(rgb(look.colors["paper"]?.light), [255, 255, 255])
        XCTAssertEqual(rgb(look.colors["paper"]?.dark), [16, 16, 16])
    }

    func testAnythingItDoesNotReadKeepsTheBuiltInLook() {
        let look = FloaterLook.parse("""
            accent = orange
            ink = #12345
            paper = #ffffff #000000 #ff0000
            shape = round
            noise
            """)
        XCTAssertEqual(look, FloaterLook(), "an odd line or value changes nothing")
        XCTAssertEqual(FloaterLook.parse(""), FloaterLook())
    }

    /// The add-on's motion and stay are defaults: they count until the home
    /// picks its own in the right-click menu, whose choice then wins.
    func testMotionDefaultsCountUntilTheHomeChooses() throws {
        let home = scratch.appendingPathComponent("home").path
        let defaults = FloaterLook.parse("motion = full\nstay = 30").motionDefaults
        let fresh = ReplyMotion.load(home: home, defaults: defaults)
        XCTAssertEqual(fresh.style, .full)
        XCTAssertEqual(fresh.stay, 30)

        var chosen = fresh
        chosen.style = .off
        chosen.stay = 8
        XCTAssertTrue(chosen.save(home: home, keys: ReplyMotion.keys))
        let kept = ReplyMotion.load(home: home, defaults: defaults)
        XCTAssertEqual(kept.style, .off, "the home's own choice wins over the add-on")
        XCTAssertEqual(kept.stay, 8)
        XCTAssertEqual(ReplyMotion.load(home: scratch.appendingPathComponent("other").path), ReplyMotion(),
                       "no add-on defaults and no choice keeps calm and 15 seconds")
    }

    /// A pick in the menu keeps only what the owner chose: picking a stay
    /// leaves the motion following the add-on, even when a later refine
    /// changes the add-on's motion.
    func testAPickKeepsOnlyTheKeyTheOwnerChose() throws {
        let home = scratch.appendingPathComponent("home").path
        var picked = ReplyMotion.load(home: home, defaults: FloaterLook.parse("motion = full").motionDefaults)
        picked.stay = 8
        XCTAssertTrue(picked.save(home: home, keys: ["stay"]))
        XCTAssertEqual(try String(contentsOfFile: ReplyMotion.path(home: home), encoding: .utf8), "stay=8\n",
                       "a stay pick keeps the stay alone")

        let later = ReplyMotion.load(home: home, defaults: FloaterLook.parse("motion = off\nstay = 30").motionDefaults)
        XCTAssertEqual(later.style, .off, "the motion the owner never picked follows the add-on")
        XCTAssertEqual(later.stay, 8, "the stay the owner picked still wins")

        var moved = later.with(style: .calm)
        moved.stay = 60
        XCTAssertTrue(moved.save(home: home, keys: ["motion", "last"]))
        let kept = ReplyMotion.load(home: home)
        XCTAssertEqual(kept.style, .calm)
        XCTAssertEqual(kept.stay, 8, "a motion pick leaves the kept stay as it was")
    }

    /// The settings come from the add-on bin/fm-addon.sh names for the home,
    /// and a home with no add-on keeps the built-in look.
    func testSettingsAreReadFromTheHomesAddOn() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().path
        let home = scratch.appendingPathComponent("home")
        let addon = scratch.appendingPathComponent("addon")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("config"),
                                                withIntermediateDirectories: true)
        XCTAssertEqual(FloaterLook.load(repoRoot: repoRoot, fmHome: home.path), FloaterLook(),
                       "a home with no add-on keeps the built-in look")

        try FileManager.default.createDirectory(at: addon.appendingPathComponent("desk-floater"),
                                                withIntermediateDirectories: true)
        try "path = \(addon.path)\n".write(to: home.appendingPathComponent("config/addon"),
                                          atomically: true, encoding: .utf8)
        XCTAssertEqual(FloaterLook.load(repoRoot: repoRoot, fmHome: home.path), FloaterLook(),
                       "an add-on with no settings keeps the built-in look")

        try "accent = #00aa55\nmotion = off\n".write(
            to: addon.appendingPathComponent(FloaterLook.file), atomically: true, encoding: .utf8)
        let look = FloaterLook.load(repoRoot: repoRoot, fmHome: home.path)
        XCTAssertEqual(rgb(look.colors["accent"]?.light), [0, 170, 85])
        XCTAssertEqual(look.motionDefaults, "motion=off")
    }
}
