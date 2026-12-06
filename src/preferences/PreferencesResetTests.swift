import XCTest

final class PreferencesResetTests: XCTestCase {
    private let domain = "com.lwouis.alt-tab-macos.tests.PreferencesReset"
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: domain)
        defaults.removePersistentDomain(forName: domain)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: domain)
    }

    func testSettingsAreWiped() {
        defaults.set("2", forKey: "appearanceSize")
        defaults.set("[]", forKey: "exceptions")
        PreferencesReset.resetAll(defaults, domain: domain)
        XCTAssertNil(defaults.object(forKey: "appearanceSize"))
        XCTAssertNil(defaults.object(forKey: "exceptions"))
    }

    func testTheScreenRecordingSkipSurvives() {
        defaults.set("true", forKey: "screenRecordingPermissionSkipped")
        PreferencesReset.resetAll(defaults, domain: domain)
        XCTAssertEqual(defaults.string(forKey: "screenRecordingPermissionSkipped"), "true")
    }

    func testTheFirstLaunchMarkerIsWipedSoSettingsReopens() {
        defaults.set("true", forKey: "settingsWindowShownOnFirstLaunch")
        PreferencesReset.resetAll(defaults, domain: domain)
        XCTAssertNil(defaults.object(forKey: "settingsWindowShownOnFirstLaunch"))
    }

    func testAMarkerNeverSetStaysUnset() {
        defaults.register(defaults: ["screenRecordingPermissionSkipped": "false"])
        defaults.set("2", forKey: "appearanceSize")
        PreferencesReset.resetAll(defaults, domain: domain)
        let saved = defaults.persistentDomain(forName: domain) ?? [:]
        XCTAssertNil(saved["screenRecordingPermissionSkipped"])
    }
}
